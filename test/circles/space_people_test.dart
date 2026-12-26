import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner, RoomEvent;
import 'package:ghost_messaging/ui/circles/members_drawer.dart' show CircleMembersList;
import 'package:ghost_messaging/ui/chat/flat_line.dart' show FlatLine;
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/circle_records.dart';
import '../support/list_harness.dart';
import '../support/space_store.dart';

// --- a relay of one process (as test/voice/perf_rooms_test.dart's): what one says, everyone else in the room hears ---------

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

// --- a circle with a lot said in its manifest ------------------------------------------------------------------------

const _roles = 20, _assigned = 200, _bannedCount = 10;

/// Ids as the hub's are, made up: [n] of them, none a real key's.
List<String> _ids(String mark, int n) => [for (var i = 0; i < n; i++) NetCrypto.hex(NetCrypto.sha256(utf8.encode('$mark $i')).sublist(0, 20))];

/// A big circle's own fields: [_roles] roles (every fourth with a colour), a role each for [members], [banned] put
/// out, eight plugins with Claude on, and what [space] says otherwise of everyone and of one role.
Map<String, Object?> _fields({required List<String> members, List<String> banned = const [], String? space}) => {
      'ro': [
        for (var i = 0; i < _roles; i++)
          {'id': 'r$i', 'n': 'Role $i', 'h': i % 4 == 0 ? circleHues[i % circleHues.length] : circleRoleNoHue, 'p': [if (i.isEven) 'w', if (i % 5 == 0) 'f', if (i % 7 == 0) 'v']},
      ],
      'ra': {for (final (i, id) in members.indexed) id: ['r${i % _roles}']},
      if (banned.isNotEmpty) 'rm': banned,
      'pl': {
        'claude': {'on': true, 'h': 'the-host', 'ci': 'claude-own-id', 'm': 'a-model'},
        'codex': {'on': false},
        for (var i = 0; i < 6; i++) 'plugin$i': {'on': i.isEven, 'choice': i},
      },
      if (space != null) 'po': {space: {'@': '/f', 'r3': 'f/', 'r7': 'v/w'}},
    };

List<CircleSpace> _spaces(String digit, List<String> names) => [
      for (final (i, s) in names.indexed) CircleSpace(seed: '$digit${'abcdef'[i]}' * 32, name: s, kind: SpaceKind.text, order: i),
    ];

Future<CircleManifest> _sign(CircleManifest m, NetKeys k) => m.signedBy(k.id, k.public, (b) async => NetCrypto.sign(k, b));

/// A manifest as a device holds it: read back from its own words, as one heard or kept is.
CircleManifest _read(CircleManifest m) => recordOf(jsonDecode(jsonEncode(m.toJson())))!;

/// An admin list as the circle's owner makes one: a grant for each of [admins], and their signature over the whole of it
/// as its generation [gv].
({Map<String, String> grants, int gv, String gs}) _adminList(NetKeys owner, List<String> admins, {int gv = 1}) {
  final key = NetCrypto.hex(owner.public);
  final grants = {for (final id in admins) id: NetCrypto.hex(NetCrypto.sign(owner, grantMessage(key, id)))};
  return (grants: grants, gv: gv, gs: NetCrypto.hex(NetCrypto.sign(owner, grantsMessage(key, gv, grants))));
}

/// A big circle owned by [owner], [members] with a role each (made up to [_assigned] with ids of nobody), ten banned,
/// and [admins] made admins by the owner.
Future<Circle> _bigCircle(String digit, NetKeys owner, {List<String> members = const [], List<String> admins = const [], List<String> spaces = const ['General', 'Lounge', 'Games', 'Music', 'Pets']}) async {
  final sp = _spaces(digit, spaces);
  final all = [...members, ..._ids('member', _assigned - members.length)];
  final ownerKey = NetCrypto.hex(owner.public);
  final list = admins.isEmpty ? null : _adminList(owner, admins);
  final m = CircleManifest(owner: ownerKey, version: 1, name: 'Night Owls', hue: 'indigo', icon: 'sparkles', spaces: sp, adminGrants: list?.grants ?? const {}, grantsVersion: list?.gv ?? 0, grantsSig: list?.gs, extra: _fields(members: all, banned: _ids('banned', _bannedCount), space: sp.first.seed));
  return Circle(seed: digit * 64, owner: ownerKey, manifest: _read(await _sign(m, owner)));
}

/// [c] as its owner changes it: the next version with [extra] for its fields, signed and read back as one heard is.
Future<Circle> _changed(Circle c, NetKeys owner, Map<String, Object?> extra) async => c.copyWith(manifest: _read(await _sign(c.manifest.next(extra: extra), owner)));

// --- the app's own window on a big circle's space (as test/voice/perf_rooms_test.dart's) -----------------------------------

/// [admin]: the person at this device is one of five admins the circle's owner made.
Future<({HangoutRoom room, List<HangoutRoom> people, HangoutRoom late, Circle busy, NetKeys owner, String me})> _window(WidgetTester tester, {bool admin = false}) async {
  ListPhone([for (var i = 1; i < 9; i++) ListPhone.conversation(i, '+1555123000$i', 'See you at $i', name: 'Friend $i')]).install();
  final hub = _Hub();
  final keys = [for (var i = 0; i < 13; i++) NetKeys.generate()];
  final owner = NetKeys.generate();
  final me = NetKeys.generate();
  final admins = admin ? [me.id, for (var i = 0; i < 4; i++) NetKeys.generate().id] : const <String>[];
  final busy = (await tester.runAsync(() => _bigCircle('7', owner, members: [for (final k in keys) k.id], admins: admins)))!;
  await Circles.instance.join(busy);
  Voice.instance.testRoute = _Route(hub, me.id);
  final general = busy.channels.first;
  HangoutRoom person(int i) => HangoutRoom(channel: general, route: _Route(hub, keys[i].id), name: 'Person $i', signer: KeysSigner(keys[i]), store: MemoryHangoutStore());
  final people = [for (var i = 0; i < 12; i++) person(i)];
  final late = person(12);
  addTearDown(() async {
    for (final p in [...people, late]) {
      await p.close();
    }
    for (final c in busy.channels) {
      await Voice.instance.heldHangout(c)?.close();
    }
    Voice.instance.clearHangouts();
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
    // A machine busy with other builds takes its time to hear them all.
    for (var i = 0; i < 800 && room.messages.length < 55; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    await Future<void>.delayed(const Duration(milliseconds: 400));
  });
  AppShellState.live!.openCircle(busy);
  await settle(tester);
  await settle(tester);
  // Person 7's role may not write in this space (what the space says of r7, [_fields]): their five are not heard.
  expect(room.messages, hasLength(55));
  expect(room.messages.where((m) => m.from == keys[7].id), isEmpty);
  expect(find.byType(HangoutChat), findsOneWidget);
  expect(find.byType(CircleMembersList), findsOneWidget);
  return (room: room, people: people, late: late, busy: busy, owner: owner, me: me.id);
}

/// [what] done by someone else, waited for until it is [heard] here (a machine busy with other builds takes its
/// time), and the frames after it.
Future<void> _does(WidgetTester tester, void Function() what, {required bool Function() heard}) async {
  await tester.runAsync(() async {
    what();
    for (var i = 0; i < 800 && !heard(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    await Future<void>.delayed(const Duration(milliseconds: 60));
  });
  for (var f = 0; f < 12; f++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// An open space goes by what its circle says of the people in it: who is heard, who is out, and whose name is an
/// admin's, from the moment the circle says otherwise.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
    await loader.load();
  });

  group('who may do what in a circle, in its open space', () {
    testWidgets('a role that may not write is not heard until the space lets it, and someone banned no longer', (tester) async {
      final w = await _window(tester);
      final rows = find.byType(FlatLine).evaluate().length;
      expect(rows, greaterThan(10));
      final present = w.room.present.length;
      await _does(tester, () => unawaited(w.late.open()), heard: () => w.room.present.length > present);
      expect(w.room.present.length, present + 1, reason: 'they are here now');
      // What the rows draw is still drawn, and still changes: a new message from someone with a role.
      Finder inChat(String words) => find.descendant(of: find.byType(HangoutChat), matching: find.textContaining(words, findRichText: true));
      bool has(String words) => w.room.messages.any((m) => m.text == words);
      await _does(tester, () => w.people[3].send('Who has the keys?'), heard: () => has('Who has the keys?'));
      expect(inChat('Who has the keys?'), findsOneWidget);
      // And what the circle says is still gone by when it changes. Person 7's role may not write here: unheard, where
      // what someone says after them is heard.
      await _does(tester, () {
        w.people[7].send('Can anyone hear me?');
        w.people[4].send('I am after them');
      }, heard: () => has('I am after them'));
      expect(inChat('I am after them'), findsOneWidget);
      expect(has('Can anyone hear me?'), isFalse);
      expect(inChat('Can anyone hear me?'), findsNothing);
      // The owner takes the space's word on roles away: the next manifest lets them, and they are heard and drawn.
      final now = Circles.instance.bySeed(w.busy.seed)!;
      final next = (await tester.runAsync(() => _changed(now, w.owner, {...now.manifest.extra}..remove('po'))))!;
      await Circles.instance.join(next);
      expect(Circles.instance.bySeed(w.busy.seed)!.manifest.version, 2);
      await _does(tester, () => w.people[7].send('And now?'), heard: () => has('And now?'));
      expect(inChat('And now?'), findsOneWidget);
      // Then bans Person 3: nothing more of theirs is heard.
      final then = Circles.instance.bySeed(w.busy.seed)!;
      final banned = (await tester.runAsync(() => _changed(then, w.owner, then.manifest.withRemoved(w.people[3].me))))!;
      await Circles.instance.join(banned);
      expect(Circles.instance.isOut(banned, w.people[3].me), isTrue);
      await _does(tester, () {
        w.people[3].send('Still here');
        w.people[7].send('Still heard');
      }, heard: () => has('Still heard'));
      expect(inChat('Still heard'), findsOneWidget);
      expect(has('Still here'), isFalse);
      expect(inChat('Still here'), findsNothing);
    });

    testWidgets('an admin\'s name has their colour while they are one', (tester) async {
      final w = await _window(tester, admin: true);
      expect(Circles.instance.bySeed(w.busy.seed)!.manifest.granted(w.me), isTrue);
      expect(find.byType(FlatLine).evaluate().length, greaterThan(10));
      final present = w.room.present.length;
      await _does(tester, () => unawaited(w.late.open()), heard: () => w.room.present.length > present);
      expect(w.room.present.length, present + 1, reason: 'they are here now');
      // An admin's name is in the admins' colour in the chat, from the moment the owner makes them one until they are none.
      Color? ink(int i) => tester.widgetList<FlatLine>(find.byType(FlatLine)).where((l) => l.name == 'Person $i').first.nameInk;
      expect((ink(9), ink(10)), (null, null), reason: 'their roles have no colour');
      final now = Circles.instance.bySeed(w.busy.seed)!;
      Future<void> admins(List<String> ids, int gv) async {
        final list = _adminList(w.owner, ids, gv: gv);
        final m = (await tester.runAsync(() => _sign(now.manifest.next(adminGrants: list.grants, grantsVersion: list.gv, grantsSig: list.gs, restart: true), w.owner)))!;
        await Circles.instance.join(now.copyWith(manifest: _read(m)));
        expect(Circles.instance.bySeed(w.busy.seed)!.manifest.grantsVersion, gv);
        for (var f = 0; f < 12; f++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      await admins([w.me, w.people[9].me], 2);
      expect(ink(9), isNotNull, reason: 'Person 9 is an admin now');
      expect(ink(10), isNull);
      await admins([w.me], 3);
      expect((ink(9), ink(10)), (null, null), reason: 'and no longer');
    });
  });
}
