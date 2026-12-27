import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;

import '../net/hub_link.dart';
import '../net/p2p/node.dart';
import '../net/p2p/p2p.dart';
import 'address.dart';

final _timings = core.hostingTimings();
final _dialTimeout = Duration(milliseconds: _timings.dial);
final _hopTimeout = Duration(milliseconds: _timings.hop);
final _writeTimeout = Duration(milliseconds: _timings.write);

/// A hub connection over the direct network (docs/network/open-network.md, section 5): to a relay hosted from someone's app,
/// reached from anywhere by the node id of the device it runs on, on channel 1 ([P2pChannel.hub]), with no port opened
/// and no certificate. Both ends need Direct on. What it carries is what a hub's WebSocket carries, each message one
/// frame of the stream, said as which kind it is ([DirectFrames]); nothing here is the relay's, so a phone, a computer
/// and an iPhone can all join one this way.

/// What a hub's messages are on a stream, which carries bytes alone: a text (the hub's JSON) is `[0]` then its UTF-8, a
/// packet `[1]` then its bytes. The host's end (lib/relay_host/relay_host_io.dart) reads and writes the same.
abstract final class DirectFrames {
  /// The longest message carried: a frame is at most [P2pNode.maxFrame] bytes, one of them the kind.
  static const most = P2pNode.maxFrame - 1;

  /// [message] (a String or a `List<int>`) as a frame.
  static Uint8List encode(Object message) => _encode(message, null)!;

  /// For a node stream, keep the header in its frame budget.
  static Uint8List? outbound(Object message) => _encode(message, P2pNode.maxFrame);

  static Uint8List? _encode(Object message, int? limit) {
    final body = message is String ? utf8.encode(message) : message as List<int>;
    final tag = core.hostingOutbound(text: message is String, body: body.length, limit: limit);
    if (tag == null) return null;
    return Uint8List(body.length + 1)
      ..[0] = tag
      ..setRange(1, body.length + 1, body);
  }

  /// What [frame] carries: a String or a Uint8List; null where it is neither kind, or its text is not UTF-8.
  static core.HostFrame kind(Uint8List frame, {bool hello = false}) =>
      core.hostingFrame(tag: frame.firstOrNull, length: frame.length, hello: hello);

  static Object? decode(Uint8List frame, {core.HostFrame? asKind}) {
    switch (asKind ?? kind(frame)) {
      case core.HostFrame.binary: return Uint8List.sublistView(frame, 1);
      case core.HostFrame.text:
        try {
          return utf8.decode(Uint8List.sublistView(frame, 1));
        } on FormatException {
          return null;
        }
      case core.HostFrame.invalid:
      case core.HostFrame.tooBig: return null;
    }
  }
}

/// Why a hosted relay could not be dialled over Direct, in words to show (Settings › Routes says them after "Couldn't
/// connect").
class DirectDialError implements Exception {
  const DirectDialError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Dials the hosted relay at [address] over the direct network: this device's node brought up (a phone's kept up while
/// the connection lasts: [P2p.busy]), then a stream to the relay's device on channel 1, by the link helper this
/// device's relay named (both ends on one relay's helpers find each other through it) or, on one network, as it is.
/// Fails with a [DirectDialError] where this device has no direct route, Direct is off here, the address names no
/// device, or the device isn't reached within [timeout].
Future<HubLink> dialOverDirect(P2p? p2p, GhostRelayAddress address, {Duration? timeout}) async {
  final node = address.node;
  switch (core.hostingDirectDial(node: node != null, built: p2p != null, on: p2p?.on ?? false)) {
    case core.HostDial.missing: throw const DirectDialError("This relay's address names no device to reach it at over Direct.");
    case core.HostDial.unavailable: throw const DirectDialError("This device has no Direct route, which a relay hosted from someone's app is reached by.");
    case core.HostDial.disabled: throw const DirectDialError("Direct is switched off on this device: switch it on above to reach a relay hosted from someone's app.");
    case core.HostDial.open: break;
  }
  p2p!.busy(true);
  try {
    await p2p.up();
    final helper = core.hostingHint(p2p.helpers);
    final stream = await p2p.node.open(node!, P2pChannel.hub, hint: helper == null ? null : Whereabouts(helper: helper), timeout: timeout ?? _dialTimeout);
    return DirectHubLink(stream, onClose: () => p2p.busy(false));
  } catch (e) {
    p2p.busy(false);
    if (e is DirectDialError) rethrow;
    throw DirectDialError('Its device wasn\'t reached over Direct ($e). It may be off, or not hosting now.');
  }
}

/// A [HubLink] over a stream on channel 1: what the hub says comes out of [said] as it would from a WebSocket, and what
/// is said to it goes as frames, one after another, in order.
class DirectHubLink implements HubLink {
  DirectHubLink(this.stream, {void Function()? onClose}) : _onClose = onClose {
    _sub = stream.frames.listen((frame) {
      final m = DirectFrames.decode(frame);
      // A frame that is neither kind is not from a hub: the link ends.
      if (m == null) {
        unawaited(close());
        return;
      }
      _said.add(m);
    }, onDone: _done, onError: (Object _) => _done(), cancelOnError: true);
  }

  final P2pStream stream;
  final void Function()? _onClose;
  late final StreamSubscription<Uint8List> _sub;
  final _said = StreamController<Object>();
  Future<void> _last = Future.value();
  bool _closed = false;

  @override
  Stream<Object> get said => _said.stream;

  @override
  void say(Object message) {
    if (_closed) return;
    final frame = DirectFrames.outbound(message);
    if (frame == null) return;
    // One after another: each frame put once the one before it has been taken.
    _last = _last.then((_) => _closed ? null : stream.add(frame)).catchError((Object _) => close());
  }

  void _done() {
    if (!_said.isClosed) unawaited(_said.close());
    if (!_closed) {
      _closed = true;
      _onClose?.call();
    }
  }

  @override
  Future<void> close() async {
    if (!_closed) {
      _closed = true;
      _onClose?.call();
    }
    try {
      await stream.close();
    } catch (_) {}
    await _sub.cancel();
    // Not waited for: with nobody listening it would never be done.
    if (!_said.isClosed) unawaited(_said.close());
  }
}


class _Hopped extends DirectHubLink implements HoppedHubLink {
  _Hopped(super.stream, this.targetNode, {required super.onClose});
  @override
  final String targetNode;
}

Future<HubLink> dialCircleHop(P2p p2p, {required String via, required String room, required String relay, required String target}) async {
  if (!core.hostingCircleHop(on: p2p.on, helpersOnly: p2p.helpersOnly, via: via, target: target)) throw const DirectDialError('Circle route unavailable.');
  p2p.busy(true);
  P2pStream? stream;
  try {
    await p2p.up();
    final helper = core.hostingHint(p2p.helpers);
    stream = await p2p.node.open(via, P2pChannel.relays, hint: helper == null ? null : Whereabouts(helper: helper), timeout: _dialTimeout);
    await stream.add(core.hostingHop(room, relay)).timeout(_hopTimeout);
    return _Hopped(stream, target, onClose: () => p2p.busy(false));
  } catch (_) {
    p2p.busy(false);
    await stream?.close();
    rethrow;
  }
}

/// One hop, never recursive. Resolve the target from the host's own live
/// grants, never from a caller-provided network address.
class CircleBridge {
  CircleBridge(this.incoming);
  final P2pStream incoming;
  P2pStream? _out;
  Timer? _check;
  bool _closed = false;

  Future<void> close() async {
    _closed = true;
    _check?.cancel();
    await Future.wait([for (final stream in [incoming, ?_out]) stream.close().catchError((Object _) {})]);
  }

  Future<void> run(String? Function(String room, String relay) resolve, Future<P2pStream> Function(String node) dial) async {
    final source = StreamIterator(incoming.frames);
    StreamIterator<Uint8List>? back;
    Future<void> pipe(StreamIterator<Uint8List> from, P2pStream to) async {
      while (!_closed && await from.moveNext()) {
        await to.add(from.current).timeout(_writeTimeout);
      }
    }
    try {
      if (!await source.moveNext().timeout(_hopTimeout) || _closed) return;
      final hop = core.hostingIncoming(source.current);
      if (hop == null) return;
      final room = hop.room, relay = hop.relay;
      final from = incoming.nodeId;
      String? peer([String? connected]) => core.hostingBridgePeer(source: from, resolved: resolve(room, relay), connected: connected);
      final node = peer();
      if (node == null) return;
      final next = _out = await dial(node);
      if (_closed || peer(node) == null) return;
      _check = Timer.periodic(Duration(milliseconds: _timings.recheck), (_) {
        if (peer(node) == null) unawaited(close());
      });
      back = StreamIterator(next.frames);
      await Future.any([pipe(source, next), pipe(back, incoming)]);
    } catch (_) {
      // Malformed, revoked, timed out or disconnected. Close both legs.
    } finally {
      await close();
      await source.cancel();
      await back?.cancel();
    }
  }
}
