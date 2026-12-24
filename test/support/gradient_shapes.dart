import 'dart:typed_data';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// One shape filled with a gradient, or any other shader, as it is given to the canvas: whose it is, and how large.
typedef GradientShape = ({String owner, String shape, Size size});

/// The shapes under [root] (all that is drawn, where it is left out) filled with a gradient.
///
/// On a Mac, Windows and Linux Impeller draws each through three textures of its size in every frame it is in
/// (lib/kit/gradient_fill.dart). Not one, as Impeller's own Canvas has it (impeller/display_list/canvas.cc): a rounded
/// rectangle with corners taller than they are wide, a path, a shape without smoothed edges, one that is blurred, and
/// one in the blend modes that change what lies outside the shape.
List<GradientShape> gradientShapes([RenderObject? root]) {
  final canvas = _Canvas();
  final views = [if (root != null) root else ...RendererBinding.instance.renderViews.map((v) => v.child).nonNulls];
  for (final view in views) {
    _Context(canvas).paintChild(view, Offset.zero);
  }
  return canvas.shapes;
}

class _Context extends TestRecordingPaintingContext {
  _Context(this._canvas) : super(_canvas);
  final _Canvas _canvas;

  @override
  void paintChild(RenderObject child, Offset offset) {
    _canvas.painting.add(child);
    child.paint(this, offset);
    _canvas.painting.removeLast();
  }

  @override
  ColorFilterLayer pushColorFilter(Offset offset, ColorFilter colorFilter, PaintingContextCallback painter, {ColorFilterLayer? oldLayer}) {
    painter(this, offset);
    return ColorFilterLayer();
  }
}

class _Canvas extends TestRecordingCanvas {
  /// The render objects being painted, the innermost last.
  final painting = <RenderObject>[];
  final shapes = <GradientShape>[];

  static const _aside = {
    BlendMode.clear, BlendMode.src, BlendMode.srcIn, BlendMode.dstIn, BlendMode.srcOut, BlendMode.dstATop, BlendMode.plus, BlendMode.modulate, //
  };

  void _see(String shape, Size size, Paint paint) {
    if (paint.shader == null || !paint.isAntiAlias || paint.maskFilter != null || _aside.contains(paint.blendMode)) return;
    final creator = painting.last.debugCreator;
    shapes.add((owner: creator is DebugCreator ? creator.element.debugGetCreatorChain(12) : '${painting.last}', shape: shape, size: size));
  }

  @override
  void drawRect(Rect rect, Paint paint) => _see('rect', rect.size, paint);
  @override
  void drawRRect(RRect rrect, Paint paint) {
    // As the engine takes it: radii that don't fit are cut down together first, and a corner without one of them has none.
    final own = rrect.scaleRadii();
    final corners = [own.tlRadius, own.trRadius, own.blRadius, own.brRadius];
    bool near(double a, double b) => (a - b).abs() <= .001;
    final plain = corners.every((c) => c.x <= 0 || c.y <= 0);
    final oval = corners.every((c) => near(c.x, corners.first.x) && near(c.y, corners.first.y) && near(c.x, own.width / 2) && near(c.y, own.height / 2));
    if (plain || oval || corners.every((c) => near(c.x, c.y))) _see('rrect', rrect.outerRect.size, paint);
  }

  @override
  void drawRSuperellipse(RSuperellipse shape, Paint paint) => _see('superellipse', shape.outerRect.size, paint);
  @override
  void drawCircle(Offset c, double radius, Paint paint) => _see('circle', Size.square(radius * 2), paint);
  @override
  void drawOval(Rect rect, Paint paint) => _see('oval', rect.size, paint);
  @override
  void drawLine(Offset p1, Offset p2, Paint paint) => _see('line', Rect.fromPoints(p1, p2).size, paint);

  // What a painter asks of the canvas, and one that only records has no answer to.
  @override
  Rect getLocalClipBounds() => Rect.largest;
  @override
  Rect getDestinationClipBounds() => Rect.largest;
  @override
  Float64List getTransform() => Matrix4.identity().storage;
}
