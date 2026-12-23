import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// A small, valid PNG for tests that exercise the image decoder.
Uint8List solidPng(int rgb, {int width = 16, int height = 16}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(rgb >> 16, (rgb >> 8) & 255, rgb & 255));
  return img.encodePng(image);
}
