import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../tokens/overrides.dart';

/// Rects are measured in segment widths from the logical start. The leading
/// edge gets there first, the trailing edge catches up. A reversal starts at
/// both current edges, preserving the shape even mid-flight.
class LiquidSegmentTween extends RectTween {
  LiquidSegmentTween({required Rect end, required this.mode}) : super(end: end);
  final LiquidMotion mode;

  @override
  Rect lerp(double t) {
    final target = end!;
    final start = begin ?? target;
    final distance = (target.center.dx - start.center.dx).abs();
    final stretch = math.min(distance * .38, mode == LiquidMotion.playful ? .55 : .32) * 4 * t * (1 - t);
    final rect = Rect.lerp(start, target, t)!;
    return Rect.fromLTRB(
      math.max(math.min(start.left, target.left), rect.left - stretch * .5),
      0,
      math.min(math.max(start.right, target.right), rect.right + stretch * .5),
      1,
    );
  }
}

/// A shared, direction-aware selection background. Put in a Positioned.fill
/// behind equal-width segments so label layout and hit targets stay fixed.
class LiquidSelection extends StatelessWidget {
  const LiquidSelection({super.key, required this.count, required this.index, required this.child});
  final int count, index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mode = LiquidMotion.of(context);
    final target = Rect.fromLTWH(index.toDouble(), 0, 1, 1);
    return TweenAnimationBuilder<Rect?>(
      key: ValueKey((mode, count)),
      tween: LiquidSegmentTween(end: target, mode: mode),
      duration: mode == LiquidMotion.off ? Duration.zero : Duration(milliseconds: mode == LiquidMotion.playful ? 350 : 285),
      curve: Curves.easeInOutCubic,
      child: child,
      builder: (context, rect, child) {
        final width = rect!.width.clamp(1.0, count.toDouble());
        final along = count <= width ? 0.0 : (rect.left / (count - width)).clamp(0.0, 1.0);
        return FractionallySizedBox(widthFactor: width / count, heightFactor: 1, alignment: AlignmentDirectional(along * 2 - 1, 0), child: child);
      },
    );
  }
}
