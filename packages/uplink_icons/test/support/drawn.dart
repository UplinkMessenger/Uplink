import 'dart:ui';

import 'package:uplink_icons/svg_path.dart';

/// The box of what [d] draws: the points along its outline. `Path.getBounds` is wider, since it takes in the control
/// points of every curve, which a curve does not reach.
Rect drawn(String d) {
  double? left, top, right, bottom;
  for (final metric in parseSvgPath(d).computeMetrics()) {
    final steps = (metric.length * 4).ceil().clamp(1, 4000);
    for (var i = 0; i <= steps; i++) {
      final at = metric.getTangentForOffset(metric.length * i / steps)!.position;
      left = left == null || at.dx < left ? at.dx : left;
      right = right == null || at.dx > right ? at.dx : right;
      top = top == null || at.dy < top ? at.dy : top;
      bottom = bottom == null || at.dy > bottom ? at.dy : bottom;
    }
  }
  return left == null ? Rect.zero : Rect.fromLTRB(left, top!, right!, bottom!);
}
