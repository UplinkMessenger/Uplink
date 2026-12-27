import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:meta/meta.dart' show visibleForTesting;
import 'package:uplink_core/uplink_core.dart' as core;

import '../../net/socket_within.dart';
import 'session.dart';

/// The Mac's connection to the relay for one channel (services/relay/README.md says what is said to it). It is dialed out,
/// names its token and that it is the computer, and is then told when the phone is there. Frames for a session ride
/// on it: [transport] gives the session a view of it that ends when the phone leaves, while this stays connected for
/// the phone's return.
class RelaySocket {
  RelaySocket({required this.url, required this.token, this.temp = false, this.onChange});

  /// Hook for tests to control when the WebSocket handshake completes.
  @visibleForTesting
  static Future<WebSocket> Function(String url)? dial;

  /// The relay's address with the channel at its end.
  final String url;

  /// What shows the relay this side may use the channel: made from the pairing's key, or from the QR code's secret.
  final String token;

  /// A channel made for pairing: ten minutes, never written down by the relay.
  final bool temp;

  /// The phone came or went, or this connection opened or closed.
  final void Function()? onChange;

  WebSocket? _ws;

  /// The view the session now running has of this connection; null between sessions.
  _RelayTransport? _transport;

  final _done = Completer<void>();

  /// Completes once this connection has ended.
  Future<void> get done => _done.future;

  /// The relay took the token, and the phone is connected to the channel too.
  bool get joined => _flow.joined;
  bool get peer => _flow.peer;
  bool get closed => _flow.closed;
  core.PairRelayFlow _flow = core.pairRelayNew();

  core.PairRelayOp _step(core.PairRelaySignal signal, [String? message]) {
    final next = core.pairRelayStep(flow: _flow, signal: signal, message: message);
    _flow = next.flow;
    if (next.action == core.PairRelayOp.greet) _ws!.add(core.pairRelayGreeting(token, temp));
    if (next.delete case final delete?) {
      try {
        _ws!.add(delete);
      } catch (_) {}
    }
    if (next.end) _transport?._end();
    if (next.complete) _done.complete();
    if (next.notify) onChange?.call();
    return next.action;
  }

  /// Dials the relay and names the token. Never throws: a relay that is not there leaves this [closed].
  Future<void> connect({Duration? timeout}) async {
    if (_step(core.PairRelaySignal.dial) != core.PairRelayOp.dial) return;
    try {
      final connector = dial ?? (u) => WebSocket.connect(u, compression: CompressionOptions.compressionOff);
      final ws = await socketWithin(connector(url), timeout ?? Duration(milliseconds: pairTimers.hello), givenUp: _done.future, late: 'RelaySocket dial timed out');
      if (ws == null || closed) {
        if (ws != null) closeSocket(ws);
        return;
      }
      _ws = ws;
      _step(core.PairRelaySignal.connected);
      ws.listen(_onMessage, onDone: _ended, onError: (_) => _ended(), cancelOnError: true);
    } catch (_) {
      final ws = _ws;
      _ws = null;
      if (ws != null) closeSocket(ws);
      _ended();
    }
  }

  /// Bytes are a frame from the phone, for the session. Words are the relay's own: its answer to the token, the
  /// phone coming or going, a frame that reached nobody.
  void _onMessage(dynamic data) {
    if (data is String) {
      _step(core.PairRelaySignal.text, data);
    } else if (_flow.frames && data is List<int>) {
      _transport?._frames.add(data is Uint8List ? data : Uint8List.fromList(data));
    }
  }

  void _ended() => _step(core.PairRelaySignal.end);

  /// A session's view of this connection: the frames from now until the phone leaves or the session is closed.
  FrameTransport transport() {
    _transport?._end();
    return _transport = _RelayTransport(this);
  }

  /// Tells the relay to forget the channel: the pairing was removed. If the join is still in flight, the delete is
  /// sent as soon as the connection opens, right behind the auth hello. This socket closes once the relay drops it
  /// (4410) or [timeout] elapses.
  Future<void> forgetAndClose({Duration? timeout}) async {
    final action = _step(core.PairRelaySignal.forget);
    if (action == core.PairRelayOp.close) return close();
    if (action != core.PairRelayOp.wait) return;
    try {
      await _done.future.timeout(timeout ?? Duration(milliseconds: pairTimers.flush), onTimeout: () {});
    } finally {
      await close();
    }
  }

  Future<void> close() async {
    final ws = _ws;
    _ws = null;
    _ended();
    try {
      await ws?.close();
    } catch (_) {}
  }
}

/// One session's frames over a [RelaySocket]: the relay passes each WebSocket message on whole, so a frame needs
/// no length before it.
class _RelayTransport implements FrameTransport {
  _RelayTransport(this._socket);
  final RelaySocket _socket;
  final _frames = StreamController<Uint8List>();
  bool _over = false;

  @override
  String get via => 'relay';

  @override
  Stream<Uint8List> get frames => _frames.stream;

  @override
  void send(Uint8List frame) {
    if (_over) return;
    try {
      _socket._ws?.add(frame);
    } catch (_) {
      _end();
    }
  }

  void _end() {
    if (_over) return;
    _over = true;
    if (identical(_socket._transport, this)) _socket._transport = null;
    _frames.close();
  }

  /// Ends the session's view. The connection to the relay stays, for the next session.
  @override
  Future<void> close() async => _end();
}
