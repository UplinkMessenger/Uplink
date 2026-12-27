/// The app's end of a hop (services/relay/lib/hop.dart): a SOCKS5 proxy on this device's loopback that carries each connection
/// the app makes to its relay on through another relay, the hop, as a WebSocket to the hop's `/hop?to=<relay>`. The
/// app's TLS to its relay goes inside, so the hop sees only that this device reached that relay, and the relay sees
/// the hop's address in place of this device's.
///
/// A SOCKS5 proxy, though nothing but this app speaks to it, so that a hop and Tor are one way out for the app
/// (tunnel.dart, socks.dart): HttpClient wants a socket it can speak TLS on, and a WebSocket isn't one.
library;

import 'dart:async';
import 'dart:io';

import 'package:uplink_core/uplink_core.dart' as rust;

import '../socket_within.dart';
import 'socks.dart';

/// Opens the WebSocket to the hop for a connection to [to]: dart:io's, never through the tunnel itself.
typedef HopDial = Future<WebSocket> Function(Uri hop);

class HopBridge {
  HopBridge._(this.hop, this._server, this._dial, this._dialTimeout);

  /// The hop's own address: `relay.example`, or `relay.example:8443`; and `ws` in place of `wss` for one on this
  /// machine under a test ([plain]).
  final String hop;
  static final _timing = rust.tunnelTiming();
  final ServerSocket _server;
  final HopDial _dial;
  final Duration _dialTimeout;
  final Set<Socket> _open = {};
  final Completer<void> _closing = Completer<void>();
  bool _closed = false;

  /// Whether the hop is reached without TLS: only a test's, on this machine.
  bool plain = false;

  /// Two hops (docs/network/circle-relays.md, section 8): the hop carries the connection on through a relay someone shares
  /// with everyone on Uplink, and that one on to the relay, so the hop knows this device's address and the relay it is
  /// going to only as far as the next relay; neither the shared relay nor the relay sees this device's address. The hop
  /// refuses where it has no second to give (`hops=2`, services/relay/lib/hop.dart), never quietly making it one.
  bool twoHops = false;

  /// The SOCKS5 proxy's port on loopback.
  int get port => _server.port;

  /// What went wrong last, in words: for Settings to say why the relay can't be reached. Null again once a connection
  /// goes through.
  String? get problem => _problem;
  String? _problem;
  set problem(String? p) {
    if (p == _problem) return;
    _problem = p;
    onProblem?.call();
  }

  /// Told when [problem] changes (the tunnel, so what shows it follows).
  void Function()? onProblem;

  /// How many connections it carries now.
  int get carrying => _open.length;

  /// Opens the proxy for [hop]. [dial] opens a WebSocket (a test's own, or [directDial]).
  static Future<HopBridge> open(String hop, {required HopDial dial, bool plain = false, Duration? dialTimeout}) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final bridge = HopBridge._(hop, server, dial, dialTimeout ?? Duration(milliseconds: _timing.direct))..plain = plain;
    server.listen(bridge._took, onError: (_) {});
    return bridge;
  }

  /// Where the WebSocket for a connection to [host] goes.
  Uri hopFor(String host) => Uri.parse(rust.hopSocket(hop: hop, plain: plain, two: twoHops, host: host));

  Future<void> _took(Socket app) async {
    if (!rust.hopAccept(_closed, _open.length)) return app.destroy();
    _open.add(app);
    final bytes = SocketBytes(app);
    WebSocket? ws;
    try {
      final ask = await readSocksAsk(app, bytes.take).timeout(Duration(milliseconds: _timing.handshake));
      final reply = rust.hopPortReply(ask.port);
      if (reply != 0) {
        socksAnswer(app, reply);
        return await _end(app, null);
      }
      var appGone = false;
      bytes.subscription
        ..onError((Object _) => appGone = true)
        ..onDone(() => appGone = true);
      try {
        ws = await socketWithin(_dial(hopFor(ask.host)), _dialTimeout, givenUp: _closing.future, late: 'hop dial timed out');
      } catch (e) {
        if (_closed || appGone) return await _end(app, null);
        final no = rust.hopRefusal(
          websocket: e is WebSocketException,
          status: e is WebSocketException ? e.httpStatusCode : null,
          timeout: e is TimeoutException,
        );
        problem = switch (no.failure) {
          rust.HopFailure.forbidden => "That relay doesn't carry hops to yours.",
          rust.HopFailure.refused => "That relay didn't take the hop.",
          rust.HopFailure.timedOut => "That relay didn't answer in time.",
          rust.HopFailure.unreached => "That relay couldn't be reached.",
        };
        socksAnswer(app, no.code);
        return await _end(app, null);
      }
      if (ws == null || _closed || appGone) return await _end(app, ws);
      problem = null;
      socksAnswer(app, reply);
    } catch (_) {
      return _end(app, ws);
    }
    await _carry(app, bytes, ws);
  }

  /// Carries bytes between [app] and [ws] until either ends.
  Future<void> _carry(Socket app, SocketBytes bytes, WebSocket ws) async {
    final done = Completer<void>();
    final toHop = StreamController<List<int>>();
    void finish() {
      if (done.isCompleted) return;
      done.complete();
      unawaited(toHop.close());
    }

    final early = bytes.rest;
    if (early.isNotEmpty) toHop.add(early);
    bytes.subscription
      ..onData((b) {
        if (!toHop.isClosed) toHop.add(b);
      })
      ..onError((Object _) => finish())
      ..onDone(finish);
    final sending = ws.addStream(toHop.stream).catchError((_) {});
    ws.listen(
      (m) {
        if (m is List<int>) app.add(m);
      },
      onDone: finish,
      onError: (_) => finish(),
      cancelOnError: true,
    );
    await done.future;
    await sending.timeout(Duration(milliseconds: _timing.drain), onTimeout: () {});
    await _end(app, ws);
  }

  Future<void> _end(Socket app, WebSocket? ws) async {
    _open.remove(app);
    app.destroy();
    await ws?.close().catchError((_) {});
  }

  /// Stops the proxy and every connection through it.
  Future<void> close() async {
    _closed = true;
    if (!_closing.isCompleted) _closing.complete();
    await _server.close();
    for (final s in _open.toList()) {
      s.destroy();
    }
    _open.clear();
  }
}
