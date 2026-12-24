// Times sealing and opening 4 MiB of a shared file on a worker, in Rust and in Dart. Both must give the same bytes.
// Run with flutter test --no-pub --reporter expanded tool/perf/file_chunk_bench.dart on a Mac or Windows.

// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_crypto/aside.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/files/transfer_crypto.dart';
import 'package:uplink_crypto/file_seal.dart';

Future<Uint8List?> _open(OpenRun run, bool old) => runAside(() => old ? FileSeal.openRun(run) : openFileRun(run));
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('compare the real parallel upload and download worker paths', () async {
    final data = Uint8List(4 << 20);
    for (var i = 0; i < data.length; i++) {
      data[i] = (i * 13) & 255;
    }
    const id = '0123456789abcdef0123456789abcdef';
    final key = Uint8List(32), prefix = Uint8List(8);
    final send = SealRun(key: key, prefix: prefix, fileId: id, size: data.length, first: 0, plain: data);
    final expected = FileSeal.sealRun(send);
    final receive = OpenRun(key: key, prefix: prefix, fileId: id, size: data.length, first: 0, sealed: expected);
    final times = List.generate(4, (_) => <int>[]);
    for (var i = 0; i < 16; i++) {
      final old = i.isEven;
      final watch = Stopwatch()..start();
      final packet = await sealUploadBatch(send, plainDart: old);
      if (i >= 2) times[old ? 0 : 1].add(watch.elapsedMicroseconds);
      expect(listEquals(packet, expected), isTrue);
      watch.reset();
      final received = await _open(receive, old);
      if (i >= 2) times[old ? 2 : 3].add(watch.elapsedMicroseconds);
      expect(listEquals(received, data), isTrue);
    }
    for (final seq in times) {
      seq.sort();
    }
    debugPrint('4MiB batches, median us [Dart upload, Rust upload, Dart download, Rust download] ${[for (final seq in times) seq[3]]}');
  }, skip: !useNativeCompute);
}
