import 'dart:convert';
import 'dart:io';

import 'package:ghost_relay/circle_grants.dart' as rg;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/relay_offers.dart';
import 'package:ghost_messaging/relay_host/hosting.dart';
import 'package:ghost_messaging/relay_host/limits.dart' show HostLimits;
import 'package:ghost_messaging/relay_host/relay_stats.dart' show HostCircleState, RelayEvent;
import 'package:uplink_routes/carrier.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/file_seal.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_relay/circle_grants.dart';
import 'package:ghost_relay/circle_relays.dart' show ChunkStatus;
import 'package:ghost_relay/federation.dart' show Federation, FedConfig, FedMode;
import 'package:ghost_relay/hub.dart' show Hub;
import 'package:ghost_relay/storage_pay.dart' show KeeperCard;

import '../support/hub_pair.dart';
import '../support/host_support.dart' show Kept, makeHost, waitFor;
import '../support/relay_net.dart';

/// Circle relays offered and granted in circles (docs/network/circle-relays.md, section 3; lib/circles/circle_relays.dart):
/// real hubs in memory (test/support/relay_net.dart), each person an app of their own with its own identity, every
/// offer, grant and withdraw said sealed in the circle's room and checked by everyone who hears it.
class _Person {
  _Person(this.name, this.keys, this.hub, this.circles);
  final String name;
  final NetKeys keys;
  final HubCarrier hub;
  final Circles circles;
  String get id => keys.id;
  CircleRelays get relays => circles.relays;
}

Future<void> _until(bool Function() ok, String why) async {
  final end = DateTime.now().add(const Duration(seconds: 8));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail(why);
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

Circle _copy(Circle c) => Circle.fromJson(jsonDecode(jsonEncode(c.toJson())))!;

/// [relay]'s address through the box, as a hosted relay is reached by hops.
String _addr(String relay) => 'ghost-relay://$relay?via=wss%3A%2F%2Fbox.test%2Fhub';

/// A relay's federation name, made up.
String _relayName(int n) => n.toRadixString(16).padLeft(32, 'a');

const _gb = 1000 * 1000 * 1000, _mb = 1000 * 1000;

/// A relay hosted from Settings › Host Relay, as [RelayOffers] reads it: its name, the official relay it stays
/// linked to, its limits and the circles chosen.
class _Hosted extends ChangeNotifier implements RelayHosting {
  _Hosted(this.relayId, {this.chosen = const {}});
  @override
  final String? relayId;
  @override
  String get via => 'wss://box.test/hub';
  @override
  HostLimits? limits = const HostLimits(disk: 30 * _gb, up: 4 * _mb, down: 0);
  Set<String> chosen;
  @override
  Set<String> get circlesChosen => chosen;
  Map<String, Set<String>> rooms = const {};
  @override
  void circleRooms(Map<String, Set<String>> byCircle) => rooms = byCircle;
  @override
  String? get directUrl => null;

  /// The grants last written where the relay reads them.
  List<Map<String, Object?>> grants = const [];
  Map<String, Object?>? keeper;
  @override
  Future<void> setGrants(List<Map<String, Object?>> grants, {Map<String, Object?>? keeper}) async {
    this.grants = grants;
    this.keeper = keeper;
  }
  @override
  Future<HostLimits?> loadLimits() async => limits;
  @override
  bool get setUp => limits != null;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}
const _limits = CircleRelayLimits(disk: 20 * _gb, up: 5 * _mb, down: 2 * _mb);

void main() {
  late RelayNet net;
  late MemoryHub box;
  final people = <_Person>[];

  setUp(() {
    net = RelayNet();
    box = net.relay('box.test');
  });
  tearDown(() async {
    for (final p in people) {
      await p.hub.stop();
    }
    people.clear();
  });

  Future<_Person> person(String name) async {
    final keys = NetKeys.generate();
    final hub = HubCarrier(url: box.url, signer: KeysSigner(keys), dial: box.dial);
    await hub.start();
    await _until(() => hub.state.value == CarrierState.up, '$name never connected');
    final p = _Person(name, keys, hub, Circles.forTest(signer: KeysSigner(keys), route: HubVoiceRoute(hub), name: name));
    people.add(p);
    return p;
  }

  /// Book club: Ana owns it, Ben is an admin, Hal will host a relay, Sam is a member. All in the room.
  Future<(Circle, _Person, _Person, _Person, _Person)> bookClub() async {
    final ana = await person('Ana'), ben = await person('Ben'), hal = await person('Hal'), sam = await person('Sam');
    final c = (await ana.circles.make(name: 'Book club'))!;
    expect(await ana.circles.grantAdmin(c, ben.id), isTrue);
    for (final p in [ben, hal, sam]) {
      p.circles.join(_copy(ana.circles.bySeed(c.seed)!));
    }
    await _until(() => [ben, hal, sam].every((p) => p.circles.bySeed(c.seed)!.manifest.canSign(ben.id)), 'the manifest never reached everyone');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return (c, ana, ben, hal, sam);
  }

  test('Hal offers his relay; Ana sees it waiting and accepts; everyone has it as the circle\'s; Hal\'s dashboard says accepted', () async {
    final (c, ana, ben, hal, sam) = await bookClub();
    final relay = _relayName(1);
    expect(await hal.relays.offerRelay(c, _limits, relay: relay, addr: _addr(relay)), isTrue);
    expect(hal.relays.statuses.value, {c.seed: CircleRelayStatus.offered});
    await _until(() => ana.relays.waiting(c).isNotEmpty, 'the offer never reached Ana');
    final o = ana.relays.waiting(c).single;
    expect([o.relay, o.by, o.disk, o.up, o.down], [relay, hal.id, 20 * _gb, 5 * _mb, 2 * _mb]);
    expect(sam.relays.mayGrant(c), isFalse, reason: 'a member doesn\'t answer offers');
    expect(await sam.relays.accept(c, relay), isFalse);

    expect(await ana.relays.accept(c, relay), isTrue);
    await _until(() => [ben, hal, sam].every((p) => p.circles.relaysOf(c).length == 1), 'the grant never reached everyone');
    final r = sam.circles.relaysOf(c).single;
    expect([r.relay, r.addr, r.direct, r.host, r.by, r.disk], [relay, _addr(relay), null, hal.id, ana.id, 20 * _gb]);
    expect(r.until - DateTime.now().millisecondsSinceEpoch, closeTo(const Duration(days: 90).inMilliseconds, 60000));
    expect(hal.relays.statuses.value, {c.seed: CircleRelayStatus.accepted});
    expect(ana.relays.waiting(c), isEmpty);

    // The grant as the relay will show it to the official relays: believed by the relay's own check.
    final g = CircleGrant.check(r.grant);
    expect(g, isNotNull);
    expect([g!.relay, g.room, g.owner, g.by], [relay, roomHashOf(c), ana.id, ana.id]);
    expect(g.room, NetCrypto.hex(NetCrypto.sha256(utf8.encode(c.room))));

    // Said in the circle's system space, as everyone heard it: offered, then accepted, each once.
    List<SystemNoteKind> said(_Person p) => [for (final n in p.circles.systemNotesIn(c)) if (n.id == relay) n.kind];
    await _until(() => said(sam).length == 2, 'Sam\'s system space never said both');
    for (final p in [ana, hal, sam]) {
      expect(said(p), [SystemNoteKind.relayOffered, SystemNoteKind.relayAccepted]);
    }
    expect(sam.circles.systemNotesIn(c).where((n) => n.id == relay).first.line, contains('offered a circle relay'));
  });

  test('Ben, an admin, declines one offer and accepts another; the relay believes his grant through the owner\'s list', () async {
    final (c, ana, ben, hal, sam) = await bookClub();
    final first = _relayName(2), second = _relayName(3);
    await hal.relays.offerRelay(c, _limits, relay: first, addr: _addr(first));
    await _until(() => ben.relays.waiting(c).isNotEmpty, 'the offer never reached Ben');
    expect(await ben.relays.decline(c, first), isTrue);
    await _until(() => hal.relays.statuses.value[c.seed] == CircleRelayStatus.declined, 'Hal never heard it declined');
    expect(ana.relays.waiting(c), isEmpty, reason: 'answered for everyone');
    expect(sam.circles.relaysOf(c), isEmpty);

    // Sam offers one of his own; Ben accepts it.
    await sam.relays.offerRelay(c, const CircleRelayLimits(disk: 5 * _gb), relay: second, addr: _addr(second));
    await _until(() => ben.relays.waiting(c).isNotEmpty, 'Sam\'s offer never reached Ben');
    expect(await ben.relays.accept(c, second), isTrue);
    await _until(() => ana.circles.relaysOf(c).isNotEmpty, 'Ben\'s grant never reached Ana');
    final r = ana.circles.relaysOf(c).single;
    expect([r.by, r.host], [ben.id, sam.id]);
    final g = CircleGrant.check(r.grant)!;
    expect([g.by, g.owner, g.admins], [ben.id, ana.id, {ben.id}]);
  });

  test('a grant signed by a member, or forged, or for another circle, is refused by every app and by the relay', () async {
    final (c, ana, _, hal, sam) = await bookClub();
    final relay = _relayName(4);
    await hal.relays.offerRelay(c, _limits, relay: relay, addr: _addr(relay));
    await _until(() => ana.relays.waiting(c).isNotEmpty, 'the offer never reached Ana');

    final until = DateTime.now().add(const Duration(days: 90)).millisecondsSinceEpoch;
    Map<String, Object?> body({String? owner, String? room, String roster = ''}) =>
        {'t': 'relay-grant', 'v': 1, 'relay': relay, 'addr': _addr(relay), 'room': room ?? roomHashOf(c), 'owner': owner ?? ana.id, 'disk': 1, 'up': 0, 'down': 0, 'until': until, 'roster': roster};
    void say(Map<String, Object?> m) => sam.hub.sendRoom(c.room, NetCrypto.seal(c.key, utf8.encode(jsonEncode(m))), keep: true);

    // Sam, a member, signs one and says it with the owner's admin list (which doesn't name him).
    final m = ana.circles.bySeed(c.seed)!.manifest;
    final bySam = await RelayCanon.sign(body(roster: RelayCanon.rosterOf(m)), KeysSigner(sam.keys));
    // One claiming Ana signed it, with Sam's key.
    final claimed = {...bySam, 'by': ana.id};
    // Ana's own, with its limits changed after.
    final ana1 = await RelayCanon.sign(body(), KeysSigner(ana.keys));
    final changed = {...ana1, 'disk': 999 * _gb};
    // Ana's own, for another circle's room.
    final elsewhere = await RelayCanon.sign(body(room: 'ab' * 32), KeysSigner(ana.keys));
    // Sam claiming to be the owner of the circle.
    final samOwner = await RelayCanon.sign(body(owner: sam.id), KeysSigner(sam.keys));
    for (final g in [bySam, claimed, changed, elsewhere, samOwner]) {
      say(g);
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    for (final p in people) {
      expect(p.circles.relaysOf(c), isEmpty, reason: '${p.name} believed a forged grant');
    }
    expect(hal.relays.statuses.value[c.seed], CircleRelayStatus.offered);
    for (final g in [bySam, claimed, changed]) {
      expect(CircleGrant.check(g), isNull);
    }
    // samOwner is well signed and names himself owner: only the app, which knows the circle, can refuse it.
    expect(CircleGrant.check(samOwner)?.owner, sam.id);

    // An admin the owner has since removed: their list still names them, but no app believes it now, and the relay
    // keeps the newest list it has believed.
    final ben = people[1];
    final oldList = RelayCanon.rosterOf(ana.circles.bySeed(c.seed)!.manifest);
    final byBen = await RelayCanon.sign(body(roster: oldList), KeysSigner(ben.keys));
    final book = CircleGrantBook();
    expect(book.take(byBen), isNotNull);
    expect(await ana.circles.grantAdmin(ana.circles.bySeed(c.seed)!, ben.id, on: false), isTrue);
    await _until(() => sam.circles.bySeed(c.seed)!.manifest.granted(ben.id) == false, 'Ben was never unmade');
    say(byBen);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(sam.circles.relaysOf(c), isEmpty, reason: 'Ben is no longer an admin');
  });

  test('withdrawn by the host, or by the owner after granting: off for everyone at once; offered again, it waits again', () async {
    final (c, ana, ben, hal, sam) = await bookClub();
    final relay = _relayName(5);
    await hal.relays.offerRelay(c, _limits, relay: relay, addr: _addr(relay));
    await _until(() => ana.relays.waiting(c).isNotEmpty, 'the offer never reached Ana');
    await ana.relays.accept(c, relay);
    await _until(() => sam.circles.relaysOf(c).isNotEmpty, 'the grant never reached Sam');

    // Hal turns the circle off.
    expect(await sam.relays.withdraw(c, relay), isFalse, reason: 'a member can\'t take someone else\'s relay back');
    expect(await hal.relays.withdraw(c, relay), isTrue);
    await _until(() => [ana, ben, sam].every((p) => p.circles.relaysOf(c).isEmpty), 'the withdraw never reached everyone');
    expect(hal.relays.statuses.value, {c.seed: CircleRelayStatus.withdrawn});
    expect(ana.relays.waiting(c), isEmpty);

    // Offered again: waiting again; accepted, then the owner ends the grant.
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await hal.relays.offerRelay(c, _limits, relay: relay, addr: _addr(relay));
    await _until(() => ana.relays.waiting(c).isNotEmpty, 'the second offer never reached Ana');
    await ana.relays.accept(c, relay);
    await _until(() => sam.circles.relaysOf(c).isNotEmpty, 'the second grant never reached Sam');
    final grant = sam.circles.relaysOf(c).single.grant;
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(await ben.relays.withdraw(c, relay), isTrue);
    await _until(() => [ana, hal, sam].every((p) => p.circles.relaysOf(c).isEmpty), 'Ben\'s withdraw never reached everyone');
    await _until(() => hal.relays.statuses.value[c.seed] == CircleRelayStatus.withdrawn, 'Hal never heard it withdrawn');

    // The relay ends it too, on Ben's word (an admin in the grant's list? Ana signed it, so the owner or no one).
    final book = CircleGrantBook();
    final g = book.take(grant)!;
    expect(g.by, ana.id);
    final byAna = await RelayCanon.sign({'t': 'relay-withdraw', 'v': 1, 'relay': relay, 'room': roomHashOf(c), 'at': DateTime.now().millisecondsSinceEpoch}, KeysSigner(ana.keys));
    final bySam = await RelayCanon.sign({...byAna}..remove('sig')..remove('by')..remove('key'), KeysSigner(sam.keys));
    expect(book.withdraw(bySam), isFalse);
    expect(book.withdraw(byAna), isTrue);
    expect(book.live(), isEmpty);
  });

  test('a grant runs out after ninety days; the signer\'s app renews it with under thirty left, while both stay', () async {
    final (c, ana, ben, hal, sam) = await bookClub();
    final relay = _relayName(6);
    var shift = Duration.zero;
    for (final p in people) {
      p.relays.clock = () => DateTime.now().add(shift);
    }
    await hal.relays.offerRelay(c, _limits, relay: relay, addr: _addr(relay));
    await _until(() => ana.relays.waiting(c).isNotEmpty, 'the offer never reached Ana');
    await ana.relays.accept(c, relay);
    await _until(() => sam.circles.relaysOf(c).isNotEmpty, 'the grant never reached Sam');
    final first = sam.circles.relaysOf(c).single.until;

    // Sixty-one days on: under thirty left. Only Ana's app, which signed it, signs it again.
    shift = const Duration(days: 61);
    expect(await ben.relays.renew(), 0, reason: 'Ben didn\'t sign it');
    expect(await ana.relays.renew(), 1);
    await _until(() => sam.circles.relaysOf(c).single.until > first, 'the renewed grant never reached Sam');
    expect(sam.circles.relaysOf(c).single.until - first, closeTo(const Duration(days: 61).inMilliseconds, 60000));
    expect(await ana.relays.renew(), 0, reason: 'ninety days ahead again');
    expect(hal.relays.statuses.value[c.seed], CircleRelayStatus.accepted);
    final renewed = sam.circles.relaysOf(c).single.grant;
    expect(CircleGrant.check(renewed, now: DateTime.now().add(shift)), isNotNull);

    // Ninety-one days past that, with Ana away: run out for everyone, and offered again for her to answer.
    shift = const Duration(days: 61 + 91);
    sam.circles.notifyListeners();
    expect(sam.circles.relaysOf(c), isEmpty);
    expect(hal.relays.statusIn(c, relay), CircleRelayStatus.offered);
    expect(CircleGrant.check(renewed, now: DateTime.now().add(shift)), isNull, reason: 'the relay drops it too');

    // Accepted again; withdrawn, a grant isn't renewed.
    await ana.relays.accept(c, relay);
    await _until(() => sam.circles.relaysOf(c).length == 1, 'the new grant never reached Sam');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await hal.relays.withdraw(c, relay);
    await _until(() => ana.relays.statusIn(c, relay) == CircleRelayStatus.withdrawn, 'Ana never heard it withdrawn');
    shift = const Duration(days: 61 + 91 + 61);
    expect(await ana.relays.renew(), 0);
  });

  test('someone who comes in later is handed the grants, whatever the room kept', () async {
    final (c, ana, _, hal, _) = await bookClub();
    final relay = _relayName(7);
    await hal.relays.offerRelay(c, _limits, relay: relay, addr: _addr(relay));
    await _until(() => ana.relays.waiting(c).isNotEmpty, 'the offer never reached Ana');
    await ana.relays.accept(c, relay);
    await _until(() => hal.relays.statuses.value[c.seed] == CircleRelayStatus.accepted, 'Hal never heard it');
    final zoe = await person('Zoe');
    zoe.circles.join(_copy(ana.circles.bySeed(c.seed)!));
    await _until(() => zoe.circles.relaysOf(c).length == 1, 'Zoe never heard of the relay');
    expect(zoe.circles.relaysOf(c).single.host, hal.id);
  });

  test('an address naming a Direct node is never offered nor believed; a node id goes only where the host allows it', () async {
    final (c, ana, _, hal, sam) = await bookClub();
    final relay = _relayName(8), node = 'ef' * 32;
    final withNode = 'ghost-relay://$relay?n=$node&via=wss%3A%2F%2Fbox.test%2Fhub';
    expect(await hal.relays.offerRelay(c, _limits, relay: relay, addr: withNode), isFalse);
    expect(await hal.relays.offerRelay(c, _limits, relay: relay, addr: 'ghost-relay://$relay'), isFalse, reason: 'no official relay to reach it through');
    // Said in the room by hand: refused by everyone who hears it.
    final forged = await RelayCanon.sign({'t': 'relay-offer', 'v': 1, 'relay': relay, 'addr': withNode, 'room': roomHashOf(c), 'disk': 1, 'up': 0, 'down': 0, 'at': DateTime.now().millisecondsSinceEpoch}, KeysSigner(hal.keys));
    hal.hub.sendRoom(c.room, NetCrypto.seal(c.key, utf8.encode(jsonEncode(forged))), keep: true);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(ana.relays.waiting(c), isEmpty);

    // A node id handed over without the host's switch is left out.
    expect(await hal.relays.offerRelay(c, _limits, relay: relay, addr: _addr(relay), direct: node), isTrue);
    await _until(() => ana.relays.waiting(c).isNotEmpty, 'the offer never reached Ana');
    expect(ana.relays.waiting(c).single.direct, isNull);

    // With "Let my circles reach me directly" on, it goes with the offer, and the grant carries it to everyone.
    final other = _relayName(9);
    const direct = CircleRelayLimits(disk: 20 * _gb, directWhenDown: true);
    expect(CircleRelayLimits.fromJson({'v': 1, 'disk': 5, 'directWhenDown': true}).directWhenDown, isTrue);
    expect(await hal.relays.offerRelay(c, direct, relay: other, addr: _addr(other), direct: node), isTrue);
    await _until(() => ana.relays.waiting(c).length == 2, 'the second offer never reached Ana');
    await ana.relays.accept(c, other);
    await _until(() => sam.circles.relaysOf(c).isNotEmpty, 'the grant never reached Sam');
    expect(sam.circles.relaysOf(c).single.direct, node);
    expect(CircleGrant.check(sam.circles.relaysOf(c).single.grant)?.direct, node);
  });

  test('Settings › Host Relay\'s circles put into the circles: offered, accepted by an admin, and withdrawn when turned off', () async {
    final (c, ana, _, hal, _) = await bookClub();
    final relay = _relayName(10);
    final host = _Hosted(relay);
    final offers = RelayOffers(hal.circles);
    expect(await offers.sync(host), 0, reason: 'nothing chosen, nothing said');
    expect(offers.stateOf(host, roomHashOf(c)), HostCircleState.chosen);

    host.chosen = {roomHashOf(c)};
    expect(await offers.sync(host), 1);
    expect(offers.stateOf(host, roomHashOf(c)), HostCircleState.waiting, reason: 'Hal is a member: Ana or Ben answers');
    expect(await offers.sync(host), 0, reason: 'offered once, not again while nothing changed');
    await _until(() => ana.relays.waiting(c).isNotEmpty, 'the offer never reached Ana');
    final o = ana.relays.waiting(c).single;
    expect([o.relay, o.addr, o.disk, o.up, o.down, o.by], [relay, _addr(relay), 30 * _gb, 4 * _mb, 0, hal.id], reason: 'its whole disk, the only circle');

    expect(host.grants, isEmpty, reason: 'only offered: nothing for the relay to show');
    expect(await ana.relays.accept(c, relay), isTrue);
    await _until(() => offers.stateOf(host, roomHashOf(c)) == HostCircleState.accepted, 'Hal never heard it accepted');
    host.limits = const HostLimits(disk: 10 * _gb);
    expect(await offers.sync(host), 0, reason: 'accepted: the grant keeps the terms it was given');
    // The grant, exactly as Ana signed it, where the relay reads it and shows it to the official relay (stage 4).
    expect(host.grants.single, hal.circles.relaysOf(c).single.grant);
    expect(host.grants.single, allOf(containsPair('t', 'relay-grant'), containsPair('relay', relay), containsPair('room', roomHashOf(c))));
    // And the official relay believes it, by its signature and Ana's standing (services/relay/lib/circle_grants.dart).
    expect(rg.CircleGrantChecks().grant(host.grants.single, relay: relay, now: DateTime.now()), roomHashOf(c));

    host.chosen = {};
    expect(await offers.sync(host), 1);
    await _until(() => ana.circles.relaysOf(c).isEmpty, 'the withdrawal never reached Ana');
    expect(offers.stateOf(host, roomHashOf(c)), HostCircleState.chosen);
    expect(host.grants, isEmpty, reason: 'withdrawn: no longer shown');
  });

  test('the owner\'s own relay is accepted as it is offered; a relay with no name yet offers nothing', () async {
    final (c, ana, _, _, sam) = await bookClub();
    final offers = RelayOffers(ana.circles);
    expect(await offers.sync(_Hosted(null, chosen: {roomHashOf(c)})), 0, reason: 'never started: no name to offer');
    final relay = _relayName(11);
    final host = _Hosted(relay, chosen: {roomHashOf(c)});
    expect(await offers.sync(host), 2, reason: 'the offer, and Ana\'s own grant');
    expect(offers.stateOf(host, roomHashOf(c)), HostCircleState.accepted);
    await _until(() => sam.circles.relaysOf(c).length == 1, 'the grant never reached Sam');
    expect(sam.circles.relaysOf(c).single.host, ana.id);
  });

  test('paid for its storage only where the host chose it: then a keeper card the official relay believes goes with the grants', () async {
    final (c, ana, _, _, _) = await bookClub();
    final offers = RelayOffers(ana.circles);
    final relay = _relayName(12);
    final host = _Hosted(relay, chosen: {roomHashOf(c)});
    await offers.sync(host);
    expect(host.grants, hasLength(1));
    expect(host.keeper, isNull, reason: 'off unless chosen');
    host.limits = host.limits!.copyWith(storagePay: true);
    await offers.sync(host);
    expect(KeeperCard.keeperOf(host.keeper, relay, DateTime.now()), ana.id);
    final first = host.keeper;
    await offers.sync(host);
    expect(host.keeper, same(first), reason: 'the same card while it is young');
    offers.clock = () => DateTime.now().add(const Duration(days: RelayOffers.keeperRenewDays + 1));
    await offers.sync(host);
    expect(host.keeper?['at'], isNot(first?['at']), reason: 'made again once a month old');
    host.limits = host.limits!.copyWith(storagePay: false);
    await offers.sync(host);
    expect(host.keeper, isNull);
  });

  test('the relay on this device offered and handed its grants with Host Relay never opened', () async {
    // The grants reached the
    // relay only while Settings › Host Relay was drawn.
    final (c, ana, _, _, _) = await bookClub();
    final host = _Hosted(_relayName(12), chosen: {roomHashOf(c)});
    final offers = RelayOffers(ana.circles)..watch(here: () => host);
    addTearDown(offers.dispose);
    await _until(() => host.grants.length == 1, 'the grant never reached the relay');
    expect(CircleGrant.check(host.grants.single)?.room, roomHashOf(c));
  });

  test('offline choices wait for the room, retry without Settings and stop on leaving', () async {
    final ana = await person('Ana');
    final c = (await ana.circles.make(name: 'Book club'))!;
    await ana.circles.roomOf(c)!.joined;
    box.down = true;
    box.pairs.last.cut();
    await _until(() => !ana.relays.canPost(c), 'the room never disconnected');
    final host = makeHost(Kept(), viaDial: net.fedDial);
    addTearDown(host.shutdown);
    final offers = RelayOffers(ana.circles)..watch(here: () => host);
    addTearDown(offers.dispose);
    expect(await offers.setLocalCircle(host, roomHashOf(c), true), isNull);
    expect(ana.relays.statusIn(c, host.relayId!), isNull);
    box.down = false;
    await waitFor(() => ana.circles.relaysOf(c).isNotEmpty, 'the offer was never retried');
    await ana.circles.leave(c);
    await waitFor(() => !host.on && host.state == HostState.off, 'left the last circle');
    expect(host.circlesChosen, isEmpty);
  });

  test('two switches share one local relay, real grants and one Files budget across restarts', () async {
    final ana = await person('Ana');
    final a = (await ana.circles.make(name: 'Book club'))!;
    final b = (await ana.circles.make(name: 'Night Owls'))!;
    final first = roomHashOf(a), second = roomHashOf(b);
    await Future.wait([for (final c in [a, b]) ana.circles.roomOf(c)!.joined]);
    const via = 'wss://via.test/hub';
    final upstream = Federation(
      config: const FedConfig(mode: FedMode.open, publicHub: via, circles: true),
      grantCheck: CircleGrantChecks().grant,
    )..ownerOfRoom = (room) => {first, second}.contains(room) ? ana.id : '';
    net.byUrl[via] = MemoryHub(Hub(federation: upstream), via);
    addTearDown(upstream.stop);
    final dir = Directory.systemTemp.createTempSync('circle-switch-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final kept = Kept();
    final host = makeHost(kept, folder: dir, lan: true, via: via, viaDial: net.fedDial);
    addTearDown(host.shutdown);
    final offers = RelayOffers(ana.circles);
    addTearDown(offers.dispose);
    expect(await Future.wait([
      offers.setLocalCircle(host, first, true),
      offers.setLocalCircle(host, second, true),
    ]), [null, null]);
    expect(host.state, HostState.up, reason: host.problem);
    expect(host.circlesChosen, {first, second});
    expect([host.lan, host.sharePublic, host.placeShown, host.inUse], everyElement(isFalse));
    expect(host.limits, HostLimits.quick);
    expect(host.traffic!.shares, {first: _gb ~/ 2, second: _gb ~/ 2});
    expect(host.traffic!.keyOf(FileSeal.filesRoom(a.seed)), first);
    expect(host.activity.where((e) => e.event == RelayEvent.started), hasLength(1));
    final id = host.relayId!;
    final link = upstream.circleLink;
    await waitFor(() => [first, second].every((room) => link.relaysFor(room).isNotEmpty), 'both grants should arrive on the running link');
    expect(link.relaysFor(first).single.disk, _gb ~/ 2);
    expect(link.relaysFor(second).single.relay, id);
    expect(ana.circles.systemNotesIn(a).where((note) => note.id == id), hasLength(2), reason: 'one offer and one acceptance across rebalancing');
    final bytes = utf8.encode('opaque file chunk');
    final hash = NetCrypto.hex(NetCrypto.sha256(bytes));
    expect(await link.put(id, first, hash, bytes), ChunkStatus.ok);
    expect((await link.get(id, second, hash)).$1, ChunkStatus.gone);
    host.lookAtStats();
    host.lookAtStats();
    expect(host.stats.value.diskByRoom[first], bytes.length, reason: 'replicas counted once by their existing room hash');
    expect(host.stats.value.filesBytes, bytes.length);
    expect(host.stats.value.trafficByRoom[first], greaterThanOrEqualTo(bytes.length));
    expect(host.stats.value.monthDown, greaterThanOrEqualTo(bytes.length));
    expect(host.stats.value.monthUp, greaterThan(0));
    expect(host.files!.config.total, HostLimits.quick.filesBytes - bytes.length);
    expect((await link.get(id, first, hash)).$1, ChunkStatus.ok);
    await host.shutdown();
    final month = (jsonDecode(File('${dir.path}/${HostLimits.usageFileName}').readAsStringSync()) as Map)['byRoom'] as Map;
    final counted = month[first] as Map;
    expect([counted['down'], counted['up']], everyElement(greaterThanOrEqualTo(bytes.length)), reason: 'a chunk\'s bytes both ways, written for its circle');
    expect(counted['disk'], bytes.length);

    final again = makeHost(kept, folder: dir, via: via, viaDial: net.fedDial);
    addTearDown(again.shutdown);
    await again.startIfOn();
    await offers.sync(again);
    expect(again.relayId, id);
    expect(again.traffic!.shareKeys, {first, second});
    again.lookAtStats();
    expect(again.stats.value.diskByRoom[first], bytes.length);
    final running = again.hub;
    expect(await offers.setLocalCircle(again, first, false), isNull);
    expect(again.hub, same(running));
    expect(again.circlesChosen, {second});
    expect(again.traffic!.shares, {second: _gb});
    expect(ana.circles.relaysOf(a), isEmpty);
    expect(ana.circles.relaysOf(b).single.disk, _gb);
    expect(await offers.setLocalCircle(again, second, false), isNull);
    expect(again.on, isFalse);
    expect(again.state, HostState.off);
    expect(again.circlesChosen, isEmpty);
    expect(again.limits, HostLimits.quick);
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('a member needs approval, a moderator can revoke it, and a custom relay keeps its settings', () async {
    final (c, ana, _, hal, _) = await bookClub();
    final host = makeHost(Kept(), viaDial: net.fedDial);
    addTearDown(host.shutdown);
    const custom = HostLimits(disk: 9 * _gb, up: 5 * _mb, month: 500 * _gb);
    await host.setLimits(custom);
    await host.setOn(true);
    final hub = host.hub;
    final offers = RelayOffers(hal.circles);
    addTearDown(offers.dispose);
    final room = roomHashOf(c);
    expect(await offers.setLocalCircle(host, room, true), isNull);
    expect(offers.stateOf(host, room), HostCircleState.waiting);
    await _until(() => ana.relays.waiting(c).isNotEmpty, 'no offer');
    expect(await ana.relays.accept(c, host.relayId!), isTrue);
    await _until(() => offers.stateOf(host, room) == HostCircleState.accepted, 'no approval');
    expect(await ana.relays.withdraw(c, host.relayId!), isTrue);
    await _until(() => offers.stateOf(host, room) == HostCircleState.declined, 'no withdrawal');
    expect(await offers.sync(host), 0, reason: 'never override a moderator');
    expect(await offers.setLocalCircle(host, room, false), isNull);
    expect(host.hub, same(hub));
    expect(host.limits, custom);
    expect(host.on, isTrue, reason: 'the host was already running for other uses');
  });
}
