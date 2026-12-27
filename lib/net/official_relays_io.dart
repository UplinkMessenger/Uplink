/// Asking the official relays how they stand, off the web (official_relays.dart). On an isolate of its own, so the
/// time is the network's and not the app's busy main isolate's: one connection to each, `/mesh`
/// asked once on each. Keep the current route and two finalists open for three more samples.
///
/// One isolate for a round, all the relays asked in it at once (they were an isolate each: sixty a minute), and each
/// over a socket this code holds itself, with no HttpClient between. dart:io's HttpClient, and SecureSocket.connect
/// under it, cannot close a connection whose TLS handshake is not done when the time is up: the socket is out of
/// anyone's reach and stays open for good. A relay slow to answer, a network that changed, a laptop woken or a
/// machine too busy to run the handshake each left one, and Matt's Mac held 176 of them an hour and a half after the
/// app started (docs/reports/performance-audit-2.md, 2026-12-11). Here the TCP socket is kept in hand and closed whatever
/// became of the TLS over it.
///
/// Not while the app hides this device's address ([Tunnel.on], Tor or a hop): an isolate aside (runAside) has none of
/// the main one's [HttpOverrides], so it would go straight out and show every relay this address. Then each is asked
/// here, through the tunnel as everything else is, and the time is the tunnel's way there (seconds through Tor),
/// which is the truth of how far each relay is from the app.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:uplink_core/uplink_core.dart';
import 'package:uplink_crypto/aside.dart';
import 'official_relays.dart' show RelayAnswer;
import 'tunnel/tunnel.dart' show Tunnel;

/// Asks them all, over connections of an isolate's own. The places in [urls] of those worth more samples are chosen there,
/// by how far each is with its way on to the first of Uplink's relays: the one in use and the two nearest.
Future<List<RelayAnswer?>> _direct(List<Uri> urls, SendPort port, int current) => runAside(() async {
  final sampling = relaySampling(urls.length, false);
  final chosen = Completer<List<int>>();
  final votes = <RelayVote>[];
  void choose({bool expired = false}) {
    if (chosen.isCompleted) return;
    final picks = relayChoicesDue(count: urls.length, current: current, votes: votes, expired: expired);
    if (picks != null) chosen.complete(picks);
  }

  // The isolate has its own socket clock. The core sets the deadline.
  final timer = Timer(Duration(milliseconds: sampling.chooseAfter), () => choose(expired: true));
  return Future.wait(urls.indexed.map((entry) async {
    final (i, url) = entry;
    final answer = await askMeshDirect(url, samples: sampling.count, refine: !sampling.refine ? null : (ms, mesh) async {
      votes.add((index: i, cost: relayProbeCost(url: url.toString(), ms: ms, mesh: mesh)));
      choose();
      return (await chosen.future).contains(i);
    });
    votes.add((index: i, cost: null));
    choose();
    port.send((i, answer));
    return answer;
  })).whenComplete(timer.cancel);
});

/// Asks relays at [urls] in parallel, the one at the place [current] being the one in use; [onAnswer] is given what each
/// said, null for one that did not answer, as it comes.
Future<void> askRelays(List<Uri> urls, {required int current, required void Function(int, RelayAnswer?) onAnswer}) async {
  if (Tunnel.instance.on) {
    final sampling = relaySampling(urls.length, true);
    await Future.wait(urls.indexed.map((entry) async => onAnswer(entry.$1, await _askThroughTunnel(entry.$2, sampling.count))));
    return;
  }
  final port = ReceivePort(), waiting = {for (var i = 0; i < urls.length; i++) i};
  void take(int i, RelayAnswer? answer) {
    if (waiting.remove(i)) onAnswer(i, answer);
  }

  port.listen((said) {
    final (i, answer) = said as (int, RelayAnswer?);
    take(i, answer);
  });
  try {
    for (final (i, answer) in (await _direct(urls, port.sendPort, current)).indexed) {
      take(i, answer);
    }
  } finally {
    port.close();
  }
}

/// The socket owns the reply bodies. Rust chooses each read and which timing and body to keep.
Future<RelayAnswer?> _sample(
  Future<(int, int, String)> Function() read,
  int count, [
  Future<bool> Function(int, String)? refine,
]) async {
  final replies = <RelaySample>[], bodies = <String>[];
  bool? chosen;
  var broken = false;
  while (true) {
    final next = relaySampleNext(samples: replies, count: count, refine: refine != null, chosen: chosen, broken: broken);
    switch (next.action) {
      case RelaySampleAction.read:
        try {
          final (ms, status, body) = await read();
          replies.add((ms: ms, status: status));
          bodies.add(body);
        } catch (_) {
          broken = true;
        }
      case RelaySampleAction.refine:
        chosen = await refine!(next.ms, bodies[next.body!]);
      case RelaySampleAction.finish:
        return next.body == null ? null : (ms: next.ms, mesh: bodies[next.body!]);
    }
  }
}

final _limits = meshLimits();

/// `/mesh` at [url] asked four times over one connection held here: the least time to an answer's first line, and the
/// last answer that was a 200. Null where it could not be reached, or said nothing that is HTTP, in time. The socket
/// is closed before this returns, whatever happened.
@visibleForTesting
Future<RelayAnswer?> askMeshDirect(Uri url, {int? samples, Future<bool> Function(int ms, String body)? refine, Duration? connectWithin, Duration? allWithin}) async {
  final target = meshGet(scheme: url.scheme, host: url.host, port: url.hasPort ? url.port : null, path: url.path, query: url.hasQuery ? url.query : null);
  final connect = connectWithin ?? Duration(milliseconds: _limits.connect);
  RawSocket? tcp;
  _Wire? wire;
  try {
    final sock = tcp = await RawSocket.connect(url.host, target.port, timeout: connect);
    final over = target.secure ? await RawSecureSocket.secure(sock, host: url.host).timeout(connect) : sock;
    final w = wire = _Wire(over);
    return await _sample(() => w.get(target.request), samples ?? relaySampling(1, false).count, refine).timeout(allWithin ?? Duration(milliseconds: _limits.all));
  } catch (_) {
    return null;
  } finally {
    wire?.close();
    // The TCP socket itself, last and always: the one thing that lets go of a handshake nobody is waiting for.
    try {
      tcp?.shutdown(SocketDirection.both);
    } catch (_) {}
    try {
      await tcp?.close();
    } catch (_) {}
  }
}

/// HTTP/1.1 GETs over a raw socket, one after another on the one connection: as much of HTTP as a relay's `/mesh`
/// (and the web server in front of it) speaks.
class _Wire {
  _Wire(this._socket) {
    _sub = _socket.listen(_on, onError: (Object e) => _end(), onDone: _end, cancelOnError: true);
  }

  final RawSocket _socket;
  late final StreamSubscription<RawSocketEvent> _sub;
  final List<int> _held = [];
  List<int> _unsent = const [];
  bool _ended = false;
  Completer<void>? _waiting;

  void _on(RawSocketEvent e) {
    if (e == RawSocketEvent.read) {
      final got = _socket.read();
      if (got == null || got.isEmpty) return;
      _held.addAll(got);
      if (_held.length > _limits.most) return _end();
      _wake();
    } else if (e == RawSocketEvent.write) {
      _send();
    } else {
      _end();
    }
  }

  void _end() {
    _ended = true;
    _wake();
  }

  void _wake() {
    final w = _waiting;
    _waiting = null;
    w?.complete();
  }

  void _send() {
    if (_unsent.isEmpty) return;
    final n = _socket.write(_unsent);
    _unsent = n >= _unsent.length ? const [] : _unsent.sublist(n);
    if (_unsent.isNotEmpty) _socket.writeEventsEnabled = true;
  }

  /// Until more has come; thrown out of where the connection ended first.
  Future<void> _more() {
    if (_ended) throw const SocketException('the relay closed the connection');
    return (_waiting ??= Completer<void>()).future;
  }

  /// The socket keeps unread bytes, including the start of the next reply.
  Future<(int, int, String)> get(Uint8List request) async {
    _unsent = request;
    final watch = Stopwatch()..start();
    _send();
    final body = BytesBuilder(copy: false);
    MeshState? state;
    int? took;
    while (true) {
      final read = meshRead(state: state, bytes: Uint8List.fromList(_held), ended: _ended);
      if (read == null) throw const FormatException('invalid relay response');
      state = read.next;
      if (state.status != null) took ??= watch.elapsedMilliseconds;
      _held.removeRange(0, read.used);
      body.add(read.body);
      if (state.part == .done) {
        if (state.close) _ended = true;
        return (took!, state.status!, utf8.decode(body.takeBytes(), allowMalformed: true));
      }
      await _more();
    }
  }

  void close() {
    _ended = true;
    unawaited(_sub.cancel().catchError((Object _) {}));
    try {
      _socket.shutdown(SocketDirection.both);
    } catch (_) {}
    unawaited(_socket.close().then<void>((_) {}, onError: (Object _) {}));
  }
}

/// The same asking through the tunnel, by the HttpClient the app's overrides make (the tunnel's own connection, to the
/// proxy on this device).
Future<RelayAnswer?> _askThroughTunnel(Uri url, int samples) async {
  final client = HttpClient()
    ..connectionTimeout = Duration(milliseconds: _limits.connect)
    ..idleTimeout = Duration(milliseconds: _limits.idle)
    ..maxConnectionsPerHost = _limits.connections
    ..userAgent = _limits.agent;
  try {
    Future<(int, int, String)> get() async {
      final req = await client.getUrl(url);
      final watch = Stopwatch()..start();
      final res = await req.close();
      final took = watch.elapsedMilliseconds;
      final body = await res.transform(utf8.decoder).join();
      return (took, res.statusCode, body);
    }

    return await _sample(get, samples);
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}
