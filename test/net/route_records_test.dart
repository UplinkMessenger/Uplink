import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/net/official_relays.dart';
import 'package:ghost_messaging/net/relay_web.dart';
import 'package:ghost_messaging/net/switchboard.dart';
import 'package:uplink_routes/carrier.dart';

import 'net_test.dart' show FakeCarrier;

void main() {
  final before = jsonDecode(File('native/core/vectors/net_adapter_v1.json').readAsStringSync()) as Map;

  test('the HTTP route follows the same port and mount as the WebSocket hub', () {
    final endpoints = jsonDecode(File('native/core/vectors/net_http_v1.json').readAsStringSync()) as List;
    for (final row in endpoints) {
      expect(relayHttpAt(row[0] as String, '/peek', query: {'q': 'Hello world'})?.toString(), row[5]);
    }
  });

  test('a named route is requested explicitly, meter permission still applies, and order stays stable', () async {
    final board = Switchboard(
      me: 'me',
      peers: Net.instance,
      carriers: [
        FakeCarrier('other'),
        FakeCarrier('sms', traits: const CarrierTraits(maxPacket: 100, metered: true)),
        FakeCarrier('named', traits: const CarrierTraits(maxPacket: 100, named: true)),
        FakeCarrier('down', up: false),
        FakeCarrier('hub'),
        FakeCarrier('lan'),
      ],
    );
    addTearDown(board.dispose);
    expect([Switchboard.mostWaiting, Switchboard.mostUsed, Switchboard.smallRoute], before['limits']);
    for (final row in before['routes'] as List) {
      if (row[0] == true) board.off.add('hub');
      final only = (row[2] as List?)?.cast<String>().toSet();
      final routes = board.routes(Peer(id: 'peer'), metered: row[1] as bool, only: only);
      expect(routes.map((c) => c.id), row[3]);
    }
  });

  test('the official relays still use the same home and every other relay keeps its own files', () {
    for (final row in before['mesh']['hubs'] as List) {
      final hub = row[0] as String;
      expect(sharedHubFor(hub), row[1]);
      expect(soulsKeptElsewhere(hub), row[2]);
    }
  });
}
