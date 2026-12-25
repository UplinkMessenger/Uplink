// flutter test --no-pub --reporter expanded tool/perf/profile_image_bench.dart
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/me/picture_make.dart';
import 'package:ghost_messaging/me/pictures.dart';
import 'package:image/image.dart' as img;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('create all three profile JPEGs including the worker', () async {
    final bytes = await File('macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_1024.png').readAsBytes();
    final samples = [<int>[], <int>[]];
    final results = <int, ProfilePicture>{};
    for (var pass = 0; pass < 8; pass++) {
      for (final i in pass.isEven ? [0, 1] : [1, 0]) {
        final clock = Stopwatch()..start();
        final made = i == 0 ? await profilePictureInDart(bytes) : await profilePictureOf(bytes);
        clock.stop();
        if (pass > 0) samples[i].add(clock.elapsedMicroseconds);
        results[i] = made!;
      }
    }
    final a = results[0]!, b = results[1]!;
    final report = <String>[];
    for (final (old, now, side, limit) in [
      (a.sharp, b.sharp, 256, ProfilePictures.sharpMost),
      (a.small, b.small, 128, ProfilePictures.smallMost),
      (a.full, b.full, 640, ProfilePictures.fullMost),
    ]) {
      expect(now.length, lessThanOrEqualTo(limit));
      final left = img.decodeJpg(base64Decode(old))!, right = img.decodeJpg(base64Decode(now))!;
      expect((left.width, left.height), (side, side));
      expect((right.width, right.height), (side, side));
      final l = left.getBytes(order: img.ChannelOrder.rgb), r = right.getBytes(order: img.ChannelOrder.rgb);
      var diff = 0;
      for (var i = 0; i < l.length; i++) {
        diff += (l[i] - r[i]).abs();
      }
      final error = diff / l.length;
      expect(error, lessThan(5));
      report.add('$side px, base64 ${old.length}/${now.length}, mean RGB delta ${error.toStringAsFixed(3)}');
    }
    expect(b.sharp, isNot(equals(a.sharp)), reason: 'A fallback would yield identical JPEG bytes');
    for (final s in samples) {
      s.sort();
    }
    // ignore: avoid_print
    print('Profile 2048 PNG, 7 interleaved samples, median µs Dart ${samples[0][3]}, Rust ${samples[1][3]}. $report');
  }, skip: !useNativeCompute);
}
