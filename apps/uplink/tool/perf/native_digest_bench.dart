// Run with flutter test --no-pub --reporter expanded tool/perf/native_digest_bench.dart.
// Compare the Windows/Android path with its previous reader on the same host.
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/aside.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/files/file_digest.dart';
import 'package:ghost_messaging/net/crypto.dart';

String _rust(String path) {
  final file = File(path).openSync();
  try {
    return NetCrypto.hex(nativeFileDigest((b) => file.readIntoSync(b))!);
  } finally {
    file.closeSync();
  }
}

void main() {
  test('16 MiB file, including dispatch, reads and worker teardown', () async {
    final dir = await Directory.systemTemp.createTemp('uplink-digest-bench');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/fixture.bin';
    final input = Uint8List(16 << 20);
    for (var i = 0; i < input.length; i++) {
      input[i] = (i * 17) & 255;
    }
    await File(path).writeAsBytes(input);
    final expected = await runAside(() => shaOfFile(path, plain: true));
    expect(await runAside(() => _rust(path)), expected);
    final times = [<int>[], <int>[]];
    for (var turn = 0; turn < 14; turn++) {
      final index = turn % 2;
      final watch = Stopwatch()..start();
      final got = index == 0 ? await runAside(() => shaOfFile(path, plain: true)) : await runAside(() => _rust(path));
      times[index].add(watch.elapsedMicroseconds);
      expect(got, expected);
    }
    for (final group in times) {
      group.sort();
    }
    print('16 MiB worker, median microseconds, Dart ${times[0][3]}, Rust ${times[1][3]}');
  }, skip: !useNativeCompute);
}
