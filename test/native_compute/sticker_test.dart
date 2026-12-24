// A sticker's background cleared in Rust (lib/mcp_images/sticker.dart), the same as Dart down to each edge pixel.
// test/mcp_images/mcp_sticker_test.dart has what is cleared and what is kept.

import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/mcp_images/sticker.dart';
import 'package:image/image.dart' as img;

void main() {
  test('the sticker binding bounds dimensions and byte count', () {
    final bytes = Uint8List(128 * 128 * 4);
    expect(nativeStickerCutout(bytes, 513, 32), isNull);
    expect(nativeStickerCutout(bytes, 128, 129), isNull);
    expect(nativeStickerCutout(bytes, -128, -128), isNull);
  });

  test('rectangular and square cutouts match Dart down to each translucent rim pixel', () {
    for (final (w, h) in [(117, 96), (64, 78), (512, 512)]) {
      for (final board in [true, false]) {
        final rgba = Uint8List.view(Uint8List(w * h * 4 + 4).buffer, 4);
        for (var y = 0; y < h; y++) {
          for (var x = 0; x < w; x++) {
            final shade = board && ((x + 1) ~/ 8 + (y + 3) ~/ 8).isOdd ? 227 : 255;
            final i = 4 * (x + y * w);
            rgba[i] = rgba[i + 1] = rgba[i + 2] = shade;
            rgba[i + 3] = 255;
            final dx = (x - w ~/ 2).abs(), dy = (y - h ~/ 2).abs();
            if (dx < w ~/ 4 && dy < h ~/ 4) {
              if (dx <= 4 && dy <= 4) {
                rgba[i] = rgba[i + 1] = rgba[i + 2] = 255;
              } else {
                rgba[i] = 27;
              }
            }
          }
        }
        final expected = stickerCutoutInDart((rgba: Uint8List.fromList(rgba), width: w, height: h))!;
        final actual = nativeStickerCutout(rgba, w, h)!.png!;
        final picture = img.decodePng(actual)!;
        expect((picture.width, picture.height, picture.numChannels), (w, h, 4));
        expect(listEquals(picture.getBytes(), img.decodePng(expected)!.getBytes()), isTrue);
        expect(stickerCutout((rgba: rgba, width: w, height: h)), orderedEquals(actual));
        rgba[3] = 230;
        expect(nativeStickerCutout(rgba, w, h)!.png, isNull);
      }
    }
  }, skip: !useNativeCompute);
}
