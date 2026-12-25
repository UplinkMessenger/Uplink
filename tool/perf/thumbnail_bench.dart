import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/files/files_store.dart';

/// Run with flutter test --no-pub --reporter expanded tool/perf/thumbnail_bench.dart.
/// Alternate the order on each pass. Include isolate startup and byte copies
/// for Rust, with the input already in memory for both paths.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('compare uncached thumbnail generation on bundled PNG and WebP fixtures', () async {
    // The benchmark needs the same reference path as the parity tests.
    // ignore: invalid_use_of_visible_for_testing_member
    final platform = FilesStore.codecThumbnail;
    for (final path in ['macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_1024.png', 'test/expected/profile-panel-dark-full.png', '.github/readme/orbit-circle.webp']) {
      final bytes = await File(path).readAsBytes();
      final old = <int>[], current = <int>[];
      final samples = <bool, String>{};
      final routing = largeLosslessWebP(bytes) ? 'device codec' : 'Rust worker';
      final reference = (await platform(bytes, SpaceFile.maxThumb))!;
      for (var i = 0; i < 11; i++) {
        for (final native in [i.isOdd, i.isEven]) {
          final clock = Stopwatch()..start();
          final preview = native ? await FilesStore.thumbnailOf(bytes) : await platform(bytes, SpaceFile.maxThumb);
          clock.stop();
          expect((preview!.width, preview.height), (reference.width, reference.height));
          expect(preview.png.length, lessThanOrEqualTo(SpaceFile.maxThumb));
          expect(preview.png.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
          final data = ByteData.sublistView(preview.png);
          final w = data.getUint32(16), h = data.getUint32(20);
          expect(w, inInclusiveRange(1, 160));
          expect(h, inInclusiveRange(1, 160));
          expect((w * preview.height - h * preview.width).abs(), lessThanOrEqualTo(preview.width + preview.height));
          if (i >= 2) (native ? current : old).add(clock.elapsedMicroseconds);
          samples[native] = '${preview.png.length} B';
        }
      }
      old.sort();
      current.sort();
      // ignore: avoid_print
      print('$path median µs (9 samples) Flutter ${old[4]} ${samples[false]}, $routing ${current[4]} ${samples[true]}');
    }
  }, skip: !useNativeCompute);
}
