import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/chat/mentions.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/files/files_model.dart' show SpaceFile;
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:uplink_crypto/crypto.dart' show NetKeys, NetCrypto;
import 'package:ghost_messaging/net/hub_carrier.dart' show RoomEvent, KeysSigner;
import 'package:ghost_messaging/topics/chat_map_data.dart';
import 'package:ghost_messaging/ui/chat/chat_rail.dart';
import 'package:ghost_messaging/ui/chat/chat_rows.dart' show ChatListView;
import 'package:ghost_messaging/ui/common/common.dart' show GhostPage;
import 'package:ghost_messaging/ui/chat/day_chapter.dart' show DayOver, DayTalk;
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/files/chat_uploads.dart' show ChatUploads, OutgoingFile;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/space_history.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/list_harness.dart' show settle;
import '../support/space_call_harness.dart';

/// What a circle space's chat costs as it is used (performance audit 6, batch "circlechat"): the rows, places and
/// map marks made again for a notify that changed no message (circles4, rail2), "@" looking every member up through
/// every message (circles3), and a history lot looked up one entry at a time (circles8). Each number is printed as
/// `PERF|<finding>|<what>|<number>|<unit>`.
///
///   flutter test --no-pub test/circles/perf_audit6_circlechat_test.dart

/// A relay of one process: what one says, everyone else in the room hears (test/voice/perf_rooms_test.dart).
class _Hub {
  final Map<String, Map<String, _Route>> rooms = {};
}

class _Route implements VoiceRoute {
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

class _Port extends Fake implements BuddiesPort {}

/// The friends list, counting each time someone goes through it: for one id ([byId]: what "is this writer blocked" and
/// a name asked of Voice each cost), or for everyone blocked.
class _Friends extends Buddies {
  _Friends(int n) : super(_Port()) {
    all = [for (var i = 0; i < n; i++) Buddy(username: 'friend$i', id: 'friend-${'$i'.padLeft(4, '0')}', key: 'k', name: 'Friend $i')];
  }
  int walks = 0;
  @override
  List<Buddy> get all {
    walks++;
    return super.all;
  }

  @override
  set all(List<Buddy> friends) => super.all = friends;
}

/// Files that are always still on their way up.
class _Uploads implements ChatUploads {
  @override
  Future<SpaceFile> uploadForChat(VoiceChannel c, OutgoingFile f, {required String byName, required int thumbMost, required void Function() moved}) => Completer<SpaceFile>().future;
  @override
  void drop(OutgoingFile f) {}
}

/// Twelve people who are nobody's friends, by the ids they write under.
String _writer(int i) => 'writer${'${i % 12}'.padLeft(2, '0')}'.padRight(32, 'e');

/// [n] messages a minute apart, the newest a minute ago, written in turn by the twelve.
List<HangoutMessage> _said(int n, {String Function(int i)? from, String Function(int i)? name}) {
  final end = DateTime.now().millisecondsSinceEpoch - 60000;
  return [
    for (var i = 0; i < n; i++)
      HangoutMessage(
        id: 'm${'$i'.padLeft(6, '0')}',
        from: from?.call(i) ?? _writer(i),
        name: name?.call(i) ?? 'Writer ${i % 12}',
        text: 'Message number $i',
        at: end - (n - i) * 60000,
      ),
  ];
}

void _perf(String finding, String what, Object number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

/// A mark, as far as the map can tell two apart (lib/ui/chat/chat_rail.dart, _same, with the name and attachment).
(String, int, String, bool, String, String, String, bool, bool) _fields(RailMark m) => (m.id, m.at, m.who, m.mine, m.name, m.text, m.attachment, m.quiet, m.summarize);

/// What the counters read when [during] is over, all of them started at nothing.
Future<({int marks, int walks, int passes})> _counted(_Friends friends, Future<void> Function() during) async {
  ChatMapData.spaceCalls = 0;
  HangoutChat.rowPasses = 0;
  friends.walks = 0;
  await during();
  return (marks: ChatMapData.spaceCalls, walks: friends.walks, passes: HangoutChat.rowPasses);
}

double _median(List<int> micros) {
  final s = [...micros]..sort();
  return s[s.length ~/ 2] / 1000;
}

/// Who "@" offers, as the composer made the list before audit 6 (lib/ui/calls/hangout_screen.dart, _mentionable): a name
/// asked for each person by [spaceNameOf]. What the composer offers now must be this, in this order.
List<(String, String, String?, bool, int, Object?)> _offeredBefore(HangoutRoom room) {
  final last = <String, int>{};
  for (final m in room.messages) {
    last[m.from] = m.at;
  }
  final ids = <String>{...spacePeopleByRole(room).values.expand((l) => l), ...last.keys, ...spaceCircleMembers(room)}
    ..remove(room.me)
    ..removeWhere((id) => id.isEmpty || room.roster.banned.contains(id));
  final people = <MentionPerson>[];
  final byUser = <String, int>{};
  for (final id in ids) {
    final user = room.present[id]?.username ?? room.usernames[id];
    if (user != null && user.isNotEmpty && user == room.username) continue;
    final p = MentionPerson(id: id, name: spaceNameOf(room, id), username: user, here: room.present.containsKey(id), last: last[id] ?? 0, role: room.roster.roleOf(id));
    final had = user == null || user.isEmpty ? null : byUser[user];
    if (had == null) {
      if (user != null && user.isNotEmpty) byUser[user] = people.length;
      people.add(p);
    } else if ((p.here && !people[had].here) || (p.here == people[had].here && p.last > people[had].last)) {
      people[had] = p;
    }
  }
  return [for (final p in people) _person(p)];
}

(String, String, String?, bool, int, Object?) _person(MentionPerson p) => (p.id, p.name, p.username, p.here, p.last, p.role);

Future<void> _type(WidgetTester tester, String words) async {
  await tester.showKeyboard(find.byType(EditableText));
  tester.testTextInput.updateEditingValue(TextEditingValue(text: words, selection: TextSelection.collapsed(offset: words.length)));
  await tester.pump();
}

/// [what] done by someone else, and the frames after it.
Future<void> _does(WidgetTester tester, FutureOr<void> Function() what) async {
  await tester.runAsync(() async {
    await what();
    await Future<void>.delayed(const Duration(milliseconds: 80));
  });
  await settle(tester);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // A device that keeps a month of a space (HangoutRoom.keepMost), as the phone and the computer do.
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('perf-circlechat');
    SpaceHistory.instance.dirForTest = dir;
  });
  tearDown(() {
    SpaceHistory.instance.dirForTest = null;
    Buddies.instance = null;
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  group('circles4, rail2: the chat\'s rows and map marks', () {
    /// A space's chat open on [n] messages by twelve people, with [friends] friends who are none of them, and someone
    /// else ready to come into the room. [space], [as]: the space, and who this device is in it, for one of a circle's.
    /// [shown]: whose chat is on the page.
    Future<({HangoutRoom room, HangoutRoom peer, _Friends friends, ValueNotifier<HangoutRoom> shown, _Hub hub, List<RailMark> Function() marks})> open(WidgetTester tester, {int n = 2000, int friends = 200, List<HangoutMessage>? messages, VoiceChannel? space, NetKeys? as}) async {
      final h = await SpaceHarness.load(tester);
      final list = _Friends(friends);
      Buddies.instance = list;
      final hub = _Hub();
      final keys = as ?? NetKeys.generate(), owner = NetKeys.generate(), other = NetKeys.generate();
      final channel = space ?? VoiceChannel(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), name: 'general', owner: NetCrypto.hex(owner.public), kind: SpaceKind.text);
      final store = MemoryHangoutStore();
      store.keepRoster(channel.chatRoom, Roster.first(channel.owner));
      store.keepMessages(channel.chatRoom, messages ?? _said(n));
      final room = HangoutRoom(channel: channel, route: _Route(hub, keys.id), name: 'Me', signer: KeysSigner(keys), store: store);
      final peer = HangoutRoom(channel: channel, route: _Route(hub, other.id), name: 'Riley', signer: KeysSigner(other), store: MemoryHangoutStore());
      addTearDown(() async {
        await peer.close();
        await room.close();
      });
      await tester.runAsync(room.open);
      final shown = ValueNotifier(room);
      addTearDown(shown.dispose);
      await h.shoot(tester, GhostPage(title: '# general', body: ValueListenableBuilder(valueListenable: shown, builder: (_, r, _) => HangoutChat(room: r))), 'perf-circlechat', size: SpaceHarness.computer);
      await settle(tester);
      expect(find.byType(ChatRail), findsOneWidget);
      return (room: room, peer: peer, friends: list, shown: shown, hub: hub, marks: () => tester.widget<ChatRail>(find.byType(ChatRail)).marks);
    }

    /// The lines the map draws, as its painter has them.
    List<RailTick> ticks(WidgetTester tester) => tester
        .widgetList<CustomPaint>(find.descendant(of: find.byType(ChatRail), matching: find.byType(CustomPaint)))
        .map((p) => p.painter)
        .whereType<RailPainter>()
        .single
        .ticks;

    /// The list finds each message's row where it is now: as its mark stands in the map, under [going] messages still
    /// going up. (A row found in another place is made afresh, and loses what it held.)
    void placed(WidgetTester tester, {int going = 0}) {
      final list = tester.widget<ChatListView>(find.byType(ChatListView)).childrenDelegate;
      final marks = tester.widget<ChatRail>(find.byType(ChatRail)).marks;
      expect([
        for (final m in marks)
          if (m.id.isNotEmpty) list.findIndexByKey(ValueKey('row-${m.id}')),
      ], [
        for (final (i, m) in marks.indexed)
          if (m.id.isNotEmpty) going + i,
      ]);
    }

    /// A circle of this person's own, signed, with a General space and another.
    Future<({Circle circle, NetKeys keys, VoiceChannel general, VoiceChannel reads})> owned(WidgetTester tester) async {
      final keys = NetKeys.generate(), owner = NetCrypto.hex(keys.public);
      final spaces = [
        CircleSpace(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), name: 'General', kind: SpaceKind.text),
        CircleSpace(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), name: 'Reads', kind: SpaceKind.text, order: 1),
      ];
      final said = (await tester.runAsync(() => CircleManifest(owner: owner, version: 1, name: 'Night Owls', spaces: spaces).signedBy(keys.id, keys.public, (b) async => NetCrypto.sign(keys, b))))!;
      final circles = Circles.instance;
      circles.signerOverride = KeysSigner(keys);
      addTearDown(() async {
        circles.signerOverride = null;
        await circles.clear();
      });
      final c = circles.join(Circle(seed: 'c' * 64, owner: owner, mine: true, manifest: said));
      return (circle: c, keys: keys, general: c.channelOf(spaces.first), reads: c.channelOf(spaces.last));
    }

    testWidgets('someone coming in makes no mark again; a message makes them once', (tester) async {
      final w = await open(tester);
      final before = w.marks();
      expect(before, hasLength(2000));
      expect(before.first.text, 'Message number 1999', reason: 'newest first, as the list runs');
      // The map open, as someone finding their way in the chat has it.
      await tester.tap(find.byKey(const ValueKey('chat-map-toggle')));
      await settle(tester);
      final lines = ticks(tester);
      placed(tester);

      // (a) Someone else comes into the room: who is here changed, no message did.
      ChatMapData.spaceCalls = 0;
      HangoutChat.rowPasses = 0;
      w.friends.walks = 0;
      await _does(tester, w.peer.open);
      expect(w.room.present.keys, contains(w.peer.me));
      expect(w.room.messages, hasLength(2000));
      final sameList = identical(w.marks(), before);
      _perf('circles4', 'map marks made again when someone comes into a space of 2,000 messages', ChatMapData.spaceCalls, 'marks');
      _perf('circles4', 'walks of the 200-friend list when someone comes into a space of 2,000 messages', w.friends.walks, 'walks');
      _perf('circles4', 'times the chat went through all it holds for its rows and where each is, when someone comes into a space of 2,000 messages', HangoutChat.rowPasses, 'passes');
      _perf('rail2', 'the map is handed the list of marks it already has when someone comes in (1 yes, 0 no)', sameList ? 1 : 0, 'yes/no');
      expect([for (final m in w.marks()) _fields(m)], [for (final m in before) _fields(m)], reason: 'the same marks, whichever list holds them');
      expect(ticks(tester), same(lines), reason: 'the map\'s lines are not laid out again');
      placed(tester);
      // Before audit 6: 2,000 marks, 2,014 walks of the friends, 2 passes and a list of its own.
      expect(ChatMapData.spaceCalls, 0, reason: 'no message changed: no mark is made again');
      expect(HangoutChat.rowPasses, 0, reason: 'nor the rows, nor where each is');
      expect(w.friends.walks, lessThan(100), reason: 'no writer is looked up among the friends for the map');
      expect(w.marks(), same(before), reason: 'the map is handed the list it has, and sees so at once');

      // (b) They say something: one message more.
      ChatMapData.spaceCalls = 0;
      w.friends.walks = 0;
      await _does(tester, () => w.peer.send('Hello from Riley'));
      expect(w.room.messages, hasLength(2001));
      final after = w.marks();
      expect(after, hasLength(2001));
      expect(after.first.text, 'Hello from Riley');
      expect(after.first.name, 'Riley');
      expect([for (final m in after.skip(1)) _fields(m)], [for (final m in before) _fields(m)]);
      _perf('circles4', 'map marks made when one message comes to a space of 2,000', ChatMapData.spaceCalls, 'marks');
      _perf('circles4', 'walks of the 200-friend list when one message comes to a space of 2,000', w.friends.walks, 'walks');
      placed(tester);
      // Before audit 6: 2,001 marks too, but 2,015 walks of the friends.
      expect(ChatMapData.spaceCalls, 2001, reason: 'made once for the message that came, and not again for what its coming set off');
      expect(w.friends.walks, lessThan(100), reason: 'who is blocked is read off the friends once for all of them');

      // (c) They put ten reactions on it, one after another.
      const ten = ['👍', '❤️', '😂', '🎉', '🔥', '👀', '🙏', '💯', '✅', '🚀'];
      final reacted = await _counted(w.friends, () async {
        for (final e in ten) {
          await _does(tester, () => w.peer.react(w.peer.messages.last, e));
        }
      });
      expect([for (final r in w.room.reactionsOn(w.room.messages.last)) r.emoji], unorderedEquals(ten));
      _perf('rail2', 'map marks made again for ten reactions, one after another, in a space of 2,001 messages', reacted.marks, 'marks');
      _perf('rail2', 'walks of the 200-friend list for ten reactions, one after another, in a space of 2,001 messages', reacted.walks, 'walks');
      expect([for (final m in w.marks()) _fields(m)], [for (final m in after) _fields(m)]);
      // Before audit 6: 20,010 marks and 20,137 walks of the friends.
      expect([reacted.marks, reacted.passes], [0, 0]);
      expect(reacted.walks, lessThan(400));
      expect(w.marks(), same(after));

      // (d) The circles' own news, nothing to do with this space: another circle joined.
      addTearDown(Circles.instance.clear);
      final news = await _counted(w.friends, () => _does(tester, () => Circles.instance.join(Circle(seed: 'e' * 64, owner: '', manifest: CircleManifest(owner: '', version: 1, name: 'Book Club')))));
      _perf('circles4', 'map marks made again when another circle is joined, in a space of 2,001 messages', news.marks, 'marks');
      expect([news.marks, news.passes], [0, 0], reason: 'before audit 6: 2,001 marks');
      expect(w.marks(), same(after));
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('a circle\'s General chat, with a line for each newcomer among its messages', (tester) async {
      final c = await owned(tester);
      expect(c.circle.manifest.greetSpace, c.general.seed, reason: 'where nothing is chosen, General greets');
      final w = await open(tester, space: c.general, as: c.keys);
      final before = w.marks();
      expect(before, hasLength(2000));
      final came = await _counted(w.friends, () => _does(tester, w.peer.open));
      expect(w.room.present.keys, contains(w.peer.me));
      _perf('circles4', 'map marks made again when someone comes into a circle\'s General chat of 2,000 messages', came.marks, 'marks');
      _perf('circles4', 'times the chat went through all it holds for its rows and where each is, when someone comes into a circle\'s General chat of 2,000 messages', came.passes, 'passes');
      _perf('rail2', 'the map is handed the list of marks it already has when someone comes into a circle\'s General chat (1 yes, 0 no)', identical(w.marks(), before) ? 1 : 0, 'yes/no');
      expect([came.marks, came.passes], [0, 0], reason: 'before audit 6: 2,000 marks and 2 passes');
      expect(w.marks(), same(before));

      // Someone new to the circle: a line for them under the newest message, with its place on the map.
      Finder greeting(String name) => find.text('$name just joined. Say hello!');
      await _does(tester, () => Circles.instance.heardJoined(c.circle, 'casey'.padRight(32, 'f'), 'Casey', DateTime.now().millisecondsSinceEpoch + 1000));
      expect(greeting('Casey'), findsOneWidget);
      final greeted = w.marks();
      expect(greeted, hasLength(2001));
      expect([greeted.first.quiet, greeted.first.id], [true, '']);
      expect([for (final m in greeted.skip(1)) _fields(m)], [for (final m in before) _fields(m)]);
      placed(tester);
      final again = await _counted(w.friends, () => _does(tester, () => w.peer.send('Welcome!')));
      expect(w.marks(), hasLength(2002));
      _perf('circles4', 'map marks made when one message comes to a circle\'s General chat of 2,000 messages', again.marks, 'marks');
      _perf('circles4', 'walks of the 200-friend list when one message comes to a circle\'s General chat of 2,000 messages', again.walks, 'walks');
      expect(again.marks, 2001);
      expect(again.walks, lessThan(100), reason: 'before audit 6: 2,014 walks');
      // A reaction, with a newcomer's line there.
      final lined = w.marks();
      final reacted = await _counted(w.friends, () => _does(tester, () => w.peer.react(w.peer.messages.last, '👋')));
      expect([for (final r in w.room.reactionsOn(w.room.messages.last)) r.emoji], ['👋']);
      _perf('rail2', 'map marks made again for a reaction in a circle\'s General chat of 2,001 messages and a newcomer\'s line', reacted.marks, 'marks');
      _perf('rail2', 'times the chat went through all it holds for a reaction in a circle\'s General chat of 2,001 messages and a newcomer\'s line', reacted.passes, 'passes');
      expect([reacted.marks, reacted.passes], [0, 0], reason: 'the line there is the one there was: before audit 6, 2,001 marks and 2 passes');
      expect(w.marks(), same(lined));
      // Another, and theirs too, in order of when each came.
      await _does(tester, () => Circles.instance.heardJoined(c.circle, 'jordan'.padRight(32, 'f'), 'Jordan', DateTime.now().millisecondsSinceEpoch + 2000));
      expect(greeting('Casey'), findsOneWidget);
      expect(greeting('Jordan'), findsOneWidget);
      expect(tester.getTopLeft(greeting('Jordan')).dy, greaterThan(tester.getTopLeft(greeting('Casey')).dy));
      expect(w.marks(), hasLength(2003));
      placed(tester);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('what a circle makes of the space is shown as it changes: its greetings, its welcome, its system lines', (tester) async {
      final c = await owned(tester);
      final circles = Circles.instance;
      final w = await open(tester, n: 3, friends: 2, space: c.general, as: c.keys);
      await _does(tester, () => circles.heardJoined(c.circle, 'casey'.padRight(32, 'f'), 'Casey', DateTime.now().millisecondsSinceEpoch + 1000));
      final greeting = find.text('Casey just joined. Say hello!'), card = find.byKey(const ValueKey('circle-welcome-card')), line = find.text('Casey joined the circle');
      /// What the chat shows of the circle's: a greeting, the welcome card, a system line; and the messages always.
      void shows({int greetings = 0, int cards = 0, int lines = 0}) {
        expect([greeting.evaluate().length, card.evaluate().length, line.evaluate().length], [greetings, cards, lines]);
        for (var i = 0; i < 3; i++) {
          expect(find.textContaining('Message number $i', findRichText: true), findsOneWidget);
        }
        expect(w.marks(), hasLength(3 + greetings + lines));
        placed(tester);
      }

      Future<void> change(Future<bool> Function(Circle c) what) async {
        expect(await tester.runAsync(() => what(circles.bySeed(c.circle.seed)!)), isTrue);
        await settle(tester);
      }

      shows(greetings: 1);
      await change((x) => circles.setGreetSpace(x, null));
      shows();
      await change((x) => circles.setWelcome(x, text: 'Hello, {name}', space: c.general.seed));
      shows(cards: 1);
      await change((x) => circles.setSystemSpace(x, c.general.seed));
      shows(cards: 1, lines: 1);
      await change((x) => circles.setWelcome(x, text: 'Hello, {name}', space: null));
      shows(lines: 1);
      await change((x) => circles.setSystemSpace(x, null));
      shows();
      await change((x) => circles.setGreetSpace(x, c.general.seed));
      shows(greetings: 1);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('a message more in the day draws the day again, and not the message it stands over', (tester) async {
      final at = DateTime.now().millisecondsSinceEpoch;
      final w = await open(tester, friends: 2, messages: [for (final (i, m) in _said(6).indexed) HangoutMessage(id: m.id, from: m.from, name: m.name, text: m.text, at: at - (6 - i) * 100)]);
      DayTalk talk() => tester.widget<DayOver>(find.byType(DayOver)).talk!;
      // Someone's first words are told to every row, for their name.
      await _does(tester, w.peer.open);
      await _does(tester, () => w.peer.send('First words'));
      expect(talk().count, 7);
      final drawn = <String>[];
      debugOnRebuildDirtyWidget = (e, _) {
        // A message's row, whose class is the chat's own.
        if ('${e.widget.runtimeType}' == '_Message') drawn.add((e.widget as dynamic).message.id as String);
      };
      try {
        await _does(tester, () => w.peer.send('One more'));
      } finally {
        debugOnRebuildDirtyWidget = null;
      }
      expect(talk().count, 8);
      expect(drawn.toSet(), {w.room.messages.last.id}, reason: 'the new one alone');
    });

    testWidgets('messages of one moment stand as the room has them once the space greets nobody', (tester) async {
      final c = await owned(tester);
      final at = DateTime.now().millisecondsSinceEpoch - 60000;
      final w = await open(tester, friends: 2, space: c.general, as: c.keys, messages: [for (final m in _said(60)) HangoutMessage(id: m.id, from: m.from, name: m.name, text: m.text, at: at)]);
      final own = [for (final m in w.room.timeline.reversed) m.id];
      // While it greets, a chat is put in order of time, which these have in common: some have changed places.
      expect([for (final m in w.marks()) m.id], allOf(unorderedEquals(own), isNot(own)));
      placed(tester);
      expect(await tester.runAsync(() => Circles.instance.setGreetSpace(c.circle, null)), isTrue);
      await settle(tester);
      expect([for (final m in w.marks()) m.id], own);
      placed(tester);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('an edit, a deletion and a message come late are each shown, marked and found where they are', (tester) async {
      final w = await open(tester, n: 60, friends: 5);
      Finder words(String s) => find.descendant(of: find.byType(ChatListView), matching: find.textContaining(s, findRichText: true));
      await _does(tester, w.peer.open);
      await _does(tester, () => w.peer.send('First words'));
      expect([w.marks().length, w.marks().first.text], [61, 'First words']);
      await _does(tester, () => w.peer.edit(w.peer.messages.last, 'Put right'));
      expect([w.marks().length, w.marks().first.text], [61, 'Put right']);
      expect(words('First words'), findsNothing);
      expect(words('Put right'), findsOneWidget);
      placed(tester);
      // Written before the last few, and heard only now.
      final at = w.room.messages[58].at + 1;
      await _does(tester, () => _Route(w.hub, w.peer.me).send(w.room.channel.chatRoom, NetCrypto.seal(w.room.channel.key, utf8.encode(jsonEncode({'t': 'msg', ...HangoutMessage(id: 'late', from: w.peer.me, name: 'Riley', text: 'Come late', at: at).toStored()})))));
      expect([for (final m in w.marks().take(4)) m.text], ['Put right', 'Message number 59', 'Come late', 'Message number 58']);
      expect(words('Come late'), findsOneWidget);
      placed(tester);
      await _does(tester, () => w.peer.delete(w.peer.messages.last));
      expect([w.marks().length, w.marks().first.text], [61, 'Message number 59']);
      expect(words('Put right'), findsNothing);
      placed(tester);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('a message of one\'s own on its way up moves every row, and each is still found', (tester) async {
      final w = await open(tester, n: 60, friends: 5);
      final row = find.byKey(const ValueKey('row-m000059'));
      final was = tester.element(row), marks = [for (final m in w.marks()) _fields(m)];
      final file = File('${dir.path}/notes.txt')..writeAsStringSync('Notes');
      final uploads = _Uploads();
      final o = w.room.sendFiles([(path: file.path, owned: false)], uploads)!;
      await settle(tester);
      expect(find.byKey(ValueKey('going-${o.id}')), findsOneWidget);
      expect(tester.element(row), same(was), reason: 'one row further up, with all it held');
      placed(tester, going: 1);
      final second = w.room.sendFiles([(path: file.path, owned: false)], uploads)!;
      await settle(tester);
      expect(tester.element(row), same(was));
      placed(tester, going: 2);
      w.room.discard(o, uploads);
      await settle(tester);
      placed(tester, going: 1);
      w.room.discard(second, uploads);
      await settle(tester);
      expect(find.byKey(ValueKey('going-${o.id}')), findsNothing);
      expect(tester.element(row), same(was));
      placed(tester);
      expect([for (final m in w.marks()) _fields(m)], marks);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('the chat moved to another space shows that one\'s messages, and its own again when it comes back', (tester) async {
      final w = await open(tester, n: 60, friends: 5);
      final State chat = tester.state(find.byType(HangoutChat));
      final channel = VoiceChannel(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), name: 'reads', owner: w.room.channel.owner, kind: SpaceKind.text);
      final store = MemoryHangoutStore();
      store.keepRoster(channel.chatRoom, Roster.first(channel.owner));
      final other = _said(60, from: (i) => _writer(i + 1));
      store.keepMessages(channel.chatRoom, [for (final m in other) HangoutMessage(id: 'r-${m.id}', from: m.from, name: m.name, text: 'Read ${m.text}', at: m.at)]);
      final keys = NetKeys.generate();
      final reads = HangoutRoom(channel: channel, route: _Route(_Hub(), keys.id), name: 'Me', signer: KeysSigner(keys), store: store);
      addTearDown(reads.close);
      await tester.runAsync(reads.open);
      final own = [for (final m in w.marks()) _fields(m)];
      Finder words(String s) => find.descendant(of: find.byType(ChatListView), matching: find.textContaining(s, findRichText: true));
      w.shown.value = reads;
      await settle(tester);
      expect(tester.state(find.byType(HangoutChat)), same(chat), reason: 'the page stays: what it kept was the other space\'s');
      expect([for (final m in w.marks()) (m.id, m.who)], [for (final m in other.reversed) ('r-${m.id}', m.from)]);
      expect(words('Read Message number 59'), findsOneWidget);
      placed(tester);
      w.shown.value = w.room;
      await settle(tester);
      expect(tester.state(find.byType(HangoutChat)), same(chat));
      expect([for (final m in w.marks()) _fields(m)], own);
      expect(words('Read Message number 59'), findsNothing);
      expect(words('Message number 59'), findsOneWidget);
      placed(tester);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('a writer blocked or unblocked while the chat is open is told to the map at the room\'s next change', (tester) async {
      final w = await open(tester, n: 60, friends: 20);
      final writer = _writer(3);
      bool summarized() => w.marks().where((m) => m.who == writer).every((m) => m.summarize);
      bool unsummarized() => w.marks().where((m) => m.who == writer).every((m) => !m.summarize);
      expect(w.marks().where((m) => m.who == writer), hasLength(5));
      expect(summarized(), isTrue);
      final friends = w.friends.all;
      w.friends.all = [...friends, Buddy(username: 'blocked', id: writer, key: 'k', state: 'blocked')];
      await _does(tester, w.peer.open);
      expect(unsummarized(), isTrue, reason: 'blocked: their words are kept out of summaries');
      expect(w.marks().where((m) => m.who != writer).every((m) => m.summarize), isTrue);
      w.friends.all = friends;
      await _does(tester, () => w.peer.send('Still here'));
      expect(summarized(), isTrue, reason: 'unblocked again');
      // Twice under one id, the first entry is the one that counts (Buddies.byId).
      w.friends.all = [Buddy(username: 'first', id: writer, key: 'k'), ...friends, Buddy(username: 'second', id: writer, key: 'k', state: 'blocked')];
      await _does(tester, () => w.peer.send('And again'));
      expect(summarized(), isTrue, reason: 'the first entry under an id decides');
      w.friends.all = [Buddy(username: 'first', id: writer, key: 'k', state: 'blocked'), ...friends, Buddy(username: 'second', id: writer, key: 'k')];
      await _does(tester, () => w.peer.send('Once more'));
      expect(unsummarized(), isTrue);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('a message with no name on it takes the name its writer has now', (tester) async {
      final nameless = _writer(5);
      final w = await open(tester, friends: 20, messages: _said(60, name: (i) => i % 12 == 5 ? '' : 'Writer ${i % 12}'));
      Iterable<String> names() => w.marks().where((m) => m.who == nameless).map((m) => m.name).toSet();
      expect(names(), {'Someone'});
      w.friends.all = [...w.friends.all, Buddy(username: 'casey', id: nameless, key: 'k', name: 'Casey Park')];
      await _does(tester, w.peer.open);
      expect(names(), {'Casey Park'}, reason: 'a friend now: the map names them at the room\'s next change');
      expect(w.marks().where((m) => m.who != nameless).map((m) => m.name).toSet(), isNot(contains('Casey Park')));
      w.friends.all = [for (final b in w.friends.all) if (b.id == nameless) Buddy(username: 'casey', id: nameless, key: 'k', name: 'Casey Lane') else b];
      await _does(tester, () => w.peer.send('Hello'));
      expect(names(), {'Casey Lane'});
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('one message of 2,000 with no name on it, and someone comes in', (tester) async {
      final w = await open(tester, messages: _said(2000, name: (i) => i == 1990 ? '' : 'Writer ${i % 12}'));
      final before = w.marks();
      expect(before[9].name, 'Someone');
      final came = await _counted(w.friends, () => _does(tester, w.peer.open));
      expect(w.room.present.keys, contains(w.peer.me));
      _perf('circles4', 'map marks made again when someone comes into a space of 2,000 messages, one of them with no name on it', came.marks, 'marks');
      expect([came.marks, came.passes], [0, 0], reason: 'whoever wrote it goes by what they did: before audit 6, 2,000 marks');
      expect(w.marks(), same(before));
      await tester.pump(const Duration(seconds: 1));
    });

    test('marks for 5,000 messages by people who are no friends, 200 friends (a noisy timing)', () {
      final friends = _Friends(200);
      Buddies.instance = friends;
      final messages = _said(5000);
      const me = 'me';
      final each = <int>[];
      late List<RailMark> marks;
      for (var run = 0; run < 31; run++) {
        final clock = Stopwatch()..start();
        marks = [for (final m in messages) ChatMapData.space(m, me)];
        each.add((clock..stop()).elapsedMicroseconds);
      }
      expect(marks, hasLength(5000));
      expect(marks.every((m) => m.summarize), isTrue);
      _perf('circles4', 'making 5,000 marks with 200 friends, each writer looked up in the friends list (median of 31, noisy)', _median(each).toStringAsFixed(2), 'ms');
      // The same marks with who is blocked read off the friends once (ChatMapData.blockedIds), as the chat makes them.
      final once = <int>[];
      late List<RailMark> quick;
      for (var run = 0; run < 31; run++) {
        final clock = Stopwatch()..start();
        final blocked = ChatMapData.blockedIds();
        quick = [for (final m in messages) ChatMapData.space(m, me, blocked: blocked)];
        once.add((clock..stop()).elapsedMicroseconds);
      }
      _perf('circles4', 'making 5,000 marks with 200 friends, who is blocked read off the friends once (median of 31, noisy)', _median(once).toStringAsFixed(2), 'ms');
      expect([for (final m in quick) _fields(m)], [for (final m in marks) _fields(m)]);
      // With some of the writers blocked, and two of them kept twice: every mark the same either way.
      friends.all = [
        Buddy(username: 'kept-first', id: _writer(4), key: 'k'),
        ...friends.all,
        Buddy(username: 'blocked', id: _writer(2), key: 'k', state: 'blocked'),
        Buddy(username: 'kept-second', id: _writer(4), key: 'k', state: 'blocked'),
        Buddy(username: 'blocked-first', id: _writer(9), key: 'k', state: 'blocked'),
        Buddy(username: 'blocked-second', id: _writer(9), key: 'k'),
      ];
      friends.walks = 0;
      final slow = [for (final m in messages) ChatMapData.space(m, me)];
      expect(friends.walks, greaterThanOrEqualTo(5000));
      friends.walks = 0;
      final blocked = ChatMapData.blockedIds();
      final fast = [for (final m in messages) ChatMapData.space(m, me, blocked: blocked)];
      expect(friends.walks, 1, reason: 'the friends are gone through once, and for no message');
      expect(blocked, {_writer(2), _writer(9)});
      expect([for (final m in fast) _fields(m)], [for (final m in slow) _fields(m)]);
      expect(slow.where((m) => !m.summarize).map((m) => m.who).toSet(), {_writer(2), _writer(9)});
    });
  });

  group('circles3: "@" in a circle\'s space', () {
    testWidgets('500 members seen, 5,000 messages: who is offered, and what finding them costs', (tester) async {
      final h = await SpaceHarness.load(tester);
      final keys = NetKeys.generate();
      final owner = NetCrypto.hex(keys.public);
      final channel = VoiceChannel(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), name: 'general', owner: owner, kind: SpaceKind.text, circle: 'c' * 64);
      String member(int i) => 'member${'$i'.padLeft(4, '0')}'.padRight(32, 'a');
      // The first twenty of the circle's five hundred wrote here; the rest were only ever seen in the circle.
      final messages = _said(5000, from: (i) => member(i % 20), name: (i) => i % 20 == 7 ? '' : 'Writer ${i % 20}');
      const unknown = 'unknown0000000000000000000000000';
      const phone = 'danaphone00000000000000000000000', laptop = 'danalaptop0000000000000000000000';
      final store = MemoryHangoutStore();
      store.keepRoster(channel.chatRoom, Roster.first(channel.owner).next(assigned: {unknown: Role.moderator}));
      store.keepMessages(channel.chatRoom, [
        ...messages,
        // One person on two installs: the laptop wrote last.
        HangoutMessage(id: 'dana-1', from: phone, name: 'Dana', text: 'From my phone', at: messages.last.at + 1),
        HangoutMessage(id: 'dana-2', from: laptop, name: 'Dana', text: 'From my laptop', at: messages.last.at + 2),
      ]);
      final room = HangoutRoom(channel: channel, route: _Route(_Hub(), keys.id), name: 'Me', signer: KeysSigner(keys), store: store);
      final circles = Circles.instance;
      circles.signerOverride = KeysSigner(keys);
      addTearDown(() async {
        circles.signerOverride = null;
        await room.close();
        await circles.clear();
      });
      final c = Circle(seed: channel.circle!, owner: owner, mine: true, manifest: CircleManifest(owner: owner, version: 1, name: 'Night Owls', spaces: [CircleSpace(seed: channel.seed, name: 'General', kind: SpaceKind.text)]));
      circles.join(c);
      circles.noteSeen(c, {
        for (var i = 0; i < 500; i++) member(i): i % 9 == 0 ? '@amember$i' : (i % 50 == 49 ? '' : 'Avery Member $i'),
      });
      await tester.runAsync(room.open);
      // Here now, under a name of their own: one who wrote, and one only seen.
      room.present[member(3)] = HangoutPerson(member(3), name: 'Avery Here');
      room.present[member(300)] = HangoutPerson(member(300), name: 'Ash Here Too', username: 'ash');
      room.usernames[phone] = 'dana';
      room.usernames[laptop] = 'dana';
      await h.shoot(tester, GhostPage(title: '# general', body: HangoutChat(room: room)), 'perf-circlechat-mentions', size: SpaceHarness.computer);
      await settle(tester);
      expect(circles.circleOf(room.channel), isNotNull);
      final composer = tester.state<SpaceComposerState>(find.byType(SpaceComposer));

      final was = _offeredBefore(room);
      Circles.seenInCalls = 0;
      spaceNameVisits = 0;
      final clock = Stopwatch()..start();
      final now = [for (final p in composer.mentionableForTest) _person(p)];
      clock.stop();
      _perf('circles3', 'maps of everyone seen in the circle made to list who "@" offers (500 seen, 5,000 messages)', Circles.seenInCalls, 'maps');
      _perf('circles3', 'messages looked at for names to list who "@" offers (500 seen, 5,000 messages)', spaceNameVisits, 'messages');
      _perf('circles3', 'listing who "@" offers, once (noisy)', (clock.elapsedMicroseconds / 1000).toStringAsFixed(2), 'ms');
      expect(now, was, reason: 'the same people, names and order as each name asked for by itself');
      // Before audit 6: 482 maps and 2,406,181 messages.
      expect(Circles.seenInCalls, 1, reason: 'everyone seen in the circle is read once for the whole list');
      expect(spaceNameVisits, room.messages.length, reason: 'each writer\'s name is read in the one pass that dates them, and nobody\'s searched for');
      expect(now, hasLength(502), reason: 'the five hundred, the one with a role nobody has seen, and Dana once');
      Object? of(String id) => now.where((p) => p.$1 == id).map((p) => p.$2).singleOrNull;
      expect(of(member(3)), 'Avery Here', reason: 'here now: as they say it now');
      expect(of(member(300)), 'Ash Here Too');
      expect(of(member(4)), 'Writer 4', reason: 'wrote here: as their last message had it');
      expect(of(member(7)), 'Avery Member 7', reason: 'wrote with no name: as the circle saw them');
      expect(of(member(27)), 'amember27', reason: 'seen only, by a handle: with no "@"');
      expect(of(member(101)), 'Avery Member 101', reason: 'seen only');
      expect(of(member(149)), 'Someone (member)', reason: 'seen with no name');
      expect(of(unknown), 'Someone (unknow)', reason: 'never seen');
      expect(of(laptop), 'Dana', reason: 'two installs of one person: the one that wrote last');
      expect(of(phone), isNull);
      // One person's name asked of the circle, with no map made: what the map has for them.
      final seen = circles.seenIn(c);
      Circles.seenInCalls = 0;
      for (final id in [member(3), member(27), member(101), member(149), unknown, phone]) {
        expect(circles.seenNameIn(c, id), seen[id], reason: id);
      }
      for (final id in [member(3), member(4), member(7), member(27), member(101), member(149), unknown]) {
        expect(spaceNameOf(room, id), of(id), reason: 'asked for alone, the same name');
      }
      expect(Circles.seenInCalls, 0);
      // Nothing is kept from one list to the next: a name the circle sees change is the name offered next.
      circles.noteSeen(c, {member(101): 'Robin Renamed'});
      expect(composer.mentionableForTest.firstWhere((p) => p.id == member(101)).name, 'Robin Renamed');
      expect([for (final p in composer.mentionableForTest) _person(p)], _offeredBefore(room));

      // One key pressed after the "@".
      Circles.seenInCalls = 0;
      spaceNameVisits = 0;
      await _type(tester, '@a');
      _perf('circles3', 'maps of everyone seen in the circle made for one key typed after "@" (500 seen, 5,000 messages)', Circles.seenInCalls, 'maps');
      _perf('circles3', 'messages looked at for names for one key typed after "@" (500 seen, 5,000 messages)', spaceNameVisits, 'messages');
      expect(find.byKey(const ValueKey('mention-suggestions')), findsOneWidget);
      expect([Circles.seenInCalls, spaceNameVisits], [1, room.messages.length], reason: 'before audit 6: 482 maps and 2,406,181 messages');
      await tester.pump(const Duration(seconds: 1));
    });
  });

  test('circles3: the names a circle\'s system lines take, of four people banned with 500 seen', () async {
    final keys = NetKeys.generate(), owner = NetCrypto.hex(keys.public);
    final circles = Circles.instance;
    circles.signerOverride = KeysSigner(keys);
    addTearDown(() async {
      circles.signerOverride = null;
      await circles.clear();
    });
    final manifest = await CircleManifest(owner: owner, version: 1, name: 'Night Owls').signedBy(keys.id, keys.public, (b) async => NetCrypto.sign(keys, b));
    Circle now() => circles.bySeed('d' * 64)!;
    circles.join(Circle(seed: 'd' * 64, owner: owner, mine: true, manifest: manifest));
    String member(int i) => 'member${'$i'.padLeft(4, '0')}'.padRight(32, 'a');
    circles.noteSeen(now(), {for (var i = 0; i < 500; i++) member(i): i == 9 ? '@avery9' : (i == 49 ? '' : 'Avery Member $i')});
    Circles.seenInCalls = 0;
    // One seen by name, one by a handle, one with no name, and one never seen.
    for (final i in [101, 9, 49, 700]) {
      expect(await circles.removeMember(now(), member(i)), isTrue);
    }
    _perf('circles3', 'maps of everyone seen in the circle made to write down the names of four people banned (500 seen)', Circles.seenInCalls, 'maps');
    expect([for (final n in circles.systemNotesIn(now())) n.line], [
      'Avery Member 101 was banned from the circle',
      'avery9 was banned from the circle',
      'Someone was banned from the circle',
      'Someone was banned from the circle',
    ]);
    expect(Circles.seenInCalls, 0, reason: 'each name is asked for by itself: before audit 6, 5 maps');
  });

  group('circles8: a history lot handed over', () {
    late _Hub hub;
    late NetKeys mine, anns;
    late VoiceChannel channel;
    /// Said by [who], under the space's own key; [inside]: under the one only its circle has, in a space open to
    /// websites (HangoutRoom._insideKey).
    void say(Map<String, Object?> what, {required NetKeys who, bool inside = false}) {
      final key = inside ? NetCrypto.hkdf(salt: NetCrypto.unhex(channel.circle!), ikm: channel.key, info: utf8.encode('ghost-circle web space v1|inside')) : channel.key;
      _Route(hub, who.id).send(channel.chatRoom, NetCrypto.seal(key, utf8.encode(jsonEncode(what))));
    }

    void hand(List<Object?> entries, {bool inside = false}) => say({'t': 'hist', 'm': entries}, who: anns, inside: inside);
    Future<void> heard() async {
      for (var i = 0; i < 40; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    /// A room holding [held], with Ann about to hand history over. [web]: in a circle's space open to websites.
    Future<HangoutRoom> room(List<HangoutMessage> held, {bool web = false}) async {
      hub = _Hub();
      mine = NetKeys.generate();
      final owner = NetKeys.generate();
      channel = VoiceChannel(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), name: 'general', owner: NetCrypto.hex(owner.public), kind: SpaceKind.text, circle: web ? 'c' * 64 : null, web: web ? 1 : null);
      final store = MemoryHangoutStore();
      store.keepRoster(channel.chatRoom, Roster.first(channel.owner));
      store.keepMessages(channel.chatRoom, held);
      final r = HangoutRoom(channel: channel, route: _Route(hub, mine.id), name: 'Me', signer: KeysSigner(mine), store: store);
      addTearDown(r.close);
      await r.open();
      await heard();
      return r;
    }

    List<String> said(HangoutRoom r) => [for (final m in r.messages) '${m.id}|${m.from}|${m.text}|${m.edited ?? 0}'];

    test('200 new messages to a room holding 5,000', () async {
      anns = NetKeys.generate();
      final ann = anns.id;
      final held = _said(5000);
      final r = await room(held);
      final end = held.last.at;
      final fresh = [for (var i = 0; i < 200; i++) HangoutMessage(id: 'new${'$i'.padLeft(4, '0')}', from: ann, name: 'Ann', text: 'What you missed, $i', at: end + 1 + i)];
      HangoutRoom.historyLookups = 0;
      hand([for (final m in fresh) m.toStored()]);
      await heard();
      _perf('circles8', 'held messages compared to take a lot of 200 new messages into a room holding 5,000', HangoutRoom.historyLookups, 'comparisons');
      expect(HangoutRoom.historyLookups, 5000, reason: 'one pass over what is held for the whole lot: before audit 6, 1,000,000 comparisons');
      // The newest 5,000 are kept: the oldest 200 made room.
      expect(r.messages, hasLength(5000));
      expect(said(r), [
        for (final m in held.skip(200)) '${m.id}|${m.from}|${m.text}|0',
        for (final m in fresh) '${m.id}|$ann|${m.text}|0',
      ]);
    });

    test('200 messages held already, ten of them edited since', () async {
      anns = NetKeys.generate();
      final ann = anns.id;
      // Ann wrote every tenth; the lot is her newest 200, and every twentieth of those she has changed since.
      final held = _said(5000, from: (i) => i % 10 == 0 ? ann : _writer(i), name: (i) => i % 10 == 0 ? 'Ann' : 'Writer ${i % 12}');
      final r = await room(held);
      final hers = [for (final m in held) if (m.from == ann) m];
      final lot = hers.sublist(hers.length - 200);
      final edited = {for (var i = 0; i < lot.length; i += 20) lot[i].id};
      expect(edited, hasLength(10));
      HangoutRoom.historyLookups = 0;
      hand([
        for (final m in lot)
          if (edited.contains(m.id)) {...m.toStored(), 'x': '${m.text}, put right', 'ed': m.at + 5} else m.toStored(),
      ]);
      await heard();
      _perf('circles8', 'held messages compared to take a lot of 200 already held (10 edited) into a room holding 5,000', HangoutRoom.historyLookups, 'comparisons');
      expect(said(r), [
        for (final m in held)
          if (edited.contains(m.id)) '${m.id}|$ann|${m.text}, put right|${m.at + 5}' else '${m.id}|${m.from}|${m.text}|0',
      ], reason: 'exactly the ten edits, and nothing else changed');
      expect(HangoutRoom.historyLookups, 5000, reason: 'one pass over what is held for the whole lot: before audit 6, 799,200 comparisons');
    });

    test('200 new messages to a circle\'s space open to websites holding 5,000', () async {
      anns = NetKeys.generate();
      final ann = anns.id, visitor = NetKeys.generate();
      final held = _said(5000);
      final r = await room(held, web: true);
      expect(r.messages, hasLength(5000));
      // A page's visitor wrote here: not the circle's own, whoever hands it on later.
      final asked = HangoutMessage(id: 'asked', from: visitor.id, name: 'Visitor', text: 'Are you open today?', at: held.last.at + 1);
      say({'t': 'msg', ...asked.toStored()}, who: visitor);
      await heard();
      expect([r.messages.last.id, r.circleOnly(r.messages.last)], ['asked', false]);
      final fresh = [for (var i = 0; i < 199; i++) HangoutMessage(id: 'new${'$i'.padLeft(4, '0')}', from: ann, name: 'Ann', text: 'What you missed, $i', at: asked.at + 1 + i)];
      HangoutRoom.historyLookups = 0;
      // The first of hers Ann heard where pages do (`pu`); the visitor's words handed on by an app that does not say so.
      hand([
        {...fresh.first.toStored(), 'pu': 1},
        for (final m in fresh.skip(1)) m.toStored(),
        asked.toStored(),
      ], inside: true);
      await heard();
      _perf('circles8', 'held messages compared to take a lot of 199 new messages and one held into a circle\'s space open to websites, holding 5,000', HangoutRoom.historyLookups, 'comparisons');
      expect(r.messages, hasLength(5000));
      expect(said(r), [
        for (final m in held.skip(200)) '${m.id}|${m.from}|${m.text}|0',
        'asked|${visitor.id}|Are you open today?|0',
        for (final m in fresh) '${m.id}|$ann|${m.text}|0',
      ]);
      expect([for (final m in r.messages) if (!r.circleOnly(m)) m.id], ['asked', 'new0000'], reason: 'the circle\'s own is all of it but what a page heard or wrote');
      expect(HangoutRoom.historyLookups, 5000, reason: 'one pass over what is held for the whole lot: before audit 6, 1,995,000 comparisons');
    });

    test('one lot after another into a room holding 5,000 (a noisy timing)', () async {
      anns = NetKeys.generate();
      final held = _said(5000);
      final r = await room(held);
      final lots = [
        for (var l = 0; l < 15; l++)
          [for (var i = 0; i < 200; i++) HangoutMessage(id: 'lot$l-$i', from: anns.id, name: 'Ann', text: 'What you missed, $l and $i', at: held.last.at + 1 + l * 200 + i).toStored()],
      ];
      Future<String> each() async {
        final took = <int>[];
        for (final lot in lots) {
          final clock = Stopwatch()..start();
          hand(lot);
          await heard();
          took.add((clock..stop()).elapsedMicroseconds);
        }
        return _median(took).toStringAsFixed(2);
      }

      _perf('circles8', 'taking a lot of 200 new messages into a room holding 5,000 (median of 15 lots, noisy)', await each(), 'ms');
      expect([r.messages.length, r.messages.last.text], [5000, 'What you missed, 14 and 199']);
      final was = said(r);
      _perf('circles8', 'taking a lot of 200 messages the room holds already, of 5,000 (median of 15 lots, noisy)', await each(), 'ms');
      expect(said(r), was, reason: 'nothing of it to take');
    });

    test('what is taken of a lot with a message twice, one taken back, and one held twice', () async {
      anns = NetKeys.generate();
      final ann = anns.id;
      final end = DateTime.now().millisecondsSinceEpoch - 60000;
      HangoutMessage hers(String id, String text, int at, {int? edited}) => HangoutMessage(id: id, from: ann, name: 'Ann', text: text, at: end + at, edited: edited == null ? null : end + edited);
      // Held twice over under one id, as a store from before may have it: the first is the one that is asked.
      final r = await room([..._said(20), hers('twice', 'As first held', -30, edited: 10), hers('twice', 'As held again', -20)]);
      final was = said(r);
      hand([
        hers('twice', 'Edited before that', -30, edited: 5).toStored(),
        hers('fresh', 'New', -10).toStored(),
        hers('fresh', 'New, and again', -10, edited: 20).toStored(),
        {'f': ann, 'id': 7, 'x': 'No id to speak of', 'at': end},
        {'id': 'nobody', 'x': 'Nobody\'s', 'at': end},
        'not a message',
      ]);
      await heard();
      expect(said(r), [...was, 'fresh|$ann|New|0'], reason: 'an edit no newer than the first copy held is not taken; the first of a new one is');
      hand([hers('twice', 'Edited since', -30, edited: 30).toStored()]);
      await heard();
      expect(said(r).where((m) => m.contains('Edited since')), isNotEmpty);
    });
  });
}
