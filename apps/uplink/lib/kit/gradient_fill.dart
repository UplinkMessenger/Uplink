import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../platform_info.dart';

/// Shapes whose paint holds a gradient, or any other shader, drawn in one go.
///
/// On a computer Flutter draws rectangles, circles, ovals, lines and rounded rectangles by the distance to
/// their edge (Impeller's signed distance shapes, always on there), and that way knows only plain colours: with a shader
/// in its paint a shape goes through three textures of its own size, at every frame it is in, whatever that frame is for,
/// and they are held on to for four frames more. Two gradients as large as the window were most of a gigabyte as the app
/// opened.
///
/// That way is only for corners as wide as they are tall, to a thousandth of a pixel. Here they are taller by one and a
/// half of those, so the shape is drawn once, straight onto the page, as it is on a phone: the same picture. A clip would
/// do as well, but one in a painter has flashed the Mac's window white (d51092c5). In a plain colour a shape is drawn as
/// it is asked for.
///
/// So is every shape anywhere but on a Mac and on Windows. A phone and a browser never draw by the distance, and a
/// rectangle with a gradient straight down or across it, one drawing there, would be two. Linux needs the distance: its
/// page holds one sample a pixel (Flutter's fl_framebuffer.cc), so an edge drawn straight onto it comes out stepped, as
/// our icons' did until Wayland was given Skia (linux/runner/my_application.cc), which has no such textures.
///
/// A poured edge is smoothed by samples and a plain shape's by the distance. Where the two meet between two pixels, or a
/// gradient ends on the line on which what it covers does, neither fills the row, and what lies beneath shows through in a
/// line. There the plain one is put in place of what is beneath it, not over it (BlendMode.src, which is by samples too),
/// or the gradient goes a point further.
extension GradientShapes on Canvas {
  /// Whether shapes are poured here.
  static bool get here => hereForTest ?? (PlatformInfo.isMacOS || PlatformInfo.isWindows);

  /// A test's own answer to it, whatever the test runs on.
  @visibleForTesting
  static bool? hereForTest;

  static bool _asAsked(Paint paint) => paint.shader == null || !here;

  /// How far a corner's two radii are kept from each other, or from half of the shape.
  static const _apart = .0015;

  /// [drawRRect], for a [paint] with a shader.
  void pourRRect(RRect shape, Paint paint) {
    if (_asAsked(paint)) return drawRRect(shape, paint);
    if (shape.isRect && paint.style == PaintingStyle.stroke) return pourRect(shape.outerRect, paint);
    Radius apart(Radius r) {
      // A corner without one of its radii has none, and four of those are a rectangle.
      final x = math.max(r.x, .0005), y = math.max(r.y, .0005);
      return y < x ? Radius.elliptical(x + _apart, y) : Radius.elliptical(x, y + _apart);
    }

    // As wide as the shape has room for first: radii cut down together end up the closer.
    final own = shape.scaleRadii();
    drawRRect(
      RRect.fromRectAndCorners(own.outerRect,
          topLeft: apart(own.tlRadius), topRight: apart(own.trRadius), bottomLeft: apart(own.blRadius), bottomRight: apart(own.brRadius)),
      paint,
    );
  }

  /// [drawRect], for a [paint] with a shader.
  void pourRect(Rect rect, Paint paint) {
    if (_asAsked(paint)) return drawRect(rect, paint);
    if (paint.style == PaintingStyle.fill) return pourRRect(RRect.fromRectXY(rect, 0, 0), paint);
    // Its outline, begun and ended in the middle of a side: with a corner rounded even a little the line's own would be
    // round, and one that is closed is a rectangle again.
    final from = rect.topCenter;
    drawPath(
      Path()
        ..moveTo(from.dx, from.dy)
        ..lineTo(rect.right, rect.top)
        ..lineTo(rect.right, rect.bottom)
        ..lineTo(rect.left, rect.bottom)
        ..lineTo(rect.left, rect.top)
        ..lineTo(from.dx, from.dy),
      paint,
    );
  }

  /// [drawOval], for a [paint] with a shader.
  void pourOval(Rect rect, Paint paint) {
    // Under a tenth of a pixel there is nothing to see, and no room for the difference.
    if (_asAsked(paint) || rect.shortestSide < .1) return drawOval(rect, paint);
    final x = rect.width / 2, y = rect.height / 2;
    drawRRect(x > y ? RRect.fromRectXY(rect, x, y - _apart) : RRect.fromRectXY(rect, x - _apart, y), paint);
  }

  /// [drawCircle], for a [paint] with a shader.
  void pourCircle(Offset center, double radius, Paint paint) =>
      _asAsked(paint) ? drawCircle(center, radius, paint) : pourOval(Rect.fromCircle(center: center, radius: radius), paint);

  /// [drawLine], for a [paint] with a shader.
  void pourLine(Offset from, Offset to, Paint paint) {
    if (_asAsked(paint)) return drawLine(from, to, paint);
    // In two halves: a path of one line is a line again.
    final middle = Offset.lerp(from, to, .5)!;
    drawPath(
      Path()
        ..moveTo(from.dx, from.dy)
        ..lineTo(middle.dx, middle.dy)
        ..lineTo(to.dx, to.dy),
      Paint.from(paint)..style = PaintingStyle.stroke,
    );
  }
}

/// A gradient over the whole of its box ([GradientBox]).
class GradientFill extends StatelessWidget {
  const GradientFill(this.gradient, {super.key, this.child});
  final Gradient gradient;
  final Widget? child;

  @override
  Widget build(BuildContext context) => DecoratedBox(decoration: GradientBox(gradient: gradient), child: child);
}

/// A [BoxDecoration] whose gradient is drawn in one go ([GradientShapes]).
class GradientBox extends BoxDecoration {
  const GradientBox({required Gradient super.gradient, super.color, super.border, super.borderRadius, super.boxShadow, super.shape});

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => GradientShapes.here ? _GradientBoxPainter(this, onChanged) : super.createBoxPainter(onChanged);
}

class _GradientBoxPainter extends BoxPainter {
  _GradientBoxPainter(this._box, super.onChanged);
  final GradientBox _box;

  /// Its shadows, under the gradient.
  late final _under = BoxDecoration(boxShadow: _box.boxShadow, borderRadius: _box.borderRadius, shape: _box.shape).createBoxPainter();

  /// The gradient made for the box as it was last drawn: kept until the box moves, as BoxDecoration keeps its own.
  Paint? _paint;
  (Rect, TextDirection?)? _paintFor;

  Paint _filled(Rect rect, TextDirection? direction) {
    if (_paint == null || _paintFor != (rect, direction)) {
      _paint = Paint()..shader = _box.gradient!.createShader(rect, textDirection: direction);
      // Of a colour under a gradient only how see-through it is counts, as BoxDecoration has it.
      if (_box.color case final color?) _paint!.color = color;
      _paintFor = (rect, direction);
    }
    return _paint!;
  }

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final rect = offset & configuration.size!;
    final direction = configuration.textDirection;
    final radius = _box.borderRadius?.resolve(direction);
    final border = _box.border;
    if (_box.boxShadow != null) _under.paint(canvas, offset, configuration);
    // Under an opaque border it ends at the middle of the line, as BoxDecoration's does: none of it shows round it.
    final fill = border == null ? rect : _within(rect, border, direction);
    final paint = _filled(rect, direction);
    if (_box.shape == BoxShape.circle) {
      canvas.pourCircle(fill.center, fill.shortestSide / 2, paint);
    } else {
      canvas.pourRRect((radius ?? BorderRadius.zero).toRRect(fill), paint);
    }
    border?.paint(canvas, rect, shape: _box.shape, borderRadius: radius, textDirection: direction);
  }

  static Rect _within(Rect rect, BoxBorder border, TextDirection? direction) {
    double half(BorderSide side) => side.color.a == 1 && side.style == BorderStyle.solid ? side.strokeInset / 2 : 0;
    final (left, right) = switch (border) {
      Border(:final left, :final right) => (left, right),
      BorderDirectional(:final start, :final end) => direction == TextDirection.rtl ? (end, start) : (start, end),
      _ => (BorderSide.none, BorderSide.none),
    };
    return Rect.fromLTRB(rect.left + half(left), rect.top + half(border.top), rect.right - half(right), rect.bottom - half(border.bottom));
  }
}
