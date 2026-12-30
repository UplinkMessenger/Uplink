// A loaded machine takes its time over 4,000 messages; a test cut short would go on counting under the ones after it.
@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_lock/app_lock.dart';
import 'package:ghost_messaging/app/app_seen.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/snooze.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/desktop/link/link.dart';
import 'package:ghost_messaging/desktop/remote.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/inbox/chat_links.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/merged_chats.dart';
import 'package:ghost_messaging/ai/local_ai.dart';
import 'package:uplink_crypto/crypto.dart' show NetCrypto, NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner, RoomEvent;
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/sms.dart' show Sms;
import 'package:ghost_messaging/topics/topics.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/scribe.dart';
import 'package:ghost_messaging/voice/voice.dart' show SpaceKind, VoiceChannel, VoiceRoute;

import '../support/list_harness.dart';
import '../support/listed_friends.dart';
import '../support/space_store.dart';

/// The sixth performance audit, batch "topics": a followed topic is looked for again only where something changed
/// (topics1), and the chat map's warm-up compares a space before it queues it (topics2). Each measurement prints
/// `PERF|<finding>|<what>|<number>|<unit>`, and each step of what is found `HITS|<step>|<hit>`: the same lines whoever
/// did the looking.
void perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

/// When everything here was said, and what is named by it, the same in every run.
final _day = DateTime(2026, 12, 18, 12);

// --- friends ---------------------------------------------------------------------------------------------------------

class _Friends extends Buddies {
  _Friends() : super(ListedFriends()) {
    put();
  }

  /// Fifty friends, [more] after them, and those [blocked]: told, whether or not that is anything new.
  void put({List<(String, String)> more = const [], List<String> blocked = const []}) {
    all = [
      for (var i = 0; i < 50; i++) Buddy(username: 'friend$i', id: 'f$i', key: '', name: 'Friend $i'),
      for (final (id, username) in more) Buddy(username: username, id: id, key: ''),
      for (final id in blocked) Buddy(username: 'blocked-$id', id: id, key: '', state: 'blocked'),
    ];
    notifyListeners();
  }
}

// --- spaces ----------------------------------------------------------------------------------------------------------

class _NoRoute implements VoiceRoute {
  _NoRoute(this.me);
  @override
  final String me;
  @override
  Future<List<String>> join(String room, String token) async => const [];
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

final _mine = NetKeys.generate(), _friend = NetKeys.generate();

/// Spaces' listeners told, as a room's news tells them.
void _heard() => Voice.instance.view(null);

/// [room]'s own listeners told, and spaces' with them: someone typing there, say.
// ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
void _tells(HangoutRoom room) => room.notifyListeners();

/// [text] said in [room] by [from], and told.
Future<void> _said(HangoutRoom room, String id, String text, {String from = 'p1', int? at}) => room.says(HangoutMessage(id: id, from: from, name: from, text: text, at: at ?? room.messages.last.at + 60007));

/// [n] spaces of the person's own, but the third, which is a friend's; each with [each] messages held here;
/// [about] says which are about the show, by `space-message`.
List<HangoutRoom> _spaces(int n, int each, {Map<String, String> about = const {}}) {
  Voice.instance.own = [
    for (var s = 0; s < n; s++)
      VoiceChannel(seed: NetCrypto.hex(NetCrypto.sha256(utf8.encode('space $s'))), name: 'Space $s', mine: s != 2, owner: NetCrypto.hex((s == 2 ? _friend : _mine).public), kind: SpaceKind.text),
  ];
  final from = _day.subtract(const Duration(days: 2)).millisecondsSinceEpoch;
  return [
    for (final (s, c) in Voice.instance.own.indexed)
      () {
        final said = [
          for (var i = 0; i < each; i++)
            HangoutMessage(id: 's$s-$i', from: 'p${i % 12}', name: 'Person ${i % 12}', text: about['$s-$i'] ?? 'Message $i of space $s, in a few more words than one', at: from + i * 60000 + s * 1000 + 3),
        ];
        final store = MemoryHangoutStore()
          ..keepRoster(c.chatRoom, Roster.first(c.owner, kind: SpaceKind.text))
          ..keepMessages(c.chatRoom, said);
        final room = HangoutRoom(channel: c, route: _NoRoute(_mine.id), name: 'Me', signer: KeysSigner(_mine), store: store);
        room.addListener(_heard);
        Voice.instance.putHangout(room);
        return room;
      }(),
  ];
}

// --- another network -------------------------------------------------------------------------------------------------

typedef _Row = ({String id, String text, String from, int at, bool mine, bool edited});

/// A network of [chats] chats of [each] messages held here, that counts how often it is asked whose account a message is
/// of: on Signal, WhatsApp and Matrix a walk of the chat each time. As theirs, a chat's messages are made anew after each
/// change of it, and the same ones handed out until then.
class _Chats extends InboxNetwork {
  _Chats(AppState store, {int chats = 40, int each = 100, Map<String, String> about = const {}}) {
    listStore = store;
    final from = _day.millisecondsSinceEpoch;
    for (var c = 0; c < chats; c++) {
      held['c$c'] = [
        for (var m = 0; m < each; m++)
          (id: '$c-$m', text: about['$c-$m'] ?? 'Message $m of chat $c, in a few more words than one', from: 'u${(m + c) % 7}', at: from + m * 60000 + c * 1000, mine: m % 5 == 4, edited: false),
      ];
      muted['c$c'] = false;
    }
  }

  final held = <String, List<_Row>>{};
  final muted = <String, bool>{};

  /// How often its chats were asked for, all of them.
  int listed = 0;

  /// How often it was asked for a message's account, and what is run as it is asked, before it answers.
  int asked = 0;
  void Function()? onAsked;

  /// The chat whose messages can not be read, where there is one; 'all' for none of the network's chats.
  String? broken;

  /// The chat the network itself marks a scam, where there is one.
  String? scam;

  /// [text] comes into [chat], and the network says so of that chat alone, as it does of every change below.
  void come(String chat, String text, {String from = 'u1', String? id}) {
    held[chat] = [...held[chat]!, (id: id ?? '$chat-${held[chat]!.length}', text: text, from: from, at: held[chat]!.last.at + 60000, mine: false, edited: false)];
    notifyChat(chat);
  }

  void edit(String chat, String id, String text) {
    held[chat] = [for (final m in held[chat]!) m.id == id ? (id: id, text: text, from: m.from, at: m.at, mine: m.mine, edited: true) : m];
    notifyChat(chat);
  }

  void takeAway(String chat, String id) {
    held[chat] = [for (final m in held[chat]!) if (m.id != id) m];
    notifyChat(chat);
  }

  void mute(String chat, bool on) {
    muted[chat] = on;
    notifyChat(chat);
  }

  /// Someone is typing, or a receipt says nothing new: told to everyone, and nothing of the chats is otherwise.
  void someoneTyping() => tellAside(notifyListeners);

  void marks(String? chat) {
    scam = chat;
    notifyListeners();
  }

  void stands(InboxState now) {
    state = now;
    notifyListeners();
  }

  @override
  String get id => 'net';
  @override
  String get name => 'Net';
  @override
  InboxState state = InboxState.ready;
  @override
  String? get error => null;
  @override
  String? get account => '@me';
  @override
  String? topicAccountFor(String chat, String message) {
    asked++;
    onAsked?.call();
    return 'account-one';
  }

  @override
  List<InboxChat> get chats {
    listed++;
    if (broken == 'all') throw StateError('not to be read');
    return [
      for (final MapEntry(key: chat, value: said) in held.entries)
        InboxChat(network: id, id: chat, title: 'Chat $chat', date: DateTime.fromMillisecondsSinceEpoch(said.last.at), snippet: said.last.text, muted: muted[chat]!, flag: chat == scam ? 'Marked as a scam' : null),
    ]..sort((a, b) => b.date.compareTo(a.date));
  }

  @override
  List<InboxMessage> messagesOf(String chatId) => chatId == broken
      ? throw StateError('not to be read')
      : _made[chatId] ??= [
            for (final m in held[chatId] ?? const <_Row>[])
              InboxMessage(id: m.id, text: m.text, senderId: m.from, date: DateTime.fromMillisecondsSinceEpoch(m.at), mine: m.mine, edited: m.edited),
          ];
  final _made = <String, List<InboxMessage>>{};
  @override
  void touch([String? chatId]) {
    chatId == null ? _made.clear() : _made.remove(chatId);
    super.touch(chatId);
  }

  @override
  Future<void> load(String chatId, {bool older = false}) async {}
  @override
  Future<void> send(String chatId, String text) async {}
  @override
  Future<void> markRead(String chatId) async {}
  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {}
  @override
  Future<void> signOut() async {}
}

/// Another of them, gone through after it.
class _Second extends _Chats {
  _Second(super.store, {super.chats, super.each, super.about});
  @override
  String get id => 'two';
}

// --- the phone's texts -----------------------------------------------------------------------------------------------

/// A phone that says which conversations' messages were read from it.
class _Phone extends ListPhone {
  _Phone(super.conversations);
  final read = <int>[];

  /// Run as a conversation is read, before it is answered.
  void Function(int thread)? onRead;
  final texts = <int, List<Map<String, Object?>>>{};
  late final _asked = _Asked(this);
  @override
  Map<int, List<Map<String, Object?>>> get messages => _asked;

  /// A conversation with [address] that says [words] at [at].
  void say(int thread, String address, String words, int at, {bool mine = false, bool edited = false}) {
    if (!conversations.any((c) => c['id'] == thread)) conversations.add(ListPhone.conversation(thread, address, words, name: 'Name $thread'));
    texts[thread] = [
      {'id': thread * 1000, 'kind': 'sms', 'address': address, 'body': words, 'date': at, 'outgoing': mine, 'state': mine ? 'sent' : 'received', 'edited': edited},
    ];
  }
}

class _Asked extends MapBase<int, List<Map<String, Object?>>> {
  _Asked(this.phone);
  final _Phone phone;
  @override
  List<Map<String, Object?>>? operator [](Object? key) {
    phone.read.add(key! as int);
    phone.onRead?.call(key as int);
    return phone.texts[key];
  }

  @override
  void operator []=(int key, List<Map<String, Object?>> value) => phone.texts[key] = value;
  @override
  void clear() => phone.texts.clear();
  @override
  Iterable<int> get keys => phone.texts.keys;
  @override
  List<Map<String, Object?>>? remove(Object? key) => phone.texts.remove(key);
}

/// A computer's link to [texts], up.
class _Link extends PhoneLink {
  _Link(this.texts) : super(store: _NoPairing(), name: 'A Mac');
  final _Phone texts;
  @override
  bool get online => true;
  @override
  Future<dynamic> request(String method, [Map<String, dynamic>? args, Duration? timeout]) async => switch (method) {
        'conversationsPage' => {'items': texts.conversations, 'next': null},
        'messages' => texts.texts[args!['thread']] ?? const [],
        _ => null,
      };
}

class _NoPairing implements LinkStore {
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

// --- the lock --------------------------------------------------------------------------------------------------------

class _LockStore extends AppLockStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value) async => this.value = value;
}

class _Device extends AppLockPlatform {
  @override
  Future<bool> canBiometric() async => false;
  @override
  Future<void> secure(bool on) async {}
}

// --- looking ---------------------------------------------------------------------------------------------------------

const _name = 'Friday show';

/// What is said of the show in the first five chats of a network, each message its own kind of news; the sixth holds a
/// message with a sign-in code whose words are the show's.
Map<String, String> _news(int m) => {
      '0-$m': 'Friday show is at the north gate, 8:15 PM now',
      '1-$m': 'Friday show is on at the east gate at 7 PM as we said',
      '2-$m': 'Is the Friday show at 9 PM?',
      '3-$m': 'Friday show moved to 9 PM',
      '4-$m': 'Friday show has been cancelled',
      '5-$m': 'Your Friday show verification code is 482915',
    };

/// The hits as words to compare: which message, which version of it, what it changes and how well it fits.
List<String> _hits(TopicSuggestions engine) => [
      for (final h in engine.forTopic(_name)) //
        '${h.ref.provider} ${h.ref.chat} ${h.ref.message} ${h.ref.id.substring(0, 16)} ${h.ref.version.substring(0, 16)} ${h.before?.version.substring(0, 16)} ${h.flag} ${h.score}',
    ];

/// Which messages those are.
List<String> _which(List<String> hits) => [for (final h in hits) h.split(' ')[2]];

/// The looks that are due, to their end.
Future<void> _looked(WidgetTester tester, TopicSuggestions engine) async {
  await tester.pump();
  for (var i = 0; i < 20000 && engine.debugLooking; i++) {
    await tester.pump(Duration(milliseconds: i == 0 ? 220 : 1));
  }
  expect(engine.debugLooking, isFalse, reason: 'the look ends');
}

/// What an engine that has seen nothing yet finds, in a look through everything.
Future<List<String>> _afresh(WidgetTester tester, AppState app) async {
  final other = TopicSuggestions(app)..attach();
  await _looked(tester, other);
  final found = _hits(other);
  other.detach();
  return found;
}

/// The window loses the keyboard's attention; or a [phone]'s app is put away.
void _leave(WidgetTester tester, {bool phone = false}) {
  for (final s in [AppLifecycleState.inactive, if (phone) ...[AppLifecycleState.hidden, AppLifecycleState.paused]]) {
    tester.binding.handleAppLifecycleStateChanged(s);
  }
}

void _return(WidgetTester tester, {bool phone = false}) {
  for (final s in [if (phone) ...[AppLifecycleState.hidden, AppLifecycleState.inactive], AppLifecycleState.resumed]) {
    tester.binding.handleAppLifecycleStateChanged(s);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppState app;
  late _Friends friends;
  late _Phone phone;

  setUp(() {
    app = AppState();
    phone = _Phone([])..install();
    Buddies.instance = friends = _Friends();
    ChatLinks.reset(app);
    MergedChats.reset();
    ChatTopics.instance.debugReset();
    LocalAi.instance.debugReset();
  });
  tearDown(() async {
    Inbox.instance = null;
    InboxNetwork.holding = null;
    Buddies.instance = null;
    Snoozed.instance.reset();
    ChatLinks.reset();
    MergedChats.reset();
    Net.instance.id = null;
    LocalAi.debugCalls = null;
    LocalAi.instance.debugReset();
    ChatTopics.debugOn = null;
    ChatTopics.instance.debugReset();
    Voice.instance.own = [];
    Voice.instance.clearHangouts();
    Voice.instance.clearRead();
    await Circles.instance.clear();
  });

  group('topics1: looking for a followed topic', () {
    final before = _day.subtract(const Duration(days: 4)).millisecondsSinceEpoch;

    /// The topic followed from a text of this person's own in the first conversation, with an engine that watches; its
    /// first look is still to come.
    Future<TopicSuggestions> follow(WidgetTester tester) async {
      Net.instance.id = 'this-device';
      phone.say(1, '@jo', 'Friday show at the east gate at 7 PM', before, mine: true);
      final text = await FollowedTopics.readText(1, 'sms:1000');
      expect(await FollowedTopics(app).attach(_name, text!.ref), isTrue);
      final engine = TopicSuggestions.of(app)..attach();
      addTearDown(engine.detach);
      addTearDown(() => _return(tester));
      return engine;
    }

    testWidgets('40 chats of 100 messages, ten spaces of 100 and 50 conversations of texts', (tester) async {
      final net = _Chats(app, about: _news(50));
      Inbox.instance = Inbox.of([net]);
      final rooms = _spaces(10, 100, about: {'0-40': 'Friday show, we meet at the back gate at 8 PM'});
      for (var t = 2; t <= 50; t++) {
        phone.say(t, '@p$t', t == 7 ? 'Friday show at the front door, 8:30 PM' : 'Message of conversation $t, in a few more words than one', before + t * 60000 + 5);
      }
      final engine = await follow(tester);
      void zero() {
        TopicSuggestions.debugLooks = TopicSuggestions.debugRead = 0;
        FollowedTopics.debugDigests = 0;
        net.asked = 0;
        phone.read.clear();
      }

      /// Prints what it took, and holds it to the most it may be.
      void count(String when, {int looks = 0, int messages = 0, int hashes = 0, int asked = 0, int texts = 0}) {
        for (final (what, number, most, unit) in [
          ('looks begun', TopicSuggestions.debugLooks, looks, 'looks'),
          ('messages whose words were gone through', TopicSuggestions.debugRead, messages, 'messages'),
          ('hashes (SHA-256)', FollowedTopics.debugDigests, hashes, 'hashes'),
          ('times a network was asked whose account a message is of', net.asked, asked, 'askings'),
          ('conversations of texts read', phone.read.length, texts, 'readings'),
        ]) {
          perf('topics1', '$what: $when', number, unit);
          expect(number, lessThanOrEqualTo(most), reason: '$what: $when');
        }
      }

      zero();
      await _looked(tester, engine);
      // Every message's words, and for the few about the show (and one with a sign-in code) the rest.
      count('the first look', looks: 1, messages: 5050, hashes: 60, asked: 6, texts: 51);
      final found = _hits(engine);
      expect(_which(found), unorderedEquals(['0-50', '1-50', '2-50', '3-50', '4-50', 's0-40', 'sms:7000']));

      zero();
      for (var i = 0; i < 3; i++) {
        net.come('c9', 'See you at the station, number $i');
        await _looked(tester, engine);
        await tester.pump(const Duration(seconds: 1));
      }
      // The chat it came into, and what was found in the others; the followed text is read at each look.
      count('three messages in one of 40 chats, a second apart', looks: 3, messages: 330, hashes: 120, asked: 18, texts: 3);
      expect(_hits(engine), found);

      zero();
      for (var i = 0; i < 3; i++) {
        net.someoneTyping();
        expect(engine.debugLooking, isFalse, reason: 'not even a look that finds nothing to do');
        await _looked(tester, engine);
        await tester.pump(const Duration(seconds: 1));
      }
      count('someone typing in a linked network, three times');
      expect(_hits(engine), found);

      zero();
      for (var i = 0; i < 3; i++) {
        _tells(rooms[3]);
        expect(engine.debugLooking, isFalse, reason: 'not even a look that finds nothing to do');
        await _looked(tester, engine);
        await tester.pump(const Duration(seconds: 1));
      }
      count('someone typing in one of ten spaces, three times');
      expect(_hits(engine), found);

      zero();
      await _said(rooms[3], 'late', 'See you at the station');
      await _looked(tester, engine);
      count('a message in one of ten spaces', looks: 1, messages: 110, hashes: 30, texts: 1);
      expect(_hits(engine), found);

      zero();
      friends.put();
      await _looked(tester, engine);
      count('the same friends told of again');
      expect(_hits(engine), found);

      zero();
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      Circles.instance.notifyListeners();
      await _looked(tester, engine);
      // What a space's messages ask before they are shown may have changed: what was found is asked again.
      count('news of a circle', looks: 1, messages: 10, hashes: 30, texts: 1);
      expect(_hits(engine), found);

      net.mute('c30', true);
      await _looked(tester, engine);
      zero();
      net.come('c30', 'See you at the station');
      await _looked(tester, engine);
      count('a message in a muted chat');
      expect(_hits(engine), found);

      zero();
      _leave(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(engine.forTopic(_name), isEmpty);
      expect(engine.changeCount, 0);
      _return(tester);
      await tester.pump();
      perf('topics1', 'hits shown as the window is come back to, before any look', engine.forTopic(_name).length, 'hits');
      expect(_hits(engine), found);
      await _looked(tester, engine);
      count('the window left and come back to, nothing changed');
      expect(_hits(engine), found);

      zero();
      _leave(tester);
      Sms.instance.changes.add(7);
      await tester.pump(const Duration(seconds: 1));
      _return(tester);
      await _looked(tester, engine);
      count('the window left, a text come, and the window come back to', looks: 1, messages: 1, hashes: 30, texts: 2);
      expect(_hits(engine), found);

      zero();
      _leave(tester, phone: true);
      await tester.pump(const Duration(seconds: 1));
      _return(tester, phone: true);
      await _looked(tester, engine);
      // Nobody tells of what changes among a phone's texts meanwhile, so those are gone through; the rest is known.
      count('a phone\'s app put away and come back to, nothing changed', looks: 1, messages: 50, hashes: 30, texts: 51);
      expect(_hits(engine), found);

      zero();
      engine.refresh();
      await _looked(tester, engine);
      count('everything asked for again on the page', looks: 1, messages: 4950, hashes: 60, asked: 6, texts: 51);
      expect(_hits(engine), found);

      // The first of these is about the show and is in another chat than the hits.
      net.come('c20', 'Friday show, bring the lights');
      perf('topics1', 'hits shown right after a message in another chat, before any look', engine.forTopic(_name).length, 'hits');
      expect(_hits(engine), found);
      await _looked(tester, engine);
      expect(engine.forTopic(_name), hasLength(8));
    });

    testWidgets('what is found is what a look through everything finds, after each kind of change', (tester) async {
      final dir = Directory.systemTemp.createTempSync('perf-topics');
      CallRecorder.folderForTest = dir;
      // The followed message in the network: an earlier word of the same.
      final net = _Chats(app, chats: 6, each: 20, about: {..._news(10), '5-1': 'Friday show tickets are at the east gate'});
      Inbox.instance = Inbox.of([net]);
      final rooms = _spaces(3, 20, about: {'0-10': 'Friday show, we meet at the back gate at 8 PM', '1-11': 'Friday show, bring the lights'});
      phone.say(2, '@ann', 'Friday show at the front door, 8:30 PM', before + 7200000 + 5);
      phone.say(3, '@bob', 'Message of conversation 3, in a few more words than one', before + 7300000 + 5);
      phone.say(4, '+15550100', 'Message of conversation 4, in a few more words than one', before + 7400000 + 5);
      Recording kept(String id, int minutes) => Recording(id: id, path: '${dir.path}/$id.mp4', space: 'Space 0', seed: rooms.first.channel.seed, at: _day.subtract(Duration(days: 1, minutes: minutes)), seconds: 1500, people: const ['Maya']);
      void transcribed(Recording r, List<String> lines) {
        File(r.path).createSync();
        File('${dir.path}/${r.id}.transcript.json').writeAsStringSync(jsonEncode(Transcript(lines: [
          for (final (i, words) in lines.indexed) SaidLine(who: 'Maya', start: Duration(minutes: i), end: Duration(minutes: i, seconds: 5), text: words),
        ])));
        CallRecorder.instance.keep(r);
      }

      final call = kept('rec-one', 30), later = kept('rec-two', 10);
      transcribed(call, ['Friday show, load-in at the west gate at 5 PM', 'And something else, in a few more words']);
      addTearDown(() {
        CallRecorder.instance.delete(call);
        CallRecorder.instance.delete(later);
        CallRecorder.folderForTest = null;
        dir.deleteSync(recursive: true);
      });
      Snoozed.instance.start(app);
      final engine = await follow(tester);
      final topics = FollowedTopics(app);
      expect(await topics.attach(_name, TopicSource.linked(net, 'c5', net.messagesOf('c5')[1])!.ref), isTrue);

      Future<List<String>> then(String what, FutureOr<void> Function() change) async {
        await change();
        final atOnce = [for (final h in _hits(engine)) if (!h.startsWith('text ')) h];
        await _looked(tester, engine);
        final found = _hits(engine);
        expect(_which(found), containsAll(_which(atOnce)), reason: '$what: what is no longer to be shown goes at once, not at the next look');
        for (final h in found) {
          // ignore: avoid_print
          print('HITS|$what|$h');
        }
        // ignore: avoid_print
        print('HITS|$what|${found.length} hits, ${engine.changeCount} to review');
        expect(found, await _afresh(tester, app), reason: what);
        expect(_which(found), isNot(contains('5-10')), reason: 'a sign-in code is never a hit');
        return _which(found);
      }

      const all = ['0-10', '1-10', '2-10', '3-10', '4-10', 's0-10', 's1-11', 'sms:2000', '0:5000'];
      expect(await then('at first', () {}), unorderedEquals(all));

      // A network's chats.
      expect(await then('a message about it', () => net.come('c3', 'Friday show: the gates open at 6 PM', id: 'new')), unorderedEquals([...all, 'new']));
      await then('a message about something else', () => net.come('c0', 'See you at the station'));
      await then('an edit', () => net.edit('c0', '0-10', 'Friday show is at the back gate, 9 PM now'));
      expect(await then('an edit to something else', () => net.edit('c1', '1-10', 'Never mind')), isNot(contains('1-10')));
      expect(await then('and one back to it', () => net.edit('c1', '1-10', 'Friday show is on at the east gate at 7 PM')), contains('1-10'));
      expect(await then('a deletion on the network', () => net.takeAway('c2', '2-10')), isNot(contains('2-10')));
      expect(await then('a deletion here', () => net.deleteMessage('c3', '3-10')), isNot(contains('3-10')));
      expect(await then('its writer blocked', () => net.block('u1', name: 'User 1')), isNot(contains('new')));
      expect(await then('and let back in', () => net.block('u1', name: 'User 1', on: false)), contains('new'));
      expect(await then('a chat blocked', () => net.block('c4', name: 'Chat 4')), isNot(contains('4-10')));
      expect(await then('and let back', () => net.block('c4', name: 'Chat 4', on: false)), contains('4-10'));
      expect(await then('a chat muted', () => net.mute('c4', true)), isNot(contains('4-10')));
      expect(await then('and unmuted', () => net.mute('c4', false)), contains('4-10'));
      expect(await then('a chat marked a scam', () => net.marks('c4')), isNot(contains('4-10')));
      expect(await then('and no longer', () => net.marks(null)), contains('4-10'));
      expect(await then('a chat held back by the Human check', () {
        InboxNetwork.holding = (n) => n.id == 'net' ? _held : const {};
        net.someoneTyping();
      }), isNot(contains('4-10')));
      expect(await then('and passed', () {
        InboxNetwork.holding = null;
        net.someoneTyping();
      }), contains('4-10'));
      expect(await then('a chat archived on another device and brought back, all before the next look', () {
        for (final archived in ['c4', '']) {
          app.set('inbox_net_archived', archived);
          net.someoneTyping();
        }
      }), contains('4-10'));
      expect(await then('a chat archived on another device, and someone typing', () {
        app.set('inbox_net_archived', 'c4');
        net.someoneTyping();
      }), isNot(contains('4-10')));
      expect(await then('a message deleted on another device, and someone typing', () {
        app.set('inbox_net_archived', '');
        app.set('inbox_net_deleted_msg_c0', '0-10');
        net.someoneTyping();
      }), allOf(contains('4-10'), isNot(contains('0-10'))));
      // The followed message can not be had while its chat is muted, and others are found by the text alone.
      expect(await then('the chat of a followed message muted', () => net.mute('c5', true)), contains('4-10'));
      expect(await then('and that unmuted', () => net.mute('c5', false)), contains('4-10'));
      expect(await then('the network gone', () => net.stands(InboxState.unavailable)), everyElement(isNot(startsWith('4-'))));
      expect(await then('and back', () => net.stands(InboxState.ready)), contains('4-10'));

      // Spaces.
      await then('a message about something else in a space', () => _said(rooms[2], 'other', 'See you at the station'));
      expect(await then('a message about it in a space', () => _said(rooms[2], 's-new', 'Friday show, doors at 6:30 PM', from: 'p4')), contains('s-new'));
      await then('an edit in a space', () async {
        await rooms[0].holds([for (final m in rooms[0].messages) m.id == 's0-10' ? m.copyWith(text: 'Friday show, we meet at the front gate at 8 PM', edited: m.at + 5000) : m]);
      });
      expect(await then('a deletion in a space', () async {
        await rooms[1].holds([for (final m in rooms[1].messages) if (m.id != 's1-11') m]);
      }), isNot(contains('s1-11')));
      expect(await then('a space snoozed', () => Snoozed.instance.snooze(Snoozed.space(rooms[2].channel.room), DateTime.now().add(const Duration(days: 1)))), isNot(contains('s-new')));
      expect(await then('and woken', () => Snoozed.instance.unsnooze(Snoozed.space(rooms[2].channel.room))), contains('s-new'));
      expect(await then('put out of a space', () => rooms[2].putsOut()), isNot(contains('s-new')));
      expect(await then('and let back into it', () => rooms[2].open()), contains('s-new'));
      expect(await then('a space archived and brought back, all before the next look', () {
        Voice.instance.archive(rooms[0].channel, true);
        // What was found in its call goes with it.
        expect(_which(_hits(engine)), allOf(isNot(contains('s0-10')), isNot(contains('0:5000')), contains('s-new')));
        Voice.instance.archive(rooms[0].channel, false);
      }), allOf(contains('s0-10'), contains('0:5000')));
      expect(await then('someone in a space blocked, and with them every call', () => friends.put(blocked: ['p4'])), allOf(isNot(contains('s-new')), isNot(contains('0:5000'))));
      expect(await then('and let back in', () => friends.put()), allOf(contains('s-new'), contains('0:5000')));

      // Texts.
      expect(await then('a text about it', () {
        phone.say(3, '@bob', 'Friday show moved to the south gate', before + 7300000 + 5);
        Sms.instance.changes.add(3);
      }), contains('sms:3000'));
      expect(await then('a text about something else', () {
        phone.say(3, '@bob', 'See you at the station', before + 7300000 + 5, edited: true);
        Sms.instance.changes.add(3);
      }), isNot(contains('sms:3000')));
      expect(await then('a text about it once more', () {
        phone.say(3, '@bob', 'Friday show moved to the south gate', before + 7300000 + 5, edited: true);
        Sms.instance.changes.add(3);
      }), contains('sms:3000'));
      // Nothing is said of it on Sms.changes: a phone's own store tells nobody what this app deletes.
      final gone = (await Sms.instance.messages(3)).single;
      expect(await then('that text deleted here', () {
        phone.say(3, '@bob', 'See you at the station', before + 7200000 + 5);
        unawaited(Sms.instance.deleteMessage(gone));
      }), isNot(contains('sms:3000')));
      expect(await then('a conversation snoozed', () => Snoozed.instance.snooze(Snoozed.text(2), DateTime.now().add(const Duration(days: 1)))), isNot(contains('sms:2000')));
      expect(await then('and woken again', () => Snoozed.instance.unsnooze(Snoozed.text(2))), contains('sms:2000'));
      expect(await then('a conversation muted', () {
        phone.conversations.firstWhere((c) => c['id'] == 2)['muted'] = true;
        Sms.instance.changes.add(-1);
      }), isNot(contains('sms:2000')));
      expect(await then('and unmuted again', () {
        phone.conversations.firstWhere((c) => c['id'] == 2)['muted'] = false;
        Sms.instance.changes.add(-1);
      }), contains('sms:2000'));
      // The followed text is by another name then, and only the network's own is followed.
      await then('a friend added under the followed address', () => friends.put(more: [('jo-id', 'jo')]));
      await then('and gone again', () => friends.put());

      // Calls.
      await then('another call kept', () => transcribed(later, ['Nothing about it', 'Friday show, sound check at 4 PM']));
      expect(await then('and its file gone', () => CallRecorder.instance.delete(later)), isNot(contains('60000:65000')));

      // What is followed.
      await then('the followed message edited', () => net.edit('c5', '5-1', 'Friday show tickets are at the south door'));
      expect(engine.changeCount, greaterThan(0));
      final hit = engine.forTopic(_name).firstWhere((h) => h.ref.message == '1-10');
      expect(await then('one of them put aside', () => topics.dismiss(_name, hit.ref)), isNot(contains('1-10')));
      expect(await then('one of them followed', () => topics.attach(_name, engine.forTopic(_name).firstWhere((h) => h.ref.message == '4-10').ref, suggestion: true)), isNot(contains('4-10')));

      // Away, and what came meanwhile.
      expect(await then('changes while the window is another\'s', () async {
        _leave(tester);
        net.edit('c0', '0-3', 'Friday show has a new stage, room 4');
        await tester.pump(const Duration(seconds: 1));
        phone.say(2, '@ann', 'Friday show at the side door, 8:45 PM', before + 7200000 + 5, edited: true);
        Sms.instance.changes.add(2);
        await _said(rooms[1], 's-away', 'Friday show, bring a coat');
        await tester.pump(const Duration(seconds: 1));
        expect(engine.forTopic(_name), isEmpty);
        _return(tester);
      }), allOf(contains('0-3'), contains('s-away')));
      expect(await then('someone blocked and a chat muted while away', () async {
        _leave(tester);
        friends.put(blocked: ['p4']);
        net.mute('c3', true);
        await tester.pump(const Duration(seconds: 1));
        _return(tester);
      }), allOf(isNot(contains('s-new')), isNot(contains('new')), isNot(contains('0:5000'))));
      expect(await then('and let back in while away', () async {
        _leave(tester);
        friends.put();
        net.mute('c3', false);
        await tester.pump(const Duration(seconds: 1));
        _return(tester);
      }), allOf(contains('s-new'), contains('new'), contains('0:5000')));
      expect(await then('a chat archived on another device while away, told by nobody', () async {
        _leave(tester);
        app.set('inbox_net_archived', 'c3');
        await tester.pump(const Duration(seconds: 1));
        _return(tester);
      }), isNot(contains('new')));
      expect(await then('and a message deleted there', () async {
        _leave(tester);
        app.set('inbox_net_archived', '');
        app.set('inbox_net_deleted_msg_c0', '0-10\u001f0-3');
        await tester.pump(const Duration(seconds: 1));
        _return(tester);
      }), allOf(contains('new'), isNot(contains('0-3'))));
      expect(await then('a text come to a phone whose app was put away, told by nobody', () async {
        _leave(tester, phone: true);
        phone.say(4, '+15550100', 'Friday show, parking is at lot 3', before + 7400000 + 5);
        await tester.pump(const Duration(seconds: 1));
        _return(tester, phone: true);
      }), contains('sms:4000'));
      expect(await then('a space archived, and with it its call', () async {
        Voice.instance.archive(rooms[0].channel, true);
        await tester.pump();
        _leave(tester);
        _return(tester);
      }), allOf(isNot(contains('s0-10')), isNot(contains('0:5000'))));
      expect(await then('and brought back', () async {
        Voice.instance.archive(rooms[0].channel, false);
        await tester.pump();
        _leave(tester);
        _return(tester);
      }), allOf(contains('s0-10'), contains('0:5000')));
      expect(await then('signed out of the network', () {
        net.held.clear();
        net.stands(InboxState.signedOut);
      }), isNot(contains('new')));
      expect(await then('and everything asked for again', engine.refresh), contains('s-new'));
    });

    testWidgets('what changes while a network is gone through is made up for', (tester) async {
      final net = _Chats(app, chats: 6, each: 20, about: _news(10));
      Inbox.instance = Inbox.of([net]);
      final rooms = _spaces(3, 20, about: {'0-10': 'Friday show, we meet at the back gate at 8 PM', '1-11': 'Friday show, bring the lights'});
      Snoozed.instance.start(app);
      final engine = await follow(tester);
      await _looked(tester, engine);
      Future<List<String>> during(String what, FutureOr<void> Function() change) async {
        net.onAsked = () {
          net.onAsked = null;
          change();
        };
        net.come('c5', 'See you at the station');
        await _looked(tester, engine);
        expect(net.onAsked, isNull, reason: '$what: while the network was gone through');
        final found = _hits(engine);
        expect(found, await _afresh(tester, app), reason: what);
        return _which(found);
      }

      const all = ['0-10', '1-10', '2-10', '3-10', '4-10', 's0-10', 's1-11'];
      expect(await during('a message in the chat gone through first', () => net.come('c5', 'Friday show, bring the lamps', id: 'lamps')), unorderedEquals([...all, 'lamps']));
      expect(await during('a message in the chat gone through last', () => net.come('c0', 'Friday show, bring the ropes', id: 'ropes')), unorderedEquals([...all, 'lamps', 'ropes']));
      expect(await during('its writer blocked', () => net.block('u1', name: 'User 1')), allOf(isNot(contains('lamps')), isNot(contains('ropes'))));
      expect(await during('and let back in', () => net.block('u1', name: 'User 1', on: false)), allOf(contains('lamps'), contains('ropes')));
      for (final chat in ['c0', 'c4']) {
        expect(await during('$chat muted', () => net.mute(chat, true)), isNot(contains('${chat[1]}-10')));
        expect(await during('$chat unmuted', () => net.mute(chat, false)), contains('${chat[1]}-10'));
      }
      expect(await during('a message in a space', () => _said(rooms[2], 'doors', 'Friday show, doors at 6:30 PM', from: 'p4')), contains('doors'));
      expect(await during('its writer blocked', () => friends.put(blocked: ['p4'])), isNot(contains('doors')));
      expect(await during('and let back in', () => friends.put()), contains('doors'));
      expect(await during('a space snoozed', () => Snoozed.instance.snooze(Snoozed.space(rooms[2].channel.room), DateTime.now().add(const Duration(days: 1)))), isNot(contains('doors')));
      expect(await during('and woken', () => Snoozed.instance.unsnooze(Snoozed.space(rooms[2].channel.room))), contains('doors'));
      await during('everything asked for again', engine.refresh);
      expect(await during('the network gone', () => net.stands(InboxState.unavailable)), unorderedEquals(['s0-10', 's1-11', 'doors']));
      net.stands(InboxState.ready);
      await _looked(tester, engine);
      expect(_which(_hits(engine)), unorderedEquals([...all, 'lamps', 'ropes', 'doors']));
      expect(_hits(engine), await _afresh(tester, app));
    });

    testWidgets('what comes, and goes again while it is gone through, is not shown', (tester) async {
      final net = _Chats(app, chats: 6, each: 20, about: _news(10))..state = InboxState.unavailable;
      Inbox.instance = Inbox.of([net]);
      final engine = await follow(tester);
      await _looked(tester, engine);
      Future<void> during(String what, void Function() comes, void Function() goes) async {
        final had = _hits(engine);
        net.onAsked = () {
          net.onAsked = null;
          goes();
        };
        comes();
        await _looked(tester, engine);
        expect(net.onAsked, isNull, reason: '$what: while the network was gone through');
        expect(_hits(engine), had, reason: what);
        expect(had, await _afresh(tester, app), reason: what);
      }

      /// A chat that says something of the show, told of alone.
      void comes(String chat) {
        net.held[chat] = [(id: '$chat-0', text: 'Friday show moved to 11 PM', from: 'u1', at: _day.add(const Duration(hours: 5)).millisecondsSinceEpoch, mine: false, edited: false)];
        net.mute(chat, false);
      }

      await during('a network signed in to, and out of', () => net.stands(InboxState.ready), () => net.stands(InboxState.signedOut));
      expect(engine.changeCount, 0);
      net.stands(InboxState.ready);
      await _looked(tester, engine);
      expect(_which(_hits(engine)), unorderedEquals(['0-10', '1-10', '2-10', '3-10', '4-10']));
      await during('a new chat, muted', () => comes('c6'), () => net.mute('c6', true));
      await during('a new chat, muted as the window is left for a moment', () => comes('c7'), () {
        _leave(tester);
        net.mute('c7', true);
        _return(tester);
      });
    });

    testWidgets('what the topic is followed from comes back, goes or is edited while a look goes on: it is asked for again', (tester) async {
      final net = _Chats(app, chats: 6, each: 20, about: _news(10)), two = _Second(app, chats: 2, each: 20, about: {'1-5': 'Friday show at the south gate at 5 PM'});
      Inbox.instance = Inbox.of([net, two]);
      final room = _spaces(2, 20, about: {'0-10': 'Friday show at the west gate at 6 PM'})[0], c = room.channel;
      final engine = await follow(tester);
      expect(await FollowedTopics(app).attach(_name, TopicSource.inSpace(c, room.messages[10])!.ref), isTrue);
      await _looked(tester, engine);
      var found = _hits(engine);
      expect(found, await _afresh(tester, app));

      /// [first], and [then] in the look that follows: after what the topic is followed from was asked for, and before its
      /// space or the second network is gone through.
      Future<void> during(void Function() first, FutureOr<void> Function() then) async {
        net.onAsked = () {
          net.onAsked = null;
          then();
        };
        first();
        await _looked(tester, engine);
        expect(net.onAsked, isNull, reason: 'it was while the first network was gone through');
      }

      void archive(bool on) => Voice.instance.archive(c, on);
      await during(() => archive(true), () => archive(false));
      expect(_hits(engine), found, reason: 'its space brought back');
      await during(engine.refresh, () => archive(true));
      expect(_hits(engine), isNot(found), reason: 'its space archived');
      expect(_hits(engine), await _afresh(tester, app));

      // The window is left as it is asked for, with nothing else to go through: that is made up for as well.
      await during(engine.refresh, () {
        archive(false);
        var reads = 0;
        phone.onRead = (t) {
          // The first is this look's own, through the texts.
          if (t != 1 || ++reads < 2) return;
          phone.onRead = null;
          _leave(tester);
        };
      });
      expect(phone.onRead, isNull);
      expect(engine.forTopic(_name), isEmpty);
      _return(tester);
      await _looked(tester, engine);
      expect(_hits(engine), found, reason: 'its space brought back, and the window left');

      await during(engine.refresh, () async {
        await room.holds([for (final m in room.messages) m.id == 's0-10' ? m.copyWith(text: 'Friday show at the west gate at 5 PM', edited: m.at + 5000) : m]);
      });
      expect(engine.changesFor(_name), engine.forTopic(_name).where((h) => h.flag != null).length + 1, reason: 'its own words edited');
      expect(_hits(engine), await _afresh(tester, app));

      // Said in the second network too, that comes up while the first is gone through, as when the app starts.
      expect(await FollowedTopics(app).attach(_name, TopicSource.linked(two, 'c1', two.messagesOf('c1')[5])!.ref), isTrue);
      await _looked(tester, engine);
      found = _hits(engine);
      two.stands(InboxState.unavailable);
      await _looked(tester, engine);
      expect(_hits(engine), isNot(found));
      await during(engine.refresh, () => two.stands(InboxState.ready));
      expect(_hits(engine), found, reason: 'its network come up');
      // Whoever wrote it blocked by another device, which tells nobody: noticed with the network's next word, whatever that is.
      await during(engine.refresh, () => app.set('inbox_two_blocked', 'u6'));
      two.someoneTyping();
      await _looked(tester, engine);
      expect(_hits(engine), isNot(found), reason: 'its writer blocked');
      expect(_hits(engine), await _afresh(tester, app));
      await during(engine.refresh, () => app.set('inbox_two_blocked', ''));
      two.someoneTyping();
      await _looked(tester, engine);
      expect(_hits(engine), found, reason: 'and let back in');
      expect(found, await _afresh(tester, app));
    });

    // A computer keeps a conversation of its phone's once it is opened there, and tells nobody of the first time.
    for (final own in [false, true]) {
      testWidgets('a conversation of the phone\'s opened for the first time on ${own ? 'a computer of its own' : 'a computer that is the phone\'s'}', (tester) async {
        Inbox.instance = Inbox.of([_Chats(app, chats: 0)]);
        for (var t = 2; t <= 12; t++) {
          phone.say(t, '@p$t', t == 12 ? 'Friday show at the front door, 8:30 PM' : 'Message of conversation $t', before + t * 60000 + 5);
        }
        final engine = await follow(tester);
        phone.conversations.sort((a, b) => (a['id']! as int).compareTo(b['id']! as int));
        for (final (i, c) in phone.conversations.indexed) {
          c['date'] = before + 9000000 - i * 1000;
        }
        final was = Sms.calls, dir = Directory.systemTemp.createTempSync('topics');
        Sms.calls = LinkCalls(_Link(phone), DeskStore(dir, keychain: false));
        Sms.standalone = Sms.phoneTexts = own;
        addTearDown(() {
          Sms.calls = was;
          Sms.standalone = Sms.phoneTexts = false;
          dir.deleteSync(recursive: true);
        });
        // The list is drawn: the conversations at its top are kept from now on, with their messages.
        await Sms.instance.conversations();
        await tester.pump(const Duration(seconds: 1));
        await _looked(tester, engine);
        expect(engine.forTopic(_name), isEmpty);

        final told = <int>[];
        final changes = Sms.instance.changes.stream.listen(told.add);
        expect(await Sms.instance.messages(12), hasLength(1));
        await tester.pump(const Duration(seconds: 1));
        unawaited(changes.cancel());
        expect(told, isEmpty);
        for (var i = 0; i < 2; i++) {
          _leave(tester);
          _return(tester);
          // What was found stays while it is looked for again.
          expect(_which(_hits(engine)), [if (i > 0) 'sms:12000']);
          await _looked(tester, engine);
          expect(_which(_hits(engine)), ['sms:12000']);
          expect(_hits(engine), await _afresh(tester, app));
        }
      });
    }

    testWidgets('a day\'s messages told one by one in a network that had nothing about it: its chats are compared once', (tester) async {
      final net = _Chats(app, chats: 6, each: 20);
      Inbox.instance = Inbox.of([net]);
      final engine = await follow(tester);
      await _looked(tester, engine);
      expect(engine.forTopic(_name), isEmpty);

      // Two hundred in one breath, the last but one about the show.
      void breath(String what) {
        net.listed = 0;
        for (var i = 0; i < 200; i++) {
          net.come('c${i % 6}', i == 198 ? 'Friday show, bring the $what' : 'See you at the station, number $i', id: '$what-$i');
        }
        expect(net.listed, lessThanOrEqualTo(2));
      }

      breath('lights');
      await _looked(tester, engine);
      expect(_which(_hits(engine)), ['lights-198']);
      expect(_hits(engine), await _afresh(tester, app));
      net.takeAway('c0', 'lights-198');
      expect(engine.forTopic(_name), isEmpty);
      await _looked(tester, engine);
      expect(engine.forTopic(_name), isEmpty);

      // The same as a look has just begun.
      phone.onRead = (_) {
        phone.onRead = null;
        breath('ropes');
      };
      net.come('c5', 'See you at the station');
      await _looked(tester, engine);
      expect(phone.onRead, isNull);
      expect(_which(_hits(engine)), ['ropes-198']);
      expect(_hits(engine), await _afresh(tester, app));
    });

    testWidgets('a network that can not be read for once is asked again, and a space with no room yet is read from its file', (tester) async {
      final net = _Chats(app, chats: 6, each: 20, about: _news(10));
      Inbox.instance = Inbox.of([net]);
      final garden = VoiceChannel(seed: 'e7' * 32, name: 'Garden', kind: SpaceKind.text);
      HangoutMessage said(String id, String text, int minute) => HangoutMessage(id: id, from: 'p1', name: 'Ava', text: text, at: before + minute * 60000);
      final kept = [said('file-1', 'Friday show, bring the seeds', 1), said('file-2', 'See you at the station', 2)];
      Voice.instance.testApp = app;
      addTearDown(() => Voice.instance.testApp = null);
      Voice.instance.own = [garden];
      AppHangoutStore(app).keepMessages(garden.chatRoom, kept);
      // The file is read when somebody first asks.
      for (var i = 0; i < 200 && Voice.instance.messagesIn(garden).isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      final engine = await follow(tester);
      await _looked(tester, engine);
      expect(_which(_hits(engine)), unorderedEquals(['0-10', '1-10', '2-10', '3-10', '4-10', 'file-1']));

      // A chat in the middle can not be read: nothing of its network is shown, until its next word or the next return.
      Future<void> once(void Function() again, {String broken = 'c2'}) async {
        net.broken = broken;
        net.come('c0', 'Friday show, bring the lights');
        await _looked(tester, engine);
        // Where the chats can not be listed for once, the network has those it listed last (InboxNetwork.shownChats).
        expect(_which(_hits(engine)), broken == 'all' ? contains('file-1') : ['file-1']);
        net.broken = null;
        again();
        await _looked(tester, engine);
        expect(_which(_hits(engine)), containsAll(['0-10', '1-10', '2-10', '3-10', '4-10', 'file-1']));
        expect(_hits(engine), await _afresh(tester, app));
      }

      await once(net.someoneTyping);
      await once(net.someoneTyping, broken: 'all');
      await once(() {
        _leave(tester);
        _return(tester);
      });

      _leave(tester);
      _return(tester);
      await _looked(tester, engine);
      expect(_which(_hits(engine)), contains('file-1'));
      expect(_hits(engine), await _afresh(tester, app));
    });

    testWidgets('more matches than are kept: the same twelve, in the same order', (tester) async {
      final net = _Chats(app, chats: 4, each: 60, about: {
        for (var c = 0; c < 3; c++)
          for (var m = 0; m < 60; m += 2) '$c-$m': m % 6 == 0 ? 'Friday show at the north gate, $c take $m' : 'Friday show, take $m of $c',
      });
      Inbox.instance = Inbox.of([net]);
      final engine = await follow(tester);
      await _looked(tester, engine);
      final found = _hits(engine);
      expect(found, hasLength(TopicSuggestions.limit));
      expect(found, await _afresh(tester, app));
      net.come('c3', 'See you at the station');
      await _looked(tester, engine);
      expect(_hits(engine), found);
      net.takeAway('c1', _which(found).firstWhere((m) => m.startsWith('1-')));
      await _looked(tester, engine);
      expect(_hits(engine), hasLength(TopicSuggestions.limit));
      expect(_hits(engine), isNot(found));
      expect(_hits(engine), await _afresh(tester, app));
    });

    testWidgets('a look cut short by the window being left is made up for', (tester) async {
      final net = _Chats(app, chats: 6, each: 20, about: _news(10));
      Inbox.instance = Inbox.of([net]);
      _spaces(3, 20, about: {'0-10': 'Friday show, we meet at the back gate at 8 PM'});
      for (var t = 2; t <= 6; t++) {
        phone.say(t, '@p$t', t > 3 ? 'Friday show, message $t' : 'Message of conversation $t', before + t * 60000 + 5);
      }
      final engine = await follow(tester);
      // The first look is at the fourth conversation, with two more to come.
      phone.onRead = (t) {
        if (t == 4) _leave(tester);
      };
      await tester.pump(const Duration(milliseconds: 220));
      await tester.pump(const Duration(seconds: 1));
      expect(phone.read, contains(4));
      expect(phone.read, isNot(contains(5)));
      expect(engine.forTopic(_name), isEmpty);
      phone.onRead = null;
      _return(tester);
      await _looked(tester, engine);
      final found = _hits(engine);
      expect(_which(found), unorderedEquals(['0-10', '1-10', '2-10', '3-10', '4-10', 's0-10', 'sms:4000', 'sms:5000', 'sms:6000']));
      expect(found, await _afresh(tester, app));
      // Cut short again, at a single conversation, and by a window left and come back to in one breath.
      phone.say(5, '@p5', 'Friday show is off, message 5 again', before + 5 * 60000 + 5, edited: true);
      Sms.instance.changes.add(5);
      phone.onRead = (t) {
        phone.onRead = null;
        _leave(tester);
      };
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      await tester.pump(const Duration(seconds: 1));
      _return(tester);
      await _looked(tester, engine);
      expect(_hits(engine), isNot(found));
      expect(_hits(engine), await _afresh(tester, app));
      final now = _hits(engine);
      net.come('c0', 'See you at the station');
      phone.onRead = (t) {
        phone.onRead = null;
        _leave(tester);
        _return(tester);
      };
      await _looked(tester, engine);
      expect(_hits(engine), now);
      expect(_hits(engine), await _afresh(tester, app));
      // The same in the middle of a look through everything, wherever that has come to.
      for (final at in [1, 4, 6]) {
        engine.refresh();
        phone.onRead = (t) {
          if (t != at) return;
          phone.onRead = null;
          _leave(tester);
          _return(tester);
        };
        await _looked(tester, engine);
        expect(phone.onRead, isNull);
        expect(_hits(engine), now, reason: 'left and come back to at conversation $at');
      }
    });

    testWidgets('another account, or the lock, while the window is another\'s: nothing is left of what was found', (tester) async {
      final lock = AppLock(store: _LockStore(), platform: _Device(), memoryKiB: 16, passes: 1, timers: false);
      await lock.load();
      await lock.setPin('482915');
      final was = AppLock.instance;
      AppLock.instance = lock;
      addTearDown(() => AppLock.instance = was);
      final net = _Chats(app, chats: 6, each: 20, about: _news(10));
      Inbox.instance = Inbox.of([net]);
      final engine = await follow(tester);
      await _looked(tester, engine);
      final found = _hits(engine);
      expect(found, hasLength(5));

      // Another account, that nobody tells of.
      _leave(tester);
      Net.instance.id = 'another-device';
      await tester.pump(const Duration(seconds: 1));
      _return(tester);
      expect(engine.forTopic(_name), isEmpty);
      await _looked(tester, engine);
      expect(engine.forTopic(_name), isEmpty);
      expect(engine.changeCount, 0);
      net.come('c0', 'Friday show, bring the lights');
      await _looked(tester, engine);
      expect(engine.forTopic(_name), isEmpty);
      // The first one again, whose topics are its own: every message is gone through anew.
      _leave(tester);
      Net.instance.id = 'this-device';
      _return(tester);
      TopicSuggestions.debugRead = 0;
      await _looked(tester, engine);
      expect(TopicSuggestions.debugRead, greaterThan(6 * 20));
      expect(_hits(engine), hasLength(6));
      expect(_hits(engine), await _afresh(tester, app));

      // Locked while away.
      _leave(tester);
      await lock.lockNow();
      await tester.pump(const Duration(seconds: 1));
      _return(tester);
      expect(engine.forTopic(_name), isEmpty);
      await _looked(tester, engine);
      expect(engine.forTopic(_name), isEmpty);
      net.come('c1', 'Friday show, bring the lamps');
      await _looked(tester, engine);
      expect(engine.forTopic(_name), isEmpty);
      TopicSuggestions.debugRead = 0;
      expect(await lock.unlockWith('482915'), isTrue);
      expect(lock.locked, isFalse);
      await _looked(tester, engine);
      expect(TopicSuggestions.debugRead, greaterThan(6 * 20));
      expect(_hits(engine), hasLength(7));
      expect(_hits(engine), await _afresh(tester, app));
      // And locked with the window in front.
      await lock.lockNow();
      expect(engine.forTopic(_name), isEmpty);
      await _looked(tester, engine);
      expect(engine.forTopic(_name), isEmpty);
    });
  });

  group('topics2: the chat map made ready', () {
    late ChatMapWarmup warmup;
    late List<String> asked;

    setUp(() {
      asked = [];
      ChatTopics.debugOn = () => true;
      LocalAi.debugCalls = (method, args) async {
        if (method != 'summarize') return null;
        asked.add(args['text'] as String);
        return 'A recap';
      };
      warmup = ChatMapWarmup(phone: false);
    });
    tearDown(() => warmup.dispose());

    /// Lets the round that is due come to its end, and what it asked of the model be answered.
    Future<void> round(WidgetTester tester) async {
      for (var was = -1; was != asked.length;) {
        was = asked.length;
        for (var i = 0; i < 16; i++) {
          await tester.pump(const Duration(milliseconds: 250));
        }
      }
    }

    // Only a section that is whole within the newest twenty messages is asked of the model, so there are fewer of them.
    testWidgets('ten spaces of 14 messages', (tester) async {
      final net = _Chats(app, chats: 0);
      Inbox.instance = Inbox.of([net]);
      final rooms = _spaces(10, 14);
      Snoozed.instance.start(app);
      var waits = 0;
      await runZoned(() async {
        ChatMapWarmup.debugTasks = 0;
        warmup.start(app);
        await round(tester);
        expect([ChatMapWarmup.debugTasks, asked.length, waits], [8, 8, 7]);
        expect(asked, isNotEmpty);
        ChatMapWarmup.debugTasks = waits = 0;
        asked.clear();
        for (var i = 0; i < 3; i++) {
          net.someoneTyping();
          await tester.pump(const Duration(seconds: 1));
        }
        await round(tester);
        perf('topics2', 'spaces taken up to be looked at: three events of a network, a second apart, nothing said in any space', ChatMapWarmup.debugTasks, 'spaces');
        perf('topics2', 'waits of 100 ms between them', waits, 'timers');
        expect((ChatMapWarmup.debugTasks, waits), (0, 0));
        expect(asked, isEmpty);
      }, zoneSpecification: ZoneSpecification(createTimer: (self, parent, zone, after, run) {
        if (after == const Duration(milliseconds: 100)) waits++;
        return parent.createTimer(zone, after, run);
      }));

      ChatMapWarmup.debugTasks = 0;
      await _said(rooms[9], 'keys', 'A message about the keys to the van');
      await round(tester);
      perf('topics2', 'spaces taken up to be looked at: a message in one of them', ChatMapWarmup.debugTasks, 'spaces');
      expect(ChatMapWarmup.debugTasks, 1);
      expect(asked.where((a) => a.contains('the keys to the van')), isNotEmpty);

      ChatMapWarmup.debugTasks = 0;
      asked.clear();
      await rooms[9].holds([for (final m in rooms[9].messages) m.id == 'keys' ? m.copyWith(text: 'A message about the keys to the lorry', edited: m.at + 5000) : m]);
      await round(tester);
      perf('topics2', 'spaces taken up to be looked at: a message edited in one of them', ChatMapWarmup.debugTasks, 'spaces');
      expect(ChatMapWarmup.debugTasks, 1);
      expect(asked.where((a) => a.contains('the keys to the lorry')), isNotEmpty);

      // One that is snoozed is not made ready, and is as it is brought back.
      Snoozed.instance.snooze(Snoozed.space(rooms[9].channel.room), DateTime.now().add(const Duration(days: 1)));
      await round(tester);
      ChatMapWarmup.debugTasks = 0;
      asked.clear();
      await _said(rooms[9], 'boat', 'A message about the keys to the boat');
      await round(tester);
      perf('topics2', 'spaces taken up to be looked at: a message in one that is snoozed', ChatMapWarmup.debugTasks, 'spaces');
      expect(ChatMapWarmup.debugTasks, 0);
      expect(asked, isEmpty);
      Snoozed.instance.unsnooze(Snoozed.space(rooms[9].channel.room));
      await round(tester);
      expect(asked.where((a) => a.contains('the keys to the boat')), isNotEmpty);

      // Someone blocked: everything is made ready anew, without them.
      ChatMapWarmup.debugTasks = 0;
      friends.put(blocked: ['p1']);
      await round(tester);
      expect(ChatMapWarmup.debugTasks, greaterThanOrEqualTo(8));
    });

    testWidgets('a chat of a few messages in view on a phone', (tester) async {
      final net = _Chats(app, chats: 2, each: 11);
      Inbox.instance = Inbox.of([net]);
      final front = AppSeen.front.value;
      warmup = ChatMapWarmup(phone: true);
      AppSeen.front.value = true;
      addTearDown(() => AppSeen.front.value = front);
      warmup.start(app);
      warmup.inboxInView('net', 'c0');
      await round(tester);
      ChatMapWarmup.debugTasks = 0;
      for (var i = 0; i < 3; i++) {
        net.come('c1', 'See you at the station, number $i');
        await tester.pump(const Duration(seconds: 1));
      }
      await round(tester);
      perf('topics2', 'chats taken up to be looked at: three messages in another chat, the one in view having eleven', ChatMapWarmup.debugTasks, 'chats');
      expect(ChatMapWarmup.debugTasks, 0);
      expect(asked, isEmpty);
      // The twelfth is enough for a map.
      net.come('c0', 'A message about the keys to the van');
      await round(tester);
      expect(asked.where((a) => a.contains('the keys to the van')), isNotEmpty);
    });
  });
}

const _held = {'c4'};
