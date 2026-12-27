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
  Uri get callback => Uri.parse(core.pictureCallbackUrl(provider.service()));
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
      if (!await open(url).timeout(Duration(seconds: imageLimits.open))) throw McpImageProblem.login;
      final body = await _code.future.timeout(Duration(seconds: imageLimits.callback));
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
    final response = await _http.send(req).timeout(Duration(seconds: imageLimits.exchange));
    if (response.statusCode != 200) throw McpImageProblem.auth;
    final bytes = <int>[];
    await for (final chunk in response.stream.timeout(Duration(seconds: imageLimits.chunk))) {
      if (bytes.length + chunk.length > imageLimits.grantBytes) throw McpImageProblem.login;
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
  core.PictureGrantData get data => (access: access, refresh: refresh, expires: expires);
  String encode() => core.pictureGrantText(data);
  factory McpImageGrant.decode(String raw) {
    final grant = core.pictureGrantData(raw);
    if (grant == null) throw const FormatException('Invalid image grant');
    return McpImageGrant(grant.access, refresh: grant.refresh, expires: grant.expires);
  }
}
