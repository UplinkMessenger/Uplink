// Pictures made ready for the assistant (lib/claude/claude_agent.dart): small ones go as they are, and larger ones are
// made smaller in Rust with the same pixels as the Dart version.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/claude/claude_agent.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:image/image.dart' as img;

void main() {
  test('supported small originals are retained by identity after validation', () {
    final image = img.Image(width: 32, height: 16);
    for (final encoded in [img.encodePng(image), img.encodeJpg(image), img.encodeGif(image)]) {
      if (useNativeCompute) expect(nativeAssistantPicture(encoded, ClaudeAgent.pictureBytes), same(encoded));
      expect(ClaudeAgent.readyPicture(encoded)!.bytes, same(encoded));
    }
    final truncated = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3]);
    expect(nativeAssistantPicture(truncated, ClaudeAgent.pictureBytes), isNull);
    expect(ClaudeAgent.readyPicture(truncated), isNull);
    expect(ClaudeAgent.readyPicture(Uint8List(0)), isNull);
  });

  test('the worker respects the edge limit and averages a transparent PNG like Dart', () async {
    final original = img.Image(width: 3072, height: 96, numChannels: 4);
    for (final p in original) {
      p.setRgba(p.x % 256, p.y, 80, p.x % 128 + 120);
    }
    final source = img.encodePng(original);
    final reference = ClaudeAgent.readyPictureInDart(source)!;
    if (useNativeCompute) expect(nativeAssistantPicture(source, ClaudeAgent.pictureBytes), isNotNull);
    final dir = await Directory.systemTemp.createTemp('assistant-prepare-');
    addTearDown(() => dir.delete(recursive: true));
    final path = File('${dir.path}/image.png');
    await path.writeAsBytes(source);
    final result = (await ClaudeAgent.pictureBlock(path.path))!['source'] as Map;
    expect(result['media_type'], 'image/png');
    final picture = img.decodePng(base64Decode(result['data'] as String))!;
    final expected = img.decodePng(reference.bytes)!;
    expect((picture.width, picture.height), (ClaudeAgent.pictureEdge, expected.height));
    expect(picture.getBytes(), orderedEquals(expected.getBytes()));
  });
}
