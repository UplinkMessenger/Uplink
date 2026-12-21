import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/chat/mentions.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/net/crypto.dart' show NetKeys, NetCrypto;
import 'package:ghost_messaging/net/hub_carrier.dart' show RoomEvent, KeysSigner;
import 'package:ghost_messaging/topics/chat_map_data.dart';
import 'package:ghost_messaging/ui/chat_rail.dart';
import 'package:ghost_messaging/ui/common.dart' show GhostPage;
import 'package:ghost_messaging/ui/hangout_screen.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/space_history.dart';
import 'package:ghost_messaging/voice/voice.dart';

import 'support/list_harness.dart' show settle;
import 'support/space_call_harness.dart';

/// What a circle space's chat costs as it is used (performance audit 6, batch "circlechat"): the rows, places and
/// map marks made again for a notify that changed no message (circles4, rail2), "@" looking every member up through
/// every message (circles3), and a history lot looked up one entry at a time (circles8). Each number is printed as
/// `PERF|<finding>|<what>|<number>|<unit>`.
///
///   flutter test --no-pub test/perf_audit6_circlechat_test.dart

/// A relay of one process: what one says, everyone else in the room hears (test/perf_rooms_test.dart).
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

/// The friends list, counting each walk of it for one id ([byId]: what "is this writer blocked" and a name asked of
/// Voice each cost).
class _Friends extends Buddies {
  _Friends(int n) : super(_Port()) {
    all = [for (var i = 0; i < n; i++) Buddy(username: 'friend$i', id: 'friend-${'$i'.padLeft(4, '0')}', key: 'k', name: 'Friend $i')];
  }
  int scans = 0;
  @override
  Buddy? byId(String id) {
    scans++;
    return super.byId(id);
  }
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

/// A mark, as far as the map can tell two apart (lib/ui/chat_rail.dart, _same, with the name and attachment).
(String, int, String, bool, String, String, String, bool, bool) _fields(RailMark m) => (m.id, m.at, m.who, m.mine, m.name, m.text, m.attachment, m.quiet, m.summarize);

double _median(List<int> micros) {
  final s = [...micros]..sort();
  return s[s.length ~/ 2] / 1000;
}

/// Who "@" offers, as the composer made the list before audit 6 (lib/ui/hangout_screen.dart, _mentionable): a name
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
    /// else ready to come into the room.
    Future<({HangoutRoom room, HangoutRoom peer, _Friends friends, List<RailMark> Function() marks})> open(WidgetTester tester, {int n = 2000, int friends = 200, List<HangoutMessage>? messages}) async {
      final h = await SpaceHarness.load(tester);
      final list = _Friends(friends);
      Buddies.instance = list;
      final hub = _Hub();
      final keys = NetKeys.generate(), owner = NetKeys.generate(), other = NetKeys.generate();
      final channel = VoiceChannel(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), name: 'general', owner: NetCrypto.hex(owner.public), kind: SpaceKind.text);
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
      await h.shoot(tester, GhostPage(title: '# general', body: HangoutChat(room: room)), 'perf-circlechat', size: SpaceHarness.computer);
      await settle(tester);
      expect(find.byType(ChatRail), findsOneWidget);
      return (room: room, peer: peer, friends: list, marks: () => tester.widget<ChatRail>(find.byType(ChatRail)).marks);
    }

    testWidgets('someone coming in makes no mark again; a message makes them once', (tester) async {
      final w = await open(tester);
      final before = w.marks();
      expect(before, hasLength(2000));
      expect(before.first.text, 'Message number 1999', reason: 'newest first, as the list runs');

      // (a) Someone else comes into the room: who is here changed, no message did.
      ChatMapData.spaceCalls = 0;
      w.friends.scans = 0;
      await _does(tester, w.peer.open);
      expect(w.room.present.keys, contains(w.peer.me));
      expect(w.room.messages, hasLength(2000));
      final sameList = identical(w.marks(), before);
      _perf('circles4', 'map marks made again when someone comes into a space of 2,000 messages', ChatMapData.spaceCalls, 'marks');
      _perf('circles4', 'walks of the 200-friend list when someone comes into a space of 2,000 messages', w.friends.scans, 'walks');
      _perf('rail2', 'the map is handed the list of marks it already has when someone comes in (1 yes, 0 no)', sameList ? 1 : 0, 'yes/no');
      expect([for (final m in w.marks()) _fields(m)], [for (final m in before) _fields(m)], reason: 'the same marks, whichever list holds them');

      // (b) They say something: one message more.
      ChatMapData.spaceCalls = 0;
      w.friends.scans = 0;
      await _does(tester, () => w.peer.send('Hello from Riley'));
      expect(w.room.messages, hasLength(2001));
      final after = w.marks();
      expect(after, hasLength(2001));
      expect(after.first.text, 'Hello from Riley');
      expect(after.first.name, 'Riley');
      expect([for (final m in after.skip(1)) _fields(m)], [for (final m in before) _fields(m)]);
      _perf('circles4', 'map marks made when one message comes to a space of 2,000', ChatMapData.spaceCalls, 'marks');
      _perf('circles4', 'walks of the 200-friend list when one message comes to a space of 2,000', w.friends.scans, 'walks');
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

      // One key pressed after the "@".
      Circles.seenInCalls = 0;
      spaceNameVisits = 0;
      await _type(tester, '@a');
      _perf('circles3', 'maps of everyone seen in the circle made for one key typed after "@" (500 seen, 5,000 messages)', Circles.seenInCalls, 'maps');
      _perf('circles3', 'messages looked at for names for one key typed after "@" (500 seen, 5,000 messages)', spaceNameVisits, 'messages');
      expect(find.byKey(const ValueKey('mention-suggestions')), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('circles8: a history lot handed over', () {
    late _Hub hub;
    late NetKeys mine, anns;
    late VoiceChannel channel;
    void hand(List<Map<String, Object?>> entries) => _Route(hub, anns.id).send(channel.chatRoom, NetCrypto.seal(channel.key, utf8.encode(jsonEncode({'t': 'hist', 'm': entries}))));
    Future<void> heard() async {
      for (var i = 0; i < 40; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    /// A room holding [held], with Ann about to hand history over.
    Future<HangoutRoom> room(List<HangoutMessage> held) async {
      hub = _Hub();
      mine = NetKeys.generate();
      final owner = NetKeys.generate();
      channel = VoiceChannel(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), name: 'general', owner: NetCrypto.hex(owner.public), kind: SpaceKind.text);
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
      final clock = Stopwatch()..start();
      hand([for (final m in fresh) m.toStored()]);
      await heard();
      clock.stop();
      _perf('circles8', 'held messages compared to take a lot of 200 new messages into a room holding 5,000', HangoutRoom.historyLookups, 'comparisons');
      _perf('circles8', 'taking a lot of 200 new messages into a room holding 5,000 (noisy)', (clock.elapsedMicroseconds / 1000).toStringAsFixed(2), 'ms');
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
      final clock = Stopwatch()..start();
      hand([
        for (final m in lot)
          if (edited.contains(m.id)) {...m.toStored(), 'x': '${m.text}, put right', 'ed': m.at + 5} else m.toStored(),
      ]);
      await heard();
      clock.stop();
      _perf('circles8', 'held messages compared to take a lot of 200 already held (10 edited) into a room holding 5,000', HangoutRoom.historyLookups, 'comparisons');
      _perf('circles8', 'taking a lot of 200 already held (10 edited) into a room holding 5,000 (noisy)', (clock.elapsedMicroseconds / 1000).toStringAsFixed(2), 'ms');
      expect(said(r), [
        for (final m in held)
          if (edited.contains(m.id)) '${m.id}|$ann|${m.text}, put right|${m.at + 5}' else '${m.id}|${m.from}|${m.text}|0',
      ], reason: 'exactly the ten edits, and nothing else changed');
    });
  });
}
