import 'package:flutter/widgets.dart';

import 'motion.dart';

/// A colour that eases to its next one: the ink of a thing whose ground has only just set out for it. What is beside it
/// is not painted again for it.
class Toned extends StatelessWidget {
  const Toned(this.color, {super.key, required this.builder, this.ms = Pace.small});
  final Color color;
  final int ms;
  final Widget Function(BuildContext context, Color color) builder;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<Color?>(
    tween: ColorTween(end: color),
    duration: Pace.time(context, ms),
    curve: Curves.easeOut,
    builder: (context, now, _) => Apart(on: now != null && now != color, child: builder(context, now ?? color)),
  );
}
