import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:meta/meta.dart' show visibleForTesting;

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
  bool joined = false;
  bool peer = false;
  bool closed = false;
  bool _connecting = false;
  bool _forgetting = false;
  bool _forgetSent = false;

  /// Why the relay would not have this connection, when it said.
  String? refused;

  /// Dials the relay and names the token. Never throws: a relay that is not there leaves this [closed].
  Future<void> connect({Duration timeout = const Duration(seconds: 8)}) async {
    if (closed || _connecting || _ws != null) return;
    _connecting = true;
    try {
      final connector = dial ?? (u) => WebSocket.connect(u, compression: CompressionOptions.compressionOff);
      final ws = await _dialWithTimeout(connector(url), timeout);
      if (ws == null || closed) {
        if (ws != null) _closeWs(ws);
        return;
      }
      _ws = ws;
      ws.add(jsonEncode({'auth': token, 'role': 'desk', if (temp) 'temp': true}));
      if (_forgetting) _sendForget();
      ws.listen(_onMessage, onDone: _ended, onError: (_) => _ended(), cancelOnError: true);
    } catch (_) {
      final ws = _ws;
      _ws = null;
      if (ws != null) _closeWs(ws);
      _ended();
    } finally {
      _connecting = false;
    }
  }

  /// Waits up to [timeout] for [connecting] while this socket stays open; if [timeout] elapses or [close] runs first,
  /// any late-completing WebSocket is closed and any late error is swallowed.
  Future<WebSocket?> _dialWithTimeout(Future<WebSocket> connecting, Duration timeout) async {
    final done = Completer<WebSocket?>();
    final timer = Timer(timeout, () {
      if (!done.isCompleted) done.completeError(TimeoutException('RelaySocket dial timed out', timeout));
    });
    unawaited(_done.future.then((_) {
      if (!done.isCompleted) done.complete(null);
    }));
    unawaited(connecting.then<void>(
      (ws) {
        if (!done.isCompleted && !closed) {
          done.complete(ws);
        } else {
          _closeWs(ws);
        }
      },
      onError: (Object e, StackTrace st) {
        if (!done.isCompleted) done.completeError(e, st);
      },
    ));
    try {
      return await done.future;
    } finally {
      timer.cancel();
    }
  }

  static void _closeWs(WebSocket ws) {
    try {
      unawaited(ws.close().catchError((Object _) {}));
    } catch (_) {}
  }

  /// Bytes are a frame from the phone, for the session. Words are the relay's own: its answer to the token, the
  /// phone coming or going, a frame that reached nobody.
  void _onMessage(dynamic data) {
    if (closed) return;
    if (_forgetting) {
      if (!_forgetSent) _sendForget();
      return;
    }
    if (data is List<int>) {
      _transport?._frames.add(data is Uint8List ? data : Uint8List.fromList(data));
      return;
    }
    Map? said;
    try {
      said = jsonDecode(data as String) as Map;
    } catch (_) {
      return;
    }
    if (said['ok'] == true) {
      joined = true;
      peer = said['peer'] == true;
    } else if (said['ok'] == false) {
      refused = '${said['err']}';
    } else if (said.containsKey('peer')) {
      peer = said['peer'] == true;
      // The phone left: the session that rode on this is over. Its next one starts when the phone is back.
      if (!peer) _transport?._end();
    } else if (said['dropped'] == true) {
      // A frame went nowhere: the phone is not there after all.
      peer = false;
      _transport?._end();
    }
    onChange?.call();
  }

  void _ended() {
    if (closed) return;
    closed = true;
    joined = false;
    peer = false;
    _transport?._end();
    if (!_done.isCompleted) _done.complete();
    if (!_forgetting) onChange?.call();
  }

  /// A session's view of this connection: the frames from now until the phone leaves or the session is closed.
  FrameTransport transport() {
    _transport?._end();
    return _transport = _RelayTransport(this);
  }

  void _sendForget() {
    if (_forgetSent || closed) return;
    final ws = _ws;
    if (ws == null) return;
    _forgetSent = true;
    try {
      ws.add(jsonEncode({'delete': true}));
    } catch (_) {}
  }

  /// Tells the relay to forget the channel: the pairing was removed. If the join is still in flight, the delete is
  /// sent as soon as the connection opens, right behind the auth hello.
  void forget() {
    if (closed) return;
    _forgetting = true;
    _sendForget();
  }

  /// Tells the relay to forget the channel—waiting for an in-flight join if needed—and closes this socket once the
  /// relay drops it (4410) or [timeout] elapses.
  Future<void> forgetAndClose({Duration timeout = const Duration(seconds: 2)}) async {
    if (closed) return;
    _forgetting = true;
    if (_ws != null) {
      _sendForget();
    } else if (!_connecting) {
      await close();
      return;
    }
    try {
      await _done.future.timeout(timeout, onTimeout: () {});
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
