import 'dart:async';

import 'package:flutter/widgets.dart';

import 'motion.dart';

/// A Copy that says it was done: [say] is for its press, and for a moment after it `said` is true ([CopyMark] draws
/// it). Where nothing moves it stays as it is, and the words shown at the foot say it alone.
class CopyAnswer extends StatefulWidget {
  const CopyAnswer({super.key, required this.builder});
  final Widget Function(BuildContext context, bool said, VoidCallback say) builder;

  /// How long the tick stands.
  static const moment = Duration(milliseconds: 1400);

  @override
  State<CopyAnswer> createState() => _CopyAnswerState();
}

class _CopyAnswerState extends State<CopyAnswer> {
  Timer? _over;

  void _say() {
    if (!mounted || Pace.still(context)) return;
    _over?.cancel();
    setState(() => _over = Timer(CopyAnswer.moment, () => setState(() => _over = null)));
  }

  @override
  void dispose() {
    _over?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _over != null, _say);
}

/// **Trace.** The two sheets of a Copy ([child]), and the tick drawn in their place while [said].
class CopyMark extends StatelessWidget {
  const CopyMark({super.key, required this.said, required this.size, required this.color, required this.child});
  final bool said;
  final double size;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.center,
    children: [
      AnimatedOpacity(opacity: said ? 0 : 1, duration: Pace.time(context, said ? Pace.touch : Pace.small), child: child),
      Unfold(room: false, rise: 0, ms: Pace.small, child: said ? DrawnTick(size: size, color: color) : null),
    ],
  );
}
