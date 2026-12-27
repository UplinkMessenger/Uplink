/// Host for a single provider. The installed helper owns only the device handles.
/// The app's running core supplies every request and consumes its result.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
export 'inbox_models.dart';

/// One provider can read and update only its own session.
class AdapterSession {
  AdapterSession(String provider, [this._session = '', this._save]) : _key = '${provider}_session';
  final String _key;
  String _session;
  final void Function(String)? _save;

  String choice(String key, String fallback) => key == _key ? _session : fallback;

  void set(String key, String value) {
    if (key != _key) throw ArgumentError.value(key);
    _session = value;
    _save?.call(value);
  }
}

class OfficePorts {
  OfficePorts(this.send, [HttpClient? client]) : _http = client ?? HttpClient(), _owned = client == null;
  final bool _owned;
  final HttpClient _http;
  final void Function(Map) send;
  final _timers = <String, Timer>{};
  final _sockets = <int, HttpRequest>{};
  final _downloads = <int, HttpClientResponse>{};
  int _next = 0;
  int _binding = 0;
  HttpServer? _listener;
  bool _closed = false;

  Future<void> perform(Map task) async {
    final result = <String, Object?>{'ticket': task['ticket']};
    try {
      switch (task['what']) {
        case 'timer':
          final String name = task['name'];
          _timers.remove(name)?.cancel();
          if (task['ms'] case final int ms) {
            final delay = Duration(milliseconds: ms);
            void wake() => send({'op': name});
            _timers[name] = task['periodic'] ? Timer.periodic(delay, (_) => wake()) : Timer(delay, wake);
          }
        case 'wake':
          send({'op': task['name']});
        case 'http':
        case 'download':
          _http.connectionTimeout = Duration(milliseconds: task['connect']);
          final timeout = Duration(seconds: task['seconds']);
          final request = await _http.openUrl(task['method'], Uri.parse(task['url'])).timeout(timeout);
          request.headers.set(HttpHeaders.acceptHeader, 'application/json');
          if (task['token'] case final String token) request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
          if (task['proxy'] case final String proxy) request.headers.set('atproto-proxy', proxy);
          if (task['form'] case final String form) {
            request.headers.contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
            request.add(utf8.encode(form));
          } else if (task['body'] != null) {
            request.headers.contentType = ContentType.json;
            request.add(utf8.encode(jsonEncode(task['body'])));
          } else if (task['empty'] == true) {
            request.headers.contentLength = 0;
          }
          final response = await request.close().timeout(timeout);
          result['status'] = response.statusCode;
          result['retry'] = response.headers.value('retry-after');
          if (task['what'] == 'http') {
            result['body'] = await response.transform(utf8.decoder).join().timeout(timeout);
          } else {
            _downloads[task['ticket']] = response;
            result['stream'] = task['ticket'];
          }
        case 'discard':
          await _downloads.remove(task['stream'])?.drain<void>();
        case 'save':
          final response = _downloads.remove(task['stream'])!;
          final file = File(task['path']);
          await file.parent.create(recursive: true);
          await response.pipe(file.openWrite());
        case 'exists':
          result['exists'] = await File(task['path']).exists();
        case 'clear':
          final dir = Directory(task['folder']);
          if (await dir.exists()) await dir.delete(recursive: true);
        case 'listen':
          final binding = ++_binding;
          final listener = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          if (_closed || binding != _binding) {
            await listener.close(force: true);
            return;
          }
          _listener = listener;
          result['port'] = listener.port;
          listener.listen((req) {
            _sockets[++_next] = req;
            send({'op': 'redirect', 'query': req.uri.queryParameters, 'socket': _next});
          });
        case 'page':
          final response = _sockets.remove(task['socket'])!.response;
          response.statusCode = task['status'];
          response.headers.contentType = ContentType.html;
          response.write(
            '<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width">'
            '<title>Uplink</title><body style="font-family:system-ui;margin:3em auto;max-width:28em;padding:0 1em">'
            '<p>${const HtmlEscape().convert(task['words'])}</p></body>',
          );
          await response.close();
        case 'close':
          _close();
      }
    } catch (_) {
      result['error'] = 'offline';
    }
    if (!_closed && task['ticket'] != null) send(result);
  }

  void _close() {
    _binding++;
    _sockets.clear();
    unawaited(_listener?.close(force: true));
    _listener = null;
  }

  void dispose() {
    _closed = true;
    _close();
    if (_owned) _http.close(force: true);
    _downloads.clear();
    for (final t in _timers.values) {
      t.cancel();
    }
  }
}
