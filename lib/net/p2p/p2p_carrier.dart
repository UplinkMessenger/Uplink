import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:uplink_routes/carrier.dart';
import 'package:uplink_core/uplink_core.dart' as rust;
import '../hub_carrier.dart' show HubCarrier;
import '../switchboard.dart';
import 'node.dart';
import 'p2p.dart';

/// What the Routes page sees of the core's direct route.
class P2pCarrier implements Carrier, LiveLinks, CoreCarrier, DirectPaths {
  P2pCarrier(this.p2p);
  final DirectNode p2p;
  static const maxPacket = HubCarrier.maxPacket;
  static const routeId = 'p2p', label = 'Direct';

  /// What switching Direct on means, said on its row before it is on (Matt's brief, 2026-11-23): who is told where this
  /// device is, who learns its network address, and what a link helper sees.
  static const aboutWords =
      'Straight between your devices and your friends\', for when the relay server can\'t carry something. Their devices learn this device\'s network address, and nobody else is told it. A link helper sees which devices link and how much they send, never who they are or what is said.';

  @override
  String get id => routeId;
  @override
  String get name => label;
  @override
  String get about => aboutWords;
  @override
  CarrierTraits get traits => CarrierTraits(
    maxPacket: maxPacket,
    ackWait: Duration(milliseconds: rust.directRules().ackMs),
  );
  @override
  final ValueNotifier<CarrierState> state = ValueNotifier(CarrierState.off);
  @override
  String? problem;

  @override
  Stream<Arrived> get arrived => const Stream.empty();
  bool _wanted = false;
  @override
  Future<void> start() async {
    _wanted = true;
    p2p.setOn(true);
    restate();
  }

  @override
  Future<void> stop() async {
    _wanted = false;
    p2p.setOn(false);
    restate();
  }

  void restate() {
    final next = CarrierState.values.byName(rust.directStatus(wanted: _wanted, loaded: p2p.loaded, failed: p2p.failed).name);
    problem = next == CarrierState.down ? p2p.problem : null;
    state.value = next;
  }

  @override
  bool reaches(Peer peer) => _wanted && p2p.reaches(peer.id);
  bool _linked(String? id) => rust.directLinked(
    accounts: [for (final link in p2p.links) link.account],
    me: p2p.me,
    peer: id,
  );
  @override
  bool linked(Peer peer) => _linked(peer.id);
  @override
  bool get linkedToSomeone => _linked(null);
  int get lines => p2p.streams.length;
  @override
  List<({String account, String nodeId, P2pPathKind kind})> get links => [
    for (final it in p2p.links) (account: it.account, nodeId: it.node, kind: p2p.node.pathTo(it.node)?.kind ?? P2pPathKind.none),
  ];
  static int _next = 0;
  final _waiting = <int, Completer<bool>>{};
  void sent(int number, bool passed) => _waiting.remove(number)?.complete(passed);
  void finish() {
    for (final n in _waiting.keys.toList()) {
      sent(n, false);
    }
  }

  Future<Handed> _send(Peer peer, Uint8List packet, rust.RouteBy by, int line) async {
    final n = ++_next;
    final done = _waiting[n] = Completer<bool>();
    try {
      await p2p.core.directPacket(number: n, to: peer.id, packet: packet, by: by, line: line);
      if (!await done.future) throw CarrierError('no device reached');
      return Handed.passed;
    } finally {
      _waiting.remove(n);
    }
  }

  @override
  Future<Handed> send(Peer peer, Uint8List packet) => _send(peer, packet, rust.RouteBy.any, 0);
  @override
  Future<Handed> sendLinked(Peer peer, Uint8List packet) => _send(peer, packet, rust.RouteBy.linked, 0);
  @override
  Future<Handed> sendOn(Peer peer, Object? line, Uint8List packet) => _send(peer, packet, rust.RouteBy.line, line is int ? line : 0);
}
