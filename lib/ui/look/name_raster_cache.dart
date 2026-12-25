// Names drawn once as pictures, so that an animated name does not lay its text out again at every frame.
// Used by lib/ui/look/shader_name.dart and lib/ui/look/ion_name.dart. lib/perf/pictures_away.dart empties it when memory is short.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

typedef NameRaster = ({ui.Image image, Size size});

/// Cached text for both shader masks and names lit by an effect.
/// Each renderer owns its cache so they can't evict each other's images.
class NameRasterCache {
  final _images = <Object, NameRaster>{};
  static const _limit = 96;
  static const _maxBytes = 8 << 20;
  int _bytes = 0;

  /// The two long-lived caches can relinquish their references on memory
  /// pressure. Painters may still be using the masks.
  static final masks = NameRasterCache();
  static final litNames = NameRasterCache();

  int get count => _images.length;
  void clear() {
    _images.clear();
    _bytes = 0;
  }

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
    final cost = image.width * image.height * 4;
    while (_images.length >= _limit || (_images.isNotEmpty && _bytes + cost > _maxBytes)) {
      final old = _images.remove(_images.keys.first)!.image;
      _bytes -= old.width * old.height * 4;
    }
    _bytes += cost;
    return _images[key] = (image: image, size: size);
  }
}
