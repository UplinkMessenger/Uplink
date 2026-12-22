import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'mcp.dart';
import 'provider.dart';

/// Direct sign-in requires the provider's registered Uplink client.
class McpImageAuth {
  final McpImageProvider provider;
  Uri get callback => Uri.parse('http://127.0.0.1:53943/${provider.name}/callback');
  String get issuer => provider.issuer;
  final _code = Completer<String>();
  HttpServer? _listener;
  final http.Client _http;
  final String _id;

  McpImageAuth(this.provider, {String? id, http.Client? client}) : _id = id ?? provider.clientId, _http = client ?? http.Client();

  static String _random() {
    final rng = Random.secure();
    return base64Url.encode(List.generate(32, (_) => rng.nextInt(256))).replaceAll('=', '');
  }

  void close() {
    if (!_code.isCompleted) _code.complete('');
    unawaited(_listener?.close(force: true));
    _http.close();
  }

  Future<McpImageGrant> authorize(Future<bool> Function(String) open) async {
    if (_id.isEmpty || _code.isCompleted) throw McpImageProblem.login;
    final verifier = _random(), state = _random();
    final challenge = base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', '');
    final url = Uri.parse('$issuer/oauth/authorize').replace(
      queryParameters: {
        'client_id': _id,
        'response_type': 'code',
        'redirect_uri': callback.toString(),
        'resource': provider.endpoint.toString(),
        'code_challenge_method': 'S256',
        'code_challenge': challenge,
        'state': state,
      },
    );
    try {
      final server = _listener = await HttpServer.bind(InternetAddress.loopbackIPv4, callback.port);
      if (_code.isCompleted) throw McpImageProblem.login;
      var received = false;
      server.listen((r) async {
        final query = r.uri.queryParametersAll;
        final valid =
            !received &&
            !_code.isCompleted &&
            r.method == 'GET' &&
            r.headers.host == callback.host &&
            r.headers.port == callback.port &&
            r.uri.path == callback.path &&
            query['state']?.length == 1 &&
            query['state']!.single == state &&
            (query.containsKey('error') || query['code']?.length == 1);
        if (valid) received = true;
        final res = r.response;
        res.headers
          ..contentType = ContentType.text
          ..set('Cache-Control', 'no-store')
          ..set('Referrer-Policy', 'no-referrer');
        res.statusCode = valid ? 200 : 400;
        res.write(valid ? 'Return to Uplink to finish connecting ${provider.title}.' : 'This sign-in link is invalid.');
        try {
          await res.close();
        } catch (_) {
          // The browser may have closed the tab already.
        }
        if (valid && !_code.isCompleted) _code.complete(query.containsKey('error') ? '' : query['code']!.single);
      }, onError: (Object _) => close());
      if (!await open(url.toString()).timeout(const Duration(seconds: 15))) throw McpImageProblem.login;
      final code = await _code.future.timeout(const Duration(minutes: 5));
      if (code.isEmpty) throw McpImageProblem.login;
      return await _exchange({
        'grant_type': 'authorization_code',
        'code_verifier': verifier,
        'code': code,
        'redirect_uri': callback.toString(),
      });
    } catch (_) {
      throw McpImageProblem.login;
    } finally {
      unawaited(_listener?.close(force: true));
    }
  }

  Future<McpImageGrant> refresh(String token) => _exchange({'grant_type': 'refresh_token', 'refresh_token': token});

  Future<McpImageGrant> _exchange(Map<String, String> fields) async {
    if (_id.isEmpty) throw McpImageProblem.login;
    final req = http.Request('POST', Uri.parse('$issuer/oauth/token'))
      ..followRedirects = false
      ..bodyFields = {...fields, 'client_id': _id, 'resource': provider.endpoint.toString()};
    final response = await _http.send(req).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) throw McpImageProblem.auth;
    final bytes = <int>[];
    await for (final chunk in response.stream.timeout(const Duration(seconds: 10))) {
      if (bytes.length + chunk.length > 65536) throw McpImageProblem.login;
      bytes.addAll(chunk);
    }
    final data = jsonDecode(utf8.decode(bytes));
    if (data is! Map || data['access_token'] is! String || (data['access_token'] as String).isEmpty) throw McpImageProblem.auth;
    final lifetime = int.tryParse('${data['expires_in']}');
    return McpImageGrant(
      data['access_token'],
      refresh: data['refresh_token'] ?? fields['refresh_token'],
      expires: lifetime == null ? null : DateTime.now().millisecondsSinceEpoch + lifetime * 1000,
    );
  }
}

class McpImageGrant {
  const McpImageGrant(this.access, {this.refresh, this.expires});
  final String access;
  final String? refresh;
  final int? expires;
  bool get stale => expires != null && expires! <= DateTime.now().millisecondsSinceEpoch + 30000;
  String encode() => jsonEncode({'access': access, 'refresh': refresh, 'expires': expires});
  factory McpImageGrant.decode(String raw) {
    final data = jsonDecode(raw);
    return McpImageGrant(data['access'], refresh: data['refresh'], expires: data['expires']);
  }
}
