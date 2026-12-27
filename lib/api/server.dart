/// The API over HTTP, served by the app itself (lib/api/api.dart), while Settings › API has it on. On this device
/// alone by default: from a computer over USB with `adb forward tcp:8765 tcp:8765`, then `http://127.0.0.1:8765`.
/// "Allow from Wi-Fi" serves it on the phone's own address on the network too. Every request carries the token:
/// `Authorization: Bearer <token>`.
///
///     GET  /api               everything the API says of itself (api.describe)
///     GET  /api/<method>      one method's documentation
///     POST /api/<method>      calls it, its parameters a JSON object in the body
///     POST /api               {"method": "...", "params": {...}, "id": ...}: the same, as the relay link sends it
///
/// Answers are JSON: `{"ok": true, "result": ...}` or `{"ok": false, "error": {"code", "message"}}`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../agents/agents.dart' show AgentsManager;
import '../app_state.dart';
import 'api.dart';
import '../store_build.dart';

/// The HTTP server itself: started and stopped by [apply], as the choices in Settings › API change.
class ApiServer {
  ApiServer._();
  static final ApiServer instance = ApiServer._();

  static const defaultPort = 8765;

  HttpServer? _server;

  /// What the server now running was started with (Wi-Fi or not, and the port): started again when that changes.
  String? _servingKey;

  /// Where it is served ("127.0.0.1:8765", or the phone's addresses on the network too), null while off; or why not.
  final ValueNotifier<List<String>?> addresses = ValueNotifier(null);
  final ValueNotifier<String?> problem = ValueNotifier(null);

  // The person's choices: served at all (`api_local`), agent gateway (`agents_gateway`), on the network too (`api_lan`), and on which port.
  /// Never in the App Store build (lib/store_build.dart), whatever was chosen before.
  static core.ApiServing serving(AppState app) => core.apiServing(
    store: StoreBuild.on,
    local: app.flag('api_local', fallback: false),
    agents: app.flag('agents_gateway', fallback: false),
    lan: lan(app),
    remote: app.flag('api_remote', fallback: false),
    port: app.choice('api_port', ''),
  );
  static bool on(AppState app) => serving(app).local;
  static bool agentsOn(AppState app) => serving(app).agents;
  /// The saved switch stays checked while the server is off. Only [serving] decides where to bind.
  static bool lan(AppState app) => app.flag('api_lan', fallback: false);
  static int port(AppState app) => serving(app).port;

  static String token(AppState app) {
    final kept = app.choice('api_token', '');
    final value = core.apiToken(kept);
    if (kept != value) app.set('api_token', value);
    return value;
  }

  @visibleForTesting
  static bool sameText(String a, String b) => core.apiSame(a, b);
  static void newToken(AppState app) => app.set('api_token', core.apiToken(''));

  /// Serving as the person's choices say: started, stopped, or started again where the port or Wi-Fi changed.
  Future<void> apply(AppState app) async {
    final settings = serving(app);
    final key = settings.binding;
    if (key == null) {
      await stop();
      return;
    }
    if (_server != null && _servingKey == key) return;
    await stop();
    try {
      final server = await HttpServer.bind(settings.lan ? InternetAddress.anyIPv4 : InternetAddress.loopbackIPv4, settings.port, shared: true);
      _server = server;
      _servingKey = key;
      problem.value = null;
      server.listen((r) => unawaited(_handle(app, r)), onError: (_) {});
      final addressesHere = <String>[];
      if (settings.lan) {
        try {
          for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
            addressesHere.addAll(i.addresses.map((a) => a.address));
          }
        } catch (_) {}
      }
      if (identical(server, _server)) addresses.value = core.apiAddresses(port: server.port, lan: settings.lan, addresses: addressesHere);
    } catch (e) {
      addresses.value = null;
      problem.value = 'Couldn\'t serve the API on port ${port(app)}: $e';
    }
  }

  /// Stops serving, closing the connections that are open.
  Future<void> stop() async {
    final s = _server;
    _server = null;
    _servingKey = null;
    addresses.value = null;
    await s?.close(force: true);
  }

  /// One request: the token checked, then the documentation (GET) or a call (POST), answered as JSON with a status
  /// to match.
  Future<void> _handle(AppState app, HttpRequest r) async {
    final res = r.response;
    Future<void> send(core.ApiRoute answer) async {
      res.statusCode = answer.status;
      res.headers.contentType = ContentType.json;
      res.write(answer.answer!);
      await res.close();
    }

    try {
      if (core.apiIntro(r.uri.path) case final greeting?) {
        res.headers.contentType = ContentType.text;
        res.write(greeting);
        await res.close();
        return;
      }
      final settings = serving(app);
      final gate = core.apiGate(
        verb: r.method,
        auth: r.headers.value(HttpHeaders.authorizationHeader) ?? '',
        token: settings.local ? token(app) : '',
        local: settings.local,
        agents: settings.agents,
        loopback: r.connectionInfo?.remoteAddress.isLoopback ?? false,
      );
      final agent = gate.bearer == null ? null : await AgentsManager.instance.byToken(gate.bearer!);
      if (agent == null && gate.refusal != null) {
        await send(gate.refusal!);
        return;
      }
      final text = gate.body ? await utf8.decoder.bind(r).join() : '';
      await send(await Api.instance.route(r.method, Uri.decodeComponent(r.uri.path), text, via: gate.via, agent: agent));
    } catch (e) {
      try {
        await send(core.apiAnswer(result: '', code: 'failed', message: '$e'));
      } catch (_) {}
    }
  }
}
