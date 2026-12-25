import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

/// Verify that the sequence contains actual motion and finishes in a different
/// state. Keep the visual contact sheet for explicit golden updates only.
Future<void> checkFrames(WidgetTester tester, List<ui.Image> frames, String path, {int gap = 0}) async {
  final hashes = <String>[];
  for (final image in frames) {
    final bytes = (await tester.runAsync(image.toByteData))!;
    hashes.add(sha256.convert(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes)).toString());
  }
  expect(hashes.first, isNot(hashes.last), reason: 'The transition must change the visible state');
  expect(hashes.toSet().length, greaterThanOrEqualTo(3), reason: 'At least one intermediate frame must be visible');
  if (!autoUpdateGoldenFiles) return;

  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final height = frames.first.height + gap;
  for (final (index, frame) in frames.indexed) {
    canvas.drawImage(frame, ui.Offset(0, (height * index).toDouble()), ui.Paint());
  }
  final picture = recorder.endRecording();
  try {
    final image = (await tester.runAsync(() => picture.toImage(frames.first.width, height * frames.length)))!;
    try {
      final png = (await tester.runAsync(() => image.toByteData(format: ui.ImageByteFormat.png)))!;
      File(path)
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes));
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}
