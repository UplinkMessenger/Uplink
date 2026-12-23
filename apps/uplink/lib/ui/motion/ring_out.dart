import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'motion.dart';

/// **Trace**, going out: rings that leave a face while it is being rung, two and then a rest, as a phone rings. Each
/// starts at the face's own edge and is thinner and fainter the further it gets, as the logo's line is. They go for as
/// long as [ringing] says and not a frame longer; those on their way when it stops go on to their end.
class RingOut extends StatefulWidget {
  const RingOut({super.key, required this.ringing, required this.color, this.corner, this.reach = .95, required this.child});
  final bool ringing;
  final Color color;

  /// The corner of a face that is not round.
  final double? corner;

  /// How far out they go, in halves of the face.
  final double reach;
  final Widget child;

  /// From one pair to the next, how long into that the first leaves (whoever is rung is on their way to their place
  /// until then) and the second after it, and how long one ring is on its way: milliseconds.
  static const every = 2400, first = 460, second = 320, way = 1500;

  @override
  State<RingOut> createState() => _RingOutState();
}

class _RingOutState extends State<RingOut> with SingleTickerProviderStateMixin {
  AnimationController? _clock;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _follow();
  }

  @override
  void didUpdateWidget(RingOut old) {
    super.didUpdateWidget(old);
    if (old.ringing != widget.ringing) _follow();
  }

  void _follow() {
    final still = Pace.still(context);
    if (still) {
      _clock?.reset();
    } else if (widget.ringing) {
      final clock = _clock ??= AnimationController(vsync: this, duration: const Duration(milliseconds: RingOut.every));
      if (!clock.isAnimating) clock.repeat();
    } else if (_clock?.isAnimating ?? false) {
      // Nobody is rung any more: these two are the last.
      _clock!.forward().whenCompleteOrCancel(() {
        if (mounted && !widget.ringing) setState(() => _clock!.value = 0);
      });
    }
  }

  @override
  void dispose() {
    _clock?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final clock = _clock;
    return ApartPaint(
      clock: clock,
      // Where nothing may move, one ring stands round whoever is rung.
      painter: clock == null || !clock.isAnimating ? (widget.ringing ? _Rings(null, widget.color, widget.corner, widget.reach) : null) : _Rings(clock, widget.color, widget.corner, widget.reach),
      child: widget.child,
    );
  }
}

class _Rings extends CustomPainter {
  _Rings(this.clock, this.color, this.corner, this.reach) : super(repaint: clock);
  final AnimationController? clock;
  final Color color;
  final double? corner;
  final double reach;

  @override
  void paint(Canvas canvas, Size size) {
    final now = clock;
    if (now == null) return _ring(canvas, size, .12, .45);
    final ms = now.value * RingOut.every - RingOut.first;
    for (final late in const [0, RingOut.second]) {
      final t = (ms - late) / RingOut.way;
      if (t <= 0 || t >= 1) continue;
      final way = Pace.arrive.transform(t);
      _ring(canvas, size, way, (1 - t) * (late == 0 ? .75 : .5));
    }
  }

  void _ring(Canvas canvas, Size size, double way, double light) {
    final out = size.shortestSide / 2 * reach * way, box = (Offset.zero & size).inflate(out);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3 - 2.2 * way
      ..color = color.withValues(alpha: color.a * light);
    final round = corner;
    canvas.drawRRect(RRect.fromRectAndRadius(box, Radius.circular(round == null ? box.shortestSide / 2 : math.min(round + out, box.shortestSide / 2))), pen);
  }

  @override
  bool shouldRepaint(_Rings old) => old.clock != clock || old.color != color || old.corner != corner || old.reach != reach;
}
