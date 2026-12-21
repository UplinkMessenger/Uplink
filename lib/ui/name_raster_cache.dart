import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

typedef NameRaster = ({ui.Image image, Size size});

/// Cached text for both shader masks and names lit by an effect.
/// Each renderer owns its cache so they can't evict each other's images.
class NameRasterCache {
  final _images = <Object, NameRaster>{};
  static const _limit = 96;

  int get count => _images.length;
  void clear() => _images.clear();

  NameRaster of({
    required String text,
    required TextStyle style,
    required int maxLines,
    required double maxWidth,
    required double dpr,
    required TextScaler scaler,
    Color ink = const Color(0xFFFFFFFF),
    Color? lit,
  }) {
    final width = maxWidth.isFinite ? math.max(0.0, maxWidth) : double.infinity;
    final paintStyle = style.copyWith(color: ink, foreground: null, background: null, shadows: const []);
    final key = (text, paintStyle, maxLines, width, dpr, scaler, lit);
    final cached = _images.remove(key);
    if (cached != null) return _images[key] = cached;

    final painter = TextPainter(
      text: TextSpan(text: text, style: paintStyle),
      maxLines: maxLines,
      ellipsis: '…',
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout(maxWidth: width);
    final size = painter.size;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(dpr);
    if (lit != null) canvas.saveLayer(Offset.zero & size, Paint());
    painter.paint(canvas, Offset.zero);
    painter.dispose();
    if (lit != null) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..blendMode = BlendMode.srcIn
          ..shader = ui.Gradient.linear(Offset.zero, Offset(size.width, 0), [ink, ink, lit], const [0, 0.4, 1]),
      );
      canvas.restore();
    }
    final picture = recorder.endRecording();
    final image = picture.toImageSync(math.max(1, (size.width * dpr).ceil()), math.max(1, (size.height * dpr).ceil()));
    picture.dispose();

    // A painter may still hold an evicted image for the current frame.
    if (_images.length == _limit) _images.remove(_images.keys.first);
    return _images[key] = (image: image, size: size);
  }
}
