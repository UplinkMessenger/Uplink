// Clearing the background of a generated sticker (lib/mcp_images/sticker.dart), including a checkerboard painted where
// it should be transparent. Artwork it can't be sure of is left as it came.

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/mcp_images/mcp.dart';
import 'package:image/image.dart' as img;

img.Image _fixture({int size = 128, int tile = 8, bool white = false, bool stripes = false}) {
  final image = img.Image(width: size, height: size, numChannels: 4);
  for (final p in image) {
    final dark = ((p.x + 2) ~/ tile + (stripes ? 0 : (p.y + 1) ~/ tile)).isEven;
    final value = white ? 255 : (dark ? 237 : 254);
    p.setRgba(value, value, white ? value : value - (p.x % 3), 255);
  }
  final margin = size ~/ 4;
  img.fillRect(image, x1: margin, y1: margin, x2: size - margin, y2: size - margin, color: img.ColorRgb8(48, 110, 53));
  img.fillCircle(image, x: size ~/ 2, y: size ~/ 2, radius: size ~/ 8, color: img.ColorRgb8(255, 255, 255));
  return image;
}

Future<img.Image> _normalize(img.Image input, [McpImageKind kind = McpImageKind.sticker]) async =>
    img.decodePng(await normalizeImage(img.encodePng(input), kind))!;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a painted transparency grid becomes alpha, preserving enclosed white and adding a soft white outline', () async {
    for (final (size, tile) in [(128, 8), (512, 10), (1024, 23)]) {
      final sticker = await _normalize(_fixture(size: size, tile: tile));
      expect(sticker.width, size > 512 ? 512 : size);
      final center = sticker.width ~/ 2, start = center ~/ 2;
      expect(sticker.numChannels, 4);
      expect(sticker.getPixel(center, center).toList(), [255, 255, 255, 255]);
      expect(sticker.getPixel(start + 6, center).toList(), [48, 110, 53, 255]);
      expect(sticker.getPixel(start - 1, center).toList(), [255, 255, 255, 255]);
      expect(sticker.any((p) => p.a > 0 && p.a < 255), isTrue);
      expect(
        sticker
            .where((p) => p.x < start ~/ 2 || p.y < start ~/ 2 || p.x >= 7 * start ~/ 2 || p.y >= 7 * start ~/ 2)
            .every((p) => p.a == 0),
        isTrue,
      );
    }
  });

  test('a solid white fallback is cleared only on the outside', () async {
    final sticker = await _normalize(_fixture(white: true));
    expect(sticker.getPixel(5, 10).a, 0);
    expect(sticker.getPixel(64, 64).toList(), [255, 255, 255, 255]);
  });

  test('existing partial and full alpha survive, even on art containing a checkerboard', () async {
    final image = _fixture()
      ..setPixelRgba(50, 50, 0, 0, 0, 0)
      ..setPixelRgba(44, 57, 255, 255, 255, 128);
    final sticker = await _normalize(image);
    expect(sticker.getPixel(0, 0).toList(), image.getPixel(0, 0).toList());
    expect(sticker.getPixel(50, 50).a, 0);
    expect(sticker.getPixel(44, 57).toList(), [255, 255, 255, 128]);
  });

  test('keep ambiguous artwork, edge-to-edge subjects, blank inputs and small icons intact', () async {
    final blank = _fixture()..clear(img.ColorRgba8(255, 255, 255, 255));
    final touchesEdge = _fixture()..setPixelRgba(50, 127, 230, 45, 60, 255);
    for (final image in [_fixture(stripes: true), touchesEdge, blank, _fixture(size: 24, tile: 3)]) {
      final sticker = await _normalize(image);
      expect(sticker.every((p) => p.a == 255), isTrue);
      expect(sticker.getPixel(0, 0).r, image.getPixel(0, 0).r);
    }
  });

  test('normal images and reactions never run sticker cleanup', () async {
    final input = _fixture();
    for (final kind in [McpImageKind.image, McpImageKind.reaction]) {
      final result = await _normalize(input, kind);
      expect(result.every((p) => p.a == 255), isTrue);
      expect(result.getPixel(0, 0).r, input.getPixel(0, 0).r);
    }
  });
}
