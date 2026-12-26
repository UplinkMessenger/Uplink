// The app's FilesApi when the connection drops while an answer's body is read (the review of web-files, F1): before the
// files layer was split for the browser this came out as FilesError(0), the relay out of reach, and an upload waited and
// tried again; after it, a raw HttpException left the upload standing in "running". IoFilesHttp says it as before.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/files/files_api.dart';
import 'package:ghost_messaging/files/files_http.dart';
import 'package:ghost_messaging/files/files_http_fetch.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';

class _Signer implements NetSigner {
  @override
  String get id => '0' * 32;
  @override
  Uint8List get publicKey => Uint8List(65);
  @override
  Future<Uint8List> sign(List<int> message) async => Uint8List(64);
}

void main() {
  test('a relay can ask each transfer to wait, on a device and in a browser', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      request.response.statusCode = 429;
      request.response.headers.set('Retry-After', '7');
      request.response.write('{}');
      request.response.close();
    });
    final base = Uri.parse('http://127.0.0.1:${server.port}/files');
    final web = FetchFilesHttp((method, url, headers, body) async =>
        (status: 429, body: FilesWait.withHeader(Stream.value('{}'.codeUnits), '7')));
    for (final transport in [IoFilesHttp(), web]) {
      final api = FilesApi(base: base, space: 'a' * 32, token: 't', signer: _Signer(), http: transport);
      addTearDown(api.close);
      final answer = await api.request((method: 'GET', path: '', body: null, wait: 45000, most: 2));
      expect((answer.status, answer.pause), (429, 7));
      await expectLater(api.read('b' * 32), throwsA(isA<FilesError>().having((e) => e.pause, 'pause', 7)));
      await expectLater(api.request((method: 'GET', path: '', body: null, wait: 45000, most: 1)), throwsA(isA<FilesError>()));
    }
  });

  test('stalled headers and a stalled body release the queue without closing the client', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final http = IoFilesHttp(HttpClient()..maxConnectionsPerHost = 1, const Duration(milliseconds: 250));
    addTearDown(() async {
      http.close(force: true);
      await server.close(force: true);
    });
    final url = Uri.http('127.0.0.1:${server.port}', '/');
    server.listen((r) async {
      if (r.uri.path == '/silent') return;
      r.response.write('ok');
      await r.response.flush();
      if (r.uri.path != '/stalled') await r.response.close();
    });
    final offline = throwsA(isA<FilesError>().having((e) => e.offline, 'offline', isTrue));
    await expectLater(http.send('GET', url.resolve('silent'), {}, null), offline);
    final response = await http.send('GET', url.resolve('stalled'), {}, null);
    await expectLater(response.body.toList(), offline);
    final next = await http.send('GET', url, {}, null);
    expect(await next.body.expand((e) => e).toList(), 'ok'.codeUnits);
  });

  test('a connection cut while a JSON answer or a blob is read is the relay out of reach (FilesError, status 0)', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((s) async {
      s.listen((_) {});
      s.add('HTTP/1.1 200 OK\r\ncontent-type: application/json\r\ncontent-length: 500\r\n\r\n{"used": 1, '.codeUnits);
      await s.flush();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      s.destroy();
    });
    final api = FilesApi(base: Uri.parse('http://127.0.0.1:${server.port}/files'), space: 'a' * 32, token: 't', signer: _Signer());
    addTearDown(api.close);
    await expectLater(api.info(), throwsA(isA<FilesError>().having((e) => e.offline, 'offline', isTrue)));
    final blob = await api.read('b' * 32);
    await expectLater(blob.toList(), throwsA(isA<FilesError>().having((e) => e.offline, 'offline', isTrue)));
  });
}
