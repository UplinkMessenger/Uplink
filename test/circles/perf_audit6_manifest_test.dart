// What a circle's manifest costs to ask (the sixth performance audit, batch "manifest"): each measurement prints one
// line, `PERF|<finding>|<what>|<number>|<unit>`.
//
// circles1: an owner's id (a hash), the roles, who has which, who is banned, the plugins and whether an admin's grant is
// the owner's were worked out again on every asking; a chat row asks several times, each replayed message twice.
// lens-layout2: the roles and their assignments were read from the manifest's words on every asking.
// lens-state8: a manifest heard in a circle's room had its signature checked before the cheap "is it newer", and one
// taken was checked twice.
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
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

import '../support/list_harness.dart';

void _perf(String finding, String what, num n, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$n|$unit');
}

/// The middle of [runs] timings of [what], in milliseconds: a noisy number, beside the counts.
double _medianMs(int runs, void Function() what) {
  final took = <int>[];
  for (var i = 0; i < runs; i++) {
    final w = Stopwatch()..start();
    what();
    took.add(w.elapsedMicroseconds);
  }
  took.sort();
  return took[took.length ~/ 2] / 1000;
}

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
CircleManifest _read(CircleManifest m) => CircleManifest.fromJson(jsonDecode(jsonEncode(m.toJson())))!;

/// An admin list as the circle's owner makes one: a grant for each of [admins], and their signature over the whole of it
/// as its generation [gv].
({Map<String, String> grants, int gv, String gs}) _adminList(NetKeys owner, List<String> admins, {int gv = 1}) {
  final key = NetCrypto.hex(owner.public);
  final grants = {for (final id in admins) id: NetCrypto.hex(NetCrypto.sign(owner, CircleManifest.grantMessage(key, id)))};
  return (grants: grants, gv: gv, gs: NetCrypto.hex(NetCrypto.sign(owner, CircleManifest.grantsMessage(key, gv, grants))));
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

// --- the manifest's answers as they were worked out before anything was kept: what the kept ones must equal ---------

List<CircleRole> _refRoles(CircleManifest m) {
  final seen = <String>{};
  final list = m.extra['ro'] is List ? m.extra['ro'] as List : const [];
  // ignore: use_null_aware_elements
  return [for (final r in list.take(circleRolesMax)) if (CircleRole.fromJson(r) case final x? when seen.add(x.id)) x];
}

Map<String, List<String>> _refAssignments(CircleManifest m) {
  final known = {for (final r in _refRoles(m)) r.id};
  final a = m.extra['ra'] is Map ? m.extra['ra'] as Map : const {};
  return {
    for (final e in a.entries)
      if (e.value is List) '${e.key}': [for (final id in e.value as List) if (id is String && known.contains(id)) id],
  }..removeWhere((_, v) => v.isEmpty);
}

String _refOwnerId(CircleManifest m) => m.owner.isEmpty ? '' : NetCrypto.idOf(NetCrypto.unhex(m.owner));

List<CircleRole> _refRolesOf(CircleManifest m, String id) {
  final mine = _refAssignments(m)[id] ?? const [];
  return [for (final r in _refRoles(m)) if (mine.contains(r.id)) r];
}

Set<String> _refRemoved(CircleManifest m) => {for (final x in (m.extra['rm'] is List ? m.extra['rm'] as List : const [])) if (x is String && x != _refOwnerId(m)) x};

Map<String, int> _refKicked(CircleManifest m) {
  final k = m.extra['kk'] is Map ? m.extra['kk'] as Map : const {};
  return {for (final e in k.entries) if (e.value is int && '${e.key}' != _refOwnerId(m)) '${e.key}': e.value as int};
}

bool _refGrantsTrusted(CircleManifest m) {
  if (m.grantsVersion == 0) return true;
  final gs = m.grantsSig;
  if (gs == null || m.owner.isEmpty) return false;
  try {
    return NetCrypto.verifyOnce(NetCrypto.unhex(m.owner), CircleManifest.grantsMessage(m.owner, m.grantsVersion, m.adminGrants), NetCrypto.unhex(gs));
  } catch (_) {
    return false;
  }
}

bool _refGranted(CircleManifest m, String id) {
  final g = m.adminGrants[id];
  if (g == null || m.owner.isEmpty || !_refGrantsTrusted(m)) return false;
  try {
    return NetCrypto.verifyOnce(NetCrypto.unhex(m.owner), CircleManifest.grantMessage(m.owner, id), NetCrypto.unhex(g));
  } catch (_) {
    return false;
  }
}

Set<CirclePerm> _refPermsOf(CircleManifest m, String id) {
  if (id.isEmpty) return const {};
  if (id == _refOwnerId(m)) return CirclePerm.values.toSet();
  if (_refRemoved(m).contains(id)) return const {};
  final mine = _refRolesOf(m, id);
  if (_refGranted(m, id) && mine.isEmpty) return CirclePerm.values.toSet();
  final all = {...m.everyone, for (final r in mine) ...r.perms};
  if (!_refGranted(m, id)) all.removeWhere((p) => p.signs);
  return all;
}

int _refRankOf(CircleManifest m, String id) {
  if (id.isNotEmpty && id == _refOwnerId(m)) return -2;
  final mine = _refAssignments(m)[id] ?? const [];
  final list = _refRoles(m);
  final at = list.indexWhere((r) => mine.contains(r.id));
  if (at >= 0) return at;
  if (_refGranted(m, id)) return -1;
  return list.length;
}

int _refHoldersOf(CircleManifest m, String roleId) => _refAssignments(m).values.where((ids) => ids.contains(roleId)).length;

String? _refNameHueOf(CircleManifest m, String id) => _refRolesOf(m, id).where((r) => r.hue != circleRoleNoHue && circleHues.contains(r.hue)).firstOrNull?.hue;

Map<String, Map<String, CircleOverride>> _refOverrides(CircleManifest m) {
  final po = m.extra['po'];
  if (po is! Map) return const {};
  final known = {CircleManifest.everyoneId, for (final r in _refRoles(m)) r.id};
  final out = <String, Map<String, CircleOverride>>{};
  for (final e in po.entries) {
    if (e.value is! Map) continue;
    final per = <String, CircleOverride>{
      for (final r in (e.value as Map).entries)
        if (known.contains('${r.key}') && !CircleOverride.fromWire(r.value).isEmpty) '${r.key}': CircleOverride.fromWire(r.value),
    };
    if (per.isNotEmpty) out['${e.key}'] = per;
  }
  return out;
}

bool _refCanSign(CircleManifest m, String id) => id.isNotEmpty && (id == _refOwnerId(m) || _refGranted(m, id));

bool _refTrustedFor(CircleManifest m, String owner) {
  if (owner.isEmpty || m.owner != owner) return false;
  final by = m.by, key = m.byKey, sig = m.sig;
  if (by == null || key == null || sig == null) return false;
  try {
    final k = NetCrypto.unhex(key);
    if (NetCrypto.idOf(k) != by) return false;
    if (!NetCrypto.verify(k, m.signed, NetCrypto.unhex(sig))) return false;
  } catch (_) {
    return false;
  }
  return _refCanSign(m, by);
}

Set<CirclePerm> _refPermsIn(CircleManifest m, String id, String spaceSeed) {
  final base = _refPermsOf(m, id);
  if (id.isEmpty || _refRemoved(m).contains(id) || _refCanSign(m, id)) return base;
  final space = m.spaces.where((s) => s.seed == spaceSeed).firstOrNull;
  var over = base;
  final per = space == null ? null : _refOverrides(m)[space.seed];
  if (space != null && per != null) {
    final open = CirclePerm.inSpace(space.kind).toSet();
    final out = {...base};
    final all = per[CircleManifest.everyoneId];
    if (all != null) {
      out.removeAll(all.deny.intersection(open));
      out.addAll(all.allow.intersection(open));
    }
    final mine = [for (final r in _refRolesOf(m, id)) ?per[r.id]];
    out.removeAll({for (final o in mine) ...o.deny}.intersection(open));
    out.addAll({for (final o in mine) ...o.allow}.intersection(open));
    over = out;
  }
  final out = {...over, if (space != null) ...m.directAccess(id, space)};
  return space != null && space.adminsOnly ? ({...out}..remove(CirclePerm.voice)) : out;
}

Map<String, Map<String, Object?>> _refPlugins(CircleManifest m) {
  final pl = m.extra['pl'] is Map ? m.extra['pl'] as Map : const {};
  return {
    for (final e in pl.entries)
      if (e.value is Map) '${e.key}': (e.value as Map).map((k, v) => MapEntry('$k', v)),
  };
}

bool? _refPluginOn(CircleManifest m, String id) {
  final p = _refPlugins(m)[id];
  return p == null ? null : p['on'] == true;
}

List<CircleSpace> _refOrdered(CircleManifest m) => [...m.spaces]..sort((a, b) => a.order != b.order ? a.order.compareTo(b.order) : a.name.toLowerCase().compareTo(b.name.toLowerCase()));

/// Every answer [m] gives about [ids] and its own fields is what it was before anything was kept.
void _expectAsBefore(CircleManifest m, Iterable<String> ids, {String why = ''}) {
  expect(m.ownerId, _refOwnerId(m), reason: why);
  expect(m.grantsTrusted, _refGrantsTrusted(m), reason: why);
  expect(m.roles, _refRoles(m), reason: why);
  expect(m.roleAssignments, _refAssignments(m), reason: why);
  expect(m.roleAssignments.keys.toList(), _refAssignments(m).keys.toList(), reason: 'in the same order. $why');
  expect(m.removed, _refRemoved(m), reason: why);
  expect(m.kicked, _refKicked(m), reason: why);
  expect(m.overrides, _refOverrides(m), reason: why);
  expect(m.plugins, _refPlugins(m), reason: why);
  expect(m.ordered, _refOrdered(m), reason: why);
  expect(m.sections, [
    for (final (i, s) in _refOrdered(m).indexed)
      if (!_refOrdered(m).take(i).any((x) => x.section == s.section)) s.section,
  ], reason: why);
  for (final r in [..._refRoles(m).map((r) => r.id), 'no-such-role']) {
    expect(m.holdersOf(r), _refHoldersOf(m, r), reason: '$r. $why');
  }
  for (final p in [..._refPlugins(m).keys, 'no-such-plugin']) {
    expect(m.pluginOn(p), _refPluginOn(m, p), reason: '$p. $why');
  }
  for (final id in ids) {
    expect(m.rolesOf(id), _refRolesOf(m, id), reason: '$id. $why');
    expect(m.permsOf(id), _refPermsOf(m, id), reason: '$id. $why');
    expect(m.rankOf(id), _refRankOf(m, id), reason: '$id. $why');
    expect(m.nameHueOf(id), _refNameHueOf(m, id), reason: '$id. $why');
    expect(m.granted(id), _refGranted(m, id), reason: '$id. $why');
    expect(m.canSign(id), _refCanSign(m, id), reason: '$id. $why');
    for (final s in [...m.spaces.map((s) => s.seed), 'f' * 64]) {
      expect(m.permsIn(id, s), _refPermsIn(m, id, s), reason: '$id in $s. $why');
      for (final r in [CircleManifest.everyoneId, ..._refRoles(m).map((r) => r.id)]) {
        expect(m.overrideOf(s, r), _refOverrides(m)[s]?[r] ?? CircleOverride.none, reason: '$r in $s. $why');
      }
    }
  }
}

// --- a manifest's lists that count their readings (lens-layout2), with no hook in the app's own code -----------------

class _CountingList<E> extends ListBase<E> {
  _CountingList(this._of);
  final List<E> _of;
  int takes = 0;
  @override
  int get length => _of.length;
  @override
  set length(int n) => _of.length = n;
  @override
  E operator [](int i) => _of[i];
  @override
  void operator []=(int i, E v) => _of[i] = v;
  @override
  Iterable<E> take(int count) {
    takes++;
    return _of.take(count);
  }
}

class _CountingMap<K, V> extends MapView<K, V> {
  _CountingMap(super.map);
  int reads = 0;
  @override
  Iterable<MapEntry<K, V>> get entries {
    reads++;
    return super.entries;
  }
}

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
  Circles.instance.join(busy);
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
    await loader.load();
  });

  group('circles1: what a manifest says of its people is worked out once', () {
    test('asking 10,000 times who may write, who signs, whose name is coloured and whether Claude is on', () async {
      final owner = NetKeys.generate();
      final c = await _bigCircle('5', owner);
      final m = c.manifest, seed = m.spaces.first.seed;
      final member = _ids('member', _assigned)[7], banned = _ids('banned', _bannedCount).first, nobody = _ids('nobody', 1).first;
      expect(m.roles, hasLength(_roles));
      expect(m.roleAssignments, hasLength(_assigned));
      expect(m.removed, hasLength(_bannedCount));
      expect(m.plugins, hasLength(8));
      // What a second reading of the same words answers, asked once: what every asking of the first must answer.
      final again = _read(m);
      final want = (in_: again.permsIn(member, seed), signs: again.canSign(member), hue: again.nameHueOf(member), claude: again.pluginOn('claude'));
      expect(want.in_, contains(CirclePerm.voice), reason: 'their role is given the call in this space');
      expect(want.in_, isNot(contains(CirclePerm.write)), reason: 'and may not write there');
      expect(want.claude, isTrue);
      // A manifest nobody has asked anything of yet, as one just heard is.
      final fresh = _read(m);
      const times = 10000;
      final hashes = CircleManifest.ownerHashes, parses = CircleRole.parses;
      final w = Stopwatch()..start();
      for (var i = 0; i < times; i++) {
        final got = (in_: fresh.permsIn(member, seed), signs: fresh.canSign(member), hue: fresh.nameHueOf(member), claude: fresh.pluginOn('claude'));
        if (i % 1000 == 0) {
          expect(got.in_, want.in_);
          expect((got.signs, got.hue, got.claude), (want.signs, want.hue, want.claude));
        }
      }
      w.stop();
      final hashed = CircleManifest.ownerHashes - hashes, parsed = CircleRole.parses - parses;
      _perf('circles1', 'owner-id hashes for 10,000 askings of permsIn, canSign, nameHueOf and pluginOn on one manifest (20 roles, 200 assignments, 10 banned, 8 plugins)', hashed, 'hashes');
      _perf('circles1', 'roles read from the manifest\'s words for the same 40,000 askings', parsed, 'role parses');
      _perf('circles1', 'time for the same 40,000 askings (one run, noisy)', w.elapsedMilliseconds, 'ms');
      // Before: 230,000 hashes and 1,400,000 role parses. Now the owner's id is known from the first manifest of
      // theirs, and each role is read once.
      expect(hashed, lessThanOrEqualTo(1));
      expect(parsed, _roles);
      // And the answers are the old ones, for the owner, a member, someone banned and a stranger.
      _expectAsBefore(fresh, [NetCrypto.idOf(owner.public), member, banned, nobody, '']);
    }, timeout: const Timeout(Duration(minutes: 10)));

    test('an owner\'s id is hashed once for their key, whichever manifest asks, and a key that is none is still refused each time', () {
      final key = NetCrypto.hex(NetKeys.generate().public);
      final before = CircleManifest.ownerHashes;
      final ids = {for (var i = 0; i < 50; i++) CircleManifest(owner: key, name: 'x', version: i).ownerId};
      expect(ids, {NetCrypto.idOf(NetCrypto.unhex(key))});
      expect(CircleManifest.ownerHashes - before, 1);
      expect(CircleManifest(owner: '', name: 'x').ownerId, '');
      final wrong = CircleManifest(owner: 'not a key', name: 'x');
      expect(() => wrong.ownerId, throwsA(anything));
      expect(() => wrong.ownerId, throwsA(anything), reason: 'no answer was kept for it');
      expect(() => wrong.removed, returnsNormally, reason: 'nobody is banned, so nobody is compared with the owner');
    });

    test('what a getter hands out can be changed without changing the manifest, and a changed circle answers anew', () async {
      final owner = NetKeys.generate();
      final m = (await _bigCircle('5', owner)).manifest;
      final member = _ids('member', _assigned)[7], banned = _ids('banned', _bannedCount).first, seed = m.spaces.first.seed;
      final ids = [NetCrypto.idOf(owner.public), member, banned, ''];
      // Each of these was the caller's own before, to change as it liked.
      m.removed
        ..add(member)
        ..remove(banned);
      m.kicked[member] = 5;
      m.plugins
        ..remove('claude')
        ..['new'] = {'on': true};
      m.plugins['claude']!['on'] = false;
      m.overrides
        ..remove(seed)
        ..['f' * 64] = {'@': CircleOverride.none};
      m.overrides[seed]!.remove('r7');
      m.ordered
        ..sort((a, b) => b.order.compareTo(a.order))
        ..removeLast();
      m.rolesOf(member).clear();
      m.permsOf(member).clear();
      m.permsIn(member, seed).clear();
      _expectAsBefore(m, ids, why: 'after its copies were changed');
      // The roles and who has them are the kept ones themselves: the same each time, and not to be changed.
      expect(identical(m.roles, m.roles), isTrue);
      expect(identical(m.roleAssignments, m.roleAssignments), isTrue);
      expect(() => m.roles.removeLast(), throwsUnsupportedError);
      expect(() => m.roleAssignments[member] = ['r0'], throwsUnsupportedError);
      expect(() => m.roleAssignments[member]!.add('r0'), throwsUnsupportedError);
      // The single questions answer as the whole sets do.
      for (final id in [...ids, ..._ids('banned', _bannedCount), 'no-such']) {
        expect(m.isRemoved(id), m.removed.contains(id), reason: id);
        expect(m.kickedAt(id), m.kicked[id], reason: id);
        expect(m.pluginOf(id), m.plugins[id], reason: id);
      }
      expect(m.pluginOf('claude'), m.plugins['claude']);
      // The next version's fields are made from copies, as ever, and the next version says what they say.
      expect(m.permsIn(member, seed), isNot(contains(CirclePerm.write)));
      expect(m.nameHueOf(member), isNull);
      final plugged = m.next(extra: m.withPlugin('claude', on: false, choices: const {'h': 'another'}));
      expect((m.pluginOn('claude'), m.pluginOf('claude')!['h']), (true, 'the-host'));
      expect((plugged.pluginOn('claude'), plugged.pluginOf('claude')!['h'], plugged.plugins['claude']!['ci']), (false, 'another', 'claude-own-id'));
      final roled = m.next(extra: m.withRoles(assignments: {...m.roleAssignments, member: ['r0']}));
      expect(roled.nameHueOf(member), circleHues[0]);
      expect(roled.permsIn(member, seed), contains(CirclePerm.write), reason: 'r0 writes, and this space says nothing of it');
      expect(roled.rankOf(member), 0);
      expect(m.roleAssignments[member], ['r7'], reason: 'the manifest it was made from is as it was');
      final out = m.next(extra: m.withRemoved(member));
      expect((out.isRemoved(member), out.removed.length), (true, _bannedCount + 1));
      expect(out.permsOf(member), isEmpty);
      final back = out.next(extra: out.withRemoved(banned, back: true));
      expect((back.isRemoved(banned), back.isRemoved(member), back.removed.length), (false, true, _bannedCount));
      final kicked = m.next(extra: m.withKicked(member, 99));
      expect((kicked.kickedAt(member), m.kickedAt(member)), (99, null));
      expect(kicked.kicked, {member: 99});
      final open = m.next(extra: m.withOverrides({...m.overrides}..remove(seed)));
      expect(open.overrideOf(seed, 'r7'), CircleOverride.none);
      expect(open.permsIn(member, seed), contains(CirclePerm.write));
      expect(m.overrideOf(seed, 'r7').deny, {CirclePerm.write});
      final moved = m.next(spaces: [for (final s in m.spaces) s.copyWith(order: -s.order)]);
      expect([for (final s in moved.ordered) s.name], ['Pets', 'Music', 'Games', 'Lounge', 'General']);
      expect([for (final s in m.ordered) s.name], ['General', 'Lounge', 'Games', 'Music', 'Pets']);
      for (final next in [plugged, roled, out, back, kicked, open, moved]) {
        _expectAsBefore(next, ids, why: 'version ${next.version}');
        _expectAsBefore(_read(await _sign(next, owner)), ids, why: 'version ${next.version}, signed and read back');
      }
      _expectAsBefore(m, ids, why: 'after the next versions were made from it');
    });

    testWidgets('someone coming into a space with its rows on screen', (tester) async {
      final w = await _window(tester);
      final rows = find.byType(FlatLine).evaluate().length;
      expect(rows, greaterThan(10));
      final present = w.room.present.length;
      final hashes = CircleManifest.ownerHashes, parses = CircleRole.parses;
      await _does(tester, () => unawaited(w.late.open()), heard: () => w.room.present.length > present);
      final hashed = CircleManifest.ownerHashes - hashes, parsed = CircleRole.parses - parses;
      expect(w.room.present.length, present + 1, reason: 'they are here now');
      _perf('circles1', 'message rows on screen in the space', rows, 'rows');
      _perf('circles1', 'owner-id hashes when one more member comes into the open space (20 roles, 200 assignments, 10 banned)', hashed, 'hashes');
      _perf('circles1', 'roles read from the manifest\'s words for the same event', parsed, 'role parses');
      // Before: 10,709 hashes and 10,540 role parses. The manifest on screen has been asked all of it already.
      expect(hashed, 0);
      expect(parsed, 0);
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
      Circles.instance.join(next);
      expect(Circles.instance.bySeed(w.busy.seed)!.manifest.version, 2);
      await _does(tester, () => w.people[7].send('And now?'), heard: () => has('And now?'));
      expect(inChat('And now?'), findsOneWidget);
      // Then bans Person 3: nothing more of theirs is heard.
      final then = Circles.instance.bySeed(w.busy.seed)!;
      final banned = (await tester.runAsync(() => _changed(then, w.owner, then.manifest.withRemoved(w.people[3].me))))!;
      Circles.instance.join(banned);
      expect(Circles.instance.isOut(banned, w.people[3].me), isTrue);
      await _does(tester, () {
        w.people[3].send('Still here');
        w.people[7].send('Still heard');
      }, heard: () => has('Still heard'));
      expect(inChat('Still heard'), findsOneWidget);
      expect(has('Still here'), isFalse);
      expect(inChat('Still here'), findsNothing);
    });

    test('asking 1,000 times what an admin may do and whether they sign', () async {
      final owner = NetKeys.generate(), admin = NetKeys.generate();
      final m = _read((await _bigCircle('5', owner, admins: [admin.id, for (var i = 0; i < 4; i++) NetKeys.generate().id])).manifest);
      final seed = m.spaces.first.seed, member = _ids('member', _assigned)[7];
      expect((m.adminGrants.length, m.grantsVersion), (5, 1));
      const times = 1000;
      final checks = CircleManifest.grantChecks;
      final w = Stopwatch()..start();
      for (var i = 0; i < times; i++) {
        if (!m.permsIn(admin.id, seed).contains(CirclePerm.write) || !m.canSign(admin.id) || m.canSign(member)) fail('asking $i was answered otherwise');
      }
      w.stop();
      _perf('circles1', 'askings about the signature on an admin list or a grant for 1,000 askings each of permsIn and canSign about an admin (5 admins)', CircleManifest.grantChecks - checks, 'signature askings');
      _perf('circles1', 'time for the same 2,000 askings and 1,000 about a member (one run, noisy)', w.elapsedMilliseconds, 'ms');
      // Before: 6,000. Now the list's once, and this admin's own grant once.
      expect(CircleManifest.grantChecks - checks, 2);
    }, timeout: const Timeout(Duration(minutes: 10)));

    test('who is made an admin or unmade is one in the next manifest alone, and a list its owner did not sign makes none', () async {
      final owner = NetKeys.generate(), admin = NetKeys.generate(), other = NetKeys.generate();
      final m = _read((await _bigCircle('5', owner, admins: [admin.id])).manifest);
      final ids = [NetCrypto.idOf(owner.public), admin.id, other.id, _ids('member', _assigned)[7], ''];
      expect((m.granted(admin.id), m.granted(other.id)), (true, false));
      expect(m.permsIn(admin.id, m.spaces.first.seed), CirclePerm.values.toSet());
      _expectAsBefore(m, ids);
      // The owner's next list: the other in, the first out.
      final list = _adminList(owner, [other.id], gv: 2);
      final next = _read(await _sign(m.next(adminGrants: list.grants, grantsVersion: list.gv, grantsSig: list.gs, restart: true), owner));
      expect((next.granted(admin.id), next.granted(other.id)), (false, true));
      expect(next.permsIn(admin.id, m.spaces.first.seed), isNot(contains(CirclePerm.circle)));
      expect((m.granted(admin.id), m.granted(other.id)), (true, false), reason: 'the manifest before it is as it was');
      _expectAsBefore(next, ids);
      // One more name under the owner's old signature: nobody in that list is an admin, however often asked.
      final forged = m.next(adminGrants: {...m.adminGrants, other.id: list.grants[other.id]!});
      for (var i = 0; i < 2; i++) {
        expect((forged.grantsTrusted, forged.granted(admin.id), forged.granted(other.id), forged.canSign(admin.id)), (false, false, false, false));
      }
      _expectAsBefore(forged, ids);
      // A circle from before lists had a signature: each grant stands by its own.
      final old = CircleManifest(owner: m.owner, name: 'x', spaces: m.spaces, adminGrants: {...m.adminGrants, other.id: m.adminGrants[admin.id]!, ids[3]: 'no signature'});
      for (var i = 0; i < 2; i++) {
        expect((old.grantsTrusted, old.granted(admin.id), old.granted(other.id), old.granted(ids[3])), (true, true, false, false));
      }
      _expectAsBefore(old, ids);
      _expectAsBefore(CircleManifest(owner: '', name: 'x', spaces: m.spaces, adminGrants: m.adminGrants), ids, why: 'no owner');
    });

    testWidgets('the same for an admin at this device: someone coming in with the rows on screen', (tester) async {
      final w = await _window(tester, admin: true);
      expect(Circles.instance.bySeed(w.busy.seed)!.manifest.granted(w.me), isTrue);
      expect(find.byType(FlatLine).evaluate().length, greaterThan(10));
      final present = w.room.present.length;
      final checks = CircleManifest.grantChecks;
      await _does(tester, () => unawaited(w.late.open()), heard: () => w.room.present.length > present);
      expect(w.room.present.length, present + 1, reason: 'they are here now');
      _perf('circles1', 'askings about the signature on an admin list or a grant when one more member comes into the open space, seen by an admin (5 admins)', CircleManifest.grantChecks - checks, 'signature askings');
      // Before: 244. The manifest on screen has been asked of each of its admins already.
      expect(CircleManifest.grantChecks - checks, 0);
      // An admin's name is in the admins' colour in the chat, from the moment the owner makes them one until they are none.
      Color? ink(int i) => tester.widgetList<FlatLine>(find.byType(FlatLine)).where((l) => l.name == 'Person $i').first.nameInk;
      expect((ink(9), ink(10)), (null, null), reason: 'their roles have no colour');
      final now = Circles.instance.bySeed(w.busy.seed)!;
      Future<void> admins(List<String> ids, int gv) async {
        final list = _adminList(w.owner, ids, gv: gv);
        final m = (await tester.runAsync(() => _sign(now.manifest.next(adminGrants: list.grants, grantsVersion: list.gv, grantsSig: list.gs, restart: true), w.owner)))!;
        Circles.instance.join(now.copyWith(manifest: _read(m)));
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

    test('a history of 200 messages handed over in a circle\'s space', () async {
      final hub = _Hub();
      final writer = NetKeys.generate();
      final c = await _bigCircle('4', NetKeys.generate(), members: [writer.id], spaces: const ['General']);
      Circles.instance.join(c);
      final general = Circles.instance.bySeed(c.seed)!.channels.first;
      final theirs = HangoutRoom(channel: general, route: _Route(hub, writer.id), name: 'Writer', signer: KeysSigner(writer), store: MemoryHangoutStore());
      Voice.instance.testRoute = _Route(hub, NetKeys.generate().id);
      addTearDown(() async {
        await theirs.close();
        await Voice.instance.heldHangout(general)?.close();
        Voice.instance.clearHangouts();
        Voice.instance.testRoute = null;
        await Circles.instance.clear();
      });
      await theirs.open();
      for (var i = 0; i < 200; i++) {
        theirs.send('Message number $i');
      }
      expect(theirs.messages, hasLength(200));
      // This device comes in after, with the circle's own checks on who is heard (Voice.hangoutFor).
      final room = Voice.instance.hangoutFor(general)!;
      expect(room.shut, isNotNull);
      expect(room.mayPost, isNotNull);
      final hashes = CircleManifest.ownerHashes, parses = CircleRole.parses;
      await room.open();
      for (var i = 0; i < 1200 && room.messages.length < 200; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      final hashed = CircleManifest.ownerHashes - hashes, parsed = CircleRole.parses - parses;
      expect(room.messages, hasLength(200), reason: 'the whole history came');
      expect(room.messages.last.text, 'Message number 199');
      _perf('circles1', 'owner-id hashes while a 200-message history is taken in a circle\'s space (20 roles, 200 assignments, 10 banned)', hashed, 'hashes');
      _perf('circles1', 'roles read from the manifest\'s words for the same history', parsed, 'role parses');
      // Before: 11,232 hashes and 36,040 role parses. Now at most the first asking of this circle's manifest.
      expect(hashed, lessThanOrEqualTo(1));
      expect(parsed, lessThanOrEqualTo(_roles));
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  group('lens-layout2: the roles and who has them are read once', () {
    /// Ten roles with no colour of their own and 200 people with one each, in lists that count their readings.
    ({CircleManifest m, _CountingList<Object?> ro, _CountingMap<String, Object?> ra, List<String> people}) counted() {
      final people = _ids('person', 200);
      final ro = _CountingList<Object?>([for (var i = 0; i < 10; i++) {'id': 'r$i', 'n': 'Role $i', 'h': circleRoleNoHue, 'p': ['w']}]);
      final ra = _CountingMap<String, Object?>({for (final (i, id) in people.indexed) id: ['r${i % 10}']});
      return (m: CircleManifest(owner: '', name: 'x', raw: '{}', extra: {'ro': ro, 'ra': ra}), ro: ro, ra: ra, people: people);
    }

    test('25 rows asking for a name\'s colour, from people whose roles have none', () {
      final f = counted();
      void rows() {
        for (var i = 0; i < 25; i++) {
          // As spaceNameInk asks (lib/ui/calls/hangout_screen.dart): the id they stand for now, then their own.
          expect(f.m.nameHueOf(f.people[i]) ?? f.m.nameHueOf(f.people[i]), isNull);
        }
      }

      final parses = CircleRole.parses;
      rows();
      _perf('lens-layout2', 'readings of the role list for 25 rows\' name colours (10 roles, 200 assignments)', f.ro.takes, 'list readings');
      _perf('lens-layout2', 'roles read from the manifest\'s words for the same 25 rows', CircleRole.parses - parses, 'role parses');
      _perf('lens-layout2', 'readings of the whole assignment map for the same 25 rows', f.ra.reads, 'map readings');
      // Before: 100 readings of the list (1,000 role parses) and 50 of the map, and the same again for every drawing.
      expect(f.ro.takes, 1);
      expect(CircleRole.parses - parses, 10);
      expect(f.ra.reads, 1);
      final was = (f.ro.takes, f.ra.reads);
      rows();
      expect((f.ro.takes, f.ra.reads), was, reason: 'nothing is read again for a second drawing');
      _perf('lens-layout2', 'readings of the role list for the same 25 rows drawn a second time', f.ro.takes - was.$1, 'list readings');
      _perf('lens-layout2', 'readings of the whole assignment map for the same 25 rows drawn a second time', f.ra.reads - was.$2, 'map readings');
      final g = counted();
      final ms = _medianMs(5, () {
        for (var i = 0; i < 10000; i++) {
          g.m.nameHueOf(g.people[i % 200]) ?? g.m.nameHueOf(g.people[i % 200]);
        }
      });
      _perf('lens-layout2', 'time for 10,000 rows\' name colours (median of 5, noisy)', ms, 'ms');
    }, timeout: const Timeout(Duration(minutes: 10)));

    test('the answers are what they were, for manifests of every shape', () async {
      final owner = NetKeys.generate(), admin = NetKeys.generate();
      final ownerKey = NetCrypto.hex(owner.public);
      final grant = NetCrypto.hex(NetCrypto.sign(owner, CircleManifest.grantMessage(ownerKey, admin.id)));
      final people = _ids('person', 12);
      final sp = [
        ..._spaces('3', ['general', 'Lounge', 'Alpha']),
        CircleSpace(seed: '3d' * 32, name: 'Call', kind: SpaceKind.voice, order: 1, section: 'Voice', extra: const {'adm': true}),
        CircleSpace(seed: '3e' * 32, name: 'alpha', kind: SpaceKind.files, order: 2, section: 'Voice'),
      ];
      final shapes = <String, CircleManifest>{
        'nothing said': CircleManifest(owner: ownerKey, name: 'x', spaces: sp),
        'no owner': CircleManifest(owner: '', name: 'x', spaces: sp, extra: _fields(members: people, banned: people.take(2).toList(), space: sp.first.seed)),
        'big': (await _bigCircle('5', owner)).manifest,
        'an admin, bans, kicks and overrides': CircleManifest(owner: ownerKey, name: 'x', spaces: sp, adminGrants: {admin.id: grant}, extra: {
          ..._fields(members: [admin.id, ...people], banned: [people[1], NetCrypto.idOf(owner.public), people[2]], space: sp[3].seed),
          'kk': {people[3]: 5, NetCrypto.idOf(owner.public): 6, people[4]: 'no number'},
          're': ['w', 'v', 'zz'],
          'mg1': {sp.first.seed: {people[5]: 'wf'}},
        }),
        'the wrong shapes': CircleManifest(owner: ownerKey, name: 'x', spaces: sp, extra: {
          'ro': [
            {'id': 'a', 'n': 'A', 'h': 'blue', 'p': ['w', 'r']},
            'not a role',
            {'id': 'a', 'n': 'A again'},
            {'id': 'b', 'n': ' ', 'p': ['w']},
            {'id': 'c', 'n': 'C', 'h': 'no such hue', 'p': 'w'},
            {'id': 'd', 'n': 'D', 'h': circleRoleNoHue},
          ],
          'ra': {people[0]: ['a', 'gone', 7, 'd'], people[1]: 'a', people[2]: ['gone'], people[3]: ['d', 'c'], admin.id: ['a']},
          'rm': [people[6], 9, null],
          'kk': 'nobody',
          'pl': {'claude': {'on': 1}, 'codex': 'yes', 'pack': {'on': true, 'k': 'seven'}},
          'po': {sp.first.seed: {'a': 'w/', 'gone': 'w/', '@': 'nothing', 'c': '/w'}, sp[1].seed: 'nothing', 'f' * 64: {'@': '/w'}},
        }),
      };
      for (final e in shapes.entries) {
        final ids = [NetCrypto.idOf(owner.public), admin.id, ...people, _ids('member', 3).last, ''];
        // As made on this device, and as read back from its words.
        _expectAsBefore(e.value, ids, why: e.key);
        _expectAsBefore(_read(e.value), ids, why: '${e.key}, read back');
        // Asked a second time, the same.
        _expectAsBefore(e.value, ids, why: '${e.key}, again');
      }
    });
  });

  group('lens-layout2: changing who has a role starts from a copy', () {
    test('a batch of role changes changes the next manifest alone, and one refused half-way changes nothing', () async {
      final owner = NetKeys.generate(), first = NetKeys.generate(), second = NetKeys.generate();
      final circles = Circles.forTest(signer: KeysSigner(owner), route: _Route(_Hub(), owner.id));
      addTearDown(circles.clear);
      final seed = (await circles.make(name: 'Circle'))!.seed;
      Circle current() => circles.bySeed(seed)!;
      circles.noteSeen(current(), {first.id: 'Sam', second.id: 'Lee'});
      final low = CircleRole.make('Members'), badge = CircleRole.make('Founders');
      for (final role in [low, badge]) {
        expect(await circles.saveRole(current(), role), isTrue);
      }
      expect(await circles.changeMemberRoles(current(), {first.id}, RoleAction.add, badge.id), isTrue);
      final old = current();
      final kept = old.manifest.roleAssignments;
      expect(kept, {first.id: [badge.id]});
      expect(await circles.changeMemberRoles(old, {first.id, second.id}, RoleAction.add, low.id), isTrue);
      expect(current().manifest.roleAssignments, {first.id: [low.id, badge.id], second.id: [low.id]});
      expect(identical(old.manifest.roleAssignments, kept), isTrue);
      expect(kept, {first.id: [badge.id]}, reason: 'the manifest it started from is as it was');
      expect(old.manifest.rolesOf(second.id), isEmpty);
      // The owner can't be given a role this way: the batch is refused after its first member was worked out.
      final before = current();
      expect(await circles.changeMemberRoles(before, {second.id, owner.id}, RoleAction.add, badge.id), isFalse);
      expect(identical(current(), before), isTrue);
      expect(before.manifest.roleAssignments, {first.id: [low.id, badge.id], second.id: [low.id]});
      expect(before.manifest.rolesOf(second.id), [low]);
    });
  });

  group('lens-state8: a heard manifest\'s signature is checked only where it could be taken, and once', () {
    test('a room that holds version 5 hears it twenty times more, then version 6', () async {
      final owner = NetKeys.generate();
      final ownerKey = NetCrypto.hex(owner.public);
      var m = CircleManifest(owner: ownerKey, name: 'Night Owls', version: 4, spaces: _spaces('2', ['General']));
      final v5 = await _sign(m = m.next(), owner);
      final v6 = await _sign(m.next(name: 'Night Owls!'), owner);
      expect((v5.version, v6.version), (5, 6));
      var held = Circle(seed: '2' * 64, owner: ownerKey, manifest: _read(v5));
      final before = NetCrypto.verifications;
      for (var i = 0; i < 20; i++) {
        // Each as the room reads it from what was said (Circles' room, on 'circle').
        final got = CircleManifest.fromJson(jsonDecode(jsonEncode(v5.toJson())))!;
        expect(got.follows(held.manifest, held.owner), isFalse);
      }
      final stale = NetCrypto.verifications - before;
      final got = CircleManifest.fromJson(jsonDecode(jsonEncode(v6.toJson())))!;
      // The room asks whether it follows, then the circle takes it (Circles._heard, Circle.merged).
      expect(got.follows(held.manifest, held.owner), isTrue);
      held = held.merged(got)!;
      expect(held.manifest.version, 6);
      expect(held.name, 'Night Owls!');
      _perf('lens-state8', 'signature checks for 20 hearings of the manifest already held', stale, 'verifications');
      _perf('lens-state8', 'signature checks for those and one newer manifest heard and taken', NetCrypto.verifications - before, 'verifications');
      // Before: 20 for what was held already, and two for the one taken.
      expect(stale, 0);
      expect(NetCrypto.verifications - before, 1);
    });

    test('what follows is what followed before: owner, admin and stranger, older and newer, signed well and badly', () async {
      final owner = NetKeys.generate(), other = NetKeys.generate(), admin = NetKeys.generate(), stranger = NetKeys.generate();
      final ownerKey = NetCrypto.hex(owner.public), otherKey = NetCrypto.hex(other.public);
      final grant = NetCrypto.hex(NetCrypto.sign(owner, CircleManifest.grantMessage(ownerKey, admin.id)));
      // The ordering as it was: believed first, then whether it is newer.
      bool followed(CircleManifest m, CircleManifest current, String o) {
        if (!_refTrustedFor(m, o) || m.version >= CircleManifest.versionCap) return false;
        final newer = m.grantsVersion != current.grantsVersion ? m.grantsVersion > current.grantsVersion : m.version > current.version;
        if (!newer) return false;
        if (m.by == m.ownerId || !current.isSigned) return true;
        return m.grantsVersion == current.grantsVersion && mapEquals(m.adminGrants, current.adminGrants);
      }

      CircleManifest at(String o, int version, {Map<String, String> grants = const {}}) => CircleManifest(owner: o, name: 'x', version: version, adminGrants: grants);
      final held = await _sign(at(ownerKey, 5, grants: {admin.id: grant}), owner);
      final heldNoAdmins = await _sign(at(ownerKey, 5), owner);
      final unsigned = at(ownerKey, 5, grants: {admin.id: grant});
      var cases = 0, yes = 0;
      for (final o in [ownerKey, otherKey]) {
        for (final version in [4, 5, 6]) {
          for (final signer in [owner, admin, stranger]) {
            for (final good in [true, false]) {
              var m = await _sign(at(o, version, grants: {admin.id: grant}), signer);
              // A bad one: the same words under a signature made for other words.
              if (!good) m = CircleManifest.fromJson({...m.toJson(), 's': (await _sign(at(o, version + 100), signer)).sig})!;
              for (final current in [held, heldNoAdmins, unsigned]) {
                // A manifest read afresh for each asking, as the room's is.
                final a = _read(m), b = _read(m);
                final was = followed(a, current, ownerKey);
                final why = 'owner ${o == ownerKey ? 'the same' : 'another'}, v$version, signed by ${signer == owner ? 'the owner' : signer == admin ? 'an admin' : 'a stranger'}, ${good ? 'well' : 'badly'}';
                expect(b.follows(current, ownerKey), was, reason: why);
                // Asked again of the same manifest, and of each owner in turn: the kept check answers for neither.
                expect(b.follows(current, ownerKey), was, reason: '$why, asked again');
                for (final asked in [otherKey, ownerKey, otherKey, '']) {
                  expect(b.trustedFor(asked), _refTrustedFor(m, asked), reason: '$why, believed for ${asked == ownerKey ? 'the owner' : 'another'}');
                }
                final as_ = Circle(seed: '2' * 64, owner: ownerKey, manifest: current);
                expect(as_.merged(b)?.manifest, was ? same(b) : isNull, reason: '$why, taken');
                cases++;
                if (was) yes++;
              }
            }
          }
        }
      }
      expect(cases, 108);
      expect(yes, greaterThan(0));
      expect(yes, lessThan(cases));
      // A forged newer one is checked, and refused.
      // The owner's name and key on words the owner never signed.
      final forged = _read(CircleManifest.fromJson({...(await _sign(at(ownerKey, 7), owner)).toJson(), 's': (await _sign(at(ownerKey, 8), stranger)).sig})!);
      var before = NetCrypto.verifications;
      expect(forged.follows(held, ownerKey), isFalse);
      expect(Circle(seed: '2' * 64, owner: ownerKey, manifest: held).merged(forged), isNull);
      _perf('lens-state8', 'signature checks for a forged newer manifest, heard and then offered to the circle', NetCrypto.verifications - before, 'verifications');
      // Before: two. It is still checked, once.
      expect(NetCrypto.verifications - before, 1);
      expect(forged.trustedFor(ownerKey), isFalse);
      // The same words under the owner's own signature are taken.
      final real = _read(await _sign(at(ownerKey, 7), owner));
      expect(real.follows(held, ownerKey), isTrue);
      expect(Circle(seed: '2' * 64, owner: ownerKey, manifest: held).merged(real)?.manifest, same(real));
      // One numbered as high as numbers go is refused whoever signed it.
      final top = await _sign(at(ownerKey, CircleManifest.versionCap), owner);
      before = NetCrypto.verifications;
      expect(top.follows(held, ownerKey), isFalse);
      _perf('lens-state8', 'signature checks for a manifest numbered at the cap', NetCrypto.verifications - before, 'verifications');
      // Before: one.
      expect(NetCrypto.verifications - before, 0);
    });

    test('one signed wrongly in any way is believed for nobody, asked once or again', () async {
      final owner = NetKeys.generate(), other = NetKeys.generate();
      final ownerKey = NetCrypto.hex(owner.public);
      final signed = await _sign(CircleManifest(owner: ownerKey, name: 'x', version: 5), owner);
      final words = signed.toJson();
      final held = await _sign(CircleManifest(owner: ownerKey, name: 'x', version: 4), owner);
      CircleManifest said(Map<String, Object?> change) => CircleManifest.fromJson({...words, ...change})!;
      final cases = <String, (CircleManifest, bool)>{
        'as it was signed': (said(const {}), true),
        'no signer': (said(const {'by': null}), false),
        'no key': (said(const {'k': null}), false),
        'no signature': (said(const {'s': null}), false),
        'nothing of a signature at all': (said(const {'by': null, 'k': null, 's': null}), false),
        'a key that is no key': (said(const {'k': 'not hex'}), false),
        'a signature that is none': (said(const {'s': 'not hex'}), false),
        'half a signature': (said({'s': signed.sig!.substring(0, 64)}), false),
        'another\'s key': (said({'k': NetCrypto.hex(other.public)}), false),
        'another\'s key and id, the owner\'s signature': (said({'k': NetCrypto.hex(other.public), 'by': other.id}), false),
        'the owner\'s key under another\'s id': (said({'by': other.id}), false),
        'other words': (said({'b': signed.raw.replaceFirst('"n":"x"', '"n":"y"')}), false),
      };
      for (final MapEntry(key: why, value: (m, good)) in cases.entries) {
        for (var i = 0; i < 2; i++) {
          expect(m.trustedFor(ownerKey), good, reason: '$why, asking ${i + 1}');
          expect(m.trustedFor(ownerKey), _refTrustedFor(m, ownerKey), reason: '$why, asking ${i + 1}');
          expect(m.trustedFor(NetCrypto.hex(other.public)), isFalse, reason: '$why, for another');
          expect(m.follows(held, ownerKey), good, reason: '$why, following, asking ${i + 1}');
        }
      }
    });

    test('the same in a circle\'s own room: a member is said what it holds twenty times, then something newer', () async {
      final owner = NetKeys.generate(), member = NetKeys.generate();
      final hub = _Hub();
      final hers = _Route(hub, member.id);
      final mine = Circles.forTest(signer: KeysSigner(owner), route: _Route(hub, owner.id));
      final theirs = Circles.forTest(signer: KeysSigner(member), route: hers);
      addTearDown(() async {
        await mine.clear();
        await theirs.clear();
      });
      final c = (await mine.make(name: 'Night Owls'))!;
      theirs.join(Circle.fromLink(c.link)!);
      CircleManifest held() => theirs.bySeed(c.seed)!.manifest;
      Future<void> until(bool Function() what) async {
        for (var i = 0; i < 800 && !what(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        expect(what(), isTrue);
      }

      // Come in by the link alone, she asks for the circle and is answered.
      await until(() => held().isSigned && held().version == c.manifest.version);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      var said = 0;
      final sub = hers.packets.where((p) => p.room == c.room).listen((_) => said++);
      addTearDown(sub.cancel);
      final room = mine.roomOf(c)!;
      final now = held();
      var before = NetCrypto.verifications;
      for (var i = 0; i < 20; i++) {
        room.say(mine.bySeed(c.seed)!.manifest);
      }
      await until(() => said >= 20);
      // Before: 20.
      expect(NetCrypto.verifications - before, 0);
      expect(identical(held(), now), isTrue, reason: 'she holds what she held');
      final next = await _sign(now.next(name: 'Night Owls!'), owner);
      before = NetCrypto.verifications;
      room.say(next);
      await until(() => said >= 21);
      // Before: two.
      expect(NetCrypto.verifications - before, 1);
      expect((held().version, held().name), (now.version + 1, 'Night Owls!'));
      // A forged one, newer still, is not taken.
      final forged = CircleManifest.fromJson({...(await _sign(next.next(name: 'Taken over'), member)).toJson(), 'by': owner.id, 'k': NetCrypto.hex(owner.public)})!;
      room.say(forged);
      await until(() => said >= 22);
      expect((held().version, held().name), (now.version + 1, 'Night Owls!'));
    });
  });
}
