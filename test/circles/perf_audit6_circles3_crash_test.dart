import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app/app_seen.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/me/me.dart' show AppMeStore;
import 'package:uplink_routes/carrier.dart' show CarrierState;
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/initial_replay.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_relay/hub.dart' show Hub;

import '../support/circle_records.dart';
import '../support/hub_pair.dart';

/// Wherever the app ends while a circle's past is coming in, nothing of it is missing in the end (the sixth performance
/// audit's second pass, batch "circles3": the joins and the versions of a list that wait a moment and are written once).
/// The app is ended after its writes, its disk as it stood then, and what it knows once the relay has handed it the rest
/// is held against a device that never ended.

/// The four records a join heard in a circle's room is noted in.
const _joinKeys = ['circles_last_join', 'circles_seen', 'circles_system', 'circles_joins'];

/// Where a device keeps its place in a room on the relay (lib/net/net.dart keeps it under this and where the rooms are).
String _placeKey(String room) => 'hub_room_at|$room';

/// The device's store stood in for: every choice as it was last handed over to be written, and all of them as they
/// stood after each writing.
class _Disk implements SmsCalls, PhoneSide {
  final values = <String, String>{};
  final states = <Map<String, String>>[];

  /// Off while a test reads back what is kept, or another device than the one looked at writes.
  bool watching = true;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (!watching || method != 'setPref') return null;
    final args = arguments as Map;
    values[args['key'] as String] = args['value'] as String;
    states.add({...values});
    return null;
  }

  /// The app's choices as a start reads them from [disk], which is what is on this one from here on.
  AppState started(Map<String, String> disk) {
    values
      ..clear()
      ..addAll(disk);
    states.clear();
    return read(disk);
  }

  AppState read(Map<String, String> disk) {
    final was = watching;
    watching = false;
    final app = AppState();
    disk.forEach(app.keep);
    watching = was;
    return app;
  }
}

int get _now => DateTime.now().millisecondsSinceEpoch;

Future<void> _until(bool Function() ok, String why, {Duration within = const Duration(seconds: 30)}) async {
  final end = DateTime.now().add(within);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail(why);
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

/// Longer than what is gathered for a moment waits.
Future<void> _quiet() => Future<void>.delayed(InitialReplay.quiet + const Duration(milliseconds: 150));

Future<CircleManifest> _signedBy(NetKeys by, CircleManifest m) => m.signedBy(by.id, by.public, (b) async => NetCrypto.sign(by, b));

/// A circle of [owner]'s with one space, its first list signed.
Future<Circle> _club(NetKeys owner) async {
  final key = NetCrypto.hex(owner.public);
  final m = CircleManifest(owner: key, version: 1, name: 'Night Owls', hue: 'indigo', icon: 'book', spaces: [CircleSpace.make('General', kind: SpaceKind.text)]);
  return Circle(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), owner: key, manifest: await _signedBy(owner, m));
}

/// [m]'s next version with [ids] its admins, on [owner]'s word.
CircleManifest _admins(NetKeys owner, CircleManifest m, Set<String> ids) {
  final grants = {for (final id in ids) id: NetCrypto.hex(NetCrypto.sign(owner, grantMessage(m.owner, id)))};
  final gv = m.grantsVersion + 1;
  return m.next(adminGrants: grants, grantsVersion: gv, grantsSig: NetCrypto.hex(NetCrypto.sign(owner, grantsMessage(m.owner, gv, grants))), restart: true);
}

/// The end of what the relay hands over as a room is joined, which its place in the room is remembered at.
bool _isFence(Object said) => said is List<int> && said.length == 21 && said[0] == Hub.replayEnd;

/// What [circles] says of [c]: who is out of it, and of who came, among [ids].
Map<String, Object?> _knows(Circles circles, Circle c, Iterable<String> ids) {
  final held = circles.bySeed(c.seed);
  if (held == null) return const {'held': false};
  return {
    'list': held.manifest.body,
    'newest key': circles.keys.known(c.seed),
    'is out': [for (final id in ids) if (circles.isOut(held, id)) id],
    'seen': {for (final id in ids) id: ?circles.seenIn(c)[id]},
    'noted as joined': {for (final id in ids) id: [for (final n in circles.systemNotesIn(c)) if (n.kind == SystemNoteKind.joined && n.id == id) '${n.name} ${n.at}']},
    'noted': {for (final n in circles.systemNotesIn(c)) if (n.kind != SystemNoteKind.joined) '${n.kind.name} ${n.id}'}.toList()..sort(),
  };
}

/// Has [circles], just started, go into [c]'s room, as the app does by itself with a circle that is on the disk.
Future<void> _into(Circles circles, Circle c) async {
  await circles.settled;
  if (circles.bySeed(c.seed) == null) await circles.joinLink(c.link);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final before = Sms.calls, device = HubCarrier.device;
  late _Disk disk;
  setUp(() => Sms.calls = disk = _Disk());
  tearDown(() {
    Sms.calls = before;
    HubCarrier.device = device;
    AppSeen.set(true);
  });

  test('ended after any write as the relay hands over a circle\'s past, or what was said while it was away, all of it is known once the relay has handed over the rest', () async {
    const most = 80;
    final random = math.Random(3);
    final box = MemoryHub();
    final owner = NetKeys.generate(), lee = NetKeys.generate();
    final people = [for (var i = 0; i < 6; i++) NetKeys.generate()];
    final ids = [for (final p in people) p.id, owner.id, 'nobody'];
    final c = await _club(owner);
    var devices = 0, m = c.manifest, epoch = 0, events = 0, ends = 0;
    final open = <HubCarrier>[];
    addTearDown(() async {
      for (final h in open) {
        await h.stop();
      }
    });

    Future<HubCarrier> signedIn(NetKeys keys, {int? Function(String room)? recall, void Function(String room, int at)? remember}) async {
      HubCarrier.device = (++devices).toRadixString(16).padLeft(32, '0');
      final hub = HubCarrier(url: box.url, signer: KeysSigner(keys), dial: box.dial)
        ..recallJoinedAt = recall
        ..rememberJoinedAt = remember;
      open.add(hub);
      await hub.start();
      await _until(() => hub.state.value == CarrierState.up, 'never connected');
      return hub;
    }

    /// [n] things said in the circle's room, each kept there by the relay before the next, by people who leave again.
    /// [news]: some of the joins are of now, others of long ago.
    Future<void> say(int n, {bool news = false}) async {
      final rooms = <String, RoomByHand>{};
      final hubs = <HubCarrier>[];
      for (final k in [owner, ...people]) {
        final hub = await signedIn(k);
        hubs.add(hub);
        final room = rooms[k.id] = RoomByHand(c, HubVoiceRoute(hub));
        await room.open();
      }
      Future<void> kept(void Function() what) async {
        final had = box.hub.keptIn(c.room);
        what();
        await _until(() => box.hub.keptIn(c.room) > had, 'the relay kept nothing of it');
      }

      Future<void> list(CircleManifest next) async {
        m = await _signedBy(owner, next);
        await kept(() => rooms[owner.id]!.sayRecord(m));
      }

      if (events == 0) await kept(() => rooms[owner.id]!.sayRecord(m));
      for (var i = 0; i < n; i++) {
        final at = _now - 7200000 + ++events * 1000;
        final p = people[random.nextInt(people.length)].id;
        switch (random.nextInt(13)) {
          case < 6:
            if (m.removed.contains(p)) continue;
            final when = news && random.nextBool() ? _now : at - random.nextInt(3) * 1500;
            await kept(() => rooms[p]!.sayJoined(random.nextInt(4) == 0 ? '' : 'P $events', when));
          case 6:
            await list(m.next(name: 'Night Owls $events', hue: circleHues[events % circleHues.length]));
          case 7:
            await list(m.next(spaces: [...m.spaces, CircleSpace.make('Room $events', kind: SpaceKind.text)]));
          case 8:
            await list(m.next(extra: m.withKicked(p, at)));
          case 9:
            await list(m.next(extra: m.withRemoved(p, back: m.removed.contains(p))));
          case 10:
            await list(_admins(owner, m, {for (final x in people) if (random.nextInt(4) == 0 && !m.removed.contains(x.id)) x.id}));
          case 11:
            await list(m.next(extra: {...m.extra, 'ke': ++epoch}));
          default:
            await list(m.next(spaces: [...m.spaces, CircleSpace.make('Staff $events', extra: const {'adm': true})]));
        }
      }
      for (final h in hubs) {
        await h.stop();
      }
    }

    /// Lee's app started on [on], which hears what the relay hands over and nothing else: what it asks for reaches
    /// nobody, and it asks the relay for nothing from before its place in the room.
    Future<({Circles circles, AppState app, HubCarrier hub, int Function() places})> started(AppState app) async {
      var places = 0;
      final hub = await signedIn(lee, recall: (room) => int.tryParse(app.choice(_placeKey(room), '')), remember: (room, at) {
        app.keep(_placeKey(room), '${at + HubCarrier.joinGrace}');
        if (room == c.room) places++;
      });
      box.pairs.last.dropToHub = (said) => said is List<int> && said.isNotEmpty && said[0] == Hub.toRoom;
      final circles = Circles.forTest(app: app, signer: KeysSigner(lee), route: HubVoiceRoute(hub), name: 'Lee');
      return (circles: circles, app: app, hub: hub, places: () => places);
    }

    Map<String, Object?> knows(({Circles circles, AppState app, HubCarrier hub, int Function() places}) x) => {
          ..._knows(x.circles, c, ids),
          'last joins': [for (final id in ids) '${((jsonDecode(x.app.choice('circles_last_join', '{}')) as Map)[c.seed] as Map?)?[id]}'],
        };

    /// What Lee's app knows started on [on] and never ended; and what each start on its disk as it stood after each of
    /// its writes comes to, held against that.
    Future<Map<String, String>> look(Map<String, String> on, String when) async {
      disk.watching = true;
      final one = await started(disk.started(on));
      await _into(one.circles, c);
      await _until(() => one.places() > 0, 'Lee\'s place in the room was never remembered');
      await _quiet();
      final whole = knows(one), states = [...disk.states];
      disk.watching = false;
      expect(whole['list'], m.body, reason: when);
      expect(whole['newest key'], epoch, reason: when);
      await one.hub.stop();
      final some = states.length <= most ? states : [for (var i = 0; i < most; i++) states[i * (states.length - 1) ~/ (most - 1)]];
      final missing = <String>[];
      for (var from = 0; from < some.length; from += 6) {
        final group = [for (final then in some.skip(from).take(6)) await started(disk.read(then))];
        for (final x in group) {
          await _into(x.circles, c);
        }
        for (final (i, x) in group.indexed) {
          await _until(() => x.places() > 0 && !x.circles.loadingSpaces(x.circles.bySeed(c.seed)!), 'write ${from + i}: its place in the room was never remembered');
          final now = knows(x);
          ends++;
          for (final what in whole.keys) {
            if (jsonEncode(now[what]) != jsonEncode(whole[what])) missing.add('$when, $what, ended after write ${from + i + 1} of ${some.length}: ${jsonEncode(now[what])}, and not ${jsonEncode(whole[what])}');
          }
        }
        for (final x in group) {
          await x.circles.clear();
          await x.hub.stop();
        }
      }
      // ignore: avoid_print
      print('CRASH|$when|${states.length} writes, ${some.length} of them an end|${missing.length} differ');
      expect(missing.take(12), isEmpty, reason: '${missing.length} in $ends');
      await one.circles.clear();
      return states.last;
    }

    await say(45);
    final had = await look(const {}, 'entered by its link');
    await say(30, news: true);
    await look(had, 'back after a while away');
  }, timeout: const Timeout(Duration(minutes: 6)));

  group('the app\'s own circles', () {
    late AppState app;
    late MemoryHub box;
    final hubs = <HubCarrier>[];

    /// The disk as it stood each time the relay's place in a room was written.
    final places = <Map<String, String>>[];
    setUpAll(() async {
      Sms.calls = _Disk();
      app = AppState();
      await Circles.instance.start(app);
    });
    setUp(() {
      box = MemoryHub();
      places.clear();
      final had = Account.instance;
      Account.instance = Account(relay: _NoRelay(), port: SmsAccountPort(), store: AppMeStore(app), profiles: AppAccountProfiles());
      addTearDown(() => Account.instance = had);
    });
    tearDown(() async {
      Voice.instance.testRoute = null;
      Voice.instance.view(null);
      Circles.instance.signerOverride = null;
      await Circles.instance.clear();
      for (final h in hubs) {
        await h.stop();
      }
      hubs.clear();
    });

    var devices = 0;
    Future<HubCarrier> signedIn(NetKeys keys) async {
      HubCarrier.device = (++devices).toRadixString(16).padLeft(32, 'd');
      final hub = HubCarrier(url: box.url, signer: KeysSigner(keys), dial: box.dial)
        ..recallJoinedAt = ((room) => int.tryParse(app.choice(_placeKey(room), '')))
        ..rememberJoinedAt = ((room, at) {
          app.keep(_placeKey(room), '$at');
          if (at > 0) places.add({...disk.values});
        });
      hubs.add(hub);
      await hub.start();
      await _until(() => hub.state.value == CarrierState.up, 'never connected');
      return hub;
    }

    void by(HubCarrier? hub) {
      Voice.instance.testRoute = hub == null ? null : HubVoiceRoute(hub);
      Voice.instance.view(null);
    }

    /// A circle this device came into and whose room it has left since; in it Fay, who came in before with no relay to
    /// say so on, has said so meanwhile, and its owner gave it another name.
    Future<(Circle, NetKeys, String)> away() async {
      final owner = NetKeys.generate(), me = NetKeys.generate(), fay = NetKeys.generate();
      final c = await _club(owner);
      final rooms = <RoomByHand>[];
      for (final k in [owner, fay]) {
        rooms.add(RoomByHand(c, HubVoiceRoute(await signedIn(k))));
        await rooms.last.open();
      }
      Future<void> said(void Function() what) async {
        final had = box.hub.keptIn(c.room);
        what();
        await _until(() => box.hub.keptIn(c.room) > had, 'the relay kept nothing of it');
      }

      await said(() => rooms.first.sayRecord(c.manifest));
      Circles.instance.signerOverride = KeysSigner(me);
      final first = await signedIn(me);
      by(first);
      await Circles.instance.joinLink(c.link);
      await _until(() => places.isNotEmpty && !Circles.instance.loadingSpaces(Circles.instance.bySeed(c.seed)!), 'never came in');
      await _quiet();
      by(null);
      await said(() => rooms.last.sayJoined('Fay', Circles.instance.joinedAt(c.seed) - 60000));
      final next = await _signedBy(owner, c.manifest.next(name: 'The Night Owls'));
      await said(() => rooms.first.sayRecord(next));
      for (final h in hubs) {
        await h.stop();
      }
      places.clear();
      return (c, me, fay.id);
    }

    /// Back in [c]'s room by [hub], its list read once more, until Fay and the new name are heard.
    Future<void> back(HubCarrier hub, Circle c, String fay) async {
      by(hub);
      await _until(() => Circles.instance.bySeed(c.seed)!.line.open, 'never came into its room');
      unawaited(Circles.instance.resyncManifest(Circles.instance.bySeed(c.seed)!));
      await _until(() => Circles.instance.seenIn(c).containsKey(fay) && Circles.instance.bySeed(c.seed)!.name == 'The Night Owls', 'never heard what was said');
    }

    for (final between in ['', ', none being there for a moment']) {
      test('on another way to the relay before they are written$between, joins and a list are on the disk by the time its place there is', () async {
        final (c, me, fay) = await away();
        // The first way hears it all but the end of it; the next is up already.
        final first = await signedIn(me);
        box.pairs.last.dropToApp = _isFence;
        final next = await signedIn(me);
        await back(first, c, fay);
        if (between.isNotEmpty) {
          by(null);
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        by(next);
        await _until(() => places.isNotEmpty, 'its place in the room was never remembered');
        final there = places.first;
        for (final k in _joinKeys) {
          expect(there[k], contains(fay), reason: k);
        }
        expect(circleOf((jsonDecode(there['circles']!) as List).single)!.name, 'The Night Owls');
      });
    }

    for (final standalone in [false, true]) {
      test('signed out ${standalone ? 'on a device of its own, nothing of the circles is left' : 'on an Android phone, who joined is on the disk still'}', () async {
        final (c, me, fay) = await away();
        final hub = await signedIn(me);
        final ends = <Object>[];
        final pair = box.pairs.last;
        pair.dropToApp = (said) {
          if (!_isFence(said)) return false;
          ends.add(said);
          return true;
        };
        await back(hub, c, fay);
        // Once as its room was joined, and once more as its list was read again.
        await _until(() => ends.length == 2, 'the relay never came to the end');
        Sms.standalone = standalone;
        addTearDown(() => Sms.standalone = false);
        app
          ..keep('circles_moves_done', jsonEncode(['${c.seed}|$fay']))
          ..keep('circles_admin_asks', jsonEncode([{'s': c.seed, 'o': fay, 'n': fay}]))
          ..keep('circles_owner_moves', jsonEncode({c.seed: {'h': <Object>[]}}))
          ..keep('circle_relays', jsonEncode({c.seed: <Object>[]}))
          ..keep('circles_blends', jsonEncode({'s': {c.seed: ''}}));
        await AppAccountProfiles().forget();
        // The routes run on until everything is stopped.
        pair.dropToApp = null;
        pair.socket.add(ends.last);
        await _quiet();
        expect(places, isEmpty, reason: 'what is heard by now is not kept, so the relay is to hand it over again');
        final there = {...disk.values};
        expect(there['circles'], '[]');
        for (final k in _joinKeys) {
          expect(there[k] ?? '{}', standalone ? '{}' : contains(fay), reason: k);
        }
        if (standalone) return expect([for (final MapEntry(:key, :value) in there.entries) if (value.contains(c.seed)) key], isEmpty);
        // Signed in to again there, the relay hands over only what came since.
        final again = Circles.forTest(app: disk.read({...there, 'circles': jsonEncode([c.toJson()])}), signer: KeysSigner(me));
        await again.settled;
        expect(again.seenIn(c)[fay], 'Fay');
        expect([for (final n in again.systemNotesIn(c)) n.id], contains(fay));
      });
    }
  });
}

class _NoRelay implements AccountRelay {
  @override
  String get hubId => '';
  @override
  Future<Map<String, dynamic>> ask(Map<String, Object?> what) async => {'known': false};
}
