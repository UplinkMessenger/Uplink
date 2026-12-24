// Times preparing a 4 MiB upload: sealing it and taking its checksum in one trip to a worker (UploadBody in
// lib/files/files_api.dart), and in two, as it was before.
// Run with flutter test --no-pub --reporter expanded tool/perf/upload_body_bench.dart on a Mac or Windows.
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_crypto/aside.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/files/files_api.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:uplink_crypto/file_seal.dart';

Future<String> _previous(SealRun input) async {
  final bytes = await sealUploadBatch(input);
  return runAside(() => sha256.convert(bytes).toString());
}

Future<String> _prepared(SealRun input) async => (await UploadBody.prepare(input)).checksum;

void main() {
  test('seal and checksum a full request, including worker dispatch', () async {
    final data = Uint8List(4 << 20);
    for (var i = 0; i < data.length; ++i) {
      data[i] = i & 255;
    }
    final input = SealRun(key: Uint8List(32), prefix: Uint8List(8), fileId: 'b' * 32, size: data.length, first: 0, plain: data);
    final before = <int>[], after = <int>[];
    final expected = await _previous(input);
    for (var i = 0; i < 11; i++) {
      for (final old in [i.isOdd, i.isEven]) {
        final clock = Stopwatch()..start();
        final result = await (old ? _previous(input) : _prepared(input));
        if (i >= 2) (old ? before : after).add(clock.elapsedMicroseconds);
        expect(result, expected);
      }
    }
    before.sort();
    after.sort();
    // ignore: avoid_print
    print('4 MiB upload preparation in us. Previous $before, combined $after');
  }, skip: !useNativeCompute);
}
