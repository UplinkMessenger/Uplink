// Search in the command palette (lib/ui/command_palette/command_palette.dart) over everything it reads: messages,
// people, circles, files, reminders and saved searches. The filters alone are tested in Rust (native/core/src/search/tests).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart' show Clock;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart' show AppIcon, Lucide;
import 'package:ghost_messaging/files/drive.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/friends/file_card.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/telegram.dart' show Telegram;
import 'package:uplink_crypto/crypto.dart' show NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/net/net.dart' show Net;
import 'package:ghost_messaging/net/tunnel/tunnel.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/common/boned.dart' show BonedList;
import 'package:ghost_messaging/ui/command_palette/command_palette.dart';
import 'package:ghost_messaging/ui/circles/circle_list.dart' show CircleBanner;
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart';

import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../inbox/inbox_telegram_test.dart' show FakeTd;
import '../../support/circle_records.dart';
import '../../support/kept_searches.dart';
import '../../support/list_harness.dart';
import '../../support/open_space_fakes.dart' show FakeHub, FakeMedia, FakeRoute;
import '../../support/space_store.dart';

class _Unloaded extends FakeNetwork {
  _Unloaded(List<InboxChat> chats) : super('telegram', 'Telegram', chats, {});
  final loaded = <String>[];
  @override
  bool holds(String chatId) => false;
  @override
  Future<List<InboxMessage>> heldMessages(String chatId, {int? newest}) async {
    loaded.add(chatId);
    return [InboxMessage(id: 'cold', text: 'Hidden archive', date: chats.first.date, mine: false)];
  }
}

class _ListTool extends GhostPlugin {
  @override
  String get id => 'listtool';
  @override
  String get name => 'List tools';
  @override
  String get description => 'Copy a list label';
  @override
  bool get onByDefault => true;
  @override
  List<ListSection> get sections => [
    ListSection(
      id: 'trips',
      label: 'Trips',
      icon: Lucide.folder,
      takes: (facts, tags, prefs) => facts.text.contains('Afternoon'),
      leavesMain: false,
    ),
  ];
  @override
  List<SlotFill> get slots => [
    Slots.listHeader.fill(
      (place, prefs) => [
        PluginAction(
          label: 'Copy list label',
          icon: Lucide.copy,
          run: (host) => host.copy('Inbox label', say: 'Label copied'),
        ),
      ],
    ),
  ];
}

class _TestAccount extends Account {
  _TestAccount()
    : super(relay: HubAccountRelay(), port: SmsAccountPort(), store: MemoryMeStore(), profiles: AppAccountProfiles());
  void change(String address) {
    store = MemoryMeStore()..kept['acct_address'] = address;
    notifyListeners();
  }
}

class _SearchPhone implements SmsCalls, PhoneSide {
  final original = Sms.calls;
  bool failLoad = false;
  bool failWrite = false;
  bool locked = false;
  int loads = 0, readingKeys = 0;
  Completer<void>? gate;
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method == 'secretRead') {
      readingKeys++;
      await gate?.future;
      return (!locked && arguments['name'] == Me.mineSecret ? '1a' * 32 : null) as T?;
    }
    if (method == 'threadFor' && failWrite) throw StateError('not connected');
    if (method == 'messages') {
      loads++;
      if (failLoad) throw PlatformException(code: 'unavailable');
    }
    return original.invokeMethod<T>(method, arguments);
  }
}

void main() {
  final shipped = PluginRegistry.instance;
  final oldStore = FilesStore.instance;
  late Directory data;
  late FilesStore store;
  late AppState app;
  late ListPhone phone;
  late Circle circle;
  late VoiceChannel chat, files;
  late FakeNetwork network;
  late AppShellState shell;

  final petals = KeptSearches.search('Petals', 'Petals', kind: 'files', trigger: 'arrival', effect: 'digest', since: 1);

  Finder by(String id) => find.byKey(ValueKey('command-$id'));
  Finder button(String label) => find.descendant(
    of: by('preview'),
    matching: find.byWidgetPredicate((w) => w is GlacierPressable && w.semanticLabel == label),
  );
  Finder getInput() => find.descendant(of: by('preview'), matching: find.byType(EditableText));
  List<PaletteRow> rows() => CommandPalette.live!.rows.toList();
  List<String> labels() => rows().map((r) => r.command.label).toList();
  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pump();
    await t.tap(f);
    await settle(t);
  }

  Future<void> hit(WidgetTester t, String id) => tap(t, by('hit-quick:$id'));
  Future<void> key(WidgetTester t, LogicalKeyboardKey k) async {
    await t.sendKeyEvent(k);
    await settle(t);
  }

  Future<void> type(WidgetTester t, String text) async {
    await t.enterText(getInput(), text);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  }

  SpaceFile file(int n, String name, {bool image = true, bool broken = false}) => SpaceFile(
    id: '$n' * 32,
    name: name,
    size: 80,
    mime: image ? 'image/png' : 'text/plain',
    sha: '',
    key: Uint8List(32),
    prefix: Uint8List(8),
    by: 'ava',
    byName: 'Ava',
    at: n,
    thumb: broken
        ? Uint8List.fromList([1, 2, 3])
        : image
        ? base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
          )
        : null,
  );

  setUp(() async {
    app = AppState()
      ..setTheme('dark')
      ..set(NavStyle.pref, NavStyle.rail.name);
    phone =
        ListPhone([
            ListPhone.conversation(1, '+15550101', 'Afternoon at the park', name: 'Mina', unread: true, minutes: 2),
            {...ListPhone.conversation(2, '+15550102', 'Sunset', name: 'Karl', minutes: 1), 'draft': 'Draft proposal'},
          ])
          ..contacts.addAll([
            {'address': '+15550101', 'name': 'Mina', 'label': 'Mobile'},
            {'address': '+15550107', 'name': 'Alicia Snow', 'label': 'Mobile'},
          ])
          ..install();
    phone.messages[1] = [
      {'id': 8, 'kind': 'sms', 'body': 'Afternoon at the park', 'date': 1700000000000},
    ];
    PluginRegistry.instance = PluginRegistry(const []);
    final now = DateTime.now();
    network = FakeNetwork(
      'telegram',
      'Telegram',
      [
        InboxChat(
          network: 'telegram',
          id: 'c1',
          title: 'Travel club',
          date: now,
          group: true,
          unread: 1,
          snippet: 'The itinerary',
        ),
        InboxChat(network: 'telegram', id: 'c2', title: 'Tess', date: now, snippet: 'Airports are busy', unread: 1),
        InboxChat(network: 'telegram', id: 'c3', title: 'Max', date: now, snippet: 'Outbox preview', lastFromMe: true),
      ],
      {
        'c1': [
          InboxMessage(id: 't1', text: 'Parking garage', date: now, mine: true),
          InboxMessage(
            id: 't2',
            text: 'The itinerary',
            date: now,
            mine: false,
            sender: 'Kara',
            senderId: 'kara',
            media: [const InboxMedia(kind: 'photo', fileId: 18, name: 'tickets.png')],
          ),
        ],
      },
    );
    Inbox.instance = Inbox.of([network]);
    data = Directory.systemTemp.createTempSync('palette-sources');
    store = FilesStore.forTest(base: null, signer: KeysSigner(NetKeys.generate()), data: data);
    FilesStore.instance = store;
    circle = Circle(
      seed: 'ab' * 32,
      owner: '',
      manifest: CircleManifest(
        owner: '',
        version: 1,
        name: 'Orchid',
        hue: 'indigo',
        spaces: [
          CircleSpace(seed: 'ae' * 32, name: 'Field notes', kind: SpaceKind.text),
          CircleSpace(seed: 'ad' * 32, name: 'Botany', kind: SpaceKind.files),
        ],
      ),
    );
    await Circles.instance.join(circle);
    Circles.instance.noteSeen(circle, {'robin': 'Robin Lane', 'sam': 'Sam Park'});
    chat = circle.channels.firstWhere((c) => c.kind == SpaceKind.text);
    files = circle.channels.firstWhere((c) => c.kind == SpaceKind.files);
    store.put(files, [file(1, 'Lavender.png'), file(2, 'Species.txt', image: false)]);
    Voice.instance.testApp = app;
    // The core is not begun here: its timers belong to the test.
    final post = HangoutMessage(
      id: 'post',
      from: 'ava',
      name: 'Ava',
      text: 'Greenhouse photos',
      at: now.millisecondsSinceEpoch,
      files: [file(3, 'Fern.png')],
    );
    app.keep('hangout_${chat.chatRoom}_m', jsonEncode([post.toStored()]));
    await pumpEventQueue();
  });
  tearDown(() async {
    PluginRegistry.instance = shipped;
    Voice.instance
      ..testApp = null
      ..clearHangouts();
    Inbox.instance = null;
    FilesStore.instance = oldStore;
    await store.clear();
    data.deleteSync(recursive: true);
    await Circles.instance.clear();
  });
  Future<void> open(WidgetTester t, {bool search = true, bool legacy = false}) async {
    if (legacy) {
      app
        ..setTheme('light')
        ..set(NavStyle.pref, NavStyle.classic.name);
    }
    await pumpScreen(
      t,
      await loadSheet(t),
      const AppShell(),
      app,
      theme: legacy ? 'light' : 'dark',
      platform: 'desktop',
      size: const Size(1240, 850),
    );
    // What was kept of the space is read from where an earlier version had it.
    for (var i = 0; i < 200 && Voice.instance.messagesIn(chat).isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump();
    }
    await settle(t);
    shell = AppShellState.live!;
    if (search) {
      shell.quickSwitch();
      await settle(t);
    }
  }

  testWidgets('search reads a cached conversation that has not been opened without marking it read', (t) async {
    final sleeping = _Unloaded([network.chats.first]);
    Inbox.instance = Inbox.of([sleeping]);
    await open(t);
    await tap(t, by('filter-messages'));
    await type(t, 'Hidden archive');
    expect(labels(), ['Hidden archive']);
    expect(sleeping.loaded, contains('c1'));
    expect(sleeping.read, isEmpty);
    await close(t);
  });

  testWidgets('the palette finds the linked account’s own latest message without opening the chat', (t) async {
    final td = FakeTd();
    td.answer = (r) => switch (r['@type']) {
      'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Matt'},
      'loadChats' => {'@type': 'error', 'code': 404, 'message': 'Not Found'},
      _ => {'@type': 'ok'},
    };
    final tg = Telegram(apiId: 1, apiHash: 'test', folder: data.path, link: () async => td.lines)..listStore = app;
    addTearDown(tg.dispose);
    Inbox.instance = Inbox.of([tg]);
    await tg.start(app);
    await tg.begin();
    td.auth('authorizationStateReady');
    td.say({
      '@type': 'updateNewChat',
      'chat': {
        'id': 42, 'title': 'Jo', 'type': {'@type': 'chatTypePrivate', 'user_id': 42},
        'positions': [{'list': {'@type': 'chatListMain'}, 'order': '42'}],
        'last_message': {
          'id': 77, 'chat_id': 42, 'is_outgoing': false, 'date': 1763200000,
          'content': {'@type': 'messageText', 'text': {'text': 'Seaside plans'}},
        },
      },
    });
    await settle(t);
    expect(tg.chats.single.snippet, 'Seaside plans');
    await open(t);
    await tap(t, by('filter-messages'));
    await type(t, 'Seaside plans');
    expect(labels(), ['Seaside plans']);
    expect(td.types, isNot(contains('viewMessages')));
    await close(t);
  });

  testWidgets('Forward is offered after returning from a conversation', (t) async {
    await open(t, search: false);
    shell.openThread(1, const []);
    await settle(t);
    shell.contacts();
    await settle(t);
    expect(shell.back(), isTrue);
    await settle(t);
    expect(shell.history.canForward, isTrue);
    shell.quickSwitch();
    await settle(t);
    await type(t, 'Forward');
    expect(rows().map((row) => row.command.id), contains('key:forward'));
    await close(t);
  });

  testWidgets('Message search uses inbox history, empty-history snippets and drafts without marking chats read', (
    t,
  ) async {
    await open(t);
    await tap(t, by('filter-messages'));
    for (final term in ['itinerary', 'Airports', 'Parking garage', 'Outbox preview', 'Draft proposal', 'Greenhouse']) {
      await type(t, term);
      expect(labels().single, contains(term));
    }
    await type(t, 'tickets.png');
    expect(labels(), ['The itinerary']);
    await type(t, 'is:unread');
    expect(labels(), containsAll(['The itinerary', 'Airports are busy', 'Afternoon at the park']));
    expect(labels(), isNot(contains('Parking garage')));
    expect(network.read, isEmpty);
    expect(network.wanted, isEmpty);
    await type(t, 'itinerary');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
    expect(shell.paletteOpen, isFalse);
    expect(network.watched, 'c1');
    await close(t);
  });

  testWidgets('Scoped inbox and space searches jump to the selected original message', (t) async {
    await open(t, search: false);
    final jumps = <String>[];
    final context = t.element(find.byType(CommandPalette));
    ChatSearch.inbox(context, network, network.chats.first, jump: jumps.add)!.onPress();
    await settle(t);
    await type(t, 'Parking');
    expect(labels(), ['Parking garage']);
    await key(t, LogicalKeyboardKey.enter);
    expect(jumps, ['t1']);
    expect(network.read, isEmpty);
    ChatSearch.space(context, chat, jumps.add)!.onPress();
    await settle(t);
    await type(t, 'Greenhouse');
    expect(labels().single, contains('Greenhouse'));
    await key(t, LogicalKeyboardKey.enter);
    expect(jumps, ['t1', 'post']);
    await close(t);
  });

  testWidgets('Circle search switches between local members and file listings, retaining the selected circle', (
    t,
  ) async {
    await open(t);
    await type(t, 'Orchid');
    await tap(t, by('related'));
    expect(by('filter-members'), findsOneWidget);
    expect(labels(), contains('Robin Lane'));
    await tap(t, by('filter-files'));
    expect(labels(), unorderedEquals(['Lavender.png', 'Species.txt']));
    await type(t, 'Lavender');
    expect(find.descendant(of: by('detail'), matching: find.byType(Image)), findsWidgets);
    await tap(t, by('filter-members'));
    await type(t, 'Robin');
    expect(labels(), ['Robin Lane']);
    await key(t, LogicalKeyboardKey.enter);
    expect(shell.paletteOpen, isFalse);
    expect(find.textContaining('Robin'), findsWidgets);
    await close(t);
  });

  testWidgets('A file-kind scope excludes documents and offers only local images', (t) async {
    await open(t, search: false);
    final context = t.element(find.byType(CommandPalette));
    shell.quickSwitch(
      search: ChatSearch.files(
        context,
        files,
        store,
        kind: FileKind.image,
        openFolder: (_) => fail('no folders in an image search'),
      ),
    );
    await settle(t);
    expect(labels(), ['Lavender.png']);
    await key(t, LogicalKeyboardKey.enter);
    expect(shell.paletteOpen, isFalse);
    await close(t);
  });

  testWidgets('Broader file search includes space attachments and stored files with local thumbnails', (t) async {
    await open(t);
    await tap(t, by('filter-files'));
    await type(t, '.png');
    expect(labels(), unorderedEquals(['Lavender.png', 'Fern.png']));
    bool? lit() => t.widget<Semantics>(find.ancestor(of: by('coverage'), matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.toggled != null))).properties.toggled;
    await tap(t, by('coverage'));
    expect(find.text('Search older messages'), findsOneWidget);
    expect(lit(), isTrue);
    await tap(t, by('coverage'));
    expect(find.text('Search older messages'), findsOneWidget);
    expect(lit(), isFalse);
    await tap(t, button('Clear search'));
    expect(labels(), contains('Species.txt'));
    await key(t, LogicalKeyboardKey.backspace);
    expect(by('scope'), findsNothing);
    await close(t);
  });

  testWidgets('Keyboard and pointer navigation select real contacts and expose copy actions', (t) async {
    await open(t);
    await type(t, 'Alicia');
    expect(labels(), ['Alicia Snow']);
    await key(t, LogicalKeyboardKey.contextMenu);
    expect(find.text('Copy address'), findsOneWidget);
    await key(t, LogicalKeyboardKey.escape);
    await type(t, '');
    await key(t, LogicalKeyboardKey.end);
    await key(t, LogicalKeyboardKey.home);
    final second = rows()[1];
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(t.getCenter(by('hit-${second.id}')));
    await settle(t);
    expect(find.descendant(of: by('detail'), matching: find.text(second.command.label)), findsOneWidget);
    await mouse.removePointer();
    await close(t);
  });

  testWidgets('Filter menus recover from unavailable values and can be cleared independently', (t) async {
    await open(t);
    expect(by('pick-tag'), findsNothing, reason: 'the filters come with a search or a kind');
    await tap(t, by('filter-messages'));
    await tap(t, by('pick-tag'));
    expect(labels(), contains('No tags yet'));
    await key(t, LogicalKeyboardKey.backspace);
    await tap(t, by('more'));
    expect(labels(), contains('From'));
    await hit(t, 'filter:from');
    expect(labels(), contains('Kara'));
    await type(t, 'unknown-user');
    expect(rows(), isEmpty);
    expect(find.text('No matching options'), findsOneWidget);
    await key(t, LogicalKeyboardKey.escape);
    await type(t, 'is:unread from:');
    await key(t, LogicalKeyboardKey.escape);
    expect(labels(), contains('The itinerary'));
    await tap(t, by('remove-0'));
    expect(by('remove-0'), findsNothing);
    await tap(t, by('pick-place'));
    expect(labels(), contains('Travel club'));
    await key(t, LogicalKeyboardKey.backspace);
    await close(t);
  });

  testWidgets('Saved search validation rejects empty, oversized and duplicate names and supports deletion', (t) async {
    await open(t);
    await type(t, 'Afternoon');
    await tap(t, by('coverage'));
    await tap(t, by('save'));
    expect(find.textContaining('Older cached messages'), findsWidgets);
    await hit(t, 'save-only');
    expect(find.text('Enter a name'), findsOneWidget);
    await type(t, 'a' * 81);
    await hit(t, 'save-only');
    expect(find.text('Use 80 characters or fewer'), findsOneWidget);
    await type(t, 'At the park');
    await hit(t, 'save-only');
    expect(labels(), contains('Afternoon at the park'));
    await tap(t, by('save'));
    await type(t, 'At the park');
    await hit(t, 'save-only');
    expect(find.text('Choose a different name'), findsOneWidget);
    await key(t, LogicalKeyboardKey.escape);
    await tap(t, by('saved'));
    await hit(t, 'manage:0');
    await hit(t, 'delete');
    await hit(t, 'confirm-delete');
    expect(labels(), contains('No saved searches yet'));
    await close(t);
  });

  testWidgets('A personal tag filters results and is removable without losing the original query', (t) async {
    await open(t);
    await type(t, 'Afternoon');
    await tap(t, by('tags'));
    await type(t, 'Planning');
    await key(t, LogicalKeyboardKey.enter);
    await tap(t, by('item-tag-0'));
    expect(labels(), ['Afternoon at the park']);
    expect(by('remove-0'), findsOneWidget);
    await tap(t, by('remove-0'));
    expect(t.widget<EditableText>(getInput()).controller.text, 'Afternoon');
    await close(t);
  });

  testWidgets('A saved scoped inbox search reopens the chat history, then responds to fresh messages', (t) async {
    await open(t);
    await type(t, 'Travel club');
    await tap(t, by('related'));
    await type(t, 'Parking');
    await tap(t, by('save'));
    await type(t, 'Garage');
    await hit(t, 'save-only');
    await key(t, LogicalKeyboardKey.backspace);
    await tap(t, by('saved'));
    await hit(t, 'load:0');
    expect(by('scope'), findsOneWidget);
    expect(labels(), ['Parking garage']);
    await network.send('c1', 'Parking lot');
    await settle(t);
    expect(labels(), unorderedEquals(['Parking lot', 'Parking garage']));
    await tap(t, button('Clear search'));
    await key(t, LogicalKeyboardKey.backspace);
    expect(by('scope'), findsNothing);
    await close(t);
  });

  testWidgets('Scoped text search updates its cached messages and closes when the SMS thread disappears', (t) async {
    await open(t);
    await type(t, 'Mina');
    await tap(t, by('related'));
    expect(labels(), contains('Afternoon at the park'));
    store.put(files, [file(4, 'Basil.png')]);
    await settle(t);
    expect(by('scope'), findsOneWidget);
    phone.messages[1]!.insert(0, {
      'id': 9,
      'kind': 'sms',
      'body': 'Meet later',
      'date': DateTime.now().millisecondsSinceEpoch,
    });
    phone.conversations.first['date'] = DateTime.now().millisecondsSinceEpoch;
    phone.conversations.first['snippet'] = 'Meet later';
    Sms.instance.changes.add(1);
    await settle(t);
    await settle(t);
    expect(labels(), contains('Meet later'));
    phone.conversations.removeAt(0);
    Sms.instance.changes.add(1);
    await settle(t);
    await settle(t);
    expect(shell.paletteOpen, isFalse);
    await close(t);
  });

  testWidgets('Missing SMS history reports a loading error without leaving scoped search', (t) async {
    final calls = _SearchPhone();
    addTearDown(() => Sms.calls = calls.original);
    Sms.calls = calls;
    await open(t);
    await type(t, 'Mina');
    calls.failLoad = true;
    await tap(t, by('related'));
    await type(t, 'voucher');
    expect(find.text('Couldn’t load recent messages'), findsOneWidget);
    final failedLoads = calls.loads;
    calls.failLoad = false;
    phone.conversations.first['date'] = DateTime.now().millisecondsSinceEpoch;
    phone.conversations.first['snippet'] = 'Updated';
    Sms.instance.changes.add(1);
    await settle(t);
    await settle(t);
    expect(calls.loads, greaterThan(failedLoads));
    expect(find.text('Couldn’t load recent messages'), findsNothing);
    expect(find.text('Nothing found'), findsOneWidget);
    expect(by('scope'), findsOneWidget);
    await close(t);
  });

  testWidgets('Switching away from a prefix preserves the search words and opens the selected text thread', (t) async {
    await open(t);
    await type(t, '@Mina');
    await tap(t, by('filter-all'));
    expect(t.widget<EditableText>(getInput()).controller.text, 'Mina');
    await tap(t, by('related'));
    await type(t, 'Afternoon');
    expect(labels().first, 'Afternoon at the park');
    await tap(t, button('Jump to message'));
    expect(shell.thread, 1);
    await close(t);
  });

  testWidgets('An unavailable saved chat reports the loss but still permits deleting the search', (t) async {
    KeptSearches(app).keep(searches: [KeptSearches.search('Old texts', 'proposal', scope: 'missing')]);
    await open(t);
    await type(t, '>Old texts');
    await key(t, LogicalKeyboardKey.enter);
    expect(find.text('This chat is unavailable'), findsOneWidget);
    await hit(t, 'manage:0');
    await hit(t, 'confirm-delete');
    expect(labels(), ['No saved searches yet']);
    await close(t);
  });

  testWidgets('A malformed saved-search preference survives reopening the unavailable list', (t) async {
    final kept = KeptSearches(app);
    app.keep(kept.name, 'broken');
    await open(t);
    await tap(t, by('saved'));
    expect(labels(), ['Saved searches could not be read']);
    await key(t, LogicalKeyboardKey.enter);
    expect(kept.raw, 'broken');
    await close(t);
  });

  testWidgets('Due reminders are acknowledged once when a weekday rule is scheduled', (t) async {
    final kept = KeptSearches(app), now = DateTime.now().millisecondsSinceEpoch;
    kept.keep(
      searches: [KeptSearches.search('Travel', 'Parking', kind: 'messages', trigger: 'weekday', effect: 'digest', since: now)],
      reminders: {'missing': now - 86400000},
    );
    await open(t);
    expect(kept.reminders['missing'], isNegative);
    expect(kept.searches.single['since'], now);
    await close(t);
  });

  testWidgets('A personal space opens from the command palette without needing circle membership', (t) async {
    final channel = VoiceChannel(seed: 'bc' * 32, name: 'Coffee table', kind: SpaceKind.text);
    final original = Voice.instance.own;
    Voice.instance.own = [channel];
    addTearDown(() => Voice.instance.own = original);
    await open(t);
    await type(t, 'Coffee table');
    expect(rows().single.channel, same(channel));
    await key(t, LogicalKeyboardKey.enter);
    expect(shell.paletteOpen, isFalse);
    expect(find.text('Coffee table'), findsWidgets);
    await close(t);
  });

  testWidgets('A refused conversation for an unlisted contact reports the error without opening a thread', (t) async {
    final calls = _SearchPhone()..failWrite = true;
    Sms.calls = calls;
    addTearDown(() => Sms.calls = calls.original);
    await open(t);
    await type(t, 'Alicia');
    expect(labels(), ['Alicia Snow']);
    await key(t, LogicalKeyboardKey.enter);
    expect(shell.paletteOpen, isFalse);
    expect(find.textContaining('not connected'), findsOneWidget);
    expect(phone.threads, isEmpty);
    await close(t);
  });

  testWidgets('The classic palette promotes names beginning with the search word before applying the limit', (t) async {
    for (var i = 0; i < 75; i++) {
      phone.conversations.add(
        ListPhone.conversation(
          i + 100,
          '+155504$i',
          'Coffee',
          name: i == 74 ? 'River walks' : 'Studio River $i',
          minutes: i + 4,
        ),
      );
    }
    await open(t, legacy: true);
    await t.enterText(find.descendant(of: find.byType(CommandPalette), matching: find.byType(EditableText)), 'River');
    await settle(t);
    expect(labels().first, 'River walks');
    expect(labels(), hasLength(CommandPalette.peopleMost));
    await close(t);
  });

  testWidgets('A scoped saved search shows manual as the only available trigger', (t) async {
    await open(t);
    await type(t, 'Travel club');
    await tap(t, by('related'));
    await type(t, 'Parking');
    await tap(t, by('save'));
    await type(t, 'Scoped garage');
    await hit(t, 'automate');
    await hit(t, 'trigger');
    final triggers = rows().where((row) => row.id.startsWith('quick:when:'));
    expect(triggers.where((row) => !row.command.disabled).map((r) => r.id), ['quick:when:manual']);
    expect(triggers.length, greaterThan(1));
    await close(t);
  });

  testWidgets('The reminder collection narrows the available places and overdue items can be dismissed', (t) async {
    await open(t);
    await type(t, 'Afternoon at the park');
    await tap(t, by('remind'));
    final ref = KeptSearches(app).reminders.keys.single;
    await close(t);
    // A new app state reloads persisted reminders on the next launch.
    app = AppState()
      ..setTheme('dark')
      ..set(NavStyle.pref, NavStyle.rail.name);
    final kept = KeptSearches(app)..keep(reminders: {ref: -DateTime.now().millisecondsSinceEpoch});
    await open(t);
    await tap(t, by('saved'));
    await hit(t, 'reminders');
    expect(labels(), ['Afternoon at the park']);
    await tap(t, by('pick-place'));
    expect(labels(), contains('Mina'));
    await key(t, LogicalKeyboardKey.escape);
    expect(button('Dismiss reminder'), findsOneWidget);
    await tap(t, by('remind'));
    expect(rows(), isEmpty);
    expect(kept.reminders, isEmpty);
    await close(t);
  });

  testWidgets('The local followed-topics action opens the topics page for the signed-in device', (t) async {
    final previous = Net.instance.id;
    Net.instance.id = 'test-device';
    addTearDown(() => Net.instance.id = previous);
    await open(t);
    await type(t, 'Followed topics');
    expect(rows().single.id, 'do:topics');
    await key(t, LogicalKeyboardKey.enter);
    expect(shell.paletteOpen, isFalse);
    expect(find.text('Followed topics'), findsWidgets);
    await close(t);
  });

  testWidgets('Personal file search uses the current account and closes before switching profiles', (t) async {
    final original = Account.instance;
    final account = _TestAccount()..change('account-a');
    Account.instance = account;
    final calls = _SearchPhone();
    Sms.calls = calls;
    addTearDown(() {
      Sms.calls = calls.original;
      Account.instance = original;
    });
    final channel = Drive.channelOf(List.filled(32, 0x1a));
    store.put(channel, [file(5, 'Petals.png')]);
    await open(t);
    await type(t, 'Petals');
    expect(labels(), ['Petals.png']);
    account.change('account-b');
    await settle(t);
    expect(shell.paletteOpen, isFalse);
    await close(t);
  });

  testWidgets('A list plugin action runs from the palette once and returns to its owner', (t) async {
    PluginRegistry.instance = PluginRegistry([_ListTool()]);
    await open(t);
    await type(t, 'Copy list label');
    expect(labels().first, 'Copy list label');
    expect(phone.copied, isEmpty);
    await key(t, LogicalKeyboardKey.enter);
    expect(shell.paletteOpen, isFalse);
    expect(phone.copied, ['Inbox label']);
    await close(t);
  });

  testWidgets('A failed tunnel command surfaces the startup problem without showing a successful connection', (
    t,
  ) async {
    final previous = Tunnel.torStarter;
    addTearDown(() async {
      await Tunnel.instance.resetForTest();
      Tunnel.torStarter = previous;
    });
    Tunnel.torStarter = () async => throw StateError("Tor couldn't be set up");
    await open(t);
    await type(t, 'Turn Tor on');
    await tap(t, by('hit-do:tor'));
    expect(find.text("Tor couldn't be set up"), findsWidgets);
    expect(find.text('Going through Tor'), findsNothing);
    expect(shell.paletteOpen, isFalse);
    await close(t);
  });

  testWidgets('Back from a filter picker preserves the query and a second back closes the palette', (t) async {
    await open(t);
    await type(t, 'itinerary');
    final before = labels();
    expect(before, contains('The itinerary'));
    await tap(t, by('pick-place'));
    await t.binding.handlePopRoute();
    await settle(t);
    expect(shell.paletteOpen, isTrue);
    expect(labels(), before);
    await t.binding.handlePopRoute();
    await settle(t);
    expect(shell.paletteOpen, isFalse);
    expect(network.read, isEmpty);
    await close(t);
  });

  testWidgets('The toolbar search command clears action filters and the input without dismissing the palette', (
    t,
  ) async {
    await open(t);
    await tap(t, button('Actions').last);
    await type(t, 'Search');
    expect(rows().map((e) => e.id), contains('key:search'));
    await tap(t, by('hit-key:search'));
    expect(shell.paletteOpen, isTrue);
    expect(t.widget<EditableText>(getInput()).controller.text, isEmpty);
    expect(labels(), contains('Travel club'));
    await close(t);
  });

  testWidgets('Results show the direct-message author and leave a missing group sender anonymous', (t) async {
    final now = DateTime.now();
    network = FakeNetwork(network.id, network.name, network.chats, {
      'c1': [InboxMessage(id: 'p1', text: 'Driver arrival', mine: false, date: now)],
      'c2': [InboxMessage(id: 'p2', text: 'Driver deposit', mine: false, date: now)],
    });
    Inbox.instance = Inbox.of([network]);
    await open(t);
    await tap(t, by('filter-messages'));
    await type(t, 'Driver');
    expect(labels(), unorderedEquals(['Driver arrival', 'Driver deposit']));
    await tap(t, by('pick-from'));
    expect(labels(), contains('Tess'));
    expect(labels(), isNot(contains('Travel club')));
    expect(network.read, isEmpty);
    await close(t);
  });

  testWidgets('A circle preview retains its own banner across channels and clears it for a direct chat', (t) async {
    final art = base64Encode(file(1, 'Garden.png').thumb!);
    final updated = circle.copyWith(manifest: circle.manifest.next(extra: {'bn': art}));
    await Circles.instance.clear();
    await Circles.instance.join(updated);
    await open(t);
    await type(t, 'Orchid');
    final banner = find.descendant(of: by('detail'), matching: find.byType(CircleBanner));
    expect(t.widget<CircleBanner>(banner).circle.seed, updated.seed);
    await type(t, 'Field notes');
    expect(banner, findsOneWidget);
    expect(labels(), contains('Field notes'));
    await type(t, 'Mina');
    expect(banner, findsNothing);
    await close(t);
  });

  testWidgets('A broken file thumbnail retains a usable details pane and does not request a full download', (t) async {
    store.put(files, [file(4, 'Bad thumbnail.png', broken: true)]);
    await open(t);
    await tap(t, by('filter-files'));
    await type(t, 'Bad thumbnail');
    expect(labels(), ['Bad thumbnail.png']);
    for (
      var i = 0;
      i < 70 &&
          find
              .descendant(
                of: by('detail'),
                matching: find.byWidgetPredicate((w) => w is AppIcon && w.icon == Lucide.file),
              )
              .evaluate()
              .isEmpty;
      i++
    ) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump();
    }
    expect(
      find.descendant(of: by('detail'), matching: find.byWidgetPredicate((w) => w is AppIcon && w.icon == Lucide.file)),
      findsWidgets,
    );
    expect(store.cached(file(4, 'Bad thumbnail.png')), isNull);
    expect(t.takeException(), isNull);
    await close(t);
  });

  testWidgets('Call commands only appear while a call is active without muting the call on search', (t) async {
    await open(t, search: false);
    final voice = Voice.instance;
    final active = VoiceSession(
      channel: VoiceChannel(seed: 'ca' * 32, name: 'Studio', kind: SpaceKind.voice),
      route: FakeRoute(FakeHub(), 'me'),
      media: FakeMedia(),
      name: 'Me',
    )..joined = true;
    voice.session = active;
    addTearDown(() async {
      voice.session = null;
      await active.leave();
    });
    shell.quickSwitch();
    await settle(t);
    await tap(t, by('filter-actions'));
    expect(rows().map((r) => r.id), containsAll(['key:toggleMute', 'key:toggleDeafen', 'key:leaveCall']));
    expect(voice.session, same(active));
    await key(t, LogicalKeyboardKey.escape);
    voice.session = null;
    shell.quickSwitch();
    await settle(t);
    await tap(t, by('filter-actions'));
    expect(rows().map((r) => r.id), isNot(contains('key:leaveCall')));
    await close(t);
  });

  testWidgets('A new personal-drive file is indexed by the owner and the saved search opens from the digest', (
    t,
  ) async {
    final oldAccount = Account.instance;
    Account.instance = _TestAccount()..change('account-a');
    final calls = _SearchPhone();
    Sms.calls = calls;
    addTearDown(() {
      Sms.calls = calls.original;
      Account.instance = oldAccount;
    });
    final kept = KeptSearches(app, 'account-a')..keep(searches: [petals]);
    final drive = Drive.channelOf(List.filled(32, 0x1a));
    store.put(drive, [file(5, 'Petals.png')]);
    await open(t, search: false);
    await settle(t);
    expect(kept.digest, hasLength(1));
    shell.show(const SearchDigestStrip());
    await settle(t);
    await tap(t, find.textContaining('Saved searches · 1'));
    expect(by('collection'), findsOneWidget);
    expect(labels(), ['Petals.png']);
    await key(t, LogicalKeyboardKey.escape);
    shell.quickSwitch();
    await settle(t);
    await type(t, 'My files');
    await tap(t, by('hit-go:files'));
    expect(shell.paneShowing, 'files:mine');
    expect(find.byKey(const ValueKey('my-files')), findsOneWidget);
    await close(t);
  });

  testWidgets('Backgrounding while a drive lookup is pending keeps reminders current but defers new digest items', (
    t,
  ) async {
    final oldAccount = Account.instance;
    Account.instance = _TestAccount()..change('account-a');
    final calls = _SearchPhone()..gate = Completer<void>();
    Sms.calls = calls;
    addTearDown(() {
      Sms.calls = calls.original;
      Account.instance = oldAccount;
      if (t.binding.lifecycleState == AppLifecycleState.hidden) {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      }
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    final now = DateTime.now().millisecondsSinceEpoch;
    final kept = KeptSearches(app, 'account-a')
      ..keep(searches: [petals], reminders: {'later': now + 86400000, 'soon': now + 12000, 'today': now - 20000});
    final drive = Drive.channelOf(List.filled(32, 0x1a));
    store.put(drive, [file(5, 'Petals.png')]);
    await open(t, search: false);
    await settle(t);
    expect(calls.readingKeys, greaterThan(0));
    expect(kept.reminders['today'], isNegative);
    expect(kept.reminders['later'], isPositive);
    store.put(drive, [file(5, 'Petals.png'), file(6, 'Petals copy.png')]);
    // Advance past the next alarm during a slow secret-store read. Both
    // notifications should requeue search, without concurrent key reads.
    final pendingReads = calls.readingKeys;
    await t.pump(const Duration(seconds: 14));
    expect(calls.readingKeys, pendingReads);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    calls.gate!.complete();
    await t.pump();
    expect(kept.digest, isEmpty);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(t);
    await settle(t);
    expect(kept.digest, hasLength(2));
    expect(kept.reminders['later'], now + 86400000);
    await close(t);
  });

  testWidgets('Opening the TLDR collection directly shows an empty digest, then returns to all search', (t) async {
    await open(t, search: false);
    shell.quickSwitch(search: ChatSearch.digest());
    await settle(t);
    expect(by('collection'), findsOneWidget);
    expect(rows(), isEmpty);
    await tap(t, by('collection'));
    expect(labels(), contains('Travel club'));
    expect(by('collection'), findsNothing);
    await close(t);
  });

  testWidgets('Filtering an empty place preview explains which restriction to relax and preserves the search', (
    t,
  ) async {
    await open(t);
    await type(t, 'Afternoon');
    await tap(t, by('pick-place'));
    await type(t, 'Travel');
    expect(labels(), ['Travel club']);
    expect(find.text('0 results'), findsOneWidget);
    expect(find.text('Try removing another filter.'), findsOneWidget);
    await key(t, LogicalKeyboardKey.escape);
    expect(labels(), contains('Afternoon at the park'));
    await close(t);
  });

  testWidgets('Automatic chat categories filter messages without invoking a plugin command', (t) async {
    PluginRegistry.instance = PluginRegistry([_ListTool()]);
    await open(t);
    await tap(t, by('filter-messages'));
    await tap(t, by('pick-tag'));
    expect(labels(), ['Trips']);
    await key(t, LogicalKeyboardKey.enter);
    expect(labels(), contains('Afternoon at the park'));
    expect(labels(), isNot(contains('Travel club')));
    expect(phone.copied, isEmpty);
    await close(t);
  });

  testWidgets('A saved file search waits for the personal drive before offering to run', (t) async {
    final oldAccount = Account.instance;
    Account.instance = _TestAccount()..change('account-a');
    final calls = _SearchPhone()..gate = Completer<void>();
    Sms.calls = calls;
    addTearDown(() {
      Sms.calls = calls.original;
      Account.instance = oldAccount;
    });
    final kept = KeptSearches(app, 'account-a')
      ..keep(searches: [KeptSearches.search('Petals', 'Petals', kind: 'files', effect: 'digest')]);
    store.put(Drive.channelOf(List.filled(32, 0x1a)), [file(5, 'Petals.png')]);
    await open(t);
    await tap(t, by('filter-files'));
    await type(t, 'Petals');
    final waiting = find.byWidgetPredicate((w) => w is BonedList && w.label == 'Searching…');
    final placeholders = t.widgetList<GlacierPressable>(
      find.descendant(of: waiting, matching: find.byType(GlacierPressable)),
    );
    expect(placeholders, isNotEmpty);
    expect(placeholders.every((row) => row.onPressed == null), isTrue);
    expect(rows(), isEmpty);
    await key(t, LogicalKeyboardKey.enter);
    expect(shell.paletteOpen, isTrue);
    await tap(t, by('saved'));
    await hit(t, 'manage:0');
    await hit(t, 'test');
    expect(labels(), ['Checking matches…']);
    await key(t, LogicalKeyboardKey.enter);
    expect(labels(), ['Checking matches…']);
    calls.gate!.complete();
    await settle(t);
    expect(labels(), ['Apply to 1 results', 'Petals.png']);
    await hit(t, 'apply');
    expect(kept.digest, hasLength(1));
    await close(t);
  });

  testWidgets('A reminder brings back only the kept file from an older text thread', (t) async {
    final card = FileCard(seed: 'bb' * 32, files: [file(4, 'Saved.png'), file(6, 'Private.png')]);
    phone.messages[1]!.add({'id': 7, 'kind': 'sms', 'body': card.words, 'date': 1699999999000});
    await open(t);
    await type(t, 'Mina');
    await tap(t, by('related'));
    await tap(t, by('filter-files'));
    await type(t, 'Saved.png');
    expect(labels(), ['Saved.png']);
    await tap(t, by('remind'));
    await key(t, LogicalKeyboardKey.escape);
    if (shell.paletteOpen) await key(t, LogicalKeyboardKey.escape);
    expect(shell.paletteOpen, isFalse);
    shell.quickSwitch();
    await settle(t);
    await tap(t, by('saved'));
    await hit(t, 'reminders');
    expect(labels(), ['Saved.png']);
    await tap(t, by('collection'));
    await type(t, 'Private.png');
    expect(rows(), isEmpty);
    await close(t);
  });

  testWidgets('Moving to a person prefix leaves the scoped inbox history behind', (t) async {
    await open(t);
    await type(t, 'Travel club');
    await tap(t, by('related'));
    expect(labels(), contains('Parking garage'));
    await type(t, '@Mina');
    expect(by('scope'), findsNothing);
    expect(labels(), ['Mina']);
    await tap(t, by('filter-messages'));
    expect(labels(), isNot(contains('Parking garage')));
    expect(network.read, isEmpty);
    await close(t);
  });

  testWidgets('Opening My files on a linked device without its key explains why the drive cannot load', (t) async {
    final previous = Account.instance;
    Account.instance = _TestAccount()..change('account-a');
    final calls = _SearchPhone()..locked = true;
    Sms.calls = calls;
    addTearDown(() {
      Sms.calls = calls.original;
      Account.instance = previous;
    });
    await open(t);
    await type(t, 'My files');
    await tap(t, by('hit-go:files'));
    expect(shell.paletteOpen, isFalse);
    expect(find.byKey(const ValueKey('my-files-says')), findsOneWidget);
    expect(find.textContaining('Sign in to your account'), findsWidgets);
    expect(calls.readingKeys, greaterThan(0));
    await close(t);
  });

  void manyChats() {
    final now = DateTime.now();
    final chats = List.generate(125, (i) => InboxChat(network: 'telegram', id: 'busy-$i', title: 'Chat $i', date: now));
    network = FakeNetwork('telegram', 'Telegram', chats, {
      for (final chat in chats)
        chat.id: List.generate(
          30,
          (i) => InboxMessage(id: 'entry-$i', text: 'On ${chat.id} message $i', date: now, mine: false),
        ),
    });
    Inbox.instance = Inbox.of([network]);
  }

  // Make the scan yield after three entries even on a fast runner. This lets
  // the test act between batches without racing the host's stopwatch.
  int Function() countBatches() {
    var ticks = 0, batches = 0;
    final time = Clock(() => DateTime.fromMillisecondsSinceEpoch(++ticks, isUtc: true));
    CommandPalette.live!.scanStopwatch = () {
      batches++;
      return time.stopwatch();
    };
    return () => batches;
  }

  testWidgets('A large cached inbox search narrows to the newest result without marking conversations read', (t) async {
    manyChats();
    await open(t, search: false);
    final batches = countBatches();
    shell.quickSwitch();
    await settle(t);
    await t.enterText(getInput(), 'On busy-124 message 28');
    await t.pump();
    final first = batches();
    for (var i = 0; i < 70 && find.text('Searching…').evaluate().isNotEmpty; i++) {
      await t.pump(const Duration(milliseconds: 35));
    }
    await settle(t);
    // Let the native worker run on real time, without advancing the fake
    // three-second timeout or assuming how long an isolate takes to start.
    for (var i = 0; i < 100 && labels().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump();
    }
    expect(batches(), greaterThan(first + 1), reason: 'the remaining chats need multiple timer turns');
    expect(labels(), contains('On busy-124 message 28'));
    expect(labels(), isNot(contains('On busy-123 message 28')));
    expect(network.read, isEmpty);
    await close(t);
  });

  testWidgets('Changing accounts during a large search never publishes the previous digest', (t) async {
    final previous = Account.instance;
    final account = _TestAccount()..change('account-a');
    Account.instance = account;
    final calls = _SearchPhone()..gate = Completer<void>();
    Sms.calls = calls;
    addTearDown(() {
      Sms.calls = calls.original;
      Account.instance = previous;
    });
    final kept = KeptSearches(app, 'account-a')
      ..keep(searches: [KeptSearches.search('Busy', 'On busy-124 message 28', trigger: 'arrival', effect: 'digest', since: 1)]);
    manyChats();
    await open(t, search: false);
    expect(calls.readingKeys, greaterThan(0), reason: 'all of the first account but its files has been gone through');
    expect(kept.digest, isEmpty);
    account.change('account-b');
    calls.gate!.complete();
    await settle(t);
    expect(kept.digest, isEmpty);
    expect(KeptSearches(app, 'account-b').raw, isEmpty);
    expect(network.read, isEmpty);
    await close(t);
  });
}
