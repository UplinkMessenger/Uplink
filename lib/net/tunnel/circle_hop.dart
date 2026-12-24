/// Reaching a circle relay without anyone seeing an address (docs/CIRCLE_RELAYS.md, section 4). A member's app never
/// connects straight to a circle relay kept by someone else: it goes through a hop, which carries its bytes on to the
/// circle relay over the link that
/// relay keeps (services/relay/lib/hop.dart, `/hop?relay=<name>`; services/relay/lib/hop_link.dart). The hop sees this device's address
/// and which relay it went to, never what it says or which circle; the circle relay sees the hop.
///
/// - **Which hop** ([CircleHop.pick]): one of the circle's other relays at random, where it can be dialled; an official
///   relay where the circle has fewer than two, or none of the others can be.
/// - **Tor.** Where Tor is on (tunnel.dart), the connection goes through Tor in place of a member's hop, to an official
///   relay's `/hop`: the circle relay still sees the official relay, and the official relay a Tor exit.
/// - **How the app uses it** ([CircleHopBridge]): a port on this device's loopback whose every connection is carried
///   to the circle relay's hub. The routes dial `ws://127.0.0.1:<port>/hub` as they would any hub.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'tunnel.dart';

/// One of a circle's relays, as its live grant names it (`Circles.relaysOf(circle)`, stage 2): the relay's name
/// (services/relay/lib/federation.dart) and where it can be dialled as a hop, where it can (a host, with its port where not 443).
class CircleRelayWay {
  const CircleRelayWay({required this.name, this.address});

  /// The relay's name: 32 hex digits.
  final String name;

  /// How it is reached as its grant's `addr` says: `ghost-relay://<name>?via=<official relay>` (no Direct node: members
  /// reach it only through hops), or a hub's address (`wss://host/hub`) for one with an address of its own; null for
  /// none. A grant's `direct` is stage 5's fallback's alone, never a hop's.
  final String? address;

  /// The official relay it stays linked to, by host, from its address's `via`: where a hop to it surely reaches it.
  String? get via {
    final a = address;
    if (a == null) return null;
    final u = Uri.tryParse(a);
    final v = u == null || u.scheme != 'ghost-relay' ? null : u.queryParameters['via'];
    final h = v == null ? null : Uri.tryParse(v);
    if (h == null || h.host.isEmpty) return null;
    return h.hasPort && h.port != 443 ? '${h.host}:${h.port}' : h.host;
  }

  /// The host to dial it at as a hop: only for an address on the internet a WebSocket can reach.
  String? get hopHost {
    final a = address;
    if (a == null) return null;
    final u = Uri.tryParse(a);
    if (u == null || u.host.isEmpty || !const {'https', 'wss'}.contains(u.scheme)) return null;
    return u.hasPort && u.port != 443 ? '${u.host}:${u.port}' : u.host;
  }
}

class CircleHop {
  /// The relays of a circle, from its live grants. Wired to `Circles.relaysOf` once stage 2's circle relay list is in;
  /// none until then.
  static List<CircleRelayWay> Function(Object circle) relaysOf = (_) => const [];

  /// The hop's WebSocket for reaching the circle relay named [target], among [relays] (the circle's, from [relaysOf]):
  /// one of the others at random that can be dialled, or an official relay where the circle has fewer than two, none of
  /// the others can be dialled, or [tor] is on: the one [target] stays linked to (its address's `via`), else
  /// [official].
  static Uri pick({required String target, required List<CircleRelayWay> relays, required String official, bool tor = false, Random? random}) {
    String host = relays.where((r) => r.name == target).firstOrNull?.via ?? official;
    if (!tor && relays.length >= 2) {
      final others = [for (final r in relays) if (r.name != target && r.hopHost != null) r.hopHost!];
      if (others.isNotEmpty) host = others[(random ?? Random.secure()).nextInt(others.length)];
    }
    return Uri.parse('wss://$host/hop').replace(queryParameters: {'relay': target});
  }
}

/// Opens the WebSocket to a hop.
typedef CircleHopDial = Future<WebSocket> Function(Uri hop);

/// A port on loopback whose connections are carried to one circle relay's hub through [hop] ([CircleHop.pick]).
class CircleHopBridge {
  CircleHopBridge._(this.hop, this._server, this._dial, this._dialTimeout);

  final Uri hop;
  final ServerSocket _server;
  final CircleHopDial _dial;
  final Duration _dialTimeout;
  final Set<Socket> _open = {};
  final Completer<void> _closing = Completer<void>();
  bool _closed = false;

  /// The circle relay's hub, as the routes dial it.
  Uri get hub => Uri.parse('ws://127.0.0.1:${_server.port}/hub');

  /// How many connections it carries now.
  int get carrying => _open.length;

  /// Opens it. [dial] is a test's; without it the hop is dialled through Tor where Tor is on (so Tor carries it, as
  /// every connection the app makes), else straight ([Tunnel.directDial]), never through a hop of the tunnel's.
  static Future<CircleHopBridge> open(Uri hop, {CircleHopDial? dial, Duration dialTimeout = const Duration(seconds: 15)}) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final bridge = CircleHopBridge._(hop, server, dial ?? _dialFor, dialTimeout);
    server.listen(bridge._took, onError: (_) {});
    return bridge;
  }

  static Future<WebSocket> _dialFor(Uri hop) => Tunnel.instance.way == TunnelWay.tor
      ? WebSocket.connect('$hop', compression: CompressionOptions.compressionOff)
      : Tunnel.directDial(hop);

  Future<void> _took(Socket app) async {
    if (_closed || _open.length >= 64) return app.destroy();
    _open.add(app);
    WebSocket ws;
    try {
      ws = await _dialWithTimeout(hop);
    } catch (_) {
      _open.remove(app);
      app.destroy();
      return;
    }
    try {
      final done = Completer<void>();
      final toHop = StreamController<List<int>>();
      void finish() {
        if (!done.isCompleted) done.complete();
        if (!toHop.isClosed) unawaited(toHop.close());
      }

      app.listen((b) {
        if (!toHop.isClosed) toHop.add(b);
      }, onDone: finish, onError: (_) => finish(), cancelOnError: true);
      final sending = ws.addStream(toHop.stream).catchError((_) {});
      ws.listen((m) {
        if (m is List<int>) app.add(m);
      }, onDone: finish, onError: (_) => finish(), cancelOnError: true);
      await done.future;
      await sending.timeout(const Duration(seconds: 5), onTimeout: () {});
    } catch (_) {
      // Fall through to finally cleanup.
    } finally {
      _open.remove(app);
      app.destroy();
      await ws.close().catchError((Object _) {});
    }
  }

  /// Dials [uri] within [_dialTimeout]; if it times out or this bridge closes first, any late-completing WebSocket is
  /// closed and any late error is swallowed.
  Future<WebSocket> _dialWithTimeout(Uri uri) async {
    final connecting = _dial(uri);
    final done = Completer<WebSocket?>();
    final timer = Timer(_dialTimeout, () {
      if (!done.isCompleted) done.completeError(TimeoutException('circle hop dial timed out', _dialTimeout));
    });
    unawaited(_closing.future.then((_) {
      if (!done.isCompleted) done.complete(null);
    }));
    unawaited(connecting.then<void>(
      (ws) {
        if (!done.isCompleted && !_closed) {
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
      final ws = await done.future;
      if (ws == null || _closed) {
        if (ws != null) _closeWs(ws);
        throw const SocketException('circle hop bridge closed');
      }
      return ws;
    } finally {
      timer.cancel();
    }
  }

  static void _closeWs(WebSocket ws) {
    try {
      unawaited(ws.close().catchError((Object _) {}));
    } catch (_) {}
  }

  /// Stops it and every connection through it.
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
