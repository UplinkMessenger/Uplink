import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:image/image.dart' as img;

import '../compute/native_compute.dart' show nativeStickerCutout, useNativeCompute;

/// The input is a decoded, size-limited sticker (at most 512 px per side).
/// Keep genuine alpha and ambiguous backgrounds on the original encoding path.
Uint8List? stickerCutout(({Uint8List rgba, int width, int height}) input) {
  if (useNativeCompute) {
    final result = nativeStickerCutout(input.rgba, input.width, input.height);
    if (result != null) return result.png;
  }
  return stickerCutoutInDart(input);
}

@visibleForTesting
Uint8List? stickerCutoutInDart(({Uint8List rgba, int width, int height}) input) {
  final (:rgba, :width, :height) = input;
  final side = math.min(width, height);
  if (side < 32) return null;
  final count = width * height;
  for (int a = 3; a < rgba.length; a += 4) {
    if (rgba[a] != 255) return null;
  }

  // A painted transparency grid alternates between two pale neutral shades.
  // Check the entire perimeter before allowing a fill from the top left.
  int neutral(int i) {
    final offset = i * 4;
    final r = rgba[offset], g = rgba[offset + 1], b = rgba[offset + 2];
    final low = math.min(r, math.min(g, b));
    return math.max(r, math.max(g, b)) - low <= 10 ? low : -1;
  }

  var darkest = 255;
  for (var x = 0; x < width; x++) {
    darkest = math.min(darkest, math.min(neutral(x), neutral(count - 1 - x)));
  }
  for (var y = 0; y < count; y += width) {
    darkest = math.min(darkest, math.min(neutral(y), neutral(y + width - 1)));
  }
  if (darkest < 170) return null;
  final white = darkest >= 249;
  if (!white && !_checkerboard(rgba, width, height)) return null;

  // Only remove connected exterior pixels. Enclosed whites (eyes, lettering)
  // and highlights must survive. The tolerance covers filtered tile edges.
  final floor = white ? 243 : darkest - 20;
  final distance = Uint8List(count);
  final queue = Uint32List(count);
  var tail = 0;
  void visit(int i) {
    if (distance[i] != 0 || neutral(i) < floor) return;
    distance[i] = 255;
    queue[tail++] = i;
  }

  visit(0);
  for (var head = 0; head < tail; head++) {
    final i = queue[head];
    if (i % width != 0) visit(i - 1);
    if (i % width != width - 1) visit(i + 1);
    if (i >= width) visit(i - width);
    if (i + width < count) visit(i + width);
  }
  if (tail == count) return null;

  // White parts of the keyline can be indistinguishable from white tiles.
  // Rebuild a smooth, size-relative white rim around the retained artwork.
  _outlineDistance(distance, width);
  final radius = side / 56;
  for (var i = 0; i < count; i++) {
    if (distance[i] == 0) continue;
    final alpha = ((radius + .5 - distance[i] / 3).clamp(0.0, 1.0) * 255).round();
    final offset = i * 4;
    rgba[offset] = rgba[offset + 1] = rgba[offset + 2] = alpha == 0 ? 0 : 255;
    rgba[offset + 3] = alpha;
  }

  return img.encodePng(
    img.Image.fromBytes(width: width, height: height, bytes: rgba.buffer, bytesOffset: rgba.offsetInBytes, numChannels: 4),
  );
}

// Try square widths along two adjacent margins. Opposite corners must
// agree in both directions, which excludes stripes and smooth gradients.
bool _checkerboard(Uint8List pixels, int width, int height) {
  int light(int x, int y) => pixels[4 * (y * width + x) + 1];
  for (var step = 2; step <= math.min(width, height) ~/ 8; step++) {
    var matches = 0;
    for (var n = 0; n < 64; n++) {
      final inset = (n * step) ~/ 64;
      final x = n.isEven ? (width - step) * n ~/ 64 : inset;
      final y = n.isEven ? inset : (height - step) * n ~/ 64;
      final a = light(x, y), b = light(x + step, y);
      final c = light(x, y + step), d = light(x + step, y + step);
      if ((a - b).abs() >= 9 && (a - d).abs() <= 5 && (b - c).abs() <= 5) matches++;
    }
    if (matches >= 32) return true;
  }
  return false;
}

// Two chamfer passes, with three units per pixel and four per diagonal.
// The outermost row and column always belong to the transparent margin.
void _outlineDistance(Uint8List distance, int width) {
  final end = distance.length - width;
  for (final dir in [1, -1]) {
    for (var i = dir == 1 ? width : end - 1; i >= width && i < end; i += dir) {
      if (distance[i] == 0 || i % width == 0 || i % width == width - 1) continue;
      final row = i - width * dir;
      final straight = math.min(distance[i - dir], distance[row]) + 3;
      final diagonal = math.min(distance[row - 1], distance[row + 1]) + 4;
      distance[i] = math.min(distance[i], math.min(straight, diagonal));
    }
  }
}
