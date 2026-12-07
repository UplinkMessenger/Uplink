// Matt, 2026-12-07: "often times when i chat on mobile and then switch to desktop a bunch of the messages are missing
// and the sidebar of chats don't match up 1 to 1".
//
// Since 0.13.26 each device moves itself to the relay nearest to it (lib/net/auto_relay.dart), and a relay never
// passes what an account sends its own name to another relay (relay/lib/hub.dart: `to != from.id`). So a phone on one
// of Uplink's relays and a computer on another shared nothing: the copies of every message, the read marks and the
// catching up each sat in a mailbox on a relay the other device never signs in on. Seen on the live relays on
// 2026-12-07 (two connections of one identity: the packet crossed on one relay, and never between New Jersey, Toronto
// and Seattle), and here on the relays the tests run in memory.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/net/carrier.dart';
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/net/packet.dart';
import 'package:ghost_messaging/net/switchboard.dart';

import 'support/hub_pair.dart';
import 'support/relay_app.dart';
import 'support/relay_net.dart';

/// One device of an account: an install (test/support/relay_app.dart) that also reaches the account's own name, with
/// the key the account's devices share ([mine], Me.mineKey), as lib/net/net.dart's list of people does.
class OwnDevice extends RelayApp {
  OwnDevice(super.net, super.name, super.relay, {super.keys, required this.mine, required this.device});
  final Uint8List mine;

  /// Its name on the hub (HubCarrier.device is one for the whole app; a test with two devices sets it as each signs in).
  final String device;

  /// What the account's other devices sent its own name, as it came.
  final List<String> heard = [];

  @override
  Peer? byId(String id) => id == this.id ? Peer(id: id, key: mine) : super.byId(id);

  Future<void> open() async {
    HubCarrier.device = device;
    await start();
    received.listen((r) {
      if (r.from == id && r.envelope.kind == 'mine') heard.add('${r.envelope.body['t']}');
    });
  }

  /// A copy of a message, to the account's own name, by the relay.
  Future<Delivery> copy(String words) => board!.send(byId(id)!, Envelope(kind: 'mine', body: {'a': '@ben', 't': words, 'i': words, 'at': 1, 'o': true}), only: const {'hub'});
}

void main() {
  const boxUrl = 'wss://home.test/hub', ewrUrl = 'wss://ewr.test/hub', ytoUrl = 'wss://yto.test/hub';
  const all = [boxUrl, ewrUrl, ytoUrl];

  /// Uplink's network in small: the box, and two relays near people whose rooms are on the box.
  Future<({RelayNet net, MemoryHub box, MemoryHub ewr, MemoryHub yto})> network() async {
    final net = RelayNet();
    final box = net.relay('home.test', keep: all);
    final ewr = net.relay('ewr.test', keep: all, roomHome: boxUrl);
    final yto = net.relay('yto.test', keep: all, roomHome: boxUrl);
    for (var i = 0; i < 200 && !(net.feds[ewrUrl]!.roomsAway && net.feds[ytoUrl]!.roomsAway); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(net.feds[ewrUrl]!.roomsAway && net.feds[ytoUrl]!.roomsAway, isTrue, reason: 'both near relays linked to the box');
    return (net: net, box: box, ewr: ewr, yto: yto);
  }

  tearDown(() => HubCarrier.device = '');

  test('on one relay, what a device sends the account\'s own name reaches its other device', () async {
    final w = await network();
    final mine = NetCrypto.randomBytes(32);
    final phone = OwnDevice(w.net, 'matt', w.ewr, mine: mine, device: 'phone');
    await phone.open();
    final desk = OwnDevice(w.net, 'matt', w.ewr, keys: phone.keys, mine: mine, device: 'desk');
    await desk.open();
    final d = await phone.copy('hello from the phone');
    expect(d.sent, isTrue);
    await until(() => desk.heard.isNotEmpty, 'the desk never heard its phone on the relay they share');
    expect(desk.heard, ['hello from the phone']);
    await phone.stop();
    await desk.stop();
  });

  test('each first on the relay nearest to it, what a device sends the account\'s own name still reaches its other device', () async {
    final w = await network();
    final mine = NetCrypto.randomBytes(32);
    // The phone, on mobile data, measured New Jersey nearest; the computer, on fibre, Toronto.
    final phone = OwnDevice(w.net, 'matt', w.ewr, mine: mine, device: 'phone');
    await phone.open();
    final desk = OwnDevice(w.net, 'matt', w.yto, keys: phone.keys, mine: mine, device: 'desk');
    await desk.open();
    final d = await phone.copy('hello from the phone');
    expect(d.sent, isTrue, reason: 'the phone\'s relay took it: ${d.tried}');
    for (var i = 0; i < 300 && desk.heard.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(desk.heard, ['hello from the phone'], reason: 'kept by ${[for (final r in [w.ewr, w.yto, w.box]) '${r.url}: ${r.hub.heldFor(phone.id)}'].join(', ')} (${d.handed})');
    await phone.stop();
    await desk.stop();
  });
}
