import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:uplink_routes/carrier.dart';
import 'package:uplink_core/uplink_core.dart' show CoreFault;
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_messaging/voice/space_facts.dart';

import '../support/circle_records.dart';
import '../support/hub_pair.dart';
import '../support/relay_net.dart';

/// What the live circle tests found (test/live/circles_*_live_test.dart, 2026-12-11), each caught here on a real hub in
/// memory (test/support/relay_net.dart), which keeps what a room is said to keep and hands it over oldest first, as
/// the relays do: someone invited after the circle's key changed is handed it as they come; a link opened while nobody
/// of the circle is online still brings its manifest; a space that denies someone writing drops what they write on
/// every device; someone let back after a ban is not put out again by the room's history; and the circle's maker hears
/// of whoever joins.
class _Person {
  _Person(this.name, this.keys, this.hub, this.circles);
  final String name;
  final NetKeys keys;
  final HubCarrier hub;
  final Circles circles;
  String get id => keys.id;
  Circle held(Circle c) => circles.bySeed(c.seed)!;
  int epoch(Circle c) => circles.keyOf(c);
}

Future<void> _until(bool Function() ok, String Function() why, {Duration within = const Duration(seconds: 8)}) async {
  final end = DateTime.now().add(within);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail(why());
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// Moments that the circles wait pass eight times as fast.
Timer hurried(Duration wait, void Function() then) => Timer(wait ~/ 8, then);

/// Signs once it may.
class _Slow implements NetSigner {
  _Slow(this._keys);
  final NetSigner _keys;
  Future<void>? until;
  @override
  String get id => _keys.id;
  @override
  Uint8List get publicKey => _keys.publicKey;
  @override
  Future<Uint8List> sign(List<int> text) async {
    await until;
    return _keys.sign(text);
  }
}

Circle _copy(Circle c) => circleOf(jsonDecode(jsonEncode(c.toJson())))!;

void main() {
  late RelayNet net;
  late MemoryHub box;
  final people = <_Person>[];
  final rooms = <HangoutRoom>[];

  setUp(() {
    net = RelayNet();
    box = net.relay('box.test');
  });
  tearDown(() async {
    for (final r in rooms) {
      await r.close();
    }
    rooms.clear();
    for (final p in people) {
      await p.circles.clear();
      await p.hub.stop();
    }
    people.clear();
  });

  Future<_Person> person(String name, {void Function(String name, String value)? keep}) async {
    final keys = NetKeys.generate();
    final hub = HubCarrier(url: box.url, signer: KeysSigner(keys), dial: box.dial, kept: keep == null ? null : const {}, keep: keep);
    await hub.start();
    await _until(() => hub.state.value == CarrierState.up, () => '$name never connected');
    final p = _Person(name, keys, hub, Circles.forTest(signer: KeysSigner(keys), route: HubVoiceRoute(hub), name: name, seat: AppCore(timer: hurried)));
    people.add(p);
    return p;
  }

  Future<void> inRoom(_Person p, Circle c) async {
    await _until(() => p.circles.onlineIn(c) > 0, () => '${p.name} is not in the circle\'s room');
  }

  Future<void> back(_Person p) async {
    unawaited(p.hub.start());
    await _until(() => p.hub.state.value == CarrierState.up, () => '${p.name} is not back');
  }

  /// General's chat as the app wires a circle's space (lib/voice/channels.dart hangoutFor), or as a changed app that
  /// holds to nothing ([wired] false).
  Future<HangoutRoom> chat(_Person p, Circle c, {bool wired = true}) async {
    final held = p.held(c);
    final room = HangoutRoom(channel: held.channelOf(held.spaces.firstWhere((s) => s.name == 'General')), route: HubVoiceRoute(p.hub), name: p.name, signer: KeysSigner(p.keys))..circleKeys = p.circles.keys;
    if (wired) {
      room.facts = () => factsFrom(p.circles, room.channel);
    }
    rooms.add(room);
    await room.open();
    await _until(() => room.reached, () => '${p.name} never got into General');
    return room;
  }

  test('developer resync requests retained history again without duplicating messages or losing local history', () async {
    final ana = await person('Ana'), lee = await person('Lee');
    final c = (await ana.circles.make(name: 'Book club'))!;
    await inRoom(ana, c);
    await lee.circles.joinLink(c.link);
    await inRoom(lee, c);
    await _until(() => !lee.circles.loadingSpaces(lee.held(c)), () => 'the first manifest did not settle');
    final writer = await chat(ana, c), reader = await chat(lee, c);
    expect(await writer.send('retained'), isTrue);
    await _until(() => reader.messages.isNotEmpty && !reader.loadingHistory, () => 'the initial history did not settle');
    await ana.hub.stop();

    final joins = <String, int>{};
    box.pairs.last.dropToHub = (packet) {
      if (packet is String) {
        final json = jsonDecode(packet);
        if (json is Map && json['join'] is String) joins[json['join']] = json['after'];
      }
      return false;
    };
    var delivered = 0;
    reader.onFresh = (messages) => delivered += messages.length;
    final replay = reader.resyncHistory();
    final manifest = lee.circles.resyncManifest(lee.held(c));
    await lee.circles.settled;
    await _until(() => reader.loadingHistory, () => 'nothing was asked for again');
    expect(lee.circles.loadingSpaces(lee.held(c)), isTrue);
    expect(await replay, isTrue);
    expect(await manifest, isTrue);
    expect(joins[reader.hubRoom], 0);
    expect(joins[c.room], 0);
    expect(reader.loadingHistory, isFalse);
    expect(lee.circles.loadingSpaces(lee.held(c)), isFalse);
    expect(reader.messages.single.text, 'retained');
    expect(delivered, 0);
  });

  test('what the app could not judge as it came is handed over again, though nobody else is there who has it', () async {
    final marked = <String>{};
    final ana = await person('Ana'), sam = await person('Sam'), lee = await person('Lee', keep: (name, _) => marked.add(name.split('|').last));
    final c = (await ana.circles.make(name: 'Book club'))!;
    await inRoom(ana, c);
    for (final it in [sam, lee]) {
      await it.circles.joinLink(c.link);
      await inRoom(it, c);
    }
    final writer = await chat(ana, c), other = await chat(sam, c);
    expect(await writer.sendWith(text: 'The call is recorded', note: const PluginChatNote('recordcall', 'started')), isTrue);
    await _until(() => other.messages.isNotEmpty, () => 'it was not said');
    await ana.hub.stop();
    await sam.hub.stop();

    var asked = 0;
    final held = lee.held(c);
    final reader = HangoutRoom(channel: held.channelOf(held.spaces.first), route: HubVoiceRoute(lee.hub), name: 'Lee', signer: KeysSigner(lee.keys))
      ..circleKeys = lee.circles.keys
      ..mayPostMessage = (message, {isHistory = false}) => ++asked > 1 || (throw const FormatException('The app is not ready'));
    rooms.add(reader);
    await reader.open();
    await _until(() => asked == 1, () => 'the app was not asked');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect([...reader.messages, ...marked.where((it) => it == reader.hubRoom)], isEmpty, reason: 'the relay is not to go on from here');
    box.pairs.last.cut();
    await _until(() => reader.messages.isNotEmpty, () => 'it was not handed over again');
    expect(reader.messages.single.text, 'The call is recorded');
    await _until(() => marked.contains(reader.hubRoom), () => 'the relay hands it over for ever');
  });

  test('someone invited after the circle\'s key changed is handed it as they come in, not half a minute on', () async {
    final ana = await person('Ana'), maya = await person('Maya'), sam = await person('Sam');
    final c = (await ana.circles.make(name: 'Book club'))!;
    await inRoom(ana, c);
    await maya.circles.join(_copy(ana.held(c)));
    await inRoom(maya, c);
    await _until(() => ana.circles.presentIn(c).contains(maya.id), () => 'Ana never heard Maya come in');
    expect(await ana.circles.renewKeyNow(ana.held(c)), isTrue);
    await _until(() => maya.epoch(c) == 1, () => 'Maya holds ${maya.epoch(c)}');

    // His invite names the new key: his app asks for it as it gets in, before it has said it joined.
    await sam.circles.join(_copy(ana.held(c)));
    expect(sam.circles.keys.lacking(c.seed), isTrue);
    await _until(() => sam.epoch(c) == 1, () => 'Sam holds ${sam.epoch(c)}', within: const Duration(seconds: 5));
  });

  test('a link opened while nobody of the circle is online brings its manifest, from the room\'s history', () async {
    final ana = await person('Ana'), lee = await person('Lee');
    final c = (await ana.circles.make(name: 'Quiet club'))!;
    await inRoom(ana, c);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await ana.hub.stop();

    await lee.circles.joinLink(ana.held(c).link);
    await _until(() => lee.circles.bySeed(c.seed)?.manifest.isSigned ?? false, () => 'Lee holds only the name');
    expect(lee.held(c).spaces.map((s) => s.name), ['General', 'Lounge']);
  });

  test('a link opened while nobody is online and nothing is kept: the manifest comes once the owner is back', () async {
    final ana = await person('Ana'), lee = await person('Lee');
    // Held as one made by a build that kept no first manifest: joined, not made here.
    final m = await CircleManifest(owner: NetCrypto.hex(ana.keys.public), version: 1, name: 'Old club', spaces: [CircleSpace.make('General', kind: SpaceKind.text)])
        .signedBy(ana.id, ana.keys.public, (b) async => NetCrypto.sign(ana.keys, b));
    final c = await ana.circles.join(Circle(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), owner: NetCrypto.hex(ana.keys.public), manifest: m, mine: true));
    await inRoom(ana, c);
    await ana.hub.stop();

    await lee.circles.joinLink(ana.held(c).link);
    await inRoom(lee, c);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(lee.held(c).manifest.isSigned, isFalse, reason: 'nobody to hand it over, nothing kept');

    await back(ana);
    await _until(() => lee.held(c).manifest.isSigned, () => 'Lee still holds only the name');
    expect(lee.held(c).spaces.map((s) => s.name), ['General']);
  });

  test('a member a space denies writing: what their app sends anyway is dropped by everyone else\'s', () async {
    final ana = await person('Ana'), maya = await person('Maya'), sam = await person('Sam');
    final c = (await ana.circles.make(name: 'Desk'))!;
    await inRoom(ana, c);
    final speakers = CircleRole.make('Speakers', perms: {CirclePerm.write});
    final general = ana.held(c).spaces.firstWhere((s) => s.name == 'General').seed;
    expect(await ana.circles.saveRole(ana.held(c), speakers), isTrue);
    expect(await ana.circles.setRolesOf(ana.held(c), maya.id, [speakers.id]), isTrue);
    expect(await ana.circles.setOverride(ana.held(c), general, CircleManifest.everyoneId, CirclePerm.write, PermOverride.deny), isTrue);
    expect(await ana.circles.setOverride(ana.held(c), general, speakers.id, CirclePerm.write, PermOverride.allow), isTrue);
    for (final p in [maya, sam]) {
      await p.circles.join(_copy(ana.held(c)));
      await inRoom(p, c);
    }
    final space = ana.held(c).channelOf(ana.held(c).space(general)!);
    expect(ana.circles.mayPostIn(space, ana.id), isTrue, reason: 'the owner');
    expect(ana.circles.mayPostIn(space, maya.id), isTrue, reason: 'a Speaker');
    expect(ana.circles.mayPostIn(space, sam.id), isFalse, reason: 'everyone else is denied');

    final a = await chat(ana, c), m = await chat(maya, c), s = await chat(sam, c, wired: false);
    final mine = await chat(sam, c);
    expect(mine.mayWrite, isFalse, reason: 'his own app, as wired, offers no box');
    expect(await s.send('denied, sent anyway'), isTrue);
    expect(await m.send('a Speaker, after'), isTrue);
    await _until(() => a.messages.any((x) => x.text == 'a Speaker, after'), () => 'the owner never heard Maya');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(a.messages.map((x) => x.text), isNot(contains('denied, sent anyway')));
    expect(m.messages.map((x) => x.text), isNot(contains('denied, sent anyway')));
  });

  test('let back after a ban, his link brings the room\'s history banning him first: he stays; still banned, he goes', () async {
    final ana = await person('Ana'), maya = await person('Maya'), sam = await person('Sam');
    final c = (await ana.circles.make(name: 'Book club'))!;
    await inRoom(ana, c);
    for (final p in [maya, sam]) {
      await p.circles.join(_copy(ana.held(c)));
      await inRoom(p, c);
    }
    expect(await ana.circles.removeMember(ana.held(c), sam.id), isTrue);
    await _until(() => sam.circles.bySeed(c.seed) == null, () => 'Sam still holds it');

    // Still banned, nobody online: the history alone puts him out again.
    await ana.hub.stop();
    await maya.hub.stop();
    sam.circles.removedFrom.value = null;
    await sam.circles.joinLink(ana.held(c).link);
    await _until(() => sam.circles.bySeed(c.seed) == null && sam.circles.removedFrom.value != null, () => 'banned, Sam still holds it');

    // Let back: the history hands the ban first, then the manifest letting him back. He stays.
    await back(ana);
    expect(await ana.circles.removeMember(ana.held(c), sam.id, back: true), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final newest = ana.held(c).manifest.version;
    await ana.hub.stop();
    sam.circles.removedFrom.value = null;
    await sam.circles.joinLink(ana.held(c).link);
    await _until(() => (sam.circles.bySeed(c.seed)?.manifest.version ?? 0) >= newest || sam.circles.removedFrom.value != null, () => 'Sam holds ${sam.circles.bySeed(c.seed)?.manifest.version}');
    await Future<void>.delayed(const Duration(milliseconds: 800));
    expect(sam.circles.removedFrom.value, isNull, reason: 'put out by a manifest older than the one letting him back');
    expect(sam.circles.bySeed(c.seed), isNotNull);
  });

  test('the circle\'s maker is told of whoever joins it, as its members are', () async {
    final ana = await person('Ana'), maya = await person('Maya'), sam = await person('Sam');
    final c = (await ana.circles.make(name: 'Book club'))!;
    await inRoom(ana, c);
    final atAna = <String>[], atMaya = <String>[];
    final subs = [ana.circles.joined.listen((j) => atAna.add(j.line)), maya.circles.joined.listen((j) => atMaya.add(j.line))];
    addTearDown(() async {
      for (final s in subs) {
        await s.cancel();
      }
    });
    await maya.circles.join(_copy(ana.held(c)));
    await inRoom(maya, c);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await sam.circles.join(_copy(ana.held(c)));
    await _until(() => atMaya.isNotEmpty, () => 'Maya was never told');
    await _until(() => atAna.length == 2, () => 'the maker was told $atAna');
    expect(atAna.toSet(), {'Maya joined Book club', 'Sam joined Book club'});
    expect(atMaya, ['Sam joined Book club']);
  });

  test('a change whose signature is still to come when the core fails is over, and may be made again', () async {
    final signed = Completer<void>(), signer = _Slow(KeysSigner(NetKeys.generate()));
    final circles = Circles.forTest(signer: signer);
    final c = (await circles.make(name: 'Book club'))!;
    signer.until = signed.future;
    final edited = circles.edit(c, name: 'Film club');
    await circles.settled;
    await expectLater(circles.running.debugFail(), throwsA(isA<CoreFault>()));
    expect(await edited, isFalse);
    signed.complete();
    await circles.settled;
    expect(circles.all.single.name, 'Book club');
    expect(await circles.edit(circles.all.single, name: 'Film club'), isTrue);
    expect(circles.all.single.name, 'Film club');
    await circles.clear();
  });

  test('after the core began again both are in the room as before: what one changes the other hears', () async {
    final ana = await person('Ana'), lee = await person('Lee');
    final c = (await ana.circles.make(name: 'Book club'))!;
    await lee.circles.joinLink(c.link);
    await inRoom(lee, c);
    await _until(() => !lee.circles.loadingSpaces(lee.held(c)), () => 'the first record did not settle');
    for (final (n, who) in [ana, lee].indexed) {
      await expectLater(who.circles.running.debugFail(), throwsA(isA<CoreFault>()));
      await inRoom(who, c);
      expect(await ana.circles.edit(ana.held(c), name: 'Book club $n'), isTrue);
      await _until(() => lee.held(c).name == 'Book club $n', () => '${who.name} is not in the room any more');
    }
  });
}
