import 'package:flutter/widgets.dart';

import 'motion.dart';

/// **Trace.** The tick on what is chosen: it is drawn in when it is picked and drawn back out when it is not. At rest it
/// is [child], the look's own tick, or nothing.
class PickTick extends StatelessWidget {
  const PickTick({super.key, required this.on, required this.size, required this.color, required this.child, this.width = 2});
  final bool on;
  final double size, width;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: on ? 1 : 0),
    duration: Pace.time(context, on ? Pace.medium : Pace.touch),
    curve: on ? Pace.arrive : Pace.leave,
    child: child,
    builder: (_, v, child) => v == 1 ? child! : ApartPaint(on: v > 0, size: Size.square(size), painter: TickPainter(AlwaysStoppedAnimation(v), color, width: width)),
  );
}

/// The round (or, for any number of them, the square) that is picked: its ground fills and its [tick] is drawn.
class PickMark extends StatelessWidget {
  const PickMark({super.key, required this.on, required this.side, required this.ground, required this.edge, required this.line, required this.tick, this.corner});
  final bool on;
  final double side, line;

  /// Its ground once picked, and its line until then.
  final Color ground, edge;
  final PickTick tick;

  /// The corners of a square one; null is a round one.
  final double? corner;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: Pace.time(context, Pace.small),
    width: side,
    height: side,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: on ? ground : ground.withValues(alpha: 0),
      shape: corner == null ? BoxShape.circle : BoxShape.rectangle,
      borderRadius: corner == null ? null : BorderRadius.circular(corner!),
      border: Border.all(color: on ? ground : edge, width: line),
    ),
    child: tick,
  );
}
