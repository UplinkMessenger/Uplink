// flutter test --no-pub --reporter expanded tool/perf/sticker_bench.dart
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/mcp_images/sticker.dart';
import 'package:image/image.dart' as img;

void main() {
  test('sticker cutout including the compute worker and PNG encoding', () async {
    final stamp = Uint8List(512 * 512 * 4)..fillRange(0, 512 * 512 * 4, 255);
    for (var i = 0; i < 512 * 512; i++) {
      final y = i ~/ 512 - 256, x = i % 512 - 256;
      if (x * x + y * y < 180 * 180) {
        stamp[i * 4] = 7;
        stamp[i * 4 + 1] = 100;
      }
    }
    final native = nativeStickerCutout(stamp, 512, 512)!.png!;
    final samples = [<int>[], <int>[]];
    final results = <int, Uint8List>{};
    for (var pass = 0; pass < 18; pass++) {
      for (final i in pass.isEven ? [0, 1] : [1, 0]) {
        final clock = Stopwatch()..start();
        final result = await compute(i == 0 ? stickerCutoutInDart : stickerCutout, (
          rgba: Uint8List.fromList(stamp),
          width: 512,
          height: 512,
        ));
        clock.stop();
        if (pass > 2) samples[i].add(clock.elapsedMicroseconds);
        results[i] = result!;
      }
    }
    expect(listEquals(results[1], native), isTrue);
    final a = img.decodePng(results[0]!)!, b = img.decodePng(results[1]!)!;
    expect((b.width, b.height, b.numChannels), (512, 512, 4));
    expect(listEquals(a.getBytes(), b.getBytes()), isTrue);
    for (final s in samples) {
      s.sort();
    }
    // ignore: avoid_print
    print(
      'Sticker 512 square, 15 interleaved samples, median µs Dart ${samples[0][7]}, Rust ${samples[1][7]}. PNG bytes ${results[0]!.length}/${results[1]!.length}, identical RGBA.',
    );
  }, skip: !useNativeCompute);
}
