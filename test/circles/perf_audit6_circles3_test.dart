import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:uplink_crypto/account_crypto.dart' show AccountBackup;
import 'package:ghost_messaging/app/app_seen.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/mentions.dart' show Mention;
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/me/me.dart' show AppMeStore;
import 'package:uplink_routes/carrier.dart' show CarrierState;
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/tldr/tldr.dart' show TldrDay;
import 'package:ghost_messaging/ui/circles/circle_list.dart' show CircleBanner;
import 'package:ghost_messaging/ui/circles/circle_screen.dart';
import 'package:ghost_messaging/ui/circles/new_circle.dart' show circlePeople;
import 'package:ghost_messaging/ui/command_palette/command_palette.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/initial_replay.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../inbox/inbox_account_helper_test.dart' show FakeHelper;
import '../inbox/inbox_account_helper_test.dart' as helper show msg, settle;
import '../support/hub_pair.dart';
import '../support/list_harness.dart';
import '../support/relay_net.dart';

/// What a circle's joins, its list's old versions, its members' names, its banner and its unread counts cost (the sixth
/// performance audit's second pass, batch "circles3"), and that who may have a circle's key, who is banned and who has
/// left come out the same at every moment and after a crash at any point. Each number is printed as
/// `PERF|<finding>|<what>|<number>|<unit>`.
void _perf(String finding, String what, num n, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$n|$unit');
}

/// The four records a join heard in a circle's room is noted in.
const _joinKeys = ['circles_last_join', 'circles_seen', 'circles_system', 'circles_joins'];

/// The phone's store stood in for: every choice as it was last handed over to be written, each writing in order with
/// how long it was, and what a paired phone is told of circles.
class _Kept implements SmsCalls, PhoneSide {
  final values = <String, String>{};
  final log = <({String key, int chars})>[];
  final told = <Map<Object?, Object?>>[];

  /// Off while a test reads back what is kept, so that is not taken for something the app wrote.
  bool _watching = true;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (!_watching) return null;
    final args = (arguments as Map?) ?? const {};
    if (method == 'setPref') {
      values[args['key'] as String] = args['value'] as String;
      log.add((key: args['key'] as String, chars: (args['value'] as String).length));
    } else if (method == 'voice') {
      told.add(args['what'] as Map);
    }
    return null;
  }

  int calls(String key) => log.where((e) => e.key == key).length;
  int chars(String key) => log.where((e) => e.key == key).fold(0, (n, e) => n + e.chars);

  /// The app's choices as the next start reads them, had the app ended with only [written] (now's) on the disk.
  AppState restarted([Map<String, String>? written]) {
    _watching = false;
    final app = AppState();
    (written ?? values).forEach(app.keep);
    _watching = true;
    return app;
  }
}

/// The same on a computer paired with a phone, which is told of every circle ([Sms.paired]); speaking as the phone does
/// ([Sms.ownNetwork]), so that no key of its own is made for the hub.
class _Paired implements SmsCalls, OwnNetworkCalls {
  _Paired(this.kept);
  final _Kept kept;
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) => kept.invokeMethod<T>(method, arguments);
}

/// A relay of one process: what one says, everyone else in the room hears (as test/ui/shell/perf_audit6_shell_test.dart has it).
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

/// A way to a relay nobody is on, whose own id can change as it does when a room is put on another ([HangoutRoom.me]).
class _NoRoute implements VoiceRoute {
  _NoRoute(this.me);
  @override
  String me;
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

/// Someone on a real relay in memory (as test/circles/circle_join_gaps_test.dart has them), with choices of their own.
class _Person {
  _Person(this.keys, this.hub, this.circles);
  final NetKeys keys;
  final HubCarrier hub;
  final Circles circles;
  String get id => keys.id;
  Circle held(Circle c) => circles.bySeed(c.seed)!;
}

int get _now => DateTime.now().millisecondsSinceEpoch;

/// Longer than what is gathered for a moment waits.
Future<void> _quiet() => Future<void>.delayed(InitialReplay.quiet + const Duration(milliseconds: 150));

/// What was said in a room has reached everyone in it.
Future<void> _heard() => Future<void>.delayed(const Duration(milliseconds: 2));

Future<void> _until(bool Function() ok, String why, {Duration within = const Duration(seconds: 15)}) async {
  final end = DateTime.now().add(within);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail(why);
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

Circle _copy(Circle c) => Circle.fromJson(jsonDecode(jsonEncode(c.toJson())))!;

Future<CircleManifest> _signedBy(NetKeys by, CircleManifest m) => m.signedBy(by.id, by.public, (b) async => NetCrypto.sign(by, b));

/// A circle of [owner]'s with one space, its first list signed, with [extra] in it.
Future<Circle> _club(NetKeys owner, {String name = 'Night Owls', Map<String, Object?> extra = const {}}) async {
  final key = NetCrypto.hex(owner.public);
  final m = CircleManifest(owner: key, version: 1, name: name, hue: 'indigo', icon: 'book', spaces: [CircleSpace.make('General', kind: SpaceKind.text)], extra: extra);
  return Circle(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), owner: key, manifest: await _signedBy(owner, m));
}

/// [m]'s next version with [ids] its admins, on [owner]'s word.
CircleManifest _admins(NetKeys owner, CircleManifest m, Set<String> ids) {
  final grants = {for (final id in ids) id: NetCrypto.hex(NetCrypto.sign(owner, CircleManifest.grantMessage(m.owner, id)))};
  final gv = m.grantsVersion + 1;
  return m.next(adminGrants: grants, grantsVersion: gv, grantsSig: NetCrypto.hex(NetCrypto.sign(owner, CircleManifest.grantsMessage(m.owner, gv, grants))), restart: true);
}

/// An unsigned circle whose seed is made of [digit], for the screens.
Circle _plain(String digit, String name, {int spaces = 1, Map<String, Object?> extra = const {}}) => Circle(
      seed: digit * 64,
      owner: '',
      manifest: CircleManifest(owner: '', version: 1, name: name, hue: 'indigo', icon: 'sparkles', extra: extra, spaces: [
        for (var i = 0; i < spaces; i++) CircleSpace(seed: '$digit${i.toRadixString(16).padLeft(2, '0')}f' * 16, name: 'Space $i', kind: SpaceKind.text, order: i),
      ]),
    );

HangoutMessage _said(String id, String from, String name, int at, {PluginChatNote? note, List<Mention> mentions = const []}) =>
    HangoutMessage(id: id, from: from, name: name, text: 'Hello', at: at, note: note, mentions: mentions);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final before = Sms.calls;
  tearDown(() => Sms.calls = before);

  group('circles31 and circles33: old joins heard as a circle is entered', () {
    late _Kept kept;
    setUp(() => Sms.calls = kept = _Kept());

    const joins = 300, elsewhere = 3000;

    test('$joins old joins, with $elsewhere people already seen in other circles', () async {
      final app = AppState();
      String id(int circle, int person) => NetCrypto.hex(NetCrypto.sha256(utf8.encode('$circle $person'))).substring(0, 32);
      app.set('circles_seen', jsonEncode({for (var i = 0; i < 10; i++) '$i' * 64: {for (var p = 0; p < elsewhere ~/ 10; p++) id(i, p): 'Person $p of $i'}}));
      final c = await _club(NetKeys.generate());
      final circles = Circles.forTest(app: app)..join(c);
      addTearDown(circles.clear);
      var told = 0, appTold = 0;
      circles.addListener(() => told++);
      app.addListener(() => appTold++);
      kept.log.clear();
      final first = _now - 3600000;
      for (var i = 0; i < joins; i++) {
        circles.heardJoined(c, id(99, i), 'Joiner $i', first + i);
      }
      // Whoever reads the circles here has them all at once.
      expect(circles.joinsIn(c), hasLength(joins));
      expect(circles.seenIn(c), hasLength(joins));
      expect(circles.systemNotesIn(c), hasLength(200), reason: 'the newest 200 are kept');
      expect(circles.mayHaveKey(c.seed, id(99, 0)), isTrue);
      expect((told, appTold), (0, 0));
      await _quiet();
      _perf('circles31', 'times the four records of all circles were encoded and written for $joins old joins heard in one circle', [for (final k in _joinKeys) kept.calls(k)].fold(0, (a, b) => a + b), 'writes');
      _perf('circles31', 'characters of JSON made for those $joins old joins (four records, $elsewhere people already seen in other circles)', [for (final k in _joinKeys) kept.chars(k)].fold(0, (a, b) => a + b), 'characters');
      _perf('circles33', 'times the record of everyone seen (circles_seen) was encoded for those $joins old joins', kept.calls('circles_seen'), 'encodings');
      _perf('circles33', 'characters of circles_seen made for those $joins old joins', kept.chars('circles_seen'), 'characters');
      expect((told, appTold), (1, 0), reason: 'who draws the circles is told once, and the whole app never');
      expect({for (final k in _joinKeys) k: kept.calls(k)}, {for (final k in _joinKeys) k: 1}, reason: 'each record once, for all of them');

      // What is on the disk, and the next start with it.
      Object? on(String key) => (jsonDecode(kept.values[key]!) as Map)[c.seed];
      final when = {for (var i = 0; i < joins; i++) id(99, i): first + i};
      expect(on('circles_last_join'), when);
      expect(on('circles_joins'), when);
      expect(on('circles_seen'), {for (var i = 0; i < joins; i++) id(99, i): 'Joiner $i'});
      expect((jsonDecode(kept.values['circles_seen']!) as Map).length, 11, reason: 'the other ten circles\' people with them');
      final next = Circles.forTest(app: kept.restarted());
      expect(next.joinsIn(c), circles.joinsIn(c));
      expect(next.seenIn(c), circles.seenIn(c));
      expect(next.seenIn(_plain('3', 'Other')), circles.seenIn(_plain('3', 'Other')));
      expect([for (final n in next.systemNotesIn(c)) jsonEncode(n)], [for (final n in circles.systemNotesIn(c)) jsonEncode(n)]);
      expect(next.joinedAt(c.seed), circles.joinedAt(c.seed));
    });

    test('someone who comes in now is written in the same turn, and told of', () async {
      final app = AppState();
      final c = await _club(NetKeys.generate());
      final circles = Circles.forTest(app: app)..join(c);
      addTearDown(circles.clear);
      final news = <CircleJoin>[];
      final sub = circles.joined.listen(news.add);
      addTearDown(sub.cancel);
      var told = 0;
      circles.addListener(() => told++);
      // One from before first, which waits with nobody.
      circles.heardJoined(c, 'early', 'Early Bird', _now - 60000);
      circles.heardJoined(c, 'maya', 'Maya', _now + 1000);
      expect(told, 1);
      for (final k in _joinKeys) {
        expect(kept.values[k], contains('maya'), reason: '$k, in the same turn');
        expect(kept.values[k], contains('early'), reason: '$k is the whole record');
      }
      await _heard();
      expect([for (final j in news) j.id], ['maya']);
    });

    test('the joins that tell nobody (one\'s own, a banned one\'s, a known one\'s return) are noted all the same', () async {
      final app = AppState();
      final me = NetKeys.generate();
      final c = await _club(NetKeys.generate(), extra: {'rm': ['banned']});
      final circles = Circles.forTest(app: app, signer: KeysSigner(me))..join(c);
      addTearDown(circles.clear);
      final at = _now - 60000;
      circles.heardJoined(c, 'maya', 'Maya', at);
      await _quiet();
      var told = 0;
      circles.addListener(() => told++);
      circles.heardJoined(c, me.id, 'Me', at + 1);
      circles.heardJoined(c, 'banned', 'Sam', at + 2);
      circles.heardJoined(c, 'maya', 'Maya', at + 3);
      expect(circles.mayHaveKey(c.seed, 'banned'), isFalse);
      await _quiet();
      expect(told, 0, reason: 'nothing here for anyone to draw');
      expect((jsonDecode(kept.values['circles_last_join']!) as Map)[c.seed], {'maya': at + 3, me.id: at + 1, 'banned': at + 2});
      expect((jsonDecode(kept.values['circles_joins']!) as Map)[c.seed], {'maya': at});
      expect(circles.seenIn(c).keys, isNot(contains('banned')));
    });

    test('who may have the key after a crash at any moment is as it was then, and for whoever was only just heard of, as before they were', () async {
      final random = math.Random(31);
      final owner = NetKeys.generate(), me = NetKeys.generate();
      final app = AppState();
      final c = await _club(owner);
      final circles = Circles.forTest(app: app, signer: KeysSigner(me))..join(c);
      addTearDown(circles.clear);
      final people = [for (var i = 0; i < 8; i++) 'person-$i', owner.id, me.id, 'nobody'];
      // In the life of the circle before this device came into it: joins, bans, kicks and admins, in turn or not.
      var clock = _now - 7200000, behind = 0, crashes = 0;
      var m = c.manifest;
      final waiting = <String>{};
      void look(String after) {
        final next = Circles.forTest(app: kept.restarted(), signer: KeysSigner(me));
        final now = circles.bySeed(c.seed)!;
        crashes++;
        expect(next.bySeed(c.seed)!.manifest.raw, now.manifest.raw, reason: after);
        for (final id in people) {
          final live = circles.mayHaveKey(c.seed, id), there = next.mayHaveKey(c.seed, id);
          expect(next.isOut(now, id), circles.isOut(now, id), reason: '$after: whether $id is out');
          if (there != live) {
            behind++;
            expect(live, isTrue, reason: '$after: $id would be let have the key by a crash');
            expect(waiting, contains(id), reason: '$after: $id is known on the disk');
            expect(now.manifest.kickedAt(id), isNull, reason: '$after: $id was kicked, and whether they are back is on the disk at once');
          }
        }
      }

      for (var step = 0; step < 160; step++) {
        clock += 1000;
        final id = people[random.nextInt(8)];
        final what = random.nextInt(10);
        if (what < 6) {
          circles.heardJoined(circles.bySeed(c.seed)!, id, 'P $id', clock - random.nextInt(3) * 1500);
          waiting.add(id);
          look('step $step, $id joined');
          continue;
        }
        m = await _signedBy(owner, switch (what) {
          6 => m.next(extra: m.withKicked(id, clock)),
          7 => m.next(extra: m.withRemoved(id, back: m.isRemoved(id))),
          8 => _admins(owner, m, {for (final p in people.take(8)) if (random.nextInt(4) == 0 && !m.isRemoved(p)) p}),
          _ => m.next(name: 'Night Owls $step'),
        });
        circles.putForTest(circles.bySeed(c.seed)!.copyWith(manifest: m));
        expect(circles.bySeed(c.seed)!.manifest.raw, m.raw);
        waiting.clear();
        look('step $step, version ${m.version} (${const ['a kick', 'a ban or its end', 'the admins', 'the name'][what - 6]})');
        if (random.nextInt(6) == 0) {
          await _quiet();
          waiting.clear();
          look('step $step, a moment on');
        }
      }
      await _quiet();
      waiting.clear();
      look('at the end');
      _perf('circles31', 'times in $crashes crashes, one after each word of a circle\'s past, that someone only just heard of was not yet known on the disk (the relay hands their join over again)', behind, 'people');
    });

    test('put away, what waits is written there and then', () async {
      final app = AppState();
      final c = await _club(NetKeys.generate());
      final circles = Circles.forTest(app: app)..join(c);
      addTearDown(circles.clear);
      addTearDown(() => AppSeen.set(true));
      circles.heardJoined(c, 'maya', 'Maya', _now - 60000);
      AppSeen.set(false);
      for (final k in _joinKeys) {
        expect(kept.values[k], contains('maya'), reason: k);
      }
      final written = kept.log.length;
      await _quiet();
      expect(kept.log, hasLength(written), reason: 'and not once more');
    });
  });

  group('on a real relay, which hands a newcomer what the circle\'s room kept', () {
    late _Kept kept;
    late MemoryHub box;
    final people = <_Person>[];
    setUp(() {
      Sms.calls = kept = _Kept();
      box = RelayNet().relay('box.test');
    });
    tearDown(() async {
      for (final p in people) {
        await p.circles.clear();
        await p.hub.stop();
      }
      people.clear();
    });

    Future<_Person> person(String name, {AppState? app, void Function(String room, int at)? cursor}) async {
      final keys = NetKeys.generate();
      final hub = HubCarrier(url: box.url, signer: KeysSigner(keys), dial: box.dial)..rememberJoinedAt = cursor;
      await hub.start();
      await _until(() => hub.state.value == CarrierState.up, '$name never connected');
      final p = _Person(keys, hub, Circles.forTest(signer: KeysSigner(keys), route: HubVoiceRoute(hub), app: app, name: name));
      people.add(p);
      return p;
    }

    test('the joins it hands over are written before its place in the room is remembered', () async {
      final ana = await person('Ana');
      final c = (await ana.circles.make(name: 'Book club'))!;
      await ana.circles.roomOf(c)!.joined;
      final members = [for (final n in ['Bea', 'Cy', 'Dee', 'Eli']) await person(n)];
      for (final p in members) {
        p.circles.join(_copy(ana.held(c)));
      }
      await _until(() => ana.circles.joinsIn(c).length == members.length, 'Ana heard ${ana.circles.joinsIn(c).length} of them');
      for (final p in [ana, ...members]) {
        await p.hub.stop();
      }
      // Lee's place in the room is written where the records are: what is on the disk as it is remembered.
      final app = AppState();
      Map<String, String>? atPlace;
      var written = 0;
      final lee = await person('Lee', app: app, cursor: (room, at) {
        if (room != c.room || atPlace != null) return;
        atPlace = {...kept.values};
        written = kept.log.length;
      });
      lee.circles.join(_copy(ana.held(c)));
      await _until(() => atPlace != null, 'Lee\'s place in the room was never remembered');
      expect(lee.circles.joinsIn(c).keys.toSet(), {for (final p in members) p.id});
      final next = Circles.forTest(app: kept.restarted(atPlace), signer: KeysSigner(lee.keys));
      expect(next.joinsIn(c), lee.circles.joinsIn(c), reason: 'the relay does not hand these over again');
      expect(next.seenIn(c), lee.circles.seenIn(c));
      expect(next.systemNotesIn(c), hasLength(members.length));
      for (final p in members) {
        expect(next.mayHaveKey(c.seed, p.id), isTrue);
      }
      expect((jsonDecode(atPlace!['circles_last_join']!) as Map)[c.seed], hasLength(members.length));
      await _quiet();
      expect([for (final e in kept.log.skip(written)) if (_joinKeys.contains(e.key)) e.key], isEmpty, reason: 'and nothing of them is left for later');
    });

    test('the versions of a list it kept, as a circle is entered by its link', () async {
      const versions = 50;
      final ana = await person('Ana');
      final c = (await ana.circles.make(name: 'Book club'))!;
      await ana.circles.roomOf(c)!.joined;
      // Named, coloured and given its spaces, moved about: what setting up a circle is.
      for (var v = 1; v < versions; v++) {
        final now = ana.held(c);
        final ok = switch (v % 5) {
          0 => await ana.circles.edit(now, name: 'Book club $v'),
          1 => await ana.circles.addSpace(now, 'Room $v', kind: SpaceKind.text) != null,
          2 => await ana.circles.edit(now, hue: circleHues[v % circleHues.length], icon: v.isEven ? 'book' : 'users'),
          3 => await ana.circles.moveSpace(now, now.spaces.last.seed, 0),
          _ => await ana.circles.edit(now, icon: 'sparkles', name: 'The book club $v'),
        };
        expect(ok, isTrue, reason: 'change $v');
      }
      final newest = ana.held(c).manifest;
      expect(newest.version, versions);
      await _heard();
      await ana.hub.stop();

      final app = AppState();
      Sms.calls = _Paired(kept);
      final (told, others) = (<int>[], <int>[]);
      Map<String, String>? atPlace;
      final lee = await person('Lee', app: app, cursor: (room, at) {
        if (room == c.room) atPlace ??= {...kept.values};
      });
      final heard = <int>[];
      lee.circles.joinLink(ana.held(c).link);
      kept
        ..log.clear()
        ..told.clear();
      app.addListener(() => told.add(lee.held(c).manifest.version));
      lee.circles.addListener(() {
        others.add(lee.held(c).manifest.version);
        if (heard.lastOrNull != lee.held(c).manifest.version) heard.add(lee.held(c).manifest.version);
      });
      await _until(() => lee.held(c).manifest.version == versions, 'Lee holds version ${lee.held(c).manifest.version}');
      await _until(() => atPlace != null, 'Lee\'s place in the room was never remembered');
      // The disk has the newest before the relay is told not to hand it over again.
      expect(Circles.forTest(app: kept.restarted(atPlace)).bySeed(c.seed)!.manifest.raw, newest.raw);
      await _quiet();
      _perf('circles32', 'times the whole app was told as a circle entered by its link heard the $versions versions of its list the relay kept', told.length, 'AppState notifications');
      _perf('circles32', 'times every circle was encoded and written for them', kept.calls('circles'), 'writes');
      _perf('circles32', 'times a paired phone was sent the whole circle for them', kept.told.where((w) => w['op'] == 'circle').length, 'calls');
      _perf('circles32', 'times who draws the circles was told for them', others.length, 'Circles notifications');
      expect(told.last, versions);
      // Once for the first, and once for all that came in each quarter of a second: a few, and on a slow machine a few more.
      expect([told.length, others.length, kept.calls('circles'), kept.told.where((w) => w['op'] == 'circle').length], everyElement(lessThan(versions ~/ 2)));

      // The same at the end, here, on the disk, in the room and on the phone.
      expect(lee.held(c).manifest.raw, newest.raw);
      expect([for (final s in lee.held(c).channels) '${s.seed} ${s.name}'], [for (final s in ana.held(c).channels) '${s.seed} ${s.name}']);
      expect(lee.circles.roomOf(c)!.circle.manifest.raw, newest.raw);
      expect(Circles.forTest(app: kept.restarted()).bySeed(c.seed)!.manifest.raw, newest.raw);
      expect(Circle.fromJson(kept.told.lastWhere((w) => w['op'] == 'circle')['c'])!.manifest.raw, newest.raw);
      expect([for (final s in Voice.instance.circled) s.seed], [for (final s in ana.held(c).channels) s.seed]);
      expect(lee.circles.loadingSpaces(lee.held(c)), isFalse);
      expect(lee.circles.systemNotesIn(c).where((n) => n.kind != SystemNoteKind.joined), isEmpty);
    });
  });

  group('circles32: the versions of a list, one by one', () {
    late _Kept kept;
    setUp(() => Sms.calls = _Paired(kept = _Kept()));

    /// Whoever holds the list, in the circle's room, to say its versions there.
    Future<CircleRoom> speaker(_Hub hub, NetKeys owner, Circle c) async {
      final r = CircleRoom(circle: c, route: _Route(hub, owner.id), onManifest: (_, _) {});
      await r.open();
      addTearDown(r.close);
      return r;
    }

    test('after each version, who may have the key, who is out and which key is newest are as when each is taken alone, and after a crash there too', () async {
      final random = math.Random(32);
      final owner = NetKeys.generate(), me = NetKeys.generate();
      final hub = _Hub();
      final c = await _club(owner);
      final room = await speaker(hub, owner, c);
      final app = AppState();
      final circles = Circles.forTest(app: app, signer: KeysSigner(me), route: _Route(hub, me.id));
      addTearDown(circles.clear);
      // Each version taken alone, with the whole bookkeeping, as it was for every one.
      final one = Circles.forTest(signer: KeysSigner(me));
      circles.joinLink(c.link);
      one.join(Circle.fromLink(c.link)!);
      await _until(() => circles.roomOf(c)?.inAt != null, 'never got into the room');
      final people = [for (var i = 0; i < 6; i++) 'person-$i', owner.id, me.id, 'nobody'];
      for (final (i, p) in people.take(4).indexed) {
        circles.heardJoined(circles.bySeed(c.seed)!, p, 'P $i', _now - 9000000 + i * 1000);
        one.heardJoined(one.bySeed(c.seed)!, p, 'P $i', _now - 9000000 + i * 1000);
      }
      kept.log.clear();
      var m = c.manifest, epoch = 0, heard = 0;
      final clock = _now - 7200000;
      for (var step = 0; step < 90; step++) {
        final id = people[random.nextInt(6)];
        final what = random.nextInt(14);
        if (step > 0) {
          m = await _signedBy(owner, switch (what) {
            0 => m.next(extra: m.withKicked(id, clock + step * 1000)),
            1 => m.next(extra: m.withRemoved(id, back: m.isRemoved(id))),
            2 => _admins(owner, m, {for (final p in people.take(6)) if (random.nextInt(4) == 0 && !m.isRemoved(p)) p}),
            3 => m.next(extra: {...m.extra, 'ke': ++epoch}),
            4 => m.next(extra: m.withRoles(roles: [CircleRole(id: 'r$step', name: 'Leads', hue: 'rose')], assignments: {id: ['r$step']})),
            5 => m.next(spaces: [...m.spaces, CircleSpace.make('Staff $step', extra: const {'adm': true})]),
            6 => m.next(spaces: [...m.spaces, CircleSpace.make('Room $step', kind: SpaceKind.text)]),
            7 => m.next(spaces: m.spaces.length > 1 ? m.spaces.sublist(0, m.spaces.length - 1) : m.spaces),
            8 => m.next(extra: {...m.extra, 'iw': 'word$step'}),
            _ => m.next(name: 'Night Owls $step', hue: circleHues[step % circleHues.length]),
          });
        }
        room.say(m);
        one.join(c.copyWith(manifest: m));
        await _until(() => circles.bySeed(c.seed)?.manifest.raw == m.raw, 'step $step: version ${m.version} was not taken');
        heard++;
        final now = circles.bySeed(c.seed)!, alone = one.bySeed(c.seed)!;
        expect(circles.roomOf(c)!.circle.manifest.raw, m.raw, reason: 'step $step: the room goes by it');
        expect(circles.keys!.known(c.seed), one.keys!.known(c.seed), reason: 'step $step: the newest key');
        expect(circles.keys!.known(c.seed), epoch, reason: 'step $step');
        final next = Circles.forTest(app: kept.restarted(), signer: KeysSigner(me));
        final there = next.bySeed(c.seed)!;
        for (final id in people) {
          expect(circles.mayHaveKey(c.seed, id), one.mayHaveKey(c.seed, id), reason: 'step $step: whether $id may have the key');
          expect(circles.isOut(now, id), one.isOut(alone, id), reason: 'step $step: whether $id is out');
          expect(next.isOut(there, id), circles.isOut(now, id), reason: 'step $step: whether $id is out after a crash');
          expect(there.manifest.canSign(id), now.manifest.canSign(id), reason: 'step $step: whether $id may change the circle after a crash');
          expect(there.manifest.permsOf(id), now.manifest.permsOf(id), reason: 'step $step: what $id may do after a crash');
          if (next.mayHaveKey(c.seed, id)) expect(circles.mayHaveKey(c.seed, id), isTrue, reason: 'step $step: $id would be let have the key by a crash');
        }
        expect(there.manifest.version, lessThanOrEqualTo(there.manifest.grantsVersion == m.grantsVersion ? m.version : 1 << 30));
      }
      _perf('circles32', 'times every circle was encoded and written for $heard versions of one list, changes of every kind among them, heard as it was entered by its link', kept.calls('circles'), 'writes');
      await _quiet();
      expect(Circles.forTest(app: kept.restarted()).bySeed(c.seed)!.manifest.raw, m.raw);
      expect([for (final n in circles.systemNotesIn(c)) if (n.kind != SystemNoteKind.joined) '${n.kind} ${n.id}'], [for (final n in one.systemNotesIn(c)) if (n.kind != SystemNoteKind.joined) '${n.kind} ${n.id}']);
    });

    test('banned as it comes in, it goes once nothing newer says otherwise; let back it stays; kicked, it goes at once', () async {
      final settles = Circles.outSettles;
      Circles.outSettles = const Duration(seconds: 1);
      addTearDown(() => Circles.outSettles = settles);
      final owner = NetKeys.generate(), me = NetKeys.generate();

      /// A circle just entered by its link, and the versions of its list to come: the first, and each of [changes] made
      /// to the one before. Signed beforehand, so that how long that takes is not time since it came in.
      Future<(Circles, CircleRoom, Circle, List<CircleManifest>)> entering(List<CircleManifest Function(CircleManifest m)> changes) async {
        final hub = _Hub();
        final c = await _club(owner);
        final versions = [c.manifest];
        for (final change in changes) {
          versions.add(await _signedBy(owner, change(versions.last)));
        }
        final room = await speaker(hub, owner, c);
        final circles = Circles.forTest(app: AppState(), signer: KeysSigner(me), route: _Route(hub, me.id))..joinLink(c.link);
        addTearDown(circles.clear);
        await _until(() => circles.roomOf(c)?.inAt != null, 'never got into the room');
        return (circles, room, c, versions);
      }

      Future<void> say(CircleRoom room, Iterable<CircleManifest> versions) async {
        for (final m in versions) {
          room.say(m);
          await _heard();
        }
      }

      Map<String, Object?>? onDisk(Circle c) => (jsonDecode(kept.values['circles']!) as List).cast<Map<String, Object?>>().where((x) => x['s'] == c.seed).firstOrNull;
      CircleManifest named(CircleManifest m, int v) => m.next(name: 'Night Owls $v');

      // Banned, and nothing after it: gone a moment on, here and on the disk, and the phone told so last.
      {
        final (circles, room, c, said) = await entering([(m) => named(m, 2), (m) => named(m, 3), (m) => m.next(extra: m.withRemoved(me.id)), (m) => named(m, 5)]);
        await say(room, said.take(4));
        expect(circles.bySeed(c.seed), isNotNull);
        expect(CircleManifest.fromJson(onDisk(c)!['m'])!.isRemoved(me.id), isTrue, reason: 'on the disk in the same turn');
        await say(room, said.skip(4));
        expect(circles.bySeed(c.seed)!.name, 'Night Owls 5');
        await _until(() => circles.bySeed(c.seed) == null, 'still held');
        expect(circles.removedFrom.value, 'Night Owls 5');
        expect(circles.removed(c.seed), isTrue);
        await _quiet();
        expect(onDisk(c), isNull);
        expect(kept.told.last['op'], 'circle-forget');
      }
      // Banned and let back: it stays.
      {
        final (circles, room, c, said) = await entering([(m) => named(m, 2), (m) => m.next(extra: m.withRemoved(me.id)), (m) => m.next(extra: m.withRemoved(me.id, back: true)), (m) => named(m, 5)]);
        await say(room, said);
        await Future<void>.delayed(Circles.outSettles + const Duration(milliseconds: 200));
        expect(circles.bySeed(c.seed)!.name, 'Night Owls 5');
        expect(circles.removedFrom.value, isNull);
        expect(CircleManifest.fromJson(onDisk(c)!['m'])!.name, 'Night Owls 5');
      }
      // Kicked since it came in: at once, whatever waited.
      {
        final (circles, room, c, said) = await entering([(m) => named(m, 2), (m) => named(m, 3), (m) => m.next(extra: m.withKicked(me.id, _now + 3600000))]);
        await say(room, said);
        expect(circles.bySeed(c.seed), isNull);
        expect(circles.removedFrom.value, 'Night Owls 3');
        await _until(() => onDisk(c) == null, 'still on the disk');
        await _quiet();
        expect(onDisk(c), isNull);
        expect(kept.told.last['op'], 'circle-forget');
      }
    });

    test('what is newest of a list is everywhere once anything else of the circles changes, the app is put away, or the first of it is in', () async {
      final owner = NetKeys.generate(), me = NetKeys.generate();
      addTearDown(() => AppSeen.set(true));
      for (final how in ['another circle joined', 'put away', 'the first of it is in']) {
        final hub = _Hub();
        final c = await _club(owner);
        final room = await speaker(hub, owner, c);
        final circles = Circles.forTest(app: AppState(), signer: KeysSigner(me), route: _Route(hub, me.id))..joinLink(c.link);
        addTearDown(circles.clear);
        await _until(() => circles.roomOf(c)?.inAt != null, 'never got into the room');
        room.say(c.manifest);
        room.say(await _signedBy(owner, c.manifest.next(name: 'Night Owls 2', spaces: [...c.manifest.spaces, CircleSpace.make('Late room', kind: SpaceKind.text)])));
        await _heard();
        expect(circles.bySeed(c.seed)!.name, 'Night Owls 2');
        expect(circles.loadingSpaces(circles.bySeed(c.seed)!), isTrue);
        final told = <String>[];
        circles.addListener(() => told.add(circles.bySeed(c.seed)!.name));
        switch (how) {
          case 'another circle joined':
            circles.join(_plain('6', 'Other'));
          case 'put away':
            AppSeen.set(false);
          default:
            await _until(() => !circles.loadingSpaces(circles.bySeed(c.seed)!), 'still loading');
            expect(told, isNotEmpty);
        }
        Circle on(Object? j) => Circle.fromJson(j)!;
        expect([for (final x in jsonDecode(kept.values['circles']!) as List) on(x).name], contains('Night Owls 2'), reason: how);
        expect([for (final s in Voice.instance.circled) s.name], contains('Late room'), reason: how);
        expect(on(kept.told.lastWhere((w) => w['op'] == 'circle' && on(w['c']).seed == c.seed)['c']).name, 'Night Owls 2', reason: how);
        AppSeen.set(true);
        final written = kept.calls('circles'), sent = kept.told.length;
        await _quiet();
        expect((kept.calls('circles'), kept.told.length), (written, sent), reason: '$how: and once');
      }
    });

    test('put out of it in the list it held, it goes at the next version heard, though that changes its name alone', () async {
      final owner = NetKeys.generate(), me = NetKeys.generate();
      final hub = _Hub();
      final had = await _club(owner);
      final c = had.copyWith(manifest: await _signedBy(owner, had.manifest.next(extra: had.manifest.withRemoved(me.id))));
      final room = await speaker(hub, owner, c);
      // As it was kept where the app ended before it had left.
      final circles = Circles.forTest(app: AppState(), signer: KeysSigner(me), route: _Route(hub, me.id))..join(c);
      addTearDown(circles.clear);
      await _until(() => circles.roomOf(c)?.inAt != null, 'never got into the room');
      final read = circles.resyncManifest(c);
      expect(circles.loadingSpaces(c), isTrue);
      room.say(await _signedBy(owner, c.manifest.next(name: 'Night Owls 2')));
      await _heard();
      expect(circles.bySeed(c.seed), isNull);
      expect(circles.removedFrom.value, 'Night Owls 2');
      await read;
    });

    test('left while versions are still coming, it stays left', () async {
      final owner = NetKeys.generate(), me = NetKeys.generate();
      final hub = _Hub();
      final c = await _club(owner);
      final room = await speaker(hub, owner, c);
      final circles = Circles.forTest(app: AppState(), signer: KeysSigner(me), route: _Route(hub, me.id))..joinLink(c.link);
      addTearDown(circles.clear);
      await _until(() => circles.roomOf(c)?.inAt != null, 'never got into the room');
      var m = c.manifest;
      for (var v = 0; v < 3; v++) {
        room.say(m);
        m = await _signedBy(owner, m.next(name: 'Night Owls $v'));
      }
      await _heard();
      expect(circles.bySeed(c.seed)!.name, 'Night Owls 1');
      await circles.leave(circles.bySeed(c.seed)!);
      expect(jsonDecode(kept.values['circles']!), isEmpty);
      await _quiet();
      expect(jsonDecode(kept.values['circles']!), isEmpty);
      expect(jsonDecode(kept.values['circles_gone']!), [c.seed]);
      expect(kept.told.last['op'], 'circle-forget', reason: 'told of it again, the phone would take the circle back');
    });

    test('a change to a circle held already is told and written in the same turn', () async {
      final owner = NetKeys.generate(), me = NetKeys.generate();
      final hub = _Hub();
      final c = await _club(owner);
      final room = await speaker(hub, owner, c);
      final app = AppState();
      final circles = Circles.forTest(app: app, signer: KeysSigner(me), route: _Route(hub, me.id))..join(c);
      addTearDown(circles.clear);
      await _until(() => circles.roomOf(c)?.inAt != null, 'never got into the room');
      final told = <String>[], others = <String>[];
      app.addListener(() => told.add((jsonDecode(app.choice('circles', '[]')) as List).single['m']['b'] as String));
      circles.addListener(() => others.add(circles.bySeed(c.seed)!.name));
      kept.told.clear();
      var m = c.manifest;
      for (var v = 1; v < 4; v++) {
        room.say(m = await _signedBy(owner, m.next(name: 'Night Owls $v')));
        await _heard();
        expect(told, hasLength(v));
        expect(told.last, contains('Night Owls $v'));
        expect(others, [for (var i = 1; i <= v; i++) 'Night Owls $i']);
        expect(kept.told.where((w) => w['op'] == 'circle'), hasLength(v));
        expect(kept.values['circles'], app.choice('circles', ''));
      }
    });
  });

  group('circles34: the name a member who is away goes by', () {
    late NetKeys me;
    setUp(() => me = NetKeys.generate());
    tearDown(() async {
      Voice.instance.clearHangouts();
      await Circles.instance.clear();
    });

    /// A circle's spaces, one for each list of what was said there.
    (Circle, List<HangoutRoom>) club(List<List<HangoutMessage>> said) {
      final c = Circles.instance.join(_plain('5', 'Night Owls', spaces: said.length));
      return (
        c,
        [
          for (final (i, ch) in c.channels.indexed)
            () {
              final room = HangoutRoom(channel: ch, route: _NoRoute(me.id), name: 'Me', signer: KeysSigner(me), store: MemoryHangoutStore()..keepMessages(ch.chatRoom, said[i]));
              Voice.instance.putHangout(room);
              return room;
            }(),
        ],
      );
    }

    String? named(Circle c, String id) => circlePeople(c).where((p) => p.id == id).firstOrNull?.name;
    const answer = PluginChatNote('claude', 'answer', {'q': '1'});

    test('someone who wrote as Ann and then as Anna', () {
      final (c, _) = club([[_said('1', 'ann1', 'Ann', 1), _said('2', 'ann1', 'Anna', 2)]]);
      final name = named(c, 'ann1');
      _perf('circles34', 'a member away who wrote as Ann and then as Anna is listed as Ann', name == 'Ann' ? 1 : 0, 'wrong name');
      expect(name, 'Anna');
    });

    test('the newest of every space\'s, whichever space is gone through first', () async {
      for (final (first, second, newest) in [
        ([_said('1', 'ann1', 'Ann', 1), _said('2', 'ann1', 'Annie', 5)], [_said('3', 'ann1', 'Anna', 9)], 'Anna'),
        ([_said('1', 'ann1', 'Anna', 9)], [_said('2', 'ann1', 'Ann', 1), _said('3', 'ann1', 'Annie', 5)], 'Anna'),
        ([_said('1', 'ann1', 'Anna', 9), _said('2', 'ann1', '', 10)], [_said('3', 'ann1', 'Ann', 1)], 'Anna'),
      ]) {
        final (c, _) = club([first, second]);
        expect(named(c, 'ann1'), newest);
        Voice.instance.clearHangouts();
        await Circles.instance.clear();
      }
    });

    test('an assistant\'s answers name nobody but the assistant', () {
      final (c, _) = club([
        // Ann hosts the assistant on her own identity: its answers go under its name with her id.
        [_said('1', 'ann1', 'Ann', 1), _said('2', 'ann1', 'Anna', 2), _said('3', 'ann1', 'Claude', 3, note: answer), _said('4', 'claude-id', 'Claude', 4, note: answer)],
        [_said('5', 'ann1', 'Claude', 5, note: answer), _said('6', 'ben1', 'Claude', 6, note: answer), _said('7', 'ben1', 'Ben', 7), _said('8', 'cy1', 'Claude', 8, note: answer)],
        [_said('9', 'cy1', 'Cy', 1)],
      ]);
      expect(named(c, 'ann1'), 'Anna');
      expect(named(c, 'claude-id'), 'Claude', reason: 'one with an identity of its own wrote nothing else');
      expect(named(c, 'ben1'), 'Ben', reason: 'his own words, after an answer');
      expect(named(c, 'cy1'), 'Cy', reason: 'his own words, in another space, from before the answer');
    });

    test('someone here goes by the name they say, whatever they wrote', () {
      final (c, rooms) = club([
        [_said('1', 'ann1', 'Ann', 1)],
        [_said('2', 'ann1', 'Annie', 2)],
      ]);
      rooms.first.present['ann1'] = const HangoutPerson('ann1', name: 'Anna');
      expect(named(c, 'ann1'), 'Anna');
      rooms.first.present.clear();
      rooms.last.present['ann1'] = const HangoutPerson('ann1', name: 'Anna');
      expect(named(c, 'ann1'), 'Anna');
    });
  });

  group('circles35: a circle\'s banner in the command palette\'s preview', () {
    late PluginRegistry shipped;
    setUp(() {
      shipped = PluginRegistry.instance;
      PluginRegistry.instance = PluginRegistry(const []);
    });
    tearDown(() async {
      PluginRegistry.instance = shipped;
      openCircleSpaceSeed.value = null;
      await Circles.instance.clear();
    });

    testWidgets('is unpacked at the size it is drawn', (tester) async {
      ListPhone([ListPhone.conversation(1, '+15550100', 'Call me when you land', name: 'Dad')]).install();
      final dir = Directory.systemTemp.createTempSync('uplink-circles3');
      final had = FilesStore.instance;
      final store = FilesStore.instance = FilesStore.forTest(base: null, signer: KeysSigner(NetKeys.generate()), data: dir);
      addTearDown(() {
        FilesStore.instance = had;
        dir.deleteSync(recursive: true);
      });
      final file = SpaceFile(id: '9' * 32, name: 'banner.png', size: 10, mime: FileKind.mimeOf('banner.png'), sha: '0' * 64, key: Uint8List(32), prefix: Uint8List(8), by: 'kevin1', byName: 'Kevin', at: 1);
      // Three across to one down, as a banner is cut; 3,000 across.
      final png = (await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        for (var i = 0; i < 30; i++) {
          canvas.drawRect(Rect.fromLTWH(i * 100, 0, 100, 1000), Paint()..color = HSVColor.fromAHSV(1, i * 12.0, 0.6, 0.8).toColor());
        }
        final image = await recorder.endRecording().toImage(3000, 1000);
        return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      }))!;
      File(store.cachedPath(file))
        ..createSync(recursive: true)
        ..writeAsBytesSync(png);
      final circle = Circles.instance.join(_plain('7', 'OnlyGhosts', spaces: 2, extra: {'bf': file.toJson()}));
      imageCache.clear();
      imageCache.clearLiveImages();

      final state = AppState()..setTheme('dark');
      state.set(NavStyle.pref, NavStyle.rail.name);
      await pumpScreen(tester, await loadSheet(tester), const AppShell(), state, size: const Size(1512, 982), platform: 'desktop', theme: 'dark');
      await settle(tester);

      /// The banner's picture in [banner], once it is unpacked.
      Future<ui.Image> shown(Finder banner) async {
        final raw = find.descendant(of: banner, matching: find.byWidgetPredicate((w) => w is RawImage && w.image != null));
        for (var i = 0; i < 200 && raw.evaluate().isEmpty; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(raw, findsWidgets);
        return tester.widgetList<RawImage>(raw).first.image!;
      }

      int? width(Finder banner) => tester
          .widgetList<Image>(find.descendant(of: banner, matching: find.byType(Image)))
          .map((w) => w.image)
          .whereType<ResizeImage>()
          .firstOrNull
          ?.width;

      // The circle's own page beside: its list's banner, as wide as its pane.
      AppShellState.live!.openCircle(circle);
      await settle(tester);
      final side = find.byType(CircleBanner);
      expect(side, findsOneWidget);
      final own = await shown(side);
      final beside = (own.width, own.height, width(side), tester.getRect(side));
      _perf('circles35', 'the banner in the circle\'s own list is unpacked at', own.width * own.height * 4, 'bytes');
      final heldBefore = imageCache.currentSizeBytes, picturesBefore = imageCache.currentSize;

      AppShellState.live!.quickSwitch();
      await settle(tester);
      await tester.enterText(find.descendant(of: find.byKey(const ValueKey('quick-switcher')), matching: find.byType(EditableText)), 'OnlyGhosts');
      await settle(tester);
      final row = CommandPalette.live!.rows.firstWhere((r) => r.command.label == 'OnlyGhosts');
      expect(CommandPalette.live!.rows.first.id, row.id);
      final preview = find.descendant(of: find.byKey(const ValueKey('command-detail')), matching: find.byType(CircleBanner));
      expect(preview, findsOneWidget);
      final rect = tester.getRect(preview);
      final image = await shown(preview);
      await settle(tester);
      _perf('circles35', 'a circle\'s banner of 3000x1000, in the palette\'s preview of ${rect.width.round()}x${rect.height.round()} points at 2x, is unpacked ${image.height} high and this wide', image.width, 'pixels');
      _perf('circles35', 'what the picture cache holds more for that preview', imageCache.currentSizeBytes - heldBefore, 'bytes');
      expect(imageCache.currentSize - picturesBefore, 1, reason: 'one picture more');
      expect(rect.height, 118);
      expect(rect.width, closeTo(354, 12));
      // A banner is three across to one down: as wide as it is drawn, inside its inset, or a little more.
      final drawn = tester.getSize(find.descendant(of: preview, matching: find.byType(RawImage)).first);
      expect(image.width, 708);
      expect(image.height, inInclusiveRange(235, 237));
      expect(drawn.width * 2, lessThanOrEqualTo(image.width));
      expect(imageCache.currentSizeBytes - heldBefore, lessThan(1000000));

      // The window dragged wider and narrower with the palette open: each width asked for is another picture unpacked.
      final widths = {width(preview)};
      for (var i = 0; i < 10; i++) {
        tester.view.physicalSize = Size(1400.0 + i * 20, 982) * 2.0;
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await tester.pump(const Duration(milliseconds: 20));
        expect(preview, findsOneWidget);
        expect(tester.getSize(preview).height, 118);
        widths.add(width(preview));
      }
      _perf('circles35', 'times the banner was unpacked anew for that preview as the window was dragged through 10 widths with the palette open', widths.length - 1, 'pictures');
      expect(widths, {708});
      tester.view.physicalSize = const Size(1512, 982) * 2.0;
      await settle(tester);

      // And the list's own, as it was.
      AppShellState.live!.quickSwitch();
      await settle(tester);
      await tester.pumpWidget(const SizedBox());
      imageCache.clear();
      imageCache.clearLiveImages();
      await pumpScreen(tester, await loadSheet(tester), const AppShell(), state, size: const Size(1512, 982), platform: 'desktop', theme: 'dark');
      AppShellState.live!.openCircle(circle);
      await settle(tester);
      final again = await shown(find.byType(CircleBanner));
      expect((again.width, again.height, width(find.byType(CircleBanner)), tester.getRect(find.byType(CircleBanner))), beside);
      await tester.pumpWidget(const SizedBox());
      imageCache.clear();
      imageCache.clearLiveImages();
    });
  });

  group('circles36: what is unread, counted at each word said anywhere', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('uplink-circles3-inbox');
      // A space of the same name opened by a test before this one was read there.
      Voice.instance.clearRead();
    });
    tearDown(() async {
      Inbox.instance = null;
      Voice.instance
        ..testApp = null
        ..testRoute = null
        ..clearHangouts()
        ..clearRead();
      await Circles.instance.clear();
      dir.deleteSync(recursive: true);
    });

    const circles = 12, spaces = 5, unread = 200;

    testWidgets('a greeting, a new message, and a linked network\'s news', (tester) async {
      ListPhone([for (var i = 1; i < 5; i++) ListPhone.conversation(i, '+1555123000$i', 'See you at $i', name: 'Friend $i')]).install();
      final state = AppState();
      final link = FakeHelper()..linked = true;
      link.answer = (r) => switch (r['op']) {
            'workspaces' => [
                {'id': '100', 'name': 'Book Club', 'domain': '', 'url': 'https://discord.com/channels/100', 'me': '9', 'connected': true},
              ],
            'chats' => [
                for (var i = 0; i < 10; i++) {'id': 'guild:100:$i', 'title': 'Book Club › #room-$i', 'group': true, 'team': '100', 'kind': 'channel', 'name': 'room-$i', 'unread': 0},
              ],
            _ => const [],
          };
      final discord = AccountHelper(discordService, link: () async => link, folder: dir.path)..listStore = state;
      Inbox.instance = Inbox.of([discord]);
      await tester.runAsync(() async {
        await discord.start(state);
        await helper.settle();
      });
      final hub = _Hub();
      final me = NetKeys.generate(), maya = NetKeys.generate();
      final all = [for (var d = 0; d < circles; d++) Circles.instance.join(_plain(d.toRadixString(16), 'Circle $d', spaces: spaces))];
      Voice.instance.testRoute = _Route(hub, me.id);
      for (final c in all) {
        for (final ch in c.channels) {
          Voice.instance.hangoutFor(ch)!.messages = [for (var i = 0; i < unread; i++) _said('${ch.seed.substring(0, 4)}-$i', 'person-${i % 9}', 'Person ${i % 9}', 1000000 + i)];
        }
      }
      final general = all.first.channels.first;
      final room = Voice.instance.heldHangout(general)!;
      final person = HangoutRoom(channel: general, route: _Route(hub, maya.id), name: 'Maya', signer: KeysSigner(maya), store: MemoryHangoutStore());
      addTearDown(() async {
        await person.close();
        await room.close();
      });
      await pumpScreen(tester, await loadSheet(tester), const AppShell(), state, size: const Size(1400, 1500), platform: 'desktop');
      /// [first] done where real time runs, as what it says is carried, and until [ok].
      Future<void> until(bool Function() ok, String why, {void Function()? first}) async {
        await tester.runAsync(() async {
          first?.call();
          for (var i = 0; i < 1000 && !ok(); i++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        expect(ok(), isTrue, reason: why);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
      }

      await tester.runAsync(() async {
        await room.open();
        await person.open();
      });
      await until(() => !room.receivingHistory && room.present[maya.id]?.name == 'Maya', 'Maya is not here');
      await settle(tester);
      await settle(tester);
      expect([for (final c in all) Circles.instance.unread(c)], List.filled(circles, spaces * unread));

      // Every unread message once. The TL;DR beside, which leaves out whoever is blocked, goes through them so by itself, a
      // moment after a run of changes: one of these counts may fall in any of the three below.
      const whole = circles * spaces * unread;
      Voice.unreadMessagesVisited = 0;
      await until(() => room.present[maya.id]?.inVoice ?? false, 'her greeting did not come', first: () => person.sayMe(inVoice: true));
      _perf('circles36', 'unread messages gone through for one greeting in one space, with $circles circles of $spaces spaces and $unread unread in each', Voice.unreadMessagesVisited, 'messages');
      expect(Voice.unreadMessagesVisited, lessThan(3 * whole));

      final was = room.messages.length, dock = AppShellState.live!.dockCount;
      Voice.unreadMessagesVisited = 0;
      await until(() => room.messages.length > was, 'her message did not come', first: () => person.send('See you there'));
      _perf('circles36', 'unread messages gone through for one new message there', Voice.unreadMessagesVisited, 'messages');
      expect(Voice.unreadMessagesVisited, allOf(greaterThan(unread), lessThan(3 * whole)), reason: 'the one space whose messages are another list now');
      expect(Circles.instance.unread(all.first), spaces * unread + 1);
      expect(AppShellState.live!.dockCount, dock + 1);

      await settle(tester);
      Voice.unreadMessagesVisited = 0;
      var news = 0;
      Inbox.instance.changes.addListener(() => news++);
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() async {
          link.event(helper.msg('guild:100:1', 'said-$i', 'Word $i', mine: true, ts: 1763200000000 + i));
          await helper.settle();
        });
        await tester.pump();
      }
      expect(news, greaterThanOrEqualTo(10));
      _perf('circles36', 'unread messages gone through as a linked network tells of ten messages, which change no circle${Platform.isMacOS ? '' : ' (the dock icon is a Mac\'s)'}', Voice.unreadMessagesVisited, 'messages');
      expect(Voice.unreadMessagesVisited, lessThan(5 * whole));
      // And with the TL;DR's count over, one more telling goes through none.
      var cost = -1;
      for (var i = 0; i < 5 && cost != 0; i++) {
        await tester.runAsync(() => Future<void>.delayed(TldrDay.settle * 1.5));
        await tester.pump(TldrDay.settle * 1.5);
        Voice.unreadMessagesVisited = 0;
        await tester.runAsync(() async {
          link.event(helper.msg('guild:100:1', 'more-$i', 'And', mine: true, ts: 1763200001000 + i));
          await helper.settle();
        });
        await tester.pump();
        cost = Voice.unreadMessagesVisited;
      }
      expect(news, greaterThanOrEqualTo(11));
      expect(cost, 0);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        discord.dispose();
        await helper.settle();
      });
    });

    test('the counts are as going through every message gives them, whatever changes', () {
      final random = math.Random(36);
      final voice = Voice.instance;
      final route = _NoRoute('me-1');
      final c = Circles.instance.join(_plain('4', 'Night Owls', spaces: 4));
      final rooms = [for (final ch in c.channels) HangoutRoom(channel: ch, route: route, name: 'Me', store: MemoryHangoutStore())];
      rooms.forEach(voice.putHangout);
      var at = 1000, id = 0;
      final others = ['ann', 'ben', 'cy', 'me-1', 'me-2'];
      T any<T>(List<T> of) => of[random.nextInt(of.length)];
      HangoutMessage one() => _said('${id++}', any(others), 'P', at += random.nextInt(3), mentions: random.nextInt(3) == 0 ? [Mention(0, 2, any(others))] : const []);

      /// Both numbers as each was walked for every time (until this audit): what they must still say.
      List<int> walked(HangoutRoom r, {bool Function(String)? but}) {
        final since = voice.readMarks[r.channel.seed] ?? 0;
        var n = 0, named = 0;
        for (var i = r.messages.length - 1; i >= 0 && r.messages[i].at > since; i--) {
          final m = r.messages[i];
          if (m.from == r.me || (but?.call(m.from) ?? false)) continue;
          n++;
          if (r.mentionsMe(m)) named++;
        }
        return [n, named];
      }

      var most = 0, mentioned = 0;
      final did = <String, int>{};
      for (var step = 0; step < 1500; step++) {
        final r = any(rooms);
        final what = any(const ['new', 'new', 'new', 'new', 'in place', 'edit', 'gone', 'read', 'read up to', 'username', 'my username', 'me', 'emptied']);
        switch (what) {
          case 'new':
            r.messages = [...r.messages, one()];
          case 'in place':
            // As tests do; and what is kept is one list for every empty room, never to be added to.
            r.messages.isEmpty ? r.messages = [one()] : r.messages.add(one());
          case 'edit' when r.messages.isNotEmpty:
            final e = any(r.messages);
            r.messages = [for (final m in r.messages) m.id == e.id ? m.copyWith(text: 'Edited', edited: at, mentions: random.nextBool() ? [Mention(0, 2, any(others))] : const []) : m];
          case 'gone' when r.messages.isNotEmpty:
            final g = any(r.messages);
            r.messages = [for (final m in r.messages) if (m.id != g.id) m];
          case 'read' when random.nextInt(4) == 0 && r.messages.isNotEmpty:
            voice.markRead(r.channel);
          case 'read up to' when r.messages.isNotEmpty:
            voice.readUpTo(r.channel.seed, any(r.messages).at);
          case 'username':
            r.usernames[any(others)] = any(const ['matt', 'other']);
          case 'my username':
            r.username = any(const ['matt', 'other', '']);
          case 'me':
            route.me = any(const ['me-1', 'me-2']);
          case 'emptied' when random.nextInt(10) == 0:
            r.messages = const [];
          default:
            continue;
        }
        did[what] = (did[what] ?? 0) + 1;
        bool but(String from) => from == 'ann';
        for (final x in rooms) {
          final want = walked(x), fewer = walked(x, but: but);
          expect([voice.unreadIn(x.channel), voice.mentionsIn(x.channel)], want, reason: 'step $step ($what)');
          expect([voice.unreadIn(x.channel, but: but), voice.mentionsIn(x.channel, but: but)], fewer, reason: 'step $step ($what), but for one');
          most = math.max(most, want.first);
          mentioned += want.last;
        }
      }
      expect(did.length, 10, reason: '$did');
      expect(most, greaterThan(20));
      expect(mentioned, greaterThan(500));
      expect(Circles.instance.unread(c), rooms.fold<int>(0, (n, r) => n + walked(r).first));
      expect(Circles.instance.mentions(c), rooms.fold<int>(0, (n, r) => n + walked(r).last));
    });

    test('counting a circle a thousand times, timed (a noisy number)', () {
      for (final n in [200, 10000]) {
        Voice.instance.clearHangouts();
        final c = _plain('4', 'Night Owls', spaces: 5);
        for (final ch in c.channels) {
          Voice.instance.putHangout(HangoutRoom(channel: ch, route: _NoRoute('me'), name: 'Me', store: MemoryHangoutStore())..messages = [for (var i = 0; i < n ~/ 5; i++) _said('$i', 'person-${i % 9}', 'P', 1000 + i)]);
        }
        final runs = <int>[];
        for (var r = 0; r < 11; r++) {
          final watch = Stopwatch()..start();
          for (var i = 0; i < 100; i++) {
            Circles.instance.unread(c);
            Circles.instance.mentions(c);
          }
          runs.add(watch.elapsedMicroseconds);
        }
        runs.sort();
        _perf('circles36', 'median time to count what is unread and who is named in one circle of 5 spaces, $n unread (noisy timing, 11 runs of 100)', double.parse((runs[5] / 100).toStringAsFixed(1)), 'microseconds');
      }
    });
  });

  // Last: the app's own circles begin once for good (Circles.start), so nothing after this may count on their not having.
  group('the app\'s own circles, started', () {
    late _Kept kept;
    late AppState app;
    setUpAll(() async {
      Sms.calls = _Kept();
      app = AppState();
      await Circles.instance.start(app);
    });
    setUp(() => Sms.calls = kept = _Kept());
    tearDown(() async {
      Voice.instance.clearHangouts();
      await Circles.instance.clear();
    });

    test('circles34: a member who changed their name comes and goes', () async {
      final me = NetKeys.generate();
      final c = Circles.instance.join(_plain('5', 'Night Owls'));
      final ch = c.channels.single;
      final room = HangoutRoom(channel: ch, route: _NoRoute(me.id), name: 'Me', signer: KeysSigner(me), store: MemoryHangoutStore()..keepMessages(ch.chatRoom, [_said('1', 'ann1', 'Ann', 1), _said('2', 'ann1', 'Anna', 2)]));
      Voice.instance.putHangout(room);
      circlePeople(c);
      kept.log.clear();
      room.present['ann1'] = const HangoutPerson('ann1', name: 'Anna');
      circlePeople(c);
      room.present.clear();
      circlePeople(c);
      _perf('circles34', 'times the record of everyone seen in every circle was written as a member who had changed their name came and went once', kept.calls('circles_seen'), 'writes');
      expect(kept.calls('circles_seen'), 0);
    });

    /// A circle entered by its link on the app's own [Circles], with two versions of its list and some joins just heard.
    Future<Circle> entering() async {
      final had = Account.instance;
      Account.instance = Account(relay: _NoRelay(), port: SmsAccountPort(), store: AppMeStore(app), profiles: AppAccountProfiles());
      addTearDown(() => Account.instance = had);
      final owner = NetKeys.generate(), me = NetKeys.generate();
      final hub = _Hub();
      final c = await _club(owner);
      final room = CircleRoom(circle: c, route: _Route(hub, owner.id), onManifest: (_, _) {});
      await room.open();
      addTearDown(room.close);
      Circles.instance.signerOverride = KeysSigner(me);
      addTearDown(() => Circles.instance.signerOverride = null);
      Voice.instance.testRoute = _Route(hub, me.id);
      addTearDown(() => Voice.instance.testRoute = null);
      Voice.instance.view(null);
      Circles.instance.joinLink(c.link);
      await _until(() => Circles.instance.roomOf(c)?.inAt != null, 'never got into the room');
      var m = c.manifest;
      for (var v = 0; v < 3; v++) {
        room.say(m);
        m = await _signedBy(owner, m.next(name: 'Night Owls $v'));
      }
      await _heard();
      for (var i = 0; i < 3; i++) {
        Circles.instance.heardJoined(c, 'person-$i', 'P $i', _now - 60000);
      }
      expect(Circles.instance.bySeed(c.seed)!.name, 'Night Owls 1');
      return c;
    }

    test('signed in while a circle is still coming in, the account\'s circles are what is kept', () async {
      await entering();
      final theirs = jsonDecode(jsonEncode([_plain('8', 'Book club').toJson()]));
      await AppAccountProfiles().apply(AccountBackup(words: const ['one'], identity: '1' * 64, circles: theirs as List));
      expect(jsonDecode(kept.values['circles']!), theirs);
      await _quiet();
      expect(jsonDecode(kept.values['circles']!), theirs);
      expect(jsonDecode(app.choice('circles', '')), theirs);
    });

    test('signed out while joins are still coming in, nothing of the circles is written after', () async {
      Sms.standalone = true;
      addTearDown(() => Sms.standalone = false);
      await entering();
      await AppAccountProfiles().forget();
      const empty = {'circles': '[]', 'circles_last_join': '{}', 'circles_seen': '{}', 'circles_system': '{}', 'circles_joins': '{}'};
      for (final e in empty.entries) {
        expect(kept.values[e.key] ?? e.value, e.value, reason: '${e.key}, signed out');
      }
      kept.log.clear();
      await _quiet();
      AppSeen.set(false);
      AppSeen.set(true);
      expect([for (final e in kept.log) if (empty.containsKey(e.key)) e.key], isEmpty, reason: 'the account\'s circles would be back on the disk');
      for (final e in empty.entries) {
        expect(app.choice(e.key, e.value), e.value, reason: e.key);
      }

      // And one heard after, before the relay is let go of.
      final c = Circles.instance.all.single;
      Circles.instance.heardJoined(c, 'person-9', 'P 9', _now - 60000);
      await AppAccountProfiles().stopAll();
      kept.log.clear();
      await _quiet();
      expect([for (final e in kept.log) if (empty.containsKey(e.key)) e.key], isEmpty, reason: 'nothing is, once it is');
    });
  });
}

class _NoRelay implements AccountRelay {
  @override
  String get hubId => '';
  @override
  Future<Map<String, dynamic>> ask(Map<String, Object?> what) async => {'known': false};
}
