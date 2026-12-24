// Sealing and opening file pieces (lib/files/transfer_crypto.dart): Rust and Dart read each other's bytes exactly, and
// a changed or cut piece is refused by both.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/files/transfer_crypto.dart';
import 'package:uplink_crypto/file_seal.dart';

void main() {
  final key = Uint8List.fromList(List.generate(32, (i) => i));
  final prefix = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);
  const id = '0123456789abcdef0123456789abcdef';
  test('native empty message vector agrees with the file primitive', () {
    final result = nativeFileChunk(Uint8List(32), Uint8List(12), Uint8List(0), Uint8List(0), seal: true);
    if (!useNativeCompute) {
      expect(result, isNull);
      return;
    }
    expect(result, [0x53, 0x0f, 0x8a, 0xfb, 0xc7, 0x45, 0x36, 0xb9, 0xa9, 0x63, 0xb4, 0xf1, 0xc4, 0xcb, 0x73, 0x8b]);
  });
  test('native and Dart Workers interchange exact bytes for empty, full, partial and resumed batches', () {
    for (final chunk in [127, FileSeal.chunk]) {
      for (final length in [0, 1, chunk, chunk + 5, chunk * 2, chunk * 2 + 13]) {
        final data = Uint8List.fromList(List.generate(length, (i) => i % 251));
        final full = SealRun(key: key, prefix: prefix, fileId: id, size: length, first: 0, plain: data, chunkSize: chunk);
        final expected = FileSeal.sealRun(full);
        final actual = sealFileRun(full);
        expect(actual, orderedEquals(expected));
        OpenRun read(Uint8List b, {int first = 0, String fileId = id}) =>
            OpenRun(key: key, prefix: prefix, fileId: fileId, size: length, first: first, sealed: b, chunkSize: chunk);
        expect(FileSeal.openRun(read(actual)), orderedEquals(data));
        expect(openFileRun(read(expected)), orderedEquals(data));
        expect(openFileRun(read(expected, fileId: 'ff$id')), isNull);
        expect(openFileRun(read(expected.sublist(0, expected.length - 1))), isNull);
        for (final bad in [0, expected.length - 1]) {
          final broken = Uint8List.fromList(expected);
          broken[bad] ^= 1;
          expect(openFileRun(read(broken)), isNull);
        }
        if (length <= chunk) continue;
        final plain = data.sublist(chunk);
        final tail = expected.sublist(chunk + FileSeal.tag);
        final resumed = SealRun(key: key, prefix: prefix, fileId: id, size: length, first: 1, plain: plain, chunkSize: chunk);
        expect(sealFileRun(resumed), orderedEquals(tail));
        expect(openFileRun(read(tail, first: 1)), orderedEquals(plain));
        expect(openFileRun(read(tail)), isNull);
        final first = expected.sublist(0, chunk + FileSeal.tag);
        expect(openFileRun(read(first)), orderedEquals(data.sublist(0, chunk)));
      }
    }
  });
}
