import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/files/file_source.dart' show shaOfSource;
import 'package:ghost_messaging/files/files_store.dart';

/// A file's checksum before it goes up (lib/files/file_digest.dart; Matt, 2026-11-21, of a 26 GB file: "it's taking a
/// long time to 'getting file ready'"): the same words as before from a faster reader, which says how far it is.
void main() {
  test('browser reads keep the old checksum and exact progress at chunk boundaries', () async {
    // Captured from the previous streaming reader, including an empty file and a final partial read.
    for (final (length, sha, steps, reads, most) in [
      (0, 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855', <int>[], 0, 0),
      (1, '6e340b9cffb37a989ca544e6bb780a2c78901d3fb33738768511a30617afa01d', <int>[1], 1, 1),
      (13, '86eba947d50c2c01570fe1bb5ca552958dabbdbb59b0657f0f26e21ff011e5c7', <int>[13], 1, 13),
      (1024, '785b0751fc2c53dc14a4ce3d800e69ef9ce1009eb327ccf458afe09c242c26c9', <int>[1024], 1, 1024),
    ]) {
      final bytes = Uint8List.fromList(List.generate(length, (i) => i & 255));
      final source = BytesSource('from browser', bytes);
      final progress = <int>[];
      expect(await shaOfSource(source, told: progress.add, piece: 1024), sha);
      expect(progress, steps);
      expect((source.reads, source.most), (reads, most));
    }
    final data = Uint8List.fromList(List.generate(65540, (i) => i & 255));
    final source = BytesSource('partial', data);
    final progress = <int>[];
    expect(await shaOfSource(source, told: progress.add, piece: 1024), '7c703bc604f4cccf8bbf1fef906be1fee195dcf492f8137b717d16fa0c2f9f75');
    expect(progress, [...List.generate(64, (i) => 1024 * (i + 1)), 65540]);
    expect((source.reads, source.most), (65, 1024));
  });

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('sha'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('the checksum is SHA-256, for nothing, a few bytes, and a file of several reads', () async {
    final empty = File('${dir.path}/empty')..writeAsBytesSync(const []);
    expect(await shaOfFile(empty.path), 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
    final abc = File('${dir.path}/résumé 測試')..writeAsStringSync('abc');
    expect(await shaOfFile(abc.path), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
    // Several reads, and not a whole number of them.
    final bytes = Uint8List(9 * 1024 * 1024 + 123);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = (i * 31 + (i >> 8)) & 255;
    }
    final big = File('${dir.path}/big')..writeAsBytesSync(bytes);
    expect(await shaOfFile(big.path), crypto.sha256.convert(bytes).toString());
  });

  test('aside, it says how far it has read, never past the end, and gives the same checksum', () async {
    final bytes = Uint8List(24 * 1024 * 1024);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = (i * 7) & 255;
    }
    final file = File('${dir.path}/told')..writeAsBytesSync(bytes);
    final heard = <int>[];
    expect(await shaOfFile(file.path, told: heard.add), crypto.sha256.convert(bytes).toString());
    expect(heard, [bytes.length]);
  });

  test('a file that is not there is an error, not a wait for ever', () async {
    await expectLater(shaOfFile('${dir.path}/none'), throwsA(isA<FileSystemException>()));
    await expectLater(shaOfFile('${dir.path}/none', told: (_) {}), throwsA(isA<FileSystemException>()));
  });
}
