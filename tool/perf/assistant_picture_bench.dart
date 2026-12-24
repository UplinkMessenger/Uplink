// Run as flutter test --no-pub --reporter expanded tool/perf/assistant_picture_bench.dart.
// Compare the same file read, isolate, conversion and base64 block in each run.
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_crypto/aside.dart';
import 'package:ghost_messaging/claude/claude_agent.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:image/image.dart' as img;

Future<Map<String, Object?>> original(String path) async {
  final bytes = await File(path).readAsBytes();
  final out = await runAside(() => ClaudeAgent.readyPictureInDart(bytes));
  return {
    'type': 'image',
    'source': {'type': 'base64', 'media_type': out!.mime, 'data': base64Encode(out.bytes)},
  };
}

void main() {
  test(
    'assistant attachment end to end including the worker',
    () async {
      const path = 'macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_1024.png';
      final bytes = await File(path).readAsBytes();
      final native = await runAside(() => nativeAssistantPicture(bytes, ClaudeAgent.pictureBytes));
      expect(native, isNotNull, reason: 'Do not measure a fallback');
      final samples = [<int>[], <int>[]];
      final results = <int, Uint8List>{};
      for (var pass = 0; pass < 6; pass++) {
        for (final i in pass.isEven ? [0, 1] : [1, 0]) {
          final clock = Stopwatch()..start();
          final block = i == 0 ? await original(path) : (await ClaudeAgent.pictureBlock(path))!;
          clock.stop();
          if (pass > 0) samples[i].add(clock.elapsedMicroseconds);
          final source = block['source'] as Map;
          results[i] = base64Decode(source['data'] as String);
          expect(results[i]!.length, lessThanOrEqualTo(ClaudeAgent.pictureBytes));
        }
      }
      expect(results[1], orderedEquals(native!));
      final old = img.decodeImage(results[0]!)!, now = img.decodeImage(results[1]!)!;
      expect((now.width, now.height), (old.width, old.height));
      expect(((now.width + 27) ~/ 28) * ((now.height + 27) ~/ 28), lessThanOrEqualTo(ClaudeAgent.picturePatches));
      final a = old.getBytes(order: img.ChannelOrder.rgb), b = now.getBytes(order: img.ChannelOrder.rgb);
      var diff = 0;
      for (var i = 0; i < a.length; i++) {
        diff += (a[i] - b[i]).abs();
      }
      final error = diff / a.length;
      for (final s in samples) {
        s.sort();
      }
      // ignore: avoid_print
      print(
        'Assistant 2048 PNG, 5 interleaved samples, median µs Dart ${samples[0][2]}, Rust ${samples[1][2]}. Output ${now.width}x${now.height}, bytes ${results[0]!.length}/${results[1]!.length}, mean RGB delta $error.',
      );
      expect(error, lessThan(5));
    },
    skip: !useNativeCompute,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
