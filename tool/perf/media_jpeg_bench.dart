// flutter test --no-pub --reporter expanded tool/perf/media_jpeg_bench.dart
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/circle.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/me/picture_make.dart';
import 'package:ghost_messaging/me/pictures.dart';
import 'package:ghost_messaging/ui/circles/circle_picture.dart';
import 'package:image/image.dart' as img;

// A repeatable, locally generated photo-like image with grain and texture.
Uint8List photo() {
  final image = img.Image(width: 2048, height: 1536);
  final random = Random(7);
  for (final p in image) {
    final grain = random.nextInt(27) - 13;
    final shade = (p.x * 95 ~/ 2048 + p.y * 60 ~/ 1536) + grain;
    if (random.nextInt(180) == 0) {
      p.setRgb(255, 255, 240);
    } else {
      p.setRgb(30 + shade, 20 + shade ~/ 2, 65 + shade);
    }
  }
  return img.encodeJpg(image, quality: 92);
}

Future<void> compare<T>(String label, int width, int height, Future<T> Function() make, Uint8List Function(T) jpeg, {int? most}) async {
  final samples = [<int>[], <int>[]];
  final results = <int, Uint8List>{};
  for (var pass = 0; pass < 8; pass++) {
    for (final i in pass.isEven ? [0, 1] : [1, 0]) {
      forceDartPictureJpegs = i == 0;
      final clock = Stopwatch()..start();
      final made = await make();
      clock.stop();
      if (pass > 0) samples[i].add(clock.elapsedMicroseconds);
      results[i] = jpeg(made);
      if (most != null) expect(base64Encode(results[i]!).length, lessThanOrEqualTo(most));
    }
  }
  expect(listEquals(results[0], results[1]), isFalse, reason: 'A silent fallback would produce the same bytes');
  final a = img.decodeJpg(results[0]!)!, b = img.decodeJpg(results[1]!)!;
  expect((a.width, a.height), (width, height));
  expect((b.width, b.height), (width, height));
  final left = a.getBytes(order: img.ChannelOrder.rgb), right = b.getBytes(order: img.ChannelOrder.rgb);
  var diff = 0;
  for (var i = 0; i < left.length; i++) {
    diff += (left[i] - right[i]).abs();
  }
  final error = diff / left.length;
  expect(error, lessThan(5));
  for (final s in samples) {
    s.sort();
  }
  // ignore: avoid_print
  print(
    '$label ${width}x$height, 7 interleaved samples, median µs Dart ${samples[0][3]}, Rust ${samples[1][3]}. JPEG bytes ${results[0]!.length}/${results[1]!.length}, mean RGB delta ${error.toStringAsFixed(3)}.',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'decode, crop, workers and JPEG output for a 2048x1536 source photo',
    () async {
      addTearDown(() => forceDartPictureJpegs = false);
      final bytes = photo();
      const crop = Rect.fromLTWH(124 / 2048, 468 / 1536, 1800 / 2048, 600 / 1536);
      await compare(
        'Profile banner',
        480,
        160,
        () async => (await bannerPictureOf(bytes, crop: crop))!,
        base64Decode,
        most: ProfilePictures.bannerMost,
      );
      await compare('Circle banner', 480, 160, () async => (await circleBannerOf(bytes, crop: crop))!, base64Decode, most: circleBannerMax);
      await compare('Circle face', 256, 256, () async => (await circlePictureOf(bytes))!, base64Decode, most: circlePictureMax);
      await compare(
        'Full cut',
        1800,
        600,
        () async => (await cutPictureOf(bytes, crop: crop, shape: 3, mostAcross: circleBannerMost))!.bytes,
        (jpg) => jpg,
      );
    },
    skip: !useNativeCompute,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
