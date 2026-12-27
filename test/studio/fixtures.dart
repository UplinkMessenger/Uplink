// A separate process with its own in-memory phone and local helper links.
// Nothing here is imported by the shipping application.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:typed_data';

import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/me/pictures.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner, RoomEvent;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/circles/circle_picture.dart' show circleBannerOf;
import '../support/circle_records.dart';
import 'media.dart';
import 'package:ghost_messaging/ui/shell/rail_order.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart';
import '../inbox/map_helper.dart';
import '../support/space_store.dart';

const names = ['Maya Chen', 'Sam Rivera', 'Zoe Ellis', 'Jordan Lee', 'David Park', 'Ella Brooks', 'Alex Kim', 'Nina Patel'];
final _images = <String, dynamic>{};
String? photo(int i) => _images.containsKey('$i') ? 'studio://face/$i' : null;

Uint8List? studioFace(int index) => _readPhoto(photo(index));

Uint8List? _readPhoto(Object? uri) {
  if (uri is! String || !uri.startsWith('studio://face/')) return null;
  final image = _images[uri.split('/').last];
  return image is String ? base64Decode(image) : null;
}

int ago(int minutes) => DateTime.now().subtract(Duration(minutes: minutes)).millisecondsSinceEpoch;
String number(int i) => '+15550101${i.toString().padLeft(3, '0')}';
Map<String, Object?> person(int i) => {'name': names[i], 'photo': photo(i), 'address': number(i), 'label': 'Mobile'};

class StudioPhone implements SmsCalls, CapableCalls {
  @override
  final Set<String> caps = {'sendPictures', 'sendFiles', 'archive', 'contacts', 'search'};
  final prefs = <String, String>{};
  late final rows = <Map<String, Object?>>[
    for (final (i, text) in [
      'The desktop version is ready.',
      'I booked the room for Friday.',
      'Can we try a tighter crop?',
      'Both sizes are in the launch folder.',
      'The new icons look good.',
      'See you at the review tomorrow.',
      'I added a few notes to the thread.',
      'Lunch on Tuesday?',
    ].indexed)
      {
        'id': i + 1,
        'people': [person(i)],
        'date': ago(4 + 9 * i),
        'snippet': text,
        'unread': i == 0 || i == 4,
        'archived': i == 7,
        'pinned': i == 1,
        'error': false,
      },
    {
      'id': 9,
      'people': [
        {'name': 'Uplink', 'address': '28849'},
      ],
      'date': ago(45),
      'snippet': 'Your verification code is 824193.',
      'archived': false,
      'unread': false,
    },
    {
      'id': 10,
      'people': [person(0), person(1), person(2)],
      'date': ago(68),
      'snippet': 'Is the new cover ready?',
      'archived': false,
      'unread': false,
    },
  ];
  final history = <int, List<Map<String, Object?>>>{};

  /// Set, the list of conversations is not handed over until it is done.
  Completer<void>? reading;

  /// What the microphone hears: someone talking, in words with a breath between them.
  int _heard = 0;
  double _loud() {
    final t = _heard++ / 10;
    final word = math.sin(t * 2.1).abs() * (math.sin(t * .7) > -.6 ? 1 : .05);
    return (.04 + .5 * word * (.45 + .55 * math.sin(t * 9.7).abs())).clamp(0.0, 1.0);
  }

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    final args = arguments is Map ? arguments : const {};
    final id = args['thread'] as int? ?? 1;
    final row = rows.where((r) => r['id'] == id).firstOrNull;
    final i = (id - 1) % names.length;
    List<Map<String, Object?>> messages() => history.putIfAbsent(
      id,
      () => [
        for (final (index, text) in [
          'I just uploaded the draft for Friday’s release.',
          'Thanks, I’ll take a look after standup.',
          'Do we need a mobile version too?',
          'Yes, both sizes are in the launch folder.',
          row?['snippet'] ?? 'Looks good.',
        ].indexed)
          {
            'id': id * 100 + index,
            'kind': 'sms',
            'address': index.isOdd ? '' : number(i),
            'body': text,
            'date': ago(34 - 7 * index),
            'outgoing': index.isOdd,
            'state': index.isOdd ? 'delivered' : 'received',
          },
      ].reversed.toList(),
    );
    switch (method) {
      case 'setPref':
        prefs['${args['key']}'] = '${args['value']}';
        return null;
      case 'archive':
        row?['archived'] = args['archived'] != false;
      // Sms.markRead already publishes on reads. A changes event here
      // would repeatedly reload the open conversation and mark it read.
      case 'markRead':
        row?['unread'] = false;
      case 'threadFlag':
        row?['${args['name']}'] = args['on'] == true;
      case 'send':
        final body = args['body'] ?? args['text'] ?? '';
        final now = ago(0);
        messages().insert(0, {'id': now, 'kind': 'sms', 'address': '', 'body': body, 'date': now, 'outgoing': true, 'state': 'delivered'});
        row?['snippet'] = body;
        row?['date'] = now;
    }
    if (const {'send', 'archive', 'threadFlag'}.contains(method)) {
      Sms.instance.changes.add(id);
    }
    if (method == 'conversationsPage' && reading != null) await reading!.future;
    final query = '${args['query'] ?? ''}'.toLowerCase();
    final Object? answer = switch (method) {
      'prefs' => prefs,
      'status' => {'isDefault': true, 'contacts': true, 'notifications': true, 'phone': true},
      'arriving' => <String, Object?>{},
      'conversations' => rows,
      'conversationsPage' => {'items': rows.where((c) => (c['archived'] == true) == (args['archived'] == true)).toList(), 'next': null},
      'conversation' => row,
      'archivedCount' => rows.where((r) => r['archived'] == true).length,
      'messages' => messages(),
      'people' => row?['people'] ?? [person(i)],
      'threadFor' || 'send' => id,
      'photo' => _readPhoto(args['uri']),
      'searchContacts' => [
        for (final (j, name) in names.indexed)
          if (name.toLowerCase().contains(query)) person(j),
      ],
      'e2e' => {'address': args['address'], 'state': 'none'},
      'voiceStart' => {'ok': true, 'seconds': 60},
      'voiceSend' => {'thread': 1},
      'voiceLevel' => _loud(),
      _ => null,
    };
    return answer as T?;
  }
}

class SampleChat extends InboxNetwork {
  SampleChat(this.id, this.name, int i, String snippet, int minutes) {
    chats = [
      InboxChat(
        network: id,
        id: 'local-$id',
        title: names[i],
        avatar: photo(i),
        date: DateTime.now().subtract(Duration(minutes: minutes)),
        snippet: snippet,
        unread: i == 2 ? 1 : 0,
      ),
    ];
    messages = [
      for (final (j, text) in ['Have a minute to look at the release notes?', 'Yes, I’m opening them now.', snippet].indexed)
        InboxMessage(
          id: '$j',
          mine: j.isOdd,
          sender: names[i],
          text: text,
          date: DateTime.now().subtract(Duration(minutes: minutes + 12 - j * 6)),
        ),
    ];
  }
  @override
  final String id;
  @override
  final String name;
  @override
  late final List<InboxChat> chats;
  late final List<InboxMessage> messages;
  final _drafts = <String, List<InboxMessage>>{};

  // Overlapping address books for the People scene, including contacts
  // without a conversation in Messages.
  @override
  List<InboxContact> get contacts {
    final members = switch (id) {
      'whatsapp' => [0, 1, 4, 5, 6],
      'telegram' => [0, 2, 6, 7],
      'signal' => [1, 2, 4],
      _ => <int>[],
    };
    return [
      for (final i in members)
        InboxContact(
          network: id, id: names[i] == chats.first.title ? chats.first.id : 'contact-$i',
          name: names[i], avatar: photo(i), number: number(i),
          handle: id == 'telegram' ? '@${names[i].replaceAll(' ', '').toLowerCase()}' : null,
        ),
    ];
  }

  @override
  String? get lookupHint => id == 'telegram' ? 'Public name or @username' : null;

  @override
  Future<List<InboxContact>> lookupPeople(String query, {String? scope}) async {
    final nia = InboxContact(network: id, id: 'new-nia', name: 'Nia Rose', handle: '@niarose', fromLookup: true);
    return [if (contactAnswers(nia, query)) nia];
  }

  @override
  Future<String?> chatWith(InboxContact contact) async {
    if (!contact.fromLookup && !contacts.any((c) => c.key == contact.key)) return null;
    if (chatById(contact.id) == null) {
      chats.add(InboxChat(network: id, id: contact.id, title: contact.name, avatar: contact.avatar, date: DateTime.now()));
    }
    return contact.id;
  }

  @override
  InboxState get state => InboxState.ready;
  @override
  String? get error => null;
  @override
  String get account => 'Studio';
  @override
  Future<void> start(AppState app) async {
    listStore = app;
  }

  @override
  Future<void> signOut() async {}
  @override
  set watching(String? chatId) {}
  @override
  Future<void> load(String chatId, {bool older = false}) async {}
  @override
  List<InboxMessage> messagesOf(String chatId) => chatId == chats.first.id ? messages : _drafts.putIfAbsent(chatId, () => []);
  @override
  Future<void> send(String chatId, String text) async {
    final messages = messagesOf(chatId);
    messages.add(InboxMessage(id: '${messages.length}', text: text, date: DateTime.now(), mine: true));
    notifyChat(chatId);
  }

  @override
  Future<void> markRead(String chatId) async {
    final c = chats.first;
    if (chatId != c.id || c.unread == 0) return;
    chats[0] = c.copyWith(unread: 0);
    notifyListeners();
  }
}

class LocalRoute implements VoiceRoute {
  LocalRoute(this.me);
  @override
  final String me;
  @override
  Future<List<String>> join(String room, String token) async => [];
  @override
  void leave(String room) {}
  @override
  void send(String room, Uint8List bytes) {}
  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => const Stream.empty();
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => const Stream.empty();
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
}

/// Feeds the normal workspace parser and chat UI without starting a helper.
class WorkspaceFixture with MapHelper {
  WorkspaceFixture(this.discord);
  final bool discord;
  final stream = StreamController<Map<String, Object?>>.broadcast();
  @override
  Stream<Map<String, Object?>> get heard => stream.stream;
  @override
  Future<void> close() async {}
  String get team => discord ? '100' : 'T1';
  String id(int i) => discord ? 'guild:100:$i' : 'T1-C$i';
  final pins = <int>{0, 2};
  final conversation = [
    for (final (i, entry) in const [
      (0, 'Here’s the new cover for Friday’s release.'),
      (1, 'Looks good. Is the mobile crop ready too?'),
      (3, 'Yes, both sizes are in the launch folder.'),
      (2, 'I added the new icons.'),
      (0, 'Can you share the final version here?'),
    ].indexed)
      {
        'id': '${i + 1}.0',
        'from': 'U${entry.$1}',
        'name': names[entry.$1],
        'mine': entry.$1 == 3,
        'text': entry.$2,
        'ts': ago(20 - i * 4),
        if (i == 0) 'reactions': {'U2': '🔥', 'U3': '👍', 'U4': '👍'},
      },
  ];
  final people = [
    for (final (i, n) in names.indexed)
      {'id': 'U$i', 'name': n, 'handle': n.split(' ').first.toLowerCase(), 'presence': i < 6 ? 'active' : 'away', 'avatar': photo(i)},
  ];
  List<Map<String, Object?>> get channels => [
    for (final (i, n) in const ['General', 'Announcements', 'Launch room', 'Design studio', 'Engineering', 'Mobile crop'].indexed)
      {
        'id': id(i),
        'name': n,
        'title': '#$n',
        'team': team,
        'group': true,
        'kind': 'channel',
        'members': 8,
        'member': true,
        'unread': i == 3
            ? 1
            : i == 4
            ? 3
            : 0,
        'last': ago(8 + i * 3),
        'position': i,
        'category': i < 2 ? 'General' : 'Product',
        'category_id': i < 2 ? '10' : '20',
        'category_position': i < 2 ? 0 : 1,
        'announce': i == 1,
        if (i == 5) ...{'thread': true, 'parent': id(2), 'parent_name': 'Launch room'},
        'snippet': conversation.last['text'],
      },
  ];
  @override
  void say(Map<String, Object?> line) {
    final result = switch (line['op']) {
      'status' => {'linked': true, 'connected': true, 'me': 'U3', 'name': 'Jordan Lee', 'handle': 'jordan'},
      'workspaces' => [
        {
          'id': team,
          'name': discord ? 'Orbit Labs' : 'Launch Studio',
          'domain': discord ? '' : 'launch',
          'me': 'U3',
          'my_name': 'Jordan Lee',
          'connected': true,
        },
      ],
      'chats' || 'channels' => channels,
      'voice_channels' => [
        {'id': '300', 'name': 'Lounge', 'category': 'Voice', 'category_id': '30', 'category_position': 2, 'people': people.take(2).toList()},
      ],
      'history' when '${line['chat']}'.startsWith('$team-D') => {'messages': []},
      'history' || 'search' => {'messages': conversation},
      'pins' => {
        'messages': [for (final i in pins) conversation[i]],
      },
      'people' || 'contacts' || 'lookup' => [
        for (final p in people)
          if ('${p['name']} ${p['handle']}'.toLowerCase().contains('${line['query'] ?? ''}'.replaceFirst('@', '').toLowerCase())) p,
      ],
      'open' => {'id': '$team-D${line['who']}'},
      'channel_members' => {'members': people, 'next': ''},
      'presence' => {for (final p in people) '${p['id']}': p['presence']},
      _ => null,
    };
    stream.add({'id': line['id'], 'ok': true, 'result': result});
  }
}

class StudioData {
  late final state = AppState()
    ..setTheme('dark')
    ..set(NavStyle.pref, NavStyle.rail.name)
    ..set('me_display', 'Jordan Lee');
  final phone = StudioPhone();
  final keys = NetKeys.generate();

  late final AccountHelper slack, discord;
  late final Circle circle;
  late HangoutRoom room;
  late final VoiceChannel files;
  Future<void> start({Map<String, String>? images}) async {
    _images.addAll(images ?? jsonDecode(await rootBundle.loadString('studio_assets/images.json')) as Map<String, dynamic>);
    final cover = base64Decode(_images['cover'] as String);
    final banner = await circleBannerOf(cover);
    Sms.calls = phone;
    state.set("enter_sends", "on");
    Sms.standalone = true;
    final signer = KeysSigner(keys);
    final owner = NetCrypto.hex(keys.public);
    // Exercise desktop settings while Flutter's kIsWeb and PlatformInfo still
    // identify the runtime. The mock phone handles preferences in memory.
    Sms.browser = false;
    installStudioMedia(state);
    Sms.browserWide = true;
    Sms.browserFiles = true;
    Sms.browserCalls = true;

    Circles.instance.signerOverride = signer;
    circle = Circle(
      seed: 'e1' * 32,
      owner: owner,
      manifest: CircleManifest(
        owner: owner,
        version: 1,
        name: 'Night Owls',
        extra: {'bn': ?banner},
        hue: 'indigo',
        icon: 'sparkles',
        spaces: [
          for (final (i, n) in const [
            'General',
            'Announcements',
            'Launch room',
            'Design studio',
            'Engineering',
            'Lounge',
            'Launch folder',
          ].indexed)
            CircleSpace(
              seed: 'a$i' * 32,
              name: n,
              kind: i == 5
                  ? SpaceKind.voice
                  : i == 6
                  ? SpaceKind.files
                  : SpaceKind.text,
              order: i,
              section: i < 2
                  ? 'General'
                  : i < 5
                  ? 'Product'
                  : i == 5
                  ? 'Voice'
                  : 'Files',
            ),
        ],
      ),
    );
    files = circle.channels.firstWhere((c) => c.kind == SpaceKind.files);

    final assets = [
      for (final (i, n) in const ['Release cover.webp', 'Release brief.pdf', 'Assets.zip', 'Meeting notes.md'].indexed)
        SpaceFile(
          id: 'b$i' * 16,
          name: n,
          size: i == 0 ? cover.length : 38000 + i * 54000,
          mime: FileKind.mimeOf(n),
          sha: '',
          key: Uint8List(32),
          prefix: Uint8List(8),
          by: 'p0',
          byName: names[0],
          at: ago(i * 20 + 3),
          // A saved message keeps no preview over SpaceFile.maxThumb, so a full-size cover needs a small one.
          thumb: i > 0 ? null : _images['preview'] == null ? cover : base64Decode(_images['preview'] as String),
        ),
    ];
    FilesStore.instance.put(files, assets, folders: {'Mobile', 'Brand'});
    if (kIsWeb) FilesStore.instance.putHeld(assets.first, 'data:image/webp;base64,${_images['cover']}');
    for (final (i, _) in names.indexed) {
      if (_images['$i'] case final String p) ProfilePictures.instance.keep('p$i', p);
    }
    await seedCircle();
    final work = WorkspaceFixture(false), orbit = WorkspaceFixture(true);
    slack = AccountHelper(slackService, link: () async => work.lines, folder: 'studio-slack');
    discord = AccountHelper(discordService, link: () async => orbit.lines, folder: 'studio-discord');
    final networks = <InboxNetwork>[
      SampleChat('whatsapp', 'WhatsApp', 1, 'I booked the room for Friday.', 13),
      SampleChat('signal', 'Signal', 2, 'Can we try a tighter crop?', 18),
      SampleChat('telegram', 'Telegram', 6, 'I added my notes.', 38),
      slack,
      discord,
    ];
    Inbox.instance = Inbox.of(networks);
    for (final n in networks) {
      n.listStore = state;
      await n.start(state);
    }
    final items = [RailOrder.circleKey(circle.seed), RailOrder.workspaceKey('slack:T1'), RailOrder.workspaceKey('discord:100')];
    final order = RailOrder.of(state);
    final folder = await order.change.railCombine(present: items, key: items.last, onto: items[1]);
    if (folder != null) await order.change.railToggle(folder);
  }

  Future<void> seedCircle() async {
    if (Circles.instance.bySeed(circle.seed) != null) return;
    Circles.instance.signerOverride = KeysSigner(keys);
    await Circles.instance.join(circle);
    for (final ch in circle.channels) {
      if (ch.kind == SpaceKind.files) continue;
      final launch = ch.name == 'Launch room';
      final store = MemoryHangoutStore()
        ..keepRoster(ch.chatRoom, Roster.first(ch.owner, kind: ch.kind))
        ..keepMessages(ch.chatRoom, [
          for (final (j, e) in const [
            (0, 'Here’s the new cover for Friday’s release.'),
            (1, 'Looks good. Is the mobile crop ready too?'),
            (3, 'Yes, both sizes are in the launch folder.'),
            (0, 'Can you share the final version here?'),
          ].indexed)
            HangoutMessage(
              id: 'm$j',
              from: e.$1 == 3 ? keys.id : 'p${e.$1}',
              name: names[e.$1],
              text: e.$2,
              at: ago(18 - j * 4),
              files: launch && j == 0 ? FilesStore.instance.of(files).files.values.take(1).toList() : const [],
            ),
          if (launch) HangoutMessage(id: 'reply', thread: 'm0', from: 'p2', name: names[2], text: 'Mobile crop', at: ago(2)),
          if (ch.name == 'General')
            for (final i in [6, 7]) HangoutMessage(id: 'g$i', from: 'p$i', name: names[i], text: 'Friday works for me.', at: ago(120 - i)),
        ]);
      final chat = HangoutRoom(channel: ch, route: LocalRoute(keys.id), name: names[3], signer: KeysSigner(keys), store: store);
      for (final i in [0, 1, 2, 4, 5]) {
        final photo = ProfilePictures.instance.of('p$i');
        await chat.greets(HangoutPerson('p$i', name: names[i], inVoice: ch.hasVoice && i < 2,
            pictureHash: photo == null ? '' : ProfilePictures.hashOf(photo)));
      }
      Voice.instance.putHangout(chat);
      if (launch) room = chat;
      if (ch.hasVoice) Voice.instance.putLook(ch.room, ['p0', 'p1']);
    }
  }
}
