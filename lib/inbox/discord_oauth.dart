/// One-use, identity-only OAuth for the desktop Connections pilot. The only
/// result exposed to the UI is a verified label. No session goes to a relay,
/// an account helper, a browser extension, or cross-device sign-in sync.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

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
  final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..userAgent = 'DiscordBot (https://uplinkmessenger.com, 1.0)';
  HttpServer? _listener;
  bool _finished = false;
  bool _started = false;
  bool _received = false;

  static String _random() {
    final rng = Random.secure();
    return base64Url.encode(List.generate(32, (_) => rng.nextInt(256))).replaceAll('=', '');
  }

  Uri _endpoint(String path) =>
      _mock == null ? Uri.https('discord.com', path) : Uri(scheme: 'http', host: '127.0.0.1', port: _mock, path: path);

  void cancel() {
    if (_finished) return;
    _finished = true;
    if (!_code.isCompleted) _code.complete('');
    unawaited(_listener?.close(force: true));
    _client.close(force: true);
  }

  Future<String> authorize(Future<bool> Function(String) open, {Duration timeout = const Duration(minutes: 5)}) async {
    if (_started || _finished) throw DiscordSignInProblem.cancelled;
    _started = true;
    try {
      if (!RegExp(r'^[0-9]{15,22}$').hasMatch(_clientId)) {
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
      final verifier = _random(), state = _random();
      final challenge = base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', '');
      final url = _endpoint('/oauth2/authorize').replace(
        queryParameters: {
          'client_id': _clientId,
          'response_type': 'code',
          'redirect_uri': redirect.toString(),
          'state': state,
          'code_challenge': challenge,
          'code_challenge_method': 'S256',
          'scope': 'identify',
        },
      );
      server.listen((r) => _arrived(r, redirect, state), onError: (Object _) => cancel());
      if (!await open(url.toString()).timeout(const Duration(seconds: 15))) {
        throw DiscordSignInProblem.browser;
      }
      final code = await _code.future.timeout(timeout);
      if (_finished) throw DiscordSignInProblem.cancelled;
      if (code.isEmpty) throw DiscordSignInProblem.denied;
      return await _verify(code, verifier, redirect).timeout(const Duration(seconds: 30));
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
      final codes = query['code'];
      final refused = query.containsKey('error');
      if (_finished ||
          _received ||
          req.method != 'GET' ||
          req.headers.host != redirect.host ||
          req.headers.port != redirect.port ||
          req.uri.path != redirect.path ||
          query['state']?.length != 1 ||
          query['state']!.single != state ||
          (refused ? codes != null : codes == null || codes.length != 1 || codes.single.isEmpty)) {
        res.statusCode = HttpStatus.badRequest;
        res.write('This is not an active Uplink sign-in. Return to Uplink and try again.');
      } else {
        // Claim the callback synchronously. Finish sending the browser's
        // response before the caller can dispose of the listener on denial.
        _received = true;
        result = refused ? '' : codes!.single;
        unawaited(_listener?.close());
        res.write(
          refused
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
      form: {
        'grant_type': 'authorization_code',
        'client_id': _clientId,
        'code_verifier': verifier,
        'redirect_uri': redirect.toString(),
        'code': code,
      },
    );
    if (_finished) throw DiscordSignInProblem.cancelled;
    final token = grant['access_token'];
    if (token is! String ||
        token.isEmpty ||
        grant['token_type']?.toString().toLowerCase() != 'bearer' ||
        grant['scope'] != 'identify') {
      throw DiscordSignInProblem.verification;
    }
    final profile = await _request('/api/v10/users/@me', bearer: token);
    if (_finished) throw DiscordSignInProblem.cancelled;
    final username = profile['username'];
    if (profile['id'] is! String ||
        (profile['id'] as String).isEmpty ||
        username is! String ||
        username.trim().isEmpty ||
        username.length > 64 ||
        username.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      throw DiscordSignInProblem.verification;
    }
    return '@${username.trim()}';
  }

  Future<Map<String, dynamic>> _request(String endpoint, {Map<String, String>? form, String? bearer}) async {
    final request = await _client.openUrl(form != null ? 'POST' : 'GET', _endpoint(endpoint));
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (bearer != null) request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
    if (form != null) {
      request.headers.contentType = ContentType('application', 'x-www-form-urlencoded');
      request.write(Uri(queryParameters: form).query);
    }
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) throw DiscordSignInProblem.verification;
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 128 * 1024) throw DiscordSignInProblem.verification;
      bytes.addAll(chunk);
    }
    return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  }
}
