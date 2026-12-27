import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/net/switchboard.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:uplink_routes/carrier.dart';

void main() {
  test('calls arriving while spaces open are heard in order after the saved spaces', () async {
    final spaces = Completer<void>();
    final listeners = <void Function(Received)>[];
    final heard = <Received>[];
    final starting = Voice.listenForCalls(spaces.future, listeners.add, heard.add);
    final peer = Peer(id: 'bbbb1111bbbb1111bbbb1111bbbb1111');
    Received packet(String id, String tag, {String kind = 'voice'}) =>
        Received(peer, Envelope(id: id, kind: kind, at: 1, body: {'t': tag, 'i': 'c1'}), 'hub');
    void deliver(Received packet) {
      for (final receive in listeners.toList()) {
        receive(packet);
      }
    }

    final ring = packet('0000000000000001', 'call');
    final cancel = packet('0000000000000002', 'cancel');
    final unrelated = packet('0000000000000003', 'call', kind: 'text');
    deliver(ring);
    deliver(unrelated);
    deliver(cancel);
    await Future<void>.value();
    expect(heard, isEmpty);

    spaces.complete();
    // Let all listeners of the same future resume, regardless of which subscribed first.
    await Future<void>.value();
    await starting;
    expect(heard, [ring, cancel]);
    expect(listeners, hasLength(1));
    final answered = packet('0000000000000004', 'answered');
    deliver(unrelated);
    deliver(answered);
    expect(heard, [ring, cancel, answered]);
  });
}
