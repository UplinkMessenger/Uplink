// A file's SHA-256 (lib/files/file_digest.dart) worked out in Rust: the same as Dart's across every read, and never a
// checksum of half a file.

import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/files/file_digest.dart';
import 'package:uplink_crypto/crypto.dart';

void main() {
  test('read short chunks without retaining native buffers or publishing a partial checksum', () {
    if (!useNativeCompute) {
      expect(nativeFileDigest((_) => throw StateError('unexpected native read')), isNull);
      return;
    }
    final sample = Uint8List.fromList(List.generate(6001, (i) => i & 255));
    var at = 0;
    final digest = nativeFileDigest((buf) {
      final count = (sample.length - at).clamp(0, 31);
      buf.setRange(0, count, sample, at);
      at += count;
      return count;
    });
    expect(digest, orderedEquals(crypto.sha256.convert(sample).bytes));
    expect(nativeFileDigest((_) => 0), orderedEquals(crypto.sha256.convert([]).bytes));
    final problem = FileSystemException('test failure');
    expect(() => nativeFileDigest((_) => throw problem), throwsA(same(problem)));
    expect(() => nativeFileDigest((b) => b.length + 1), throwsStateError);
  });

  test('the file worker checks every byte across 4 MiB boundaries and reports progress', () async {
    final temp = await Directory.systemTemp.createTemp('digest');
    addTearDown(() => temp.delete(recursive: true));
    final data = Uint8List((4 << 20) + 7)..last = 222;
    final path = '${temp.path}/読んだ file.bin';
    await File(path).writeAsBytes(data);
    final expected = crypto.sha256.convert(data).toString();
    if (useNativeCompute) {
      final file = File(path).openSync();
      try {
        expect(NetCrypto.hex(nativeFileDigest((b) => file.readIntoSync(b))!), expected);
      } finally {
        file.closeSync();
      }
    }
    final progress = <int>[];
    expect(shaOfFile(path, told: progress.add), expected);
    expect(progress, [4 << 20, data.length]);
    expect(await shaOfFileAside(path), expected);
  });
}
