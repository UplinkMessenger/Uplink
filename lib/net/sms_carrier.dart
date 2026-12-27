import 'dart:async';
import 'package:uplink_core/uplink_core.dart' as rust;

import 'package:flutter/foundation.dart';

import 'package:uplink_routes/carrier.dart';

/// What a phone does for the SMS route: sends bytes to a number as a data text, and says what data texts came
/// (android/.../NetSms.kt). A computer has none.
abstract class SmsBridge {
  /// Whether data texts can be sent and heard now: a SIM, and Android's leave to send and receive SMS.
  Future<bool> available();

  /// Sends [bytes] to [address] as one data text; and the data texts that come, with the number each came from.
  Future<void> send(String address, Uint8List bytes);
  Stream<({String address, Uint8List bytes})> get incoming;
}

/// The route through the phone network itself: packets as data texts, which no texting app shows.
///
/// It needs no internet and reaches a phone whose app is closed, which no other route does. It is also the only
/// one that can cost the person money, is slow, and holds 133 bytes a text: so it carries only what is allowed to
/// go by a metered route (Switchboard.send's `metered`): a call ringing, a first greeting, a short message when
/// nothing else reaches. A packet too long for one text crosses in up to six.
class SmsCarrier implements Carrier {
  SmsCarrier(this.bridge);
  final SmsBridge bridge;

  /// What one data text holds: 140 bytes, less the seven that say which app it is for.
  static final _route = rust.smsTextRoute();
  static final perText = _route.maxPacket;
  static final _traits = CarrierTraits(
    maxPacket: perText,
    maxParts: _route.maxParts,
    metered: _route.metered,
    live: _route.live,
    wakes: _route.wakes,
    ackWait: Duration(milliseconds: _route.answerWithin),
    named: _route.named,
  );

  @override
  String get id => _route.id;
  @override
  String get name => 'SMS';
  @override
  String get about =>
      'As data texts over the phone network. Needs no internet and reaches a phone whose app is closed. Each one counts as a text on your plan, so only small things that matter go this way.';
  @override
  CarrierTraits get traits => _traits;
  @override
  final ValueNotifier<CarrierState> state = ValueNotifier(CarrierState.off);
  @override
  String? problem;

  final _arrived = StreamController<Arrived>.broadcast();
  StreamSubscription<({String address, Uint8List bytes})>? _sub;
  @override
  Stream<Arrived> get arrived => _arrived.stream;

  @override
  Future<void> start() async {
    _sub ??= bridge.incoming.listen((m) => _arrived.add(Arrived(id, m.bytes, address: m.address)));
    await look();
  }

  /// Asks the phone again whether texts can be sent: after the person gives or takes away its leave.
  Future<void> look() async {
    bool ok;
    try {
      ok = await bridge.available();
    } catch (_) {
      ok = false;
    }
    problem = ok ? null : 'This phone cannot send data texts now: no SIM, or SMS is not allowed for this app';
    state.value = ok ? CarrierState.up : CarrierState.down;
  }

  @override
  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    state.value = CarrierState.off;
  }

  /// Whether [address] is a phone number a data text can go to: digits, seven at least, with only the marks numbers are
  /// written with. Never a username (`@maya`), a group's or a member's stand-in, or a sender's name: Android takes a data
  /// text for "@maya" and fails it without a word, so it read as passed on (found in review, 2026-11-23).
  static bool isNumber(String? address) => rust.isSmsNumber(address ?? '');

  @override
  bool reaches(Peer peer) => rust.smsTextReaches(state.value == CarrierState.up, peer.address);

  @override
  Future<Handed> send(Peer peer, Uint8List packet) async {
    final to = peer.address;
    switch (rust.smsPacketProblem(to, packet.length)) {
      case rust.SmsPacketProblem.noNumber:
        throw CarrierError('no number is known for them');
      case rust.SmsPacketProblem.tooLong:
        throw CarrierError('too long for a text');
      case null:
        break;
    }
    try {
      await bridge.send(to!, packet);
    } catch (e) {
      throw CarrierError('the text could not be sent: $e');
    }
    return Handed.passed;
  }
}
