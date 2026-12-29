import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'provider.dart';

/// One account session. Only compiled providers can request from fixed origins.
class LiveNetwork {
  LiveNetwork(this.hosts, {http.Client? client}) : _client = client ?? http.Client();
  final Set<String> hosts;
  final http.Client _client;
  bool _closed = false;
  void close() {
    _closed = true;
    _client.close();
  }

  Future<LiveResponse> getJson(Uri uri, {Map<String, String> headers = const {}}) {
    if (!hosts.contains(uri.host)) throw const LiveFailure('This service address is unavailable.');
    return _send(http.Request('GET', uri)..headers.addAll(headers), 4 * 1024 * 1024);
  }

  Future<LiveResponse> _send(http.Request request, int limit) async {
    final uri = request.url;
    if (_closed ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.port != 443 ||
        uri.hasFragment ||
        request.headers.keys.any((k) => k.toLowerCase() == 'host')) {
      throw const LiveFailure('This service address is unavailable.');
    }
    request.followRedirects = false;
    final res = await _client.send(request).timeout(const Duration(seconds: 15));
    final bytes = <int>[];
    await for (final chunk in res.stream.timeout(const Duration(seconds: 10))) {
      if (_closed || bytes.length + chunk.length > limit) throw const LiveFailure('The service response was too large.');
      bytes.addAll(chunk);
    }
    Object? data;
    if (res.statusCode == 200 || request.method == 'GET') {
      try {
        data = jsonDecode(utf8.decode(bytes));
      } on FormatException {
        if (res.statusCode == 200) rethrow;
      }
    }
    return (status: res.statusCode, headers: res.headers, data: data is Map<String, dynamic> ? data : <String, dynamic>{});
  }

  Future<LiveToken> exchange(LiveOAuth spec, String clientId, Map<String, String> grant, {String? refresh}) async {
    final response = await _send(http.Request('POST', Uri.parse(spec.tokenUrl))..bodyFields = {'client_id': clientId, ...grant}, 64 * 1024);
    if (response.status == 429 || response.status >= 500) throw const LiveFailure('Sign-in service unavailable. Trying again.', retry: Duration(minutes: 1));
    final data = response.data;
    final token = data['access_token'], renewal = data['refresh_token'] ?? refresh, lifetime = data['expires_in'];
    if (response.status != 200 || token is! String || token.isEmpty || lifetime is! int || lifetime <= 0 || (renewal != null && renewal is! String)) {
      throw const LiveFailure('Sign in again to reconnect.');
    }
    return LiveToken(token, renewal as String?, DateTime.now().millisecondsSinceEpoch + lifetime * 1000);
  }
}

class LiveToken {
  const LiveToken(this.access, this.refresh, this.expires);
  final String access;
  final String? refresh;
  final int expires;
  bool get stale => DateTime.now().millisecondsSinceEpoch + 60000 >= expires;
  Map<String, Object?> encode() => {'access': access, 'refresh': refresh, 'expires': expires};
  LiveToken.read(Map data) : this(data['access'] as String, data['refresh'] as String?, data['expires'] as int);
}

/// A device authorization service can renew a grant without a browser or an
/// application secret. Only an explicit Connect may open a consent prompt.
abstract interface class DeviceAuthorization {
  String get clientId;
  Future<LiveToken> authorize({required bool interactive, String? invalidToken});
}

class LiveOAuth {
  const LiveOAuth({
    required this.loginUrl,
    required this.tokenUrl,
    required this.scope,
    required this.clientId,
    this.signInLabel,
    this.port = 0,
    this.loopback = '127.0.0.1',
    this.keyField,
    this.desktopOnly = false,
    this.android,
    this.extra = const {},
  });
  final String loginUrl, tokenUrl, scope, clientId, loopback;
  final int port;
  final String? keyField, signInLabel;
  final bool desktopOnly;
  final DeviceAuthorization? android;
  final Map<String, String> extra;
  bool needed(Map<String, String> fields) => keyField == null || (fields[keyField]?.trim() ?? '').isEmpty;
}

String _encode(List<int> data) => base64Url.encode(data).replaceAll('=', '');
String _random() {
  final random = Random.secure();
  return _encode(List.generate(32, (_) => random.nextInt(256)));
}

/// Public native OAuth clients. No application secret, embedded browser, or
/// provider-controlled return URL. Each attempt owns one loopback listener.
class LiveSignIn {
  LiveSignIn(this.profile, this.clientId, this.network);
  final LiveOAuth profile;
  final String clientId;
  final LiveNetwork network;
  final _result = Completer<String>();
  HttpServer? _local;
  void cancel() {
    if (!_result.isCompleted) _result.complete('');
    unawaited(_local?.close(force: true));
  }

  Future<LiveToken> connect(Future<bool> Function(String) open) async {
    const failed = LiveFailure('Could not finish sign-in. Check the registered client and callback.');
    final state = _random(), verifier = _random();
    final challenge = _encode(sha256.convert(ascii.encode(verifier)).bytes);
    try {
      final local = _local = await HttpServer.bind(InternetAddress.loopbackIPv4, profile.port);
      if (_result.isCompleted) throw failed;
      final callback = Uri(scheme: 'http', host: profile.loopback, port: local.port, path: '/');
      local.listen((request) async {
        final params = request.uri.queryParametersAll;
        final valid =
            !_result.isCompleted &&
            request.method == 'GET' &&
            request.uri.path == callback.path &&
            request.headers.value('Host') == callback.authority &&
            params['state']?.length == 1 &&
            params['state']!.single == state &&
            (params['code']?.length == 1 || params.containsKey('error'));
        final code = valid && !params.containsKey('error') ? params['code']!.single : '';
        final reply = request.response;
        reply.headers
          ..contentType = ContentType.text
          ..set('Cache-Control', 'no-store')
          ..set('Referrer-Policy', 'no-referrer');
        reply.statusCode = code.isNotEmpty ? 200 : 400;
        reply.write(code.isNotEmpty ? 'Return to Uplink to finish signing in.' : 'Sign-in was cancelled or this link is invalid.');
        try {
          await reply.close();
        } catch (_) {}
        if (valid && !_result.isCompleted) _result.complete(code);
      }, onError: (Object _) => cancel());
      final url = Uri.parse(profile.loginUrl).replace(
        queryParameters: {
          ...profile.extra,
          'response_type': 'code',
          'client_id': clientId,
          'redirect_uri': callback.toString(),
          'scope': profile.scope,
          'state': state,
          'code_challenge': challenge,
          'code_challenge_method': 'S256',
        },
      );
      if (url.scheme != 'https' || !await open(url.toString()).timeout(const Duration(seconds: 15))) throw failed;
      final code = await _result.future.timeout(const Duration(minutes: 3));
      if (code.isEmpty) throw failed;
      return await network.exchange(profile, clientId, {
        'grant_type': 'authorization_code',
        'code': code,
        'redirect_uri': callback.toString(),
        'code_verifier': verifier,
      });
    } catch (_) {
      throw failed;
    } finally {
      cancel();
    }
  }
}
