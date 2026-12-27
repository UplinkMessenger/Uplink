//
// What is open is read only while the app is in front of the person (lib/app/app_seen.dart, AppSeen.inFront). A
// conversation left open in a window behind others, or on a phone in a pocket, marked everything that came into it
// read as it came, with nobody looking; and now that what is read on one device is read on all of them
// (test/friends/read_sync_test.dart), it would have been read everywhere. Here: a conversation of texts, a network's chat and a
// space's chat, each with the app in front, behind, and back; and a space's read mark as another device moves it.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/chat/mentions.dart' show Mention;
import 'package:uplink_crypto/crypto.dart' show NetKeys, NetCrypto;
import 'package:ghost_messaging/net/hub_carrier.dart' show RoomEvent, KeysSigner;
import 'package:ghost_messaging/sms.dart' show Person, Sms;
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/mention_alerts.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/fake_friends.dart';
import '../support/list_harness.dart';
import '../support/space_store.dart';

/// The phone, answering for one conversation of texts, with what the conversation's page asked of it in [asked]:
/// `open n` (the conversation in front, -1 for none) and `read n`.
class _Phone {
  Completer<void>? delayed;
  final asked = <String>[];
  final texts = <Map<String, Object?>>[
    {'id': 1, 'kind': 'sms', 'address': '+15551230004', 'body': 'See you at 7', 'date': DateTime(2026, 12, 2, 9).millisecondsSinceEpoch, 'outgoing': false, 'state': 'received', 'read': true},
  ];

  void arrive(String body) => texts.insert(0, {'id': texts.length + 1, 'kind': 'sms', 'address': '+15551230004', 'body': body, 'date': DateTime(2026, 12, 2, 9, texts.length).millisecondsSinceEpoch, 'outgoing': false, 'state': 'received', 'read': false});

  void install() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      final args = (call.arguments as Map?) ?? const {};
      switch (call.method) {
        case 'status':
          return const {'isDefault': true, 'contacts': true, 'notifications': true, 'phone': true};
        case 'messages':
          if (delayed case final wait?) await wait.future;
          return texts;
        case 'markRead':
          asked.add('read ${args['thread']}');
          return null;
        case 'setOpenThread':
          asked.add('open ${args['thread']}');
          return null;
        case 'e2e':
          return {'address': args['address'], 'state': 'none', 'verified': false, 'changed': false};
        case 'prefs':
          return <String, String>{};
        case 'ghostPeers':
        case 'netSmsAvailable':
          return false;
        default:
          return null;
      }
    });
  }
}

/// A Telegram signed in, held in memory, with each time a chat was marked read in [reads].
class _Network extends InboxNetwork {
  final reads = <String>[];
  final _messages = <InboxMessage>[InboxMessage(id: 'a-0', text: 'See you at 7', date: DateTime(2026, 12, 2, 9), mine: false)];

  void arrive(String text) {
    _messages.add(InboxMessage(id: 'a-${_messages.length}', text: text, date: DateTime(2026, 12, 2, 9, _messages.length), mine: false));
    notifyListeners();
  }

  @override
  String get id => 'telegram';
  @override
  String get name => 'Telegram';
  @override
  InboxState get state => InboxState.ready;
  @override
  String? get error => null;
  @override
  String? get account => '@matt';
  @override
  List<InboxChat> get chats => [InboxChat(network: 'telegram', id: 'a', title: 'Maya', date: DateTime(2026, 12, 2, 9), snippet: '')];
  @override
  List<InboxMessage> messagesOf(String chatId) => _messages;
  @override
  Future<void> load(String chatId, {bool older = false}) async {}
  @override
  Future<void> send(String chatId, String text) async {}
  @override
  Future<void> markRead(String chatId) async => reads.add(chatId);
  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {}
  @override
  Future<void> signOut() async {}
}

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

final _base = DateTime(2026, 12, 2, 9).millisecondsSinceEpoch;

/// A space with ten messages in its chat, a minute apart, every other one Maya's; this device in it.
HangoutRoom _room(String name) {
  final keys = NetKeys.generate();
  final channel = VoiceChannel.make(name, owner: NetCrypto.hex(keys.public));
  final store = MemoryHangoutStore();
  store.keepMessages(channel.chatRoom, [
    for (var i = 0; i < 10; i++) HangoutMessage(id: '$i', from: i.isOdd ? keys.id : 'a', name: i.isOdd ? 'Me' : 'Maya', text: 'Line $i in $name', at: _base + i * 60000),
  ]);
  store.keepRoster(channel.chatRoom, Roster.first(channel.owner));
  return HangoutRoom(channel: channel, route: _NoRoute(keys.id), name: 'Me', signer: KeysSigner(keys), store: store);
}

/// Maya writes in [room], as its chat takes what comes.
Future<void> _says(HangoutRoom room, String words, int at) => room.says(HangoutMessage(id: 'new-$at', from: 'a', name: 'Maya', text: words, at: at));

/// Where the app is, moved only as an app can move (in front, on the screen without the keys, hidden, put away).
AppLifecycleState? _at;
void _go(WidgetTester tester, List<AppLifecycleState> path) {
  for (final s in path) {
    if (s == _at) continue;
    tester.binding.handleAppLifecycleStateChanged(s);
    _at = s;
  }
}

/// In front of the person; behind another window (or a phone's shade pulled down); put away altogether.
void _front(WidgetTester tester) => _go(tester, switch (_at) {
      AppLifecycleState.paused => const [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed],
      AppLifecycleState.hidden => const [AppLifecycleState.inactive, AppLifecycleState.resumed],
      _ => const [AppLifecycleState.resumed],
    });
void _behind(WidgetTester tester) => _go(tester, const [AppLifecycleState.inactive]);
void _away(WidgetTester tester) => _go(tester, const [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('A phone returning messages after focus was lost leaves them unread until resume', (tester) async {
    final phone = _Phone()
      ..delayed = Completer<void>()
      ..install();
    _front(tester);
    addTearDown(() => _front(tester));
    const page = ThreadScreen(thread: 4, people: [Person(address: '+15551230004', name: 'Maya')]);
    await pumpScreen(tester, await loadSheet(tester), page, AppState());
    expect(phone.asked, ['open 4']);
    _behind(tester);
    phone.delayed!.complete();
    await settle(tester);
    expect(find.text('See you at 7'), findsOneWidget);
    expect(phone.asked, ['open 4', 'open -1']);
    _front(tester);
    await settle(tester);
    expect(phone.asked.last, 'read 4');
    await tester.pumpWidget(const SizedBox());
  });

  for (final replace in [true, false]) {
    testWidgets('The phone follows the top thread across navigation (replacement $replace)', (tester) async {
      final phone = _Phone()..install();
      _front(tester);
      addTearDown(() => _front(tester));
      const page = ThreadScreen(thread: 4, people: [Person(address: '+15551230004', name: 'Maya')]);
      await pumpScreen(tester, await loadSheet(tester), page, AppState());
      final nav = Navigator.of(tester.element(find.byType(ThreadScreen)));
      final next = PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => const ThreadScreen(thread: 5, people: [Person(address: '+15551230005', name: 'Jo')]),
      );
      if (replace) {
        unawaited(nav.pushReplacement(next));
      } else {
        unawaited(nav.push(next));
      }
      await settle(tester);
      Iterable<String> opened() => phone.asked.where((value) => value.startsWith('open'));
      expect(opened(), ['open 4', 'open 5']);
      phone.asked.clear();
      phone.arrive('New message for another chat');
      Sms.instance.changes.add(4);
      await settle(tester);
      expect(phone.asked, isNot(contains('read 4')));
      if (!replace) {
        _behind(tester);
        _front(tester);
        await settle(tester);
        expect(opened(), ['open -1', 'open 5']);
        expect(phone.asked, isNot(contains('read 4')));
        phone.asked.clear();
        nav.pop();
        await settle(tester);
        expect(opened(), ['open 4']);
        expect(phone.asked, contains('read 4'));
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(opened().last, 'open -1');
    });
  }

  testWidgets('a conversation of texts is read while the app is in front, not behind another window, and on coming back', (tester) async {
    final sheet = await loadSheet(tester);
    final phone = _Phone()..install();
    _front(tester);
    addTearDown(() => _front(tester));
    await pumpScreen(tester, sheet, const ThreadScreen(key: ValueKey('t'), thread: 4, people: [Person(address: '+15551230004', name: 'Maya')]), AppState());
    expect(phone.asked, containsAll(['open 4', 'read 4']));

    // Another window takes the keys; the conversation stays on the screen behind it.
    phone.asked.clear();
    _behind(tester);
    await settle(tester);
    expect(phone.asked, ['open -1'], reason: 'the phone is told nothing is in front: what comes is unread, and notified');
    phone.asked.clear();
    phone.arrive('Are you there?');
    Sms.instance.changes.add(4);
    await settle(tester);
    expect(find.text('Are you there?'), findsOneWidget, reason: 'drawn, as the window can still be seen');
    expect(phone.asked.where((a) => a.startsWith('read')), isEmpty, reason: 'and read by nobody');

    // Back in front: read now.
    _front(tester);
    await settle(tester);
    expect(phone.asked, containsAll(['open 4', 'read 4']));

    // Put away altogether (a phone in a pocket), and back.
    phone.asked.clear();
    _away(tester);
    await settle(tester);
    phone.arrive('Hello?');
    Sms.instance.changes.add(4);
    await settle(tester);
    expect(phone.asked.where((a) => a.startsWith('read')), isEmpty);
    expect(phone.asked.where((a) => a == 'open 4'), isEmpty);
    _front(tester);
    await settle(tester);
    expect(phone.asked, containsAll(['open 4', 'read 4']));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a conversation opened with the app behind another window is not read until the app is in front', (tester) async {
    final sheet = await loadSheet(tester);
    final phone = _Phone()..install();
    _front(tester);
    addTearDown(() => _front(tester));
    _behind(tester);
    await pumpScreen(tester, sheet, const ThreadScreen(key: ValueKey('t2'), thread: 4, people: [Person(address: '+15551230004', name: 'Maya')]), AppState());
    expect(phone.asked.where((a) => a.startsWith('read')), isEmpty);
    expect(phone.asked.where((a) => a == 'open 4'), isEmpty);
    _front(tester);
    await settle(tester);
    expect(phone.asked, containsAll(['open 4', 'read 4']));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a network\'s chat is read while the app is in front, not behind another window, and on coming back', (tester) async {
    final sheet = await loadSheet(tester);
    _Phone().install();
    _front(tester);
    addTearDown(() => _front(tester));
    final n = _Network();
    await pumpScreen(tester, sheet, InboxChatScreen(network: n, chatId: 'a'), AppState());
    expect(n.reads, isNotEmpty, reason: 'read as it opens');
    n.arrive('And bring the notes');
    await settle(tester);
    final inFront = n.reads.length;
    expect(inFront, greaterThan(1), reason: 'and as each message comes');

    _behind(tester);
    await settle(tester);
    n.arrive('Are you there?');
    n.arrive('Hello?');
    await settle(tester);
    expect(find.text('Hello?'), findsOneWidget);
    expect(n.reads.length, inFront, reason: 'nobody is looking');

    _front(tester);
    await settle(tester);
    expect(n.reads.length, inFront + 1, reason: 'read once, on coming back');
    await tester.pumpWidget(const SizedBox());

    // Opened behind another window: nothing read until it is in front.
    final m = _Network();
    _behind(tester);
    await pumpScreen(tester, sheet, InboxChatScreen(key: const ValueKey('behind'), network: m, chatId: 'a'), AppState());
    expect(m.reads, isEmpty);
    _front(tester);
    await settle(tester);
    expect(m.reads.length, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a space\'s chat is read while the app is in front, not behind another window, and on coming back', (tester) async {
    final sheet = await loadSheet(tester);
    _Phone().install();
    _front(tester);
    addTearDown(() => _front(tester));
    final room = _room('Book club');
    final v = Voice.instance;
    v.own = [room.channel];
    v.putHangout(room);
    v.clearRead();
    addTearDown(() {
      v.own = [];
      v.clearHangouts();
      v.clearRead();
    });
    await tester.pump();
    expect(v.unreadIn(room.channel), 5);
    await pumpScreen(tester, sheet, HangoutChat(room: room), AppState());
    expect(v.unreadIn(room.channel), 0, reason: 'read as it opens');
    await _says(room, 'Chapter 4 tonight?', _base + 20 * 60000);
    await settle(tester);
    expect(v.unreadIn(room.channel), 0, reason: 'and as each message comes');

    _behind(tester);
    await settle(tester);
    await _says(room, 'Are you there?', _base + 21 * 60000);
    await _says(room, 'Hello?', _base + 22 * 60000);
    await settle(tester);
    expect(find.text('Hello?'), findsOneWidget);
    expect(v.unreadIn(room.channel), 2, reason: 'nobody is looking');

    _front(tester);
    expect(v.unreadIn(room.channel), 0, reason: 'read on coming back, at once: nothing need draw for it');
    await tester.pumpWidget(const SizedBox());
  });

  group('a space read on another device of the account', () {
    late HangoutRoom room;
    late Voice v;
    setUp(() async {
      room = _room('Book club');
      v = Voice.instance;
      v.own = [room.channel];
      v.putHangout(room);
      v.clearRead();
      await pumpEventQueue();
    });
    tearDown(() async {
      v.own = [];
      v.clearHangouts();
      v.clearRead();
      await Friends.instance.shutdown();
      Friends.instance = null;
    });

    test('its mark here moves forward to the one that came, never back, and the list is told', () {
      final seed = room.channel.seed;
      var told = 0;
      void count() => told++;
      v.addListener(count);
      addTearDown(() => v.removeListener(count));
      expect(v.unreadIn(room.channel), 5);
      // Read there up to Maya's third message (0, 2, 4): two of hers left.
      expect(v.readUpTo(seed, _base + 5 * 60000), isTrue);
      expect(v.unreadIn(room.channel), 2);
      expect(told, 1);
      // An older mark, late; the same one again: nothing, and nothing drawn again.
      expect(v.readUpTo(seed, _base + 60000), isFalse);
      expect(v.readUpTo(seed, _base + 5 * 60000), isFalse);
      expect(v.unreadIn(room.channel), 2);
      expect(told, 1);
      // A space this device does not hold.
      expect(v.readUpTo('f' * 64, _base + 9 * 60000), isFalse);
      expect(v.readMarks.containsKey('f' * 64), isFalse);
      expect(v.readUpTo(seed, _base + 9 * 60000), isTrue);
      expect(v.unreadIn(room.channel), 0);
      expect(v.readMarks, {seed: _base + 9 * 60000});
      // Read here after that: its own newest is no further on, so nothing changes.
      v.markRead(room.channel);
      expect(v.readMarks, {seed: _base + 9 * 60000});
      expect(told, 2);
    });

    // A space was read up to its chat's newest message, which leaves its threads' replies out (GMFB-102),
    // while its unread count counts them: a reply newer than the chat's own newest message was unread for good, and
    // the mark the other devices were told stopped short of it too.
    test('a reply in one of its threads, newer than its chat\'s newest message, is read with it here and on the account\'s other devices', () async {
      final seed = room.channel.seed;
      final cancelled = <String>[];
      final was = MentionAlerts.instance;
      MentionAlerts.instance = MentionAlerts(notify: (_) {}, cancel: cancelled.add, inFront: () => true, on: () => true);
      addTearDown(() => MentionAlerts.instance = was);
      // Maya answers in the thread of her first message after the chat's newest (this device's, at 9), naming it.
      final at = _base + 12 * 60000;
      await room.says(HangoutMessage(id: 'reply', from: 'a', name: 'Maya', text: '@Me which chapter?', at: at, thread: '0', mentions: [Mention(0, 3, room.me)]));
      expect(v.lastMessage(room.channel)?.id, '9', reason: 'the space still says its chat\'s newest, not a thread\'s (GMFB-102)');
      expect(v.unreadIn(room.channel), 6);
      expect(v.mentionsIn(room.channel), 1);

      v.markRead(room.channel);
      expect(v.unreadIn(room.channel), 0, reason: 'the thread\'s reply is read with the space');
      expect(v.mentionsIn(room.channel), 0, reason: 'no "@" left on its mark');
      expect(cancelled, [MentionAlerts.keyOf(room.channel)], reason: 'the mention\'s notification goes');
      expect(v.readMarks, {seed: at}, reason: 'the mark the other devices are told is the reply\'s');

      // On another device of the account, holding the same: the mark it is told reads the reply there too. The mark
      // a build before this told (the chat's newest) leaves it unread, and the one after it reads it.
      v.clearRead();
      expect(v.readUpTo(seed, _base + 9 * 60000), isTrue);
      expect(v.unreadIn(room.channel), 1);
      expect(v.readUpTo(seed, at), isTrue);
      expect(v.unreadIn(room.channel), 0);
      expect(v.mentionsIn(room.channel), 0);
    });

    test('read here, the account\'s other devices are told its mark', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null);
      // In the app the list of spaces and the account's conversations run in
      // the same core. Setting Voice.own alone only draws the list.
      final app = AppState();
      final chats = UsernameChats(seat: AppCore.of(app), buddies: () => const []);
      await chats.open();
      final port = FakePort('@matt', chats: chats)..twin = FakePort('@matt');
      final friends = Friends(port);
      Friends.instance = friends;
      final previous = v.app;
      v.testApp = app;
      addTearDown(() async {
        v.testApp = previous;
        await friends.shutdown();
        await port.net.leave();
        await chats.close();
        await chats.seat.end();
      });
      await friends.start(app);
      await v.takeShared(room.channel);
      await chats.seat.running.settled;
      expect(v.unreadIn(room.channel), 5);
      v.markRead(room.channel);
      expect(v.unreadIn(room.channel), 0);
      for (var i = 0; i < 200 && !port.mineSent.any((e) => e.kind == Own.read); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(port.mineSent.where((e) => e.kind == Own.read).single.body['r'], {'s:${room.channel.seed}': _base + 9 * 60000});
      // Read again with nothing new: nothing more is said.
      v.markRead(room.channel);
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(port.mineSent.where((e) => e.kind == Own.read).length, 1);
    });
  });
}
