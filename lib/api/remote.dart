/// The API from anywhere, through the relay server (services/relay/lib/relay.dart), while Settings › API has it on. The phone
/// holds a channel on the relay, named by the connection string's secret (lib/api/seal.dart), as the "phone" end; a
/// client (tool/ghost-api.mjs --remote) dials the same channel as the other end with the same secret. Each request is
/// a binary frame sealed with the secret's key: `{"method", "params", "id"}`; each answer comes back the same way. The
/// relay passes frames while both ends are there, keeps none, and cannot open them.
///
/// The app must be running for it to answer (on Android it is kept while Signal or Telegram is signed in; otherwise
/// while it is open or recently was).
library;

import 'dart:async';
import 'package:uplink_core/uplink_core.dart' as core;
import '../app_core.dart';
import 'server.dart';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../app_state.dart';
import '../net/net.dart';
import '../net/socket_within.dart';
import 'api.dart';
import 'seal.dart';

/// The phone's end of the link: one connection to the relay, kept up and made again while the choice is on.
class ApiRemote {
  ApiRemote._();
  static final ApiRemote instance = ApiRemote._();

  WebSocket? _ws;
  Completer<void>? _abortDial;
  core.Core? _running;
  StreamSubscription<core.ApiLink>? _links;
  int? _line;

  /// How long a dial may take before it is given up on; a test makes it shorter.
  @visibleForTesting
  static Duration connectTimeout = const Duration(seconds: 15);

  /// off, connecting, waiting (for a client), connected (a client is there), or a problem in words.
  final ValueNotifier<String> state = ValueNotifier('off');

  /// Never in the App Store build (lib/store_build.dart), whatever was chosen before.
  static bool on(AppState app) => ApiServer.serving(app).remote;

  /// The connection string a client needs, made the first time it is asked for.
  static String connection(AppState app) {
    final c = app.choice('api_secret', '');
    if (ApiSeal.secretOf(c) != null) return c;
    final made = ApiSeal.newSecret();
    app.set('api_secret', made);
    return made;
  }

  /// A new secret: the old connection string stops working at once.
  static void newConnection(AppState app) => app.set('api_secret', ApiSeal.newSecret());

  /// Another relay to use, for a test.
  @visibleForTesting
  static String? relayOverride;

  /// The relay's address: the hub's own server, at /relay.
  static String relayBase() => relayOverride ?? core.apiRelayBase(Net.instance.hubUrl);

  Future<void> apply(AppState app) async {
    final running = AppCore.of(app).running;
    if (!identical(_running, running)) {
      await _links?.cancel();
      await _running?.apiRemote('', null);
      await _close();
      _running = running;
      _links = running.apiLink().listen((link) {
        if (identical(_running, running)) unawaited(_show(running, link));
      });
    }
    await running.apiRemote(relayBase(), on(app) ? connection(app) : null);
  }

  Future<void> _show(core.Core running, core.ApiLink link) async {
    state.value = switch (link.phase) {
      core.ApiPhase.refused => 'The relay refused the link: ${link.why}',
      core.ApiPhase.retry => 'Not connected (${link.why}); trying again in ${link.seconds} s',
      _ => link.phase.name,
    };
    if (link.phase == core.ApiPhase.off || link.phase == core.ApiPhase.retry) {
      await _close();
      return;
    }
    if (link.phase != core.ApiPhase.connecting || _line == link.line) return;
    await _close();
    if (!identical(_running, running)) return;
    final line = _line = link.line;
    final abort = _abortDial = Completer<void>();
    try {
      final dial = await running.apiDial(line);
      if (dial == null || !identical(_abortDial, abort)) return;
      final socket = WebSocket.connect(dial.first, compression: CompressionOptions.compressionOff);
      final ws = await socketWithin(socket, connectTimeout, givenUp: abort.future, late: 'ApiRemote dial timed out');
      if (ws == null || !identical(_abortDial, abort)) {
        if (ws != null) closeSocket(ws);
        return;
      }
      _abortDial = null;
      _ws = ws;
      ws.pingInterval = const Duration(seconds: 25);
      ws.add(dial.last);
      ws.listen(
        (data) => unawaited(_heard(running, line, ws, data)),
        onDone: () => unawaited(running.apiLost(line, 'the relay closed the link')),
        onError: (Object e) => unawaited(running.apiLost(line, '$e')),
      );
    } catch (e) {
      if (identical(_running, running) && _line == line) await running.apiLost(line, '$e');
    }
  }

  Future<void> _close() async {
    _line = null;
    final abort = _abortDial;
    _abortDial = null;
    if (abort != null && !abort.isCompleted) abort.complete();
    final ws = _ws;
    _ws = null;
    await ws?.close();
  }

  Future<void> _heard(core.Core running, int line, WebSocket ws, Object? data) async {
    if (!identical(ws, _ws)) return;
    if (data is String) return running.apiControl(line, data);
    if (data is! List<int>) return;
    final text = await running.apiReceived(line, Uint8List.fromList(data));
    if (text == null || !identical(ws, _ws)) return;
    final reply = await Api.instance.route('POST', '/api', text, via: 'relay');
    final frame = await running.apiReply(line, reply.answer!);
    if (frame != null && identical(ws, _ws)) ws.add(frame);
  }
}
