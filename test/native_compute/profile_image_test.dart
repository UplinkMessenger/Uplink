// Profile pictures cropped and saved in three sizes (lib/me/picture_make.dart), in Rust as in Dart. A small picture is
// never made larger.

import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/me/picture_make.dart';
import 'package:image/image.dart' as img;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('the encoder bounds its inputs and never enlarges the full version', () {
    expect(nativeProfileImage(Uint8List(4), 256), isNull);
    expect(nativeProfileImage(Uint8List(0), 0), isNull);
    expect(nativeProfileImage(Uint8List(641 * 641 * 4), 641), isNull);
    if (!useNativeCompute) return;
    final result = nativeProfileImage(Uint8List(383 * 383 * 4), 383)!;
    expect(result.full, isEmpty);
    expect(img.decodeJpg(result.sharp)!.width, 256);
    expect(img.decodeJpg(result.small)!.width, 128);
    final edge = nativeProfileImage(Uint8List(384 * 384 * 4), 384)!;
    expect(img.decodeJpg(edge.full)!.width, 384);
  });

  test('the public path sends the selected transparent crop to the worker', () async {
    final picture = img.Image(width: 800, height: 400, numChannels: 4);
    for (final pixel in picture) {
      if (pixel.x >= 408) pixel.setRgba(255, 0, 0, 128);
    }
    final bytes = img.encodePng(picture);
    final result = (await profilePictureOf(bytes, crop: const Rect.fromLTWH(0, 0, .5, 1)))!;
    final direct = nativeProfileImage(Uint8List(400 * 400 * 4), 400)!;
    expect(result.sharp, base64Encode(direct.sharp));
    expect(result.small, base64Encode(direct.small));
    expect(result.full, base64Encode(direct.full));
    expect(img.decodeJpg(direct.full)!.getPixel(100, 100).r, greaterThan(250));
    const right = Rect.fromLTWH(.5, 0, .5, 1);
    final chosen = (await profilePictureOf(bytes, crop: right))!;
    final legacy = (await profilePictureInDart(bytes, crop: right))!;
    final now = img.decodeJpg(base64Decode(chosen.sharp))!.getPixel(128, 128);
    final before = img.decodeJpg(base64Decode(legacy.sharp))!.getPixel(128, 128);
    expect(now.r, closeTo(before.r, 3));
    expect(now.g, closeTo(before.g, 3));
    expect(await profilePictureOf(Uint8List(0)), isNull);
  }, skip: !useNativeCompute);
}
