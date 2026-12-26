// flutter test --no-pub -r expanded test/perf_audit/first_byte_probe.dart
// Local player over loopback. In-memory sealed source with no network delay.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/file_seal.dart';

import '../support/chunk_seal.dart';

void main() {
  test('time to the first playable bytes for an open-ended range', () async {
    const size = 16 * FileSeal.chunk;
    const id = '00112233445566778899aabbccddeeff';
    final data = Uint8List(size)..[0] = 17;
    final key = NetCrypto.randomBytes(32), prefix = NetCrypto.randomBytes(8);
    final sealed = sealRun(key: key, prefix: prefix, fileId: id, size: size, first: 0, plain: data);
    final file = SpaceFile(
      id: id,
      name: 'clip.mkv',
      size: size,
      mime: 'video/x-matroska',
      sha: NetCrypto.hex(NetCrypto.sha256(data)),
      key: key,
      prefix: prefix,
      by: 'x',
      byName: 'A',
      at: 0,
    );

    Future<void> play(int batch) async {
      final dir = await Directory.systemTemp.createTemp('uplink-player-');
      final client = HttpClient();
      final ranges = <int>[];
      final media = FileStream(
        file: file,
        cacheDir: dir,
        assembledPath: '${dir.path}/whole/clip.mkv',
        runChunks: batch,
        read: (a, b) async {
          ranges.add(b + 1 - a);
          return Stream.value(Uint8List.sublistView(sealed, a, b + 1));
        },
      );
      try {
        final url = await media.open();
        final req = await client.getUrl(Uri.parse(url));
        req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
        final clock = Stopwatch()..start();
        final response = await req.close();
        int? first;
        final body = BytesBuilder(copy: false);
        await for (final piece in response) {
          if (piece.isNotEmpty) first ??= clock.elapsedMilliseconds;
          body.add(piece);
        }
        clock.stop();
        expect(response.statusCode, 206);
        expect(ranges.first, sealed.length ~/ 16);
        if (batch == 16) expect(ranges, hasLength(2));
        expect(body.takeBytes(), orderedEquals(data));
        await media.whole((_, _) {});
        stdout.writeln(
          'batch=$batch firstRange=${ranges.first} firstMs=$first totalMs=${clock.elapsedMilliseconds} reads=${ranges.length}',
        );
      } finally {
        client.close(force: true);
        media.close();
        await Directory(dir.path).delete(recursive: true);
      }
    }

    for (final batch in [16, 1, 1, 16, 16, 1]) {
      await play(batch);
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
