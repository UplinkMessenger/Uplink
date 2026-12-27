// The relay status check's own connection (lib/net/official_relays_io.dart): closed whatever the relay does, which
// dart:io's HttpClient does not manage where a TLS handshake outlasts its time (docs/reports/performance-audit-2.md, finding
// 1: Matt's Mac held 176 such connections).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/net/official_relays_io.dart';

/// A server that takes connections and says nothing; [closed] counts those the other end let go of.
Future<({ServerSocket server, int Function() taken, int Function() closed})> _silent() async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  var taken = 0, closed = 0;
  server.listen((s) {
    taken++;
    s.listen((_) {}, onDone: () {
      closed++;
      s.destroy();
    }, onError: (Object _) {
      closed++;
      s.destroy();
    });
  });
  return (server: server, taken: () => taken, closed: () => closed);
}

Future<void> _until(bool Function() so) async {
  for (var i = 0; i < 100 && !so(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

void main() {
  test('a relay that takes the connection and never finishes TLS: given up on, and its socket closed', () async {
    final s = await _silent();
    addTearDown(s.server.close);
    final got = await Future.wait([for (var i = 0; i < 5; i++) askMeshDirect(Uri.parse('https://127.0.0.1:${s.server.port}/mesh'), connectWithin: const Duration(milliseconds: 400))]);
    expect(got, everyElement(isNull));
    await _until(() => s.closed() == 5);
    expect(s.taken(), 5);
    expect(s.closed(), 5, reason: 'a handshake nobody waits for must not keep its socket');
  });

  test('a relay that is connected to and then says nothing: closed when its time is up', () async {
    final s = await _silent();
    addTearDown(s.server.close);
    expect(await askMeshDirect(Uri.parse('http://127.0.0.1:${s.server.port}/mesh'), allWithin: const Duration(milliseconds: 400)), isNull);
    await _until(() => s.closed() == 1);
    expect(s.closed(), 1);
  });

  for (final chunked in [false, true]) {
    test('/mesh asked four times over one connection, ${chunked ? 'answered in chunks' : 'answered with its length'}: the body and the least time', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final from = <int>{};
      var asked = 0;
      server.listen((req) {
        asked++;
        from.add(req.connectionInfo!.remotePort);
        final body = utf8.encode(jsonEncode({'n': asked, 'city': 'São Paulo', 'pad': 'x' * 3000}));
        req.response.headers.contentType = ContentType.json;
        if (!chunked) req.response.contentLength = body.length;
        req.response.add(body.sublist(0, 1000));
        req.response.add(body.sublist(1000));
        req.response.close();
      });
      final got = await askMeshDirect(Uri.parse('http://127.0.0.1:${server.port}/mesh'));
      expect(got, isNotNull);
      expect(got!.ms, lessThan(2000));
      final said = jsonDecode(got.mesh) as Map;
      expect(said['n'], 4, reason: 'the last answer is the one kept');
      expect(said['city'], 'São Paulo');
      expect(asked, 4);
      expect(from, hasLength(1), reason: 'one connection for all four');
    });
  }

  test('a finalist keeps the latest successful body while a first answer can end sampling', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var requests = 0;
    server.listen((req) {
      requests++;
      req.response.statusCode = requests.isOdd ? 200 : 503;
      req.response.write('reply $requests');
      req.response.close();
    });
    final url = Uri.parse('http://127.0.0.1:${server.port}/mesh');
    final repeated = await askMeshDirect(url, refine: (_, first) async => first == 'reply 1');
    expect(requests, 4);
    expect(repeated?.mesh, 'reply 3');
    final once = await askMeshDirect(url, refine: (_, _) async => false);
    expect(requests, 5);
    expect(once?.mesh, 'reply 5');
  });

  test('failed HTTP replies and refused connections cannot win selection', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) {
      req.response.statusCode = 404;
      req.response.write('no');
      req.response.close();
    });
    final port = server.port;
    final got = await askMeshDirect(Uri.parse('http://127.0.0.1:$port/mesh'));
    expect(got, isNull);
    await server.close(force: true);
    expect(await askMeshDirect(Uri.parse('http://127.0.0.1:$port/mesh')), isNull);
  });
}
