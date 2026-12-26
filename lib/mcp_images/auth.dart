import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:http/http.dart' as http;

import '../app_core.dart';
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

  void close() {
    if (!_code.isCompleted) _code.complete('');
    unawaited(_listener?.close(force: true));
    _http.close();
  }

  Future<McpImageGrant> authorize(Future<bool> Function(String) open) => AppCore.use((app) async {
    if (_id.isEmpty || _code.isCompleted) throw McpImageProblem.login;
    final id = provider.open(), running = app.running;
    final url = await running.pictureLogin(id, provider.service(id: _id));
    if (url == null) throw McpImageProblem.login;
    try {
      final server = _listener = await HttpServer.bind(InternetAddress.loopbackIPv4, callback.port);
      if (_code.isCompleted) throw McpImageProblem.login;
      server.listen((r) async {
        final body = _code.isCompleted
            ? null
            : await running.pictureCallback(id: id, method: r.method, host: r.headers.value('host') ?? '', target: r.uri.toString());
        final valid = body != null && !_code.isCompleted;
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
        if (valid && !_code.isCompleted) _code.complete(body);
      }, onError: (Object _) => close());
      if (!await open(url).timeout(const Duration(seconds: 15))) throw McpImageProblem.login;
      final body = await _code.future.timeout(const Duration(minutes: 5));
      if (body.isEmpty) throw McpImageProblem.login;
      return await _exchange(body);
    } catch (_) {
      throw McpImageProblem.login;
    } finally {
      unawaited(_listener?.close(force: true));
      await running.pictureClose(id);
    }
  });

  Future<McpImageGrant> refresh(String token) => _exchange(core.pictureRenewal(provider.service(id: _id), token), had: token);

  Future<McpImageGrant> _exchange(String body, {String? had}) async {
    if (_id.isEmpty) throw McpImageProblem.login;
    final req = http.Request('POST', Uri.parse(core.pictureTradeUrl(provider.service())))
      ..followRedirects = false
      ..headers['Content-Type'] = 'application/x-www-form-urlencoded'
      ..body = body;
    final response = await _http.send(req).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) throw McpImageProblem.auth;
    final bytes = <int>[];
    await for (final chunk in response.stream.timeout(const Duration(seconds: 10))) {
      if (bytes.length + chunk.length > 65536) throw McpImageProblem.login;
      bytes.addAll(chunk);
    }
    final raw = core.pictureGrant(answer: utf8.decode(bytes), had: had, now: DateTime.now().millisecondsSinceEpoch);
    if (raw == null) throw McpImageProblem.auth;
    return McpImageGrant.decode(raw);
  }
}

class McpImageGrant {
  const McpImageGrant(this.access, {this.refresh, this.expires});
  final String access;
  final String? refresh;
  final int? expires;
  bool get stale => core.pictureStale(encode(), DateTime.now().millisecondsSinceEpoch);
  String encode() => jsonEncode({'access': access, 'refresh': refresh, 'expires': expires});
  factory McpImageGrant.decode(String raw) {
    final data = jsonDecode(raw);
    return McpImageGrant(data['access'], refresh: data['refresh'], expires: data['expires']);
  }
}
