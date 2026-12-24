// Downloading a desktop update in four parts at once (lib/desktop/update_download.dart), from a local server that cuts
// off, ignores or misanswers a range. test/desktop/desk_update_chunks_test.dart covers fetching only what changed.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/update_download.dart';

void main() {
  const block = 4 << 20;
  const size = 4 * block + 123;
  final data = Uint8List(size);
  for (var i = 0; i < size; i += 4096) {
    data[i] = (i ~/ 4096) % 251;
  }
  data.last = 17;

  late HttpServer server;
  late File file;
  late List<String?> requests;
  setUp(() async {
    requests = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    file = File('${Directory.systemTemp.createTempSync('update-test').path}/archive');
  });
  tearDown(() async {
    await server.close(force: true);
    file.parent.deleteSync(recursive: true);
  });

  Future<void> fetch(Future<void> Function(HttpRequest, String?) serve, {int bytes = size}) async {
    server.listen((request) async {
      final range = request.headers.value(HttpHeaders.rangeHeader);
      requests.add(range);
      await serve(request, range);
      await request.response.close();
    });
    final client = HttpClient();
    var last = 0;
    try {
      await downloadUpdate(
        client: client,
        url: Uri.parse('http://127.0.0.1:${server.port}/archive'),
        file: file,
        bytes: bytes,
        onProgress: (got) {
          expect(got, inInclusiveRange(last + 1, bytes));
          last = got;
        },
      );
      expect(last, bytes);
      expect(listEquals(Uint8List.sublistView(data, 0, bytes), await file.readAsBytes()), isTrue);
    } finally {
      client.close(force: true);
    }
  }

  test('four concurrent ranges, out of order, retrying just the missing bytes of an interrupted block', () async {
    final together = Completer<void>();
    final connections = <int>{};
    await fetch((request, range) async {
      final bounds = range!.substring('bytes='.length).split('-').map(int.parse);
      final start = bounds.first, end = bounds.last;
      expect(request.headers.value(HttpHeaders.acceptEncodingHeader), 'identity');
      if (start != 0) expect(request.headers.value(HttpHeaders.ifRangeHeader), '"release"');
      final response = request.response..statusCode = HttpStatus.partialContent;
      response.headers.set(HttpHeaders.etagHeader, '"release"');
      response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$size');
      connections.add(request.connectionInfo!.remotePort);
      // Send the first byte so the client sees the headers. Hold all four
      // responses open to prove the requests really overlap.
      response.add([data[start]]);
      await response.flush();
      if (connections.length == 4 && !together.isCompleted) together.complete();
      await together.future.timeout(const Duration(seconds: 5));
      response.add(Uint8List.sublistView(data, start + 1, start == block ? start + 4096 : end + 1));
    });
    expect(connections, hasLength(4));
    expect(requests, hasLength(6));
    expect(requests, contains('bytes=${block + 4096}-${2 * block - 1}'));
  });

  test('a server ignoring Range sends the file only once', () async {
    await fetch((r, _) async => r.response.add(data));
    expect(requests, ['bytes=0-${block - 1}']);
  });

  test('a server rejecting Range gets a plain GET', () async {
    await fetch((r, range) async {
      if (range == null) {
        r.response.add(data);
      } else {
        r.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      }
    });
    expect(requests, ['bytes=0-${block - 1}', null]);
  });

  test('desktop updates below 8 MiB use one ordinary GET', () async {
    const bytes = 2 * block - 1;
    await fetch((r, _) async => r.response.add(Uint8List.sublistView(data, 0, bytes)), bytes: bytes);
    expect(requests, [null]);
  });

  test('an incorrect Content-Range cannot become part of the update', () async {
    await expectLater(
      fetch((r, _) async {
        r.response.statusCode = HttpStatus.partialContent;
        r.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes 1-$block/$size');
      }),
      throwsA(isA<UpdateProblem>()),
    );
    expect(requests, ['bytes=0-${block - 1}', null]);
  });

  test('a bad later range discards staged blocks and retries once without Range', () async {
    await fetch((request, range) async {
      final response = request.response;
      if (range == null) {
        response.add(data);
        return;
      }
      final bounds = range.substring('bytes='.length).split('-').map(int.parse);
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(HttpHeaders.contentRangeHeader, 'bytes 0-${bounds.last}/$size');
      if (bounds.first == 0) response.add(Uint8List(block));
    });
    expect(requests.where((range) => range == null), hasLength(1));
    expect(requests.last, isNull);
  });
}
