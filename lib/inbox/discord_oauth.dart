/// One-use, identity-only OAuth for the desktop Connections pilot. The only
/// result exposed to the UI is a verified label. No session goes to a relay,
/// an account helper, a browser extension, or cross-device sign-in sync.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:uplink_core/uplink_core.dart' as core;

enum DiscordSignInProblem implements Exception {
  configuration,
  portInUse,
  browser,
  denied,
  expired,
  verification,
  cancelled,
}

/// One attempt owns one listener, verifier and HTTP client. Cancelling during
/// bind, launch or exchange must not leave a listener or publish a late result.
class DiscordOAuth {
  static const clientId = String.fromEnvironment('UPLINK_DISCORD_CLIENT_ID');
  static const redirectUri = 'http://127.0.0.1:53942/discord/callback';
  static bool get configured => clientId.trim().isNotEmpty;

  DiscordOAuth() : _clientId = clientId.trim(), _mock = null;
  // A test provider only ever receives synthetic identifiers, on loopback.
  DiscordOAuth.forTest(int serverPort) : _clientId = '123456789012345678', _mock = serverPort;

  final String _clientId;
  final int? _mock;
  final _code = Completer<String>();
  static final _limits = core.profileLimits();
  final _client = HttpClient()
    ..connectionTimeout = Duration(seconds: _limits.connect)
    ..userAgent = 'DiscordBot (https://uplinkmessenger.com, 1.0)';
  HttpServer? _listener;
  bool _finished = false;
  bool _started = false;
  bool _received = false;

  static Map<String, String> _fields(String data) => (jsonDecode(data) as Map).cast<String, String>();

  Uri _endpoint(String path) =>
      _mock == null ? Uri.https('discord.com', path) : Uri(scheme: 'http', host: '127.0.0.1', port: _mock, path: path);

  void cancel() {
    if (_finished) return;
    _finished = true;
    if (!_code.isCompleted) _code.complete('');
    unawaited(_listener?.close(force: true));
    _client.close(force: true);
  }

  Future<String> authorize(Future<bool> Function(String) open, {Duration? timeout}) async {
    if (_started || _finished) throw DiscordSignInProblem.cancelled;
    _started = true;
    try {
      if (!core.profileClient(_clientId)) {
        throw DiscordSignInProblem.configuration;
      }
      final callback = Uri.parse(redirectUri);
      final HttpServer server;
      try {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, _mock == null ? callback.port : 0);
      } on SocketException {
        throw DiscordSignInProblem.portInUse;
      }
      if (_finished) {
        await server.close(force: true);
        throw DiscordSignInProblem.cancelled;
      }
      _listener = server;
      final redirect = callback.replace(port: server.port);
      final attempt = core.profileAttempt(_clientId, redirect.toString());
      final url = _endpoint('/oauth2/authorize').replace(queryParameters: _fields(attempt.query));
      server.listen((r) => _arrived(r, redirect, attempt.state), onError: (Object _) => cancel());
      if (!await open(url.toString()).timeout(Duration(seconds: _limits.open))) {
        throw DiscordSignInProblem.browser;
      }
      final code = await _code.future.timeout(timeout ?? Duration(seconds: _limits.authorize));
      if (_finished) throw DiscordSignInProblem.cancelled;
      if (code.isEmpty) throw DiscordSignInProblem.denied;
      return await _verify(code, attempt.verifier, redirect).timeout(Duration(seconds: _limits.verify));
    } on TimeoutException {
      throw DiscordSignInProblem.expired;
    } on DiscordSignInProblem {
      rethrow;
    } catch (_) {
      // Never surface provider errors, request URLs or response bodies.
      throw _finished ? DiscordSignInProblem.cancelled : DiscordSignInProblem.verification;
    } finally {
      cancel();
    }
  }

  Future<void> _arrived(HttpRequest req, Uri redirect, String state) async {
    final res = req.response;
    res.headers
      ..contentType = ContentType.text
      ..set('Cache-Control', 'no-store')
      ..set('Referrer-Policy', 'no-referrer')
      ..set('Content-Security-Policy', "default-src 'none'; frame-ancestors 'none'");
    res.persistentConnection = false;
    String? result;
    try {
      final query = req.uri.queryParametersAll;
      final answer = core.profileArrived(
        port: redirect.port,
        state: state,
        arrival: (
          finished: _finished,
          received: _received,
          method: req.method,
          host: req.headers.host,
          port: req.headers.port,
          path: req.uri.path,
          states: query['state'] ?? const [],
          codes: query['code'],
          refused: query.containsKey('error'),
        ),
      );
      if (answer == null) {
        res.statusCode = HttpStatus.badRequest;
        res.write('This is not an active Uplink sign-in. Return to Uplink and try again.');
      } else {
        // Claim the callback synchronously. Finish sending the browser's
        // response before the caller can dispose of the listener on denial.
        _received = true;
        result = answer;
        unawaited(_listener?.close());
        res.write(
          answer.isEmpty
              ? 'Sign-in declined. You can close this window.'
              : 'Return to Uplink to see the result. You can close this window.',
        );
      }
      await res.close();
    } catch (_) {
      // A browser can close the tab before receiving its acknowledgement.
      res.close().ignore();
    } finally {
      if (result != null && !_code.isCompleted) _code.complete(result);
    }
  }

  Future<String> _verify(String code, String verifier, Uri redirect) async {
    final grant = await _request(
      '/api/oauth2/token',
      form: _fields(core.profileExchange(client: _clientId, verifier: verifier, redirect: redirect.toString(), code: code)),
    );
    if (_finished) throw DiscordSignInProblem.cancelled;
    final token = core.profileBearer(grant);
    if (token == null) throw DiscordSignInProblem.verification;
    final profile = await _request('/api/v10/users/@me', bearer: token);
    if (_finished) throw DiscordSignInProblem.cancelled;
    return core.profileLabel(profile) ?? (throw DiscordSignInProblem.verification);
  }

  Future<String> _request(String endpoint, {Map<String, String>? form, String? bearer}) async {
    final request = await _client.openUrl(form != null ? 'POST' : 'GET', _endpoint(endpoint));
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (bearer != null) request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
    if (form != null) {
      request.headers.contentType = ContentType('application', 'x-www-form-urlencoded');
      request.write(Uri(queryParameters: form).query);
    }
    final response = await request.close();
    if (!core.profileAccepts(response.statusCode, 0)) throw DiscordSignInProblem.verification;
    final bytes = <int>[];
    await for (final chunk in response) {
      if (!core.profileAccepts(response.statusCode, bytes.length + chunk.length)) throw DiscordSignInProblem.verification;
      bytes.addAll(chunk);
    }
    return utf8.decode(bytes);
  }
}
