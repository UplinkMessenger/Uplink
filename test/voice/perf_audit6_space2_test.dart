import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_relay/automod/automod.dart' show AutomodRules;
import 'package:ghost_messaging/chat/mentions.dart' show Mention;
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/files/files_http.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/me/cosmetics.dart' show Cosmetics;
import 'package:ghost_messaging/me/pictures.dart' show ProfilePictures;
import 'package:uplink_crypto/crypto.dart' show NetKeys, NetCrypto;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner, RoomEvent;
import 'package:ghost_messaging/ui/common/common.dart' show Avatar;
import 'package:ghost_messaging/ui/chat/flat_line.dart' show FlatLine;
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/inbox/inbox_thread.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart' show InboxLine;
import 'package:ghost_messaging/ui/chat/message_hover_bar.dart' show MessageHoverBar;
import 'package:ghost_messaging/ui/shell/nav_rail.dart' show NavRail;
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/spaces/space_thread.dart';
import 'package:ghost_messaging/ui/chat/translated_card.dart' show ShownWords;
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/files/chat_uploads.dart' show ChatUploads, OutgoingFile;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/space_history.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart' show GlacierProgressBar, TokenSheet;

import '../support/circle_records.dart';
import '../support/list_harness.dart';

/// What an open space draws again, and who else hears of it, for one's own message, a reaction, someone coming or
/// going, a file on its way up, the thread beside it and the names of who reacted (performance audit 6, batch
/// "space2"). Each number is printed as `PERF|<finding>|<what>|<number>|<unit>`.
///
///   flutter test --no-pub test/voice/perf_audit6_space2_test.dart

/// A relay of one process: what one says, everyone else in the room hears (test/voice/perf_rooms_test.dart), and what is said
/// to one alone, that one ([OneRoute], as the relay does).
class _Hub {
  final Map<String, Map<String, _Route>> rooms = {};
}

class _Route implements VoiceRoute, OneRoute {
  _Route(this.hub, this.me);
  final _Hub hub;
  @override
  final String me;
  final _events = StreamController<RoomEvent>.broadcast(sync: true);
  final _packets = StreamController<({String room, String from, Uint8List bytes})>.broadcast(sync: true);

  @override
  Future<List<String>> join(String room, String token) async {
    final r = hub.rooms[room] ??= {}, others = r.keys.toList();
    r[me] = this;
    for (final o in [...r.values]) {
      if (o != this) scheduleMicrotask(() => o._events.add(RoomEvent(room, came: me)));
    }
    return others;
  }

  @override
  void leave(String room) {
    if (hub.rooms[room]?.remove(me) == null) return;
    for (final o in [...hub.rooms[room]!.values]) {
      scheduleMicrotask(() => o._events.add(RoomEvent(room, went: me)));
    }
  }

  @override
  void send(String room, Uint8List bytes) {
    for (final o in [...?hub.rooms[room]?.values]) {
      if (o != this) scheduleMicrotask(() => o._packets.add((room: room, from: me, bytes: bytes)));
    }
  }

  @override
  bool get takesOne => true;
  @override
  void sendTo(String room, String to, Uint8List bytes) {
    final o = hub.rooms[room]?[to];
    if (o != null) scheduleMicrotask(() => o._packets.add((room: room, from: me, bytes: bytes)));
  }

  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => _events.stream;
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => _packets.stream;
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
}

/// Someone whose app is this test: each thing they do is said by hand, so it can be measured by itself.
class _Guest {
  _Guest(_Hub hub, this.room, this.name) : route = _Route(hub, NetKeys.generate().id);
  final HangoutRoom room;
  final String name;
  final _Route route;
  String get id => route.me;
  void come() => unawaited(route.join(room.hubRoom, ''));
  void go() => route.leave(room.hubRoom);
  void say(Map<String, Object?> what) => route.send(room.hubRoom, NetCrypto.seal(room.channel.key, utf8.encode(jsonEncode(what))));
  void hi([Map<String, Object?> more = const {}]) => say({'t': 'hi', 'n': name, 'u': name.toLowerCase(), 'a': false, ...more});
  void write(String words, {String? thread}) => say({'t': 'msg', ...HangoutMessage(id: NetCrypto.hex(NetCrypto.randomBytes(8)), from: id, name: name, text: words, at: room.nextMessageTime(), thread: thread).toJson()});
  void react(HangoutMessage m, String emoji, {bool on = true}) => say({'t': 'react', 'id': m.id, 'e': emoji, 'on': on, 'at': DateTime.now().millisecondsSinceEpoch});
}

/// Files whose every step up is taken by hand.
class _Steps implements ChatUploads {
  OutgoingFile? file;
  void Function()? moved;
  Completer<SpaceFile>? done;

  @override
  Future<SpaceFile> uploadForChat(VoiceChannel c, OutgoingFile f, {required String byName, required int thumbMost, required void Function() moved}) {
    file = f;
    this.moved = moved;
    return (done = Completer<SpaceFile>()).future;
  }

  @override
  void drop(OutgoingFile f) {}

  void to(double progress, {String? waiting}) {
    file!
      ..progress = progress
      ..waiting = waiting;
    moved!();
  }
}

/// A relay that never answers.
class _Silent implements FilesHttp {
  @override
  Future<FilesAnswer> send(String method, Uri url, Map<String, String> headers, List<int>? body) => Completer<FilesAnswer>().future;
  @override
  void close({bool force = false}) {}
}

/// Another network's chat with a thread of five replies.
class _Slack extends AccountHelper {
  _Slack() : super(slackService, link: () async => null);
  static final time = DateTime(2026, 12, 15);
  late final replies = [for (var i = 0; i < 5; i++) _answer(i)];
  final root = InboxMessage(id: 'origin', text: 'Updated plans', date: time, mine: false, senderId: 'a', sender: 'Alex');

  InboxMessage _answer(int i) => InboxMessage(id: 'reply-$i', text: 'Reply $i', date: time.add(Duration(minutes: 7 * (i + 1))), thread: 'origin', mine: false, sender: 'Robin', senderId: 'b');

  @override
  List<InboxChat> get chats => [InboxChat(network: 'slack', id: 'office', title: 'Office', date: time, group: true)];
  @override
  List<InboxMessage> messagesOf(String chatId) => [root, ...replies];
  @override
  Future<String> loadThread(String chat, String root, {String cursor = '', String around = ''}) async => '';
  @override
  Future<void> readThread(String chat, String root, String upto) async {}

  void arrive() {
    replies.add(_answer(replies.length));
    notifyListeners();
  }
}

void _perf(String finding, String what, Object number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

typedef _Built = ({int all, Map<String, int> kinds});

extension on _Built {
  int of(String kind) => kinds[kind] ?? 0;
}

/// What was built while [during] ran: every widget [where] says, and how many of each kind.
Future<_Built> _drawn(Future<void> Function() during, {bool Function(Element e)? where}) async {
  var all = 0;
  final kinds = <String, int>{};
  debugOnRebuildDirtyWidget = (e, once) {
    if (where != null && !where(e)) return;
    all++;
    final kind = '${e.widget.runtimeType}';
    kinds[kind] = (kinds[kind] ?? 0) + 1;
  };
  try {
    await during();
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  return (all: all, kinds: kinds);
}

/// Whether [e] is in an open thread, not in the chat beside it.
bool _inThread(Element e) {
  var found = false;
  e.visitAncestorElements((a) {
    found = a.widget is SpaceThreadView;
    return !found;
  });
  return found;
}

/// Who heard [on] while [during] ran, and how often.
Future<int> _heard(Listenable on, Future<void> Function() during) async {
  var told = 0;
  void count() => told++;
  on.addListener(count);
  try {
    await during();
  } finally {
    on.removeListener(count);
  }
  return told;
}

/// [what] done, by someone else or here, and the frames after it (test/voice/perf_rooms_test.dart).
Future<void> _does(WidgetTester tester, void Function() what) async {
  await tester.runAsync(() async {
    what();
    await Future<void>.delayed(const Duration(milliseconds: 60));
  });
  for (var f = 0; f < 12; f++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Circle _circle(String digit, String name, List<String> spaces) => Circle(
      seed: digit * 64,
      owner: '',
      manifest: CircleManifest(owner: '', version: 1, name: name, hue: 'indigo', icon: 'sparkles', spaces: [
        for (final (i, s) in spaces.indexed) CircleSpace(seed: '$digit${'abcdef'[i]}' * 32, name: s, kind: SpaceKind.text, order: i),
      ]),
    );

typedef _Window = ({_Hub hub, HangoutRoom room, List<HangoutRoom> people, VoiceChannel books});

/// The app's own window with three circles, the busy one's first space open, where twelve people have said sixty things,
/// its circle's list and members beside it (test/voice/perf_rooms_test.dart). [books]: a space of another circle, closed.
Future<_Window> _window(WidgetTester tester) async {
  ListPhone([for (var i = 1; i < 9; i++) ListPhone.conversation(i, '+1555123000$i', 'See you at $i', name: 'Friend $i')]).install();
  final hub = _Hub();
  final busy = _circle('7', 'Night Owls', ['General', 'Lounge', 'Games', 'Music', 'Pets']);
  final reads = _circle('8', 'Book Club', ['General', 'Reads']);
  await Circles.instance.join(busy);
  await Circles.instance.join(reads);
  await Circles.instance.join(_circle('9', 'Runners', ['General']));
  final me = NetKeys.generate();
  Voice.instance.testRoute = _Route(hub, me.id);
  final general = busy.channels.first;
  final people = <HangoutRoom>[];
  for (var i = 0; i < 12; i++) {
    final k = NetKeys.generate();
    people.add(HangoutRoom(channel: general, route: _Route(hub, k.id), name: 'Person $i', signer: KeysSigner(k), store: MemoryHangoutStore()));
  }
  addTearDown(() async {
    HangoutChat.threadAsked.value = null;
    for (final p in people) {
      await p.close();
    }
    for (final c in [...busy.channels, ...reads.channels]) {
      await Voice.instance.heldHangout(c)?.close();
    }
    Voice.instance.clearHangouts();
    Voice.instance.clearRead();
    Voice.instance.testRoute = null;
    await Circles.instance.clear();
  });
  final sheet = await loadSheet(tester);
  await pumpScreen(tester, sheet, const AppShell(), AppState(), size: const Size(1400, 900), platform: 'desktop');
  final room = Voice.instance.hangoutFor(general)!;
  await tester.runAsync(() async {
    await room.open();
    for (final p in people) {
      await p.open();
    }
    for (var i = 0; i < 60; i++) {
      people[i % 12].send('Message number $i');
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    await Future<void>.delayed(const Duration(milliseconds: 400));
  });
  AppShellState.live!.openCircle(busy);
  await settle(tester);
  await settle(tester);
  expect(room.messages, hasLength(60));
  expect(find.byType(HangoutChat), findsOneWidget);
  final quiet = await _drawn(() => settle(tester));
  expect(quiet.all, lessThan(20), reason: 'nothing is drawn while nothing happens: ${quiet.kinds}');
  return (hub: hub, room: room, people: people, books: reads.channels.first);
}

Finder _inChat(String words) => find.descendant(of: find.byType(HangoutChat), matching: find.textContaining(words, findRichText: true));

/// A thread under one of [w]'s people's messages with [n] replies, open beside its space.
Future<HangoutMessage> _thread(WidgetTester tester, _Window w, int n) async {
  late HangoutMessage root;
  await tester.runAsync(() async {
    w.people[3].send('Who brings what?');
    root = w.people[3].messages.last;
    await Future<void>.delayed(const Duration(milliseconds: 40));
    for (var i = 0; i < n; i++) {
      w.people[i % 12].send('Answer number $i', thread: root.id);
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
  });
  await settle(tester);
  HangoutChat.threadAsked.value = (seed: w.room.channel.seed, root: root.id, write: false);
  await settle(tester);
  await settle(tester);
  expect(find.byType(SpaceThreadView), findsOneWidget);
  expect(w.room.threadOf(root.id), hasLength(n));
  return root;
}

/// The lines drawn in the open thread, by whose message each is.
Map<String, Element> _threadLines() => {
      for (final e in find.descendant(of: find.byType(SpaceThreadView), matching: find.byType(SpaceLine)).evaluate()) (e.widget as SpaceLine).message.id: e,
    };

/// How many of the lines there [was] are still there, but made anew.
int _remade(Map<Object?, Element> was, Map<Object?, Element> now) => was.keys.where((id) => now.containsKey(id) && !identical(was[id], now[id])).length;

/// A space's chat of its own, on [store]'s messages, with someone else ready to come into the room.
Future<({HangoutRoom room, HangoutRoom peer, HangoutRoom Function() boss, _Hub hub})> _chat(WidgetTester tester, List<HangoutMessage> messages, {bool dialup = false, Size size = const Size(1130, 940), ChatUploads? uploads}) async {
  ListPhone([]).install();
  final hub = _Hub();
  final keys = NetKeys.generate(), owner = NetKeys.generate(), other = NetKeys.generate();
  final channel = VoiceChannel(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), name: 'general', owner: NetCrypto.hex(owner.public), kind: SpaceKind.text);
  final store = MemoryHangoutStore()
    ..keepRoster(channel.chatRoom, Roster.first(channel.owner))
    ..keepMessages(channel.chatRoom, messages);
  final room = HangoutRoom(channel: channel, route: _Route(hub, keys.id), name: 'Me', signer: KeysSigner(keys), store: store);
  final peer = HangoutRoom(channel: channel, route: _Route(hub, other.id), name: 'Riley', signer: KeysSigner(other), store: MemoryHangoutStore());
  late final boss = HangoutRoom(channel: channel, route: _Route(hub, owner.id), name: 'Ada', signer: KeysSigner(owner), store: MemoryHangoutStore());
  addTearDown(() async {
    HangoutChat.threadAsked.value = null;
    await peer.close();
    await room.close();
    if (boss.opened) await boss.close();
  });
  await tester.runAsync(() async {
    await room.open();
    await peer.open();
    await Future<void>.delayed(const Duration(milliseconds: 60));
  });
  final sheet = await loadSheet(tester);
  final look = dialup ? TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]) : sheet;
  await pumpScreen(tester, look, HangoutChat(room: room, uploads: uploads), AppState(), size: size, platform: 'desktop');
  await settle(tester);
  return (room: room, peer: peer, boss: () => boss, hub: hub);
}

/// [what] done, by someone else or here, and the one frame after it.
Future<void> _one(WidgetTester tester, void Function() what) async {
  await tester.runAsync(() async {
    what();
    await Future<void>.delayed(const Duration(milliseconds: 80));
  });
  await tester.pump();
}

/// [what] done, and what [room] then says of it heard to its end (what is said goes signed, and is looked at before it is
/// taken), and the one frame after it.
Future<void> _until(WidgetTester tester, HangoutRoom room, void Function() what) async {
  var told = 0;
  void count() => told++;
  room.addListener(count);
  await tester.runAsync(() async {
    what();
    for (var i = 0, was = -1; i < 40 && (told == 0 || told != was); i++) {
      was = told;
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
  });
  room.removeListener(count);
  await tester.pump();
}

/// What the space's page says now: each line with who wrote it, how their name is drawn, its reactions and what may be
/// done with it; every word with its colour, and every face and picture. The thread's lines too, where one is open.
List<String> _says(WidgetTester tester) {
  final out = <String>[];
  void look(Element e) {
    switch (e.widget) {
      case final FlatLine w:
        out.add('line: ${w.name}, first ${w.first}, ink ${w.nameInk}, effect ${w.nameEffect}, plate ${w.nameplate}, mentions me ${w.mentionsMe}, ${w.reactions}');
      case final MessageHoverBar w:
        out.add('may: react ${w.onReact != null}, reply ${w.onReply != null}, thread ${w.onThread != null}, edit ${w.onEdit != null}');
      case final RichText w:
        out.add('"${w.text.toPlainText()}" ${w.text.style?.color}');
      case final Avatar w:
        out.add('face: ${[for (final p in w.people) p.name]}');
      case final w when const {'Image', 'TipBadge', 'DressedFace', 'VerifiedBadge', 'SpaceComposer', 'PollCard'}.contains('${w.runtimeType}'):
        out.add('${w.runtimeType}');
    }
    e.visitChildren(look);
  }

  tester.element(find.byType(HangoutChat)).visitChildren(look);
  return out;
}

/// The page as it stands is what it is when everything on it is drawn again: no line, face or box was kept that would
/// say something else. Asked in the frame [what] was heard in.
Future<List<String>> _upToDate(WidgetTester tester, String what) async {
  final said = _says(tester);
  final again = await _drawn(() async {
    // The circles' news draws every line of a space's page (HangoutChat, SpaceThreadView: `_around`).
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    Circles.instance.notifyListeners();
    await tester.pump();
  });
  expect(again.of('_Message'), greaterThanOrEqualTo(find.byType(FlatLine).evaluate().length), reason: 'all of them were drawn again');
  expect(_says(tester), said, reason: '$what: shown in that very frame');
  for (var f = 0; f < 4; f++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
  return _says(tester);
}

/// [n] messages a minute apart, the newest a minute ago, written in turn by twelve who are not here.
List<HangoutMessage> _said(int n) {
  final end = DateTime.now().millisecondsSinceEpoch - 60000;
  return [
    for (var i = 0; i < n; i++)
      HangoutMessage(id: 'm${'$i'.padLeft(6, '0')}', from: 'writer${'${i % 12}'.padLeft(2, '0')}'.padRight(32, 'e'), name: 'Writer ${i % 12}', text: 'Message number $i', at: end - (n - i) * 60000),
  ];
}

/// A picture of one dot, as a profile's is kept.
const _dot = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
    await loader.load();
  });

  group('space21: what one says, and what one\'s other device read', () {
    testWidgets('a message of one\'s own in an open space of twelve', (tester) async {
      final w = await _window(tester);
      // The first makes its writer one of those who write here, which the members are told of.
      await _does(tester, () => w.room.send('My first words here'));
      final own = await _drawn(() => _does(tester, () => w.room.send('And some more of mine')));
      expect(_inChat('And some more of mine'), findsOneWidget);
      for (final (kind, what) in const [
        ('ConversationsScreen', 'the conversation list'),
        ('HangoutChat', 'the space\'s page'),
        ('SpaceComposer', 'the box to write in'),
        ('_Message', 'messages on the screen'),
      ]) {
        _perf('space21', 'one\'s own message in an open space: $what built', own.of(kind), 'builds');
      }
      _perf('space21', 'one\'s own message in an open space: all widgets built', own.all, 'builds');
      expect(own.of('ConversationsScreen') + own.of('HangoutChat'), 0);
      expect(own.of('SpaceComposer'), lessThanOrEqualTo(1));
      expect(own.of('_Message'), lessThanOrEqualTo(2), reason: 'it, and once more as it is signed');
      expect(own.all, lessThan(900));
    });

    test('what one writes while the space asks for its history again ends the wait, which the page is told', () async {
      final keys = NetKeys.generate(), owner = NetKeys.generate();
      final channel = VoiceChannel(seed: 'ab' * 32, name: 'general', owner: NetCrypto.hex(owner.public), kind: SpaceKind.text);
      final store = MemoryHangoutStore()
        ..keepRoster(channel.chatRoom, Roster.first(channel.owner))
        ..keepMessages(channel.chatRoom, [HangoutMessage(id: 'before', from: keys.id, name: 'Me', text: 'From before', at: DateTime.now().millisecondsSinceEpoch - 60000)]);
      final room = HangoutRoom(channel: channel, route: _Route(_Hub(), keys.id), name: 'Me', signer: KeysSigner(keys), store: store);
      addTearDown(room.close);
      await room.open();
      final asked = room.resyncHistory();
      expect(room.receivingHistory, isTrue);
      var shape = 0, own = 0;
      room.shape.addListener(() => shape++);
      room.ownSaid.addListener(() => own++);
      room.send('Anyone here?');
      expect(room.receivingHistory, isFalse);
      expect((shape, own), (1, 1));
      room.send('Hello?');
      expect((shape, own), (1, 2), reason: 'nothing of the people or the rules');
      expect(await asked, isFalse);
    });

    testWidgets('slow mode\'s wait starts in the frame one writes in, and goes with one\'s newest message', (tester) async {
      ListPhone([]).install();
      final me = NetKeys.generate(), owner = NetKeys.generate();
      Circles.instance.signerOverride = KeysSigner(me);
      final space = CircleSpace(seed: '7b' * 32, name: 'General', kind: SpaceKind.text, extra: const {'slow': 30});
      await Circles.instance.join(Circle(seed: '7' * 64, owner: NetCrypto.hex(owner.public), manifest: CircleManifest(owner: NetCrypto.hex(owner.public), version: 1, name: 'Book club', spaces: [space])));
      final channel = Circles.instance.bySeed('7' * 64)!.channelOf(space);
      final room = HangoutRoom(channel: channel, route: _Route(_Hub(), me.id), name: 'Me', signer: KeysSigner(me), store: MemoryHangoutStore()..keepRoster(channel.chatRoom, Roster.first(channel.owner)));
      addTearDown(() async {
        await room.close();
        Circles.instance.signerOverride = null;
        await Circles.instance.clear();
      });
      await tester.runAsync(room.open);
      await pumpScreen(tester, await loadSheet(tester), HangoutChat(room: room), AppState(), size: const Size(1130, 940), platform: 'desktop');
      await settle(tester);
      final wait = find.byKey(const ValueKey('slow-mode-wait'));
      expect(find.byKey(const ValueKey('slow-mode-on')), findsOneWidget);
      expect(wait, findsNothing);
      for (final words in ['First!', 'Second!']) {
        // From anywhere but the box: another device of the account, a wave, a message kept for later.
        await _one(tester, () => room.send(words));
        expect(wait, findsOneWidget, reason: words);
        final shape = await _heard(room.shape, () => _one(tester, () => room.delete(room.messages.last)));
        expect(wait, findsNothing, reason: '$words taken back');
        expect(shape, 1, reason: 'the last of one\'s own here: the people are told too');
      }
      await _one(tester, () => room.send('Third!'));
      final own = await _heard(room.ownSaid, () async {
        expect(await _heard(room.shape, () => _one(tester, () => room.send('Fourth!'))), 0, reason: 'nobody new wrote');
        expect(await _heard(room.shape, () => _one(tester, () => room.delete(room.messages.last))), 0, reason: 'and nobody gone');
      });
      expect(own, 2);
      expect(wait, findsOneWidget, reason: 'the third is their newest again');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 31));
    });

    testWidgets('a space of another circle read on another device', (tester) async {
      final w = await _window(tester);
      final v = Voice.instance;
      final k = NetKeys.generate();
      final peer = HangoutRoom(channel: w.books, route: _Route(w.hub, k.id), name: 'Ines', signer: KeysSigner(k), store: MemoryHangoutStore());
      addTearDown(peer.close);
      await tester.runAsync(() async {
        final room = v.hangoutFor(w.books)!;
        await room.open();
        await peer.open();
        for (var i = 0; i < 7; i++) {
          peer.send('Chapter $i?');
        }
        // A room says nothing of what it holds until its history is over.
        for (var i = 0; i < 200 && (room.receivingHistory || room.messages.length < 7); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await settle(tester);
      final ring = find.descendant(of: find.byType(NavRail), matching: find.text('7'));
      expect(v.unreadIn(w.books), 7);
      expect(ring, findsOneWidget, reason: 'the circle\'s ring counts them');
      void read() => v.readUpTo(w.books.seed, DateTime.now().millisecondsSinceEpoch);
      var voice = 0, shape = 0, people = 0;
      late _Built built;
      voice = await _heard(v, () async {
        shape = await _heard(v.shape, () async {
          people = await _heard(v.people, () async {
            built = await _drawn(() => _does(tester, read));
          });
        });
      });
      expect(v.unreadIn(w.books), 0);
      expect(ring, findsNothing, reason: 'and stops where they are read');
      expect(voice, 1);
      _perf('space21', 'another circle\'s space read on another device: times the calls and people heard of it', shape + people, 'tells');
      for (final (kind, what) in const [('NavRail', 'the rail'), ('ConversationsScreen', 'the conversation list'), ('HangoutChat', 'the open space\'s page'), ('_Message', 'messages on the screen')]) {
        _perf('space21', 'another circle\'s space read on another device: $what built', built.of(kind), 'builds');
      }
      _perf('space21', 'another circle\'s space read on another device: all widgets built', built.all, 'builds');
      expect(shape + people, 0);
      for (final kind in const ['NavRail', 'ConversationsScreen', 'HangoutChat', '_Message']) {
        expect(built.of(kind), 0, reason: kind);
      }
      expect(built.all, lessThan(300));
    });
  });

  group('space22: a reaction, a vote, a coming and a going', () {
    testWidgets('one message on the screen is reacted to, one poll voted in', (tester) async {
      final w = await _window(tester);
      final a = w.people[3], b = w.people[4];
      final reacted = await _drawn(() => _does(tester, () => b.react(b.messages.last, '🔑')));
      expect(_inChat('🔑'), findsOneWidget);
      _perf('space22', 'a reaction to one message: messages on the screen built', reacted.of('_Message'), 'builds');
      _perf('space22', 'a reaction to one message: all widgets built', reacted.all, 'builds');
      expect(reacted.of('_Message'), 1);
      await _does(tester, () => a.sendPoll('Where to?', const PollSpec(options: ['The park', 'The cinema'])));
      expect(_inChat('No votes yet'), findsOneWidget);
      final voted = await _drawn(() => _does(tester, () => b.vote(b.messages.last, const [0])));
      expect(_inChat('1 vote'), findsOneWidget);
      _perf('space22', 'a vote in one poll: messages on the screen built', voted.of('_Message'), 'builds');
      _perf('space22', 'a vote in one poll: all widgets built', voted.all, 'builds');
      expect(voted.of('_Message'), 1);
    });

    testWidgets('someone known here goes, comes back and says who they are', (tester) async {
      final w = await _window(tester);
      final q = _Guest(w.hub, w.room, 'Quinn');
      await _does(tester, q.come);
      await _does(tester, q.hi);
      await _does(tester, () => q.write('Hello from Quinn'));
      expect(_inChat('Hello from Quinn'), findsOneWidget);
      expect(w.room.present[q.id]?.name, 'Quinn');
      for (final (what, does) in [
        ('says again who they are, nothing changed', q.hi),
        ('goes', q.go),
        ('comes back', q.come),
        ('says who they are, as they were', q.hi),
      ]) {
        final built = await _drawn(() => _does(tester, does));
        _perf('space22', 'someone who wrote here $what: messages on the screen built', built.of('_Message'), 'builds');
        _perf('space22', 'someone who wrote here $what: all widgets built', built.all, 'builds');
        expect(built.of('_Message'), 0, reason: what);
        if (what.contains('nothing changed')) expect(built.all, lessThan(50));
      }
    });
  });

  group('what is kept is what would be drawn', () {
    testWidgets('after each thing that can happen in a space and in its thread', (tester) async {
      final c = await _chat(tester, _said(3));
      final me = c.room, riley = c.peer, ada = c.boss();
      final quinn = _Guest(c.hub, me, 'Quinn');
      await tester.runAsync(() async {
        await ada.open();
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      await settle(tester);
      var was = _says(tester);
      // [what] happens, and the page says so in that frame ([shows]: something is to be seen of it).
      Future<void> after(String what, void Function() happens, {bool shows = true}) async {
        await _until(tester, me, happens);
        final now = await _upToDate(tester, what);
        shows ? expect(now, isNot(was), reason: '$what is seen') : expect(now, was, reason: '$what is not');
        was = now;
      }

      HangoutMessage said(String words) => me.messages.firstWhere((m) => m.text == words);

      // What Ada answers has come to her: it is looked at there too before it is taken.
      Future<void> adaHas(bool Function() it) => tester.runAsync(() async {
            for (var i = 0; i < 200 && !it(); i++) {
              await Future<void>.delayed(const Duration(milliseconds: 20));
            }
          });

      // Words, of others and of one's own; who writes twice running is under one name.
      await after('someone writes', () => riley.send('Good morning'));
      await after('and again', () => riley.send('Coffee is on'));
      await after('one\'s own first words', () => me.send('Morning all'));
      await after('one\'s own next', () => me.send('Who is in today?'));
      await after('an edit of theirs', () => riley.edit(said('Good morning'), 'Good evening'));
      await after('an edit of one\'s own', () => me.edit(said('Morning all'), 'Evening all'));
      await after('a reaction of theirs', () => riley.react(said('Evening all'), '🎉'));
      await after('one\'s own beside it', () => me.react(said('Evening all'), '🎉'));
      await after('one\'s own to theirs', () => me.react(said('Good evening'), '🔑'));
      await after('theirs taken off', () => riley.react(said('Evening all'), '🎉'));
      await after('a poll', () => riley.sendPoll('Where to?', const PollSpec(options: ['The park', 'The cinema'])));
      await after('a vote of one\'s own', () => me.vote(me.messages.last, const [0]));
      await adaHas(() => ada.messages.last.poll != null);
      await after('and of another', () => ada.vote(ada.messages.last, const [1]));
      await after('a tip', () => riley.saidTip(said('Evening all'), 5, 'ab' * 16));
      await after('a deletion of theirs, in the middle', () => riley.delete(said('Coffee is on')));
      await after('a deletion of one\'s own', () => me.delete(said('Who is in today?')));

      // Who is here, and what they go by and wear.
      await after('someone comes', quinn.come, shows: false);
      await after('and says who they are', quinn.hi, shows: false);
      await after('writes', () => quinn.write('Hello from Quinn'));
      await after('goes', quinn.go, shows: false);
      await after('comes back', quinn.come, shows: false);
      await after('and says the same', quinn.hi, shows: false);
      await after('puts a nameplate on', () => quinn.hi({'cx': const Cosmetics(nameplate: 'brackets').toJson()}));
      await after('and takes it off', quinn.hi);
      me.username = 'sam';
      await after('mentions one\'s other device, not known to be it', () => quinn.say({'t': 'msg', ...HangoutMessage(id: 'c0ffee' * 3, from: quinn.id, name: 'Quinn', text: '@Sam look', at: me.nextMessageTime(), mentions: [Mention(0, 4, riley.me)]).toJson()}));
      await after('which then says it is', () => riley.route.send(me.hubRoom, NetCrypto.seal(me.channel.key, utf8.encode(jsonEncode({'t': 'hi', 'n': 'Riley', 'u': 'sam', 'a': false})))));

      // Roles, rules and what is pinned.
      await after('a role with a colour of its own', () => unawaited(ada.setRole(quinn.id, Role.moderator)));
      await after('the role in another colour', () => unawaited(ada.saveRole(ada.roster.roleById(Role.moderator)!.copyWith(color: '#2ecc71'))));
      final member = ada.roster.roleById(Role.member)!;
      await after('nobody may write', () => unawaited(ada.saveRole(member.copyWith(perms: {...member.perms}..remove(Perm.chat)))));
      await after('they may again', () => unawaited(ada.saveRole(member)));
      await after('a message pinned', () => unawaited(ada.setPin(said('Good evening').id)));
      await after('words held', () => unawaited(ada.setAutomod(const AutomodRules(hold: ['mixtape']))), shows: false);
      await after('one\'s own words held, and marked', () => me.send('Buy my mixtape'));
      await adaHas(() => ada.heldMessages.isNotEmpty);
      await after('let through', () => unawaited(ada.approve(ada.heldMessages.single)));
      await after('someone put out', () => ada.remove(quinn.id), shows: false);

      // Its thread, open beside it.
      HangoutChat.threadAsked.value = (seed: me.channel.seed, root: said('Good evening').id, write: false);
      await settle(tester);
      expect(find.byType(SpaceThreadView), findsOneWidget);
      was = _says(tester);
      final root = said('Good evening').id;
      await after('a reply', () => riley.send('I am coming', thread: root));
      await after('one\'s own', () => me.send('Me too', thread: root));
      await after('a reaction to a reply', () => riley.react(said('Me too'), '🎉'));
      await after('one to what it hangs from', () => ada.react(said('Good evening'), '🎉'));
      await after('an edit of a reply', () => riley.edit(said('I am coming'), 'I am not coming'));
      await after('an edit of what it hangs from', () => riley.edit(said('Good evening'), 'Good night'));
      await after('one\'s own held, and marked', () => me.send('Another mixtape', thread: root));
      await adaHas(() => ada.heldMessages.isNotEmpty);
      await after('let through there', () => unawaited(ada.approve(ada.heldMessages.single)));
      await after('a role\'s colour', () => unawaited(ada.saveRole(member.copyWith(color: '#9b59b6'))));
      await after('no comments either', () => unawaited(ada.saveRole(member.copyWith(perms: {...member.perms}..remove(Perm.chat)))));
      await after('and again', () => unawaited(ada.saveRole(member)));
      await after('a deletion there', () => riley.delete(said('I am not coming')));
      await after('something else said in the space', () => riley.send('Unrelated'));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 40));
    });

    testWidgets('a face keeps its picture while its owner goes and comes, and has none where they say so', (tester) async {
      final c = await _chat(tester, _said(2));
      final quinn = _Guest(c.hub, c.room, 'Quinn');
      addTearDown(() => ProfilePictures.instance.keep(quinn.id, ''));
      final has = {'ph': ProfilePictures.hashOf(_dot)};
      final line = find.ancestor(of: _inChat('Hello from Quinn'), matching: find.byType(FlatLine));
      // Their initial, where no picture of theirs is drawn.
      final initial = find.descendant(of: line, matching: find.byType(Avatar));
      await _one(tester, quinn.come);
      await _one(tester, () => quinn.hi(has));
      await _one(tester, () => quinn.write('Hello from Quinn'));
      expect(line, findsOneWidget);
      expect(initial, findsOneWidget, reason: 'asked for, and not here yet');
      await _one(tester, () => ProfilePictures.instance.keep(quinn.id, _dot));
      expect(initial, findsNothing, reason: 'here');
      for (final (what, does) in [('goes', quinn.go), ('comes', quinn.come), ('says the same', () => quinn.hi(has))]) {
        await _one(tester, does);
        expect(initial, findsNothing, reason: what);
      }
      await _one(tester, quinn.hi);
      expect(initial, findsOneWidget, reason: 'they have none now');
      await _one(tester, () => quinn.hi(has));
      expect(initial, findsNothing, reason: 'and have it again');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('a reply written after the thread changed under its box goes into the new one', (tester) async {
      final c = await _chat(tester, _said(4));
      final a = c.room.messages[1], b = c.room.messages[2];
      final sheet = await loadSheet(tester);
      final views = <State>{};
      for (final root in [a, b]) {
        await pumpScreen(tester, sheet, SpaceThreadView(room: c.room, root: root), AppState(), size: const Size(500, 800), platform: 'desktop');
        await settle(tester);
        views.add(tester.state(find.byType(SpaceThreadView)));
        await tester.enterText(find.byType(EditableText), 'To ${root.id}');
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('composer-send')));
        await tester.pump();
        expect(c.room.messages.last.text, 'To ${root.id}');
        expect(c.room.messages.last.thread, root.id);
        expect(find.textContaining('To ${root.id}', findRichText: true), findsOneWidget);
        await settle(tester);
      }
      expect(views, hasLength(1), reason: 'one view, given another thread');
    });
  });

  group('space23: a file on its way up', () {
    testWidgets('each step of it in an open space', (tester) async {
      final w = await _window(tester);
      final dir = Directory.systemTemp.createTempSync('perf-space2');
      addTearDown(() => dir.deleteSync(recursive: true));
      final picked = File('${dir.path}/plan.pdf')..writeAsBytesSync(List.filled(4000, 7));
      final steps = _Steps();
      final starts = await _drawn(() => _does(tester, () => w.room.sendFiles([(path: picked.path, owned: false)], steps, text: 'The plan')));
      expect(_inChat('Sending…'), findsOneWidget);
      _perf('space23', 'a file starts up: messages on the screen built', starts.of('_Message'), 'builds');
      const n = 5;
      final before = w.room.changes;
      late _Built built;
      late int voice;
      final room = await _heard(w.room, () async {
        voice = await _heard(Voice.instance, () async {
          built = await _drawn(() async {
            for (var i = 1; i <= n; i++) {
              await _does(tester, () => steps.to(i / 10));
              expect(tester.widget<GlacierProgressBar>(find.byType(GlacierProgressBar)).value, i * 10);
            }
          });
        });
      });
      String each(num x) => (x / n).toStringAsFixed(x % n == 0 ? 0 : 1);
      _perf('space23', 'one step of a file going up: messages on the screen built', each(built.of('_Message')), 'builds');
      _perf('space23', 'one step of a file going up: the file\'s own row built', each(built.of('SpaceOutgoing')), 'builds');
      _perf('space23', 'one step of a file going up: all widgets built', each(built.all), 'builds');
      _perf('space23', 'one step of a file going up: times the room told its listeners', each(room), 'tells');
      _perf('space23', 'one step of a file going up: times every message was said to have changed', each(w.room.changes - before), 'tells');
      _perf('space23', 'one step of a file going up: times the whole app\'s rail and lists were told', each(voice), 'tells');
      expect(built.of('_Message') + room + voice + w.room.changes - before, 0);
      expect(built.of('SpaceOutgoing'), n);
      expect(built.all, lessThan(60 * n));
      expect(starts.of('_Message'), 0);
      final there = find.byWidgetPredicate((x) => '${x.runtimeType}' == '_Message').evaluate().toSet();
      var again = 0;
      final going = await _drawn(() => _does(tester, () => w.room.discard(w.room.outgoing.single, steps)), where: (e) {
        if (there.contains(e)) again++;
        return true;
      });
      expect(_inChat('The plan'), findsNothing);
      _perf('space23', 'a file not sent after all: messages on the screen built', going.of('_Message'), 'builds');
      expect(again, 0, reason: 'those on the screen');
      expect(going.of('_Message'), lessThan(5), reason: 'and only what comes within reach as the list grows shorter');
    });

    for (final place in ['the chat', 'its thread', 'Dial-Up']) {
      testWidgets('how far it is, why it waits, its try again and the message it becomes are each shown at once in $place', (tester) async {
        final steps = _Steps();
        final c = await _chat(tester, _said(6), dialup: place == 'Dial-Up', uploads: steps);
        final root = place == 'its thread' ? c.room.messages.last : null;
        if (root != null) {
          HangoutChat.threadAsked.value = (seed: c.room.channel.seed, root: root.id, write: false);
          await settle(tester);
        }
        final where = root == null ? find.byType(HangoutChat) : find.byType(SpaceThreadView);
        Finder said(String words) => find.descendant(of: where, matching: find.textContaining(words, findRichText: true));
        double bar() => tester.widget<GlacierProgressBar>(find.descendant(of: where, matching: find.byType(GlacierProgressBar))).value!.toDouble();
        final dir = Directory.systemTemp.createTempSync('perf-space2');
        addTearDown(() => dir.deleteSync(recursive: true));
        final picked = File('${dir.path}/plan.pdf')..writeAsBytesSync(List.filled(4000, 7));
        await _one(tester, () => c.room.sendFiles([(path: picked.path, owned: false)], steps, text: 'The plan', thread: root?.id));
        expect(said('Sending…'), findsOneWidget);
        await _one(tester, () => steps.to(.2));
        expect(bar(), 20);
        await _one(tester, () => steps.to(.2, waiting: 'the relay is away'));
        expect(said('Waiting: the relay is away'), findsOneWidget);
        await _one(tester, () => steps.to(.7));
        expect(said('Sending…'), findsOneWidget);
        expect(bar(), 70);
        await _one(tester, () => steps.done!.completeError(FilesError(-1, 'No room there.')));
        expect(said('No room there.'), findsOneWidget);
        // What went wrong opens, and closes up again.
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.byKey(const ValueKey('space-outgoing-retry')));
        await _one(tester, () {});
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 400));
        expect(said('No room there.'), findsNothing);
        await _one(tester, () => steps.to(.9));
        expect(said('Sending…'), findsOneWidget);
        expect(bar(), 90);
        await _one(tester, () => steps.done!.complete(SpaceFile(id: 'ab' * 16, name: 'plan.pdf', size: 4000, mime: 'application/pdf', sha: '', key: NetCrypto.randomBytes(32), prefix: NetCrypto.randomBytes(8), by: c.room.me, byName: 'Me', at: 0)));
        expect(c.room.outgoing, isEmpty);
        expect(find.descendant(of: where, matching: find.byType(GlacierProgressBar)), findsNothing);
        expect(said('The plan'), findsOneWidget, reason: 'the message, in its place');
        expect(c.room.messages.last.thread, root?.id);
        await settle(tester);
      });
    }

    test('steps of another file\'s transfer', () async {
      final dir = Directory.systemTemp.createTempSync('perf-space2-files');
      final keys = KeysSigner(NetKeys.generate());
      final store = FilesStore.forTest(base: Uri.parse('http://127.0.0.1:1/files'), signer: keys, data: dir, http: _Silent.new);
      addTearDown(() => dir.deleteSync(recursive: true));
      final picked = File('${dir.path}/plan.pdf')..writeAsBytesSync(List.filled(4000, 7));
      final f = OutgoingFile(path: picked.path, name: 'plan.pdf', size: 4000, mime: 'application/pdf');
      var moved = 0;
      unawaited(store.uploadForChat(VoiceChannel.make('Lounge', owner: NetCrypto.hex(keys.publicKey)), f, byName: 'Sam', thumbMost: 4096, moved: () => moved++).then((_) {}, onError: (_) {}));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(moved, greaterThan(0), reason: 'said as it starts');
      moved = 0;
      for (var i = 0; i < 10; i++) {
        store.notifyListeners();
      }
      _perf('space23', 'ten steps of another file\'s transfer: times a message\'s own file was said to have moved', moved, 'calls');
      expect(moved, 0);
      await store.cancel(store.transfers.single);
      await Future<void>.delayed(Duration.zero);
      expect(moved, 1, reason: 'said as it stops');
    });
  });

  group('space24, space25: the thread beside its space', () {
    testWidgets('a message said outside it, and one more reply in it', (tester) async {
      final w = await _window(tester);
      final root = await _thread(tester, w, 15);
      final lines = _threadLines();
      expect(lines.length, greaterThanOrEqualTo(12), reason: 'the thread fills the aside');
      final outside = await _drawn(() => _does(tester, () => w.people[1].send('Said in the space')), where: _inThread);
      expect(_inChat('Said in the space'), findsOneWidget);
      _perf('space24', 'an open thread of 15 replies: lines of it drawn', lines.length, 'lines');
      _perf('space24', 'a message said outside an open thread of 15 replies: lines of the thread built', outside.of('SpaceLine'), 'builds');
      _perf('space24', 'a message said outside an open thread of 15 replies: the thread\'s box to write in built', outside.of('SpaceComposer'), 'builds');
      _perf('space24', 'a message said outside an open thread of 15 replies: all of the thread\'s widgets built', outside.all, 'builds');
      expect(outside.of('SpaceLine') + outside.of('SpaceComposer'), 0);

      await tester.runAsync(() async {
        for (var i = 15; i < 20; i++) {
          w.people[i % 12].send('Answer number $i', thread: root.id);
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await settle(tester);
      final was = _threadLines();
      final more = await _drawn(() => _does(tester, () => w.people[9].send('One answer more', thread: root.id)), where: _inThread);
      final now = _threadLines();
      expect(now.length, greaterThanOrEqualTo(12), reason: 'enough are on the screen to tell');
      _perf('space25', 'one more reply in an open thread of 20: lines already there made anew', _remade(was, now), 'lines');
      _perf('space25', 'one more reply in an open thread of 20: all of the thread\'s widgets built', more.all, 'builds');
      expect(_remade(was, now), 0);
      expect(more.of('SpaceLine'), 1);
      // It is followed at the foot, and read further up a thread stays where it is.
      final list = find.descendant(of: find.byType(SpaceThreadView), matching: find.byType(Scrollable)).first;
      final at = tester.state<ScrollableState>(list).position;
      expect(at.pixels, 0);
      expect(find.descendant(of: find.byType(SpaceThreadView), matching: find.textContaining('One answer more', findRichText: true)), findsOneWidget);
      at.jumpTo(at.maxScrollExtent);
      await settle(tester);
      expect(at.pixels, greaterThan(300), reason: 'well away from its foot');
      final read = find.descendant(of: find.byType(SpaceThreadView), matching: find.textContaining('Answer number 2', findRichText: true));
      final top = tester.getTopLeft(read).dy, there = _threadLines();
      await _does(tester, () => w.people[4].send('And another', thread: root.id));
      expect(w.room.threadOf(root.id), hasLength(22));
      expect(tester.getTopLeft(read).dy, closeTo(top, .5));
      expect(_remade(there, _threadLines()), 0);
    });

    testWidgets('one more reply in another network\'s thread', (tester) async {
      ListPhone([]).install();
      final network = _Slack();
      Inbox.instance = Inbox.of([network]);
      addTearDown(() {
        Inbox.instance = null;
        network.dispose();
      });
      await pumpScreen(tester, await loadSheet(tester), InboxThreadScreen(network: network, chatId: 'office', root: network.root, chat: 'Office'), AppState(), size: const Size(730, 970));
      await settle(tester);
      Map<Object?, Element> lines() => {for (final e in find.byType(InboxLine).evaluate()) (e.widget as InboxLine).message.id: e};
      final was = lines();
      expect(was, hasLength(6));
      network.arrive();
      await settle(tester);
      expect(find.text('Reply 5'), findsOneWidget);
      _perf('space25', 'one more reply in another network\'s thread of five: lines already there made anew', _remade(was, lines()), 'lines');
      expect(_remade(was, lines()), 0);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('one more message in Dial-Up\'s transcript', (tester) async {
      final c = await _chat(tester, _said(40), dialup: true);
      Map<Object?, Element> lines() => {for (final e in find.byType(ShownWords).evaluate()) e.widget.key: e};
      final was = lines();
      expect(was.length, greaterThan(20), reason: 'a transcript full of lines');
      await _does(tester, () => c.peer.send('One line more'));
      expect(find.textContaining('One line more', findRichText: true), findsWidgets);
      _perf('space25', 'one more message in Dial-Up\'s transcript of 40: lines already there made anew', _remade(was, lines()), 'lines');
      expect(_remade(was, lines()), 0);
    });
  });

  group('space26: the names of who reacted', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('perf-space2-history');
      SpaceHistory.instance.dirForTest = dir;
    });
    tearDown(() {
      SpaceHistory.instance.dirForTest = null;
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    testWidgets('forty who never wrote here react to one message of 5,000', (tester) async {
      final c = await _chat(tester, _said(5000));
      expect(c.room.messages, hasLength(5000));
      final last = c.room.messages.last;
      final forty = [for (var i = 0; i < 40; i++) _Guest(c.hub, c.room, 'Guest $i')];
      await _does(tester, () {
        for (final g in forty) {
          g.react(last, '🎉');
        }
      });
      expect(c.room.reactionsOn(last).single.count, 40);
      spaceNameVisits = 0;
      await _does(tester, () => c.room.updateChannel(c.room.channel));
      _perf('space26', 'the message with 40 reactions drawn once: held messages gone through for their names', spaceNameVisits, 'messages');
      expect(spaceNameVisits, 0);
      spaceNameVisits = 0;
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.descendant(of: find.byKey(ValueKey('reactions-${last.id}')), matching: find.text('🎉'))));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 550));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const ValueKey('reaction-who')), findsOneWidget);
      _perf('space26', 'the names shown as its 40 reactions are rested on: held messages gone through', spaceNameVisits, 'messages');
      // The names of those who gave it in the order they did, and whoever gives it while the card is open: you first.
      String card() => tester.widget<Text>(find.descendant(of: find.byKey(const ValueKey('reaction-who')), matching: find.byType(Text)).last).data!;
      final names = [for (final id in c.room.reactionsOn(last).single.who) spaceNameOf(c.room, id)];
      expect(card(), [...names.take(12), '+28'].join(', '));
      await tester.runAsync(() async {
        c.room.react(last, '🎉');
        await Future<void>.delayed(const Duration(milliseconds: 40));
      });
      await tester.pump();
      expect(card(), ['You', ...names.take(11), '+29'].join(', '));
    });
  });
}
