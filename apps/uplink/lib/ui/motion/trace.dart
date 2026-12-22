import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'motion.dart';

/// What a [TraceBorder] is saying.
enum Trace { none, busy, done }

/// **Trace.** A thin line of light along the edge of something at work: it runs while [state] is [Trace.busy], and
/// closes round the whole edge at [Trace.done] and lets go.
class TraceBorder extends StatefulWidget {
  const TraceBorder({super.key, required this.state, required this.child, required this.color, this.radius = 999, this.width = 1.5, this.inset = 0});
  final Trace state;
  final Widget child;
  final Color color;
  final double radius, width, inset;

  @override
  State<TraceBorder> createState() => _TraceBorderState();
}

class _TraceBorderState extends State<TraceBorder> with TickerProviderStateMixin {
  // Made when there is something to say. A pill at rest has no clock.
  AnimationController? _run, _close;

  static const _lap = 1700;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync(null);
  }

  @override
  void didUpdateWidget(TraceBorder old) {
    super.didUpdateWidget(old);
    if (widget.state != old.state) _sync(old.state);
  }

  void _sync(Trace? before) {
    if (Pace.still(context)) {
      _run?.stop();
      _close?.value = 1;
      return;
    }
    if (widget.state == Trace.busy) {
      _close?.reset();
      final run = _run ??= AnimationController(vsync: this, duration: const Duration(milliseconds: _lap));
      if (!run.isAnimating) run.repeat();
    } else {
      if (widget.state == Trace.done && before == Trace.busy) {
        (_close ??= AnimationController(vsync: this, duration: const Duration(milliseconds: 620))
              ..addStatusListener((s) {
                if (s != AnimationStatus.completed) return;
                _run?.stop();
                if (mounted) setState(() {});
              }))
            .forward(from: 0);
      } else {
        _run?.stop();
      }
    }
  }

  @override
  void dispose() {
    _run?.dispose();
    _close?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = Pace.still(context);
    final run = _run, close = _close;
    return ApartPaint(
      // Only while it runs: a line that is simply lit is part of what it is round.
      on: widget.state == Trace.busy ? !still : close?.isAnimating ?? false,
      foregroundPainter: widget.state == Trace.none || (run == null && !(still && widget.state == Trace.busy))
          ? null
          : _Edge(run, close, widget.state, widget.color, widget.radius, widget.width, widget.inset, still),
      child: widget.child,
    );
  }
}

class _Edge extends CustomPainter {
  _Edge(this.run, this.close, this.state, this.color, this.radius, this.width, this.inset, this.still)
    : super(repaint: Listenable.merge([run, close]));
  final AnimationController? run, close;
  final Trace state;
  final Color color;
  final double radius, width, inset;
  final bool still;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(inset + width / 2);
    if (rect.isEmpty) return;
    final r = math.min(radius, rect.shortestSide / 2);
    final edge = _fromTop(rect, r);
    final path = edge.computeMetrics().first;
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = width;
    if (still) {
      // No movement asked for: the edge is simply lit while there is work.
      canvas.drawPath(edge, pen..color = color.withValues(alpha: .55));
      return;
    }
    final head = run?.value ?? 0;
    if (state == Trace.busy) return _comet(canvas, path, pen, head, .3, 1);
    final c = close;
    if (c == null || !c.isAnimating) return;
    // Done: the tail reaches round to meet the head, and the whole edge lights once and lets go.
    final reach = Pace.arrive.transform((c.value / .55).clamp(0.0, 1.0));
    final gone = Curves.easeInOut.transform(((c.value - .5) / .5).clamp(0.0, 1.0));
    _comet(canvas, path, pen, head, .3 + .7 * reach, 1 - gone, flat: reach);
  }

  /// A length of light with a tail: [span] of the edge ending at [head], fading behind it unless [flat].
  void _comet(Canvas canvas, dynamic path, Paint pen, double head, double span, double alpha, {double flat = 0}) {
    const bits = 26;
    final length = path.length as double;
    for (var i = 0; i < bits; i++) {
      final a = head - span * (i + 1) / bits, b = head - span * i / bits;
      final fade = 1 - i / bits;
      final light = (fade * fade * (1 - flat) + flat) * alpha;
      if (light <= .01) continue;
      pen
        ..color = color.withValues(alpha: light * color.a)
        ..strokeCap = StrokeCap.butt;
      var from = (a % 1) * length, to = (b % 1) * length;
      if (to < from) {
        canvas.drawPath(path.extractPath(from, length) as Path, pen);
        from = 0;
      }
      canvas.drawPath(path.extractPath(from, to + .4) as Path, pen);
    }
  }

  /// The rounded edge, drawn from the middle of its top, clockwise.
  static Path _fromTop(Rect r, double k) => Path()
    ..moveTo(r.center.dx, r.top)
    ..lineTo(r.right - k, r.top)
    ..arcToPoint(Offset(r.right, r.top + k), radius: Radius.circular(k))
    ..lineTo(r.right, r.bottom - k)
    ..arcToPoint(Offset(r.right - k, r.bottom), radius: Radius.circular(k))
    ..lineTo(r.left + k, r.bottom)
    ..arcToPoint(Offset(r.left, r.bottom - k), radius: Radius.circular(k))
    ..lineTo(r.left, r.top + k)
    ..arcToPoint(Offset(r.left + k, r.top), radius: Radius.circular(k))
    ..close();

  @override
  bool shouldRepaint(_Edge old) => old.state != state || old.color != color || old.run != run || old.close != close;
}

/// A tick drawn in one stroke. [value] from 0 to 1.
class TickPainter extends CustomPainter {
  TickPainter(this.value, this.color, {this.width = 2, super.repaint});
  final Animation<double> value;
  final Color color;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    final v = value.value.clamp(0.0, 1.0);
    if (v == 0) return;
    final path = Path()
      ..moveTo(size.width * .18, size.height * .53)
      ..lineTo(size.width * .41, size.height * .75)
      ..lineTo(size.width * .83, size.height * .28);
    final m = path.computeMetrics().first;
    canvas.drawPath(
      m.extractPath(0, m.length * v),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(TickPainter old) => old.color != color || old.width != width || old.value != value;
}

/// A tick that draws itself when it arrives.
class DrawnTick extends StatelessWidget {
  const DrawnTick({super.key, required this.size, required this.color, this.width = 2, this.delay = 0});
  final double size, width;
  final Color color;
  final double delay;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: Pace.time(context, Pace.large),
    curve: Interval(delay, 1, curve: Pace.arrive),
    builder: (_, v, _) => CustomPaint(size: Size.square(size), painter: TickPainter(AlwaysStoppedAnimation(v), color, width: width)),
  );
}

/// A rounded edge over its own ground, drawn from the middle of its top down both sides at once. [value] from 0 to 1.
class EdgeDrawn extends CustomPainter {
  EdgeDrawn(this.value, {required this.line, required this.ground, required this.radius, this.width = 2});
  final double value, radius, width;
  final Color line, ground;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(width / 2);
    if (rect.isEmpty) return;
    final r = math.min(radius, rect.shortestSide / 2);
    canvas.drawRRect(RRect.fromRectAndRadius(rect, Radius.circular(r)), Paint()..color = ground);
    final m = _Edge._fromTop(rect, r).computeMetrics().first;
    final half = m.length / 2 * value.clamp(0.0, 1.0);
    final pen = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(m.extractPath(0, half), pen);
    canvas.drawPath(m.extractPath(m.length - half, m.length), pen);
  }

  @override
  bool shouldRepaint(EdgeDrawn old) => old.value != value || old.line != line || old.ground != ground || old.radius != radius;
}

/// Something went through: a ring drawn round, then the tick in it.
class DrawnSeal extends StatelessWidget {
  const DrawnSeal({super.key, required this.size, required this.color, this.width = 2});
  final double size, width;
  final Color color;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: Pace.time(context, 560),
    builder: (_, v, child) {
      final ring = Pace.arrive.transform((v / .7).clamp(0.0, 1.0)), tick = Pace.arrive.transform(((v - .3) / .7).clamp(0.0, 1.0));
      return CustomPaint(
        painter: _Ring(ring, color, width),
        child: SizedBox.square(dimension: size, child: Center(child: CustomPaint(size: Size.square(size * .54), painter: TickPainter(AlwaysStoppedAnimation(tick), color, width: width)))),
      );
    },
  );
}

class _Ring extends CustomPainter {
  _Ring(this.value, this.color, this.width);
  final double value, width;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final box = (Offset.zero & size).deflate(width / 2);
    canvas.drawOval(box, Paint()..color = color.withValues(alpha: .14 * value));
    canvas.drawArc(box, -math.pi / 2, math.pi * 2 * value, false, Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = width..strokeCap = StrokeCap.round);
  }

  @override
  bool shouldRepaint(_Ring old) => old.value != value || old.color != color;
}

/// A share of a whole as a ring round [child]: the part there is drawn over the faint whole, and goes on or back from
/// where it stood. The first it says is simply there.
class ShareRing extends StatelessWidget {
  const ShareRing({super.key, required this.share, required this.size, required this.color, required this.width, this.ground, this.child});
  final double share, size, width;
  final Color color;
  final Color? ground;
  final Widget? child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: share.clamp(0.0, 1.0)),
    duration: Pace.time(context, 560),
    curve: Pace.arrive,
    builder: (_, v, child) => CustomPaint(painter: _Share(v, color, ground, width), child: child),
    child: SizedBox.square(dimension: size, child: Center(child: child)),
  );
}

class _Share extends CustomPainter {
  _Share(this.value, this.color, this.ground, this.width);
  final double value, width;
  final Color color;
  final Color? ground;

  @override
  void paint(Canvas canvas, Size size) {
    final whole = Offset.zero & size, box = whole.deflate(width / 2);
    if (ground != null) canvas.drawOval(whole, Paint()..color = ground!);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    canvas.drawOval(box, pen..color = color.withValues(alpha: .25));
    if (value > 0) canvas.drawArc(box, -math.pi / 2, math.pi * 2 * value, false, pen..color = color.withValues(alpha: .9));
  }

  @override
  bool shouldRepaint(_Share old) => old.value != value || old.color != color || old.ground != ground;
}

/// So many of so many, as bars side by side: the next one fills along the reading direction.
class CountBars extends StatelessWidget {
  const CountBars({super.key, required this.count, required this.of, required this.color, required this.ground, this.height = 4, this.gap = 3});
  final int count, of;
  final Color color, ground;
  final double height, gap;

  @override
  Widget build(BuildContext context) {
    final back = Directionality.of(context) == TextDirection.rtl;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: count.toDouble()),
      duration: Pace.time(context, 560),
      curve: Pace.arrive,
      builder: (_, v, _) => CustomPaint(size: Size(double.infinity, height), painter: _Bars(v, of, color, ground, gap, back)),
    );
  }
}

class _Bars extends CustomPainter {
  _Bars(this.value, this.of, this.color, this.ground, this.gap, this.back);
  final double value, gap;
  final int of;
  final Color color, ground;
  final bool back;

  @override
  void paint(Canvas canvas, Size size) {
    if (of < 1) return;
    final wide = (size.width - gap * (of - 1)) / of, corner = Radius.circular(size.height / 2);
    for (var n = 0; n < of; n++) {
      final at = (back ? of - 1 - n : n) * (wide + gap);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(at, 0, wide, size.height), corner), Paint()..color = ground);
      final full = wide * (value - n).clamp(0.0, 1.0);
      if (full > 0) canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(back ? at + wide - full : at, 0, full, size.height), corner), Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_Bars old) => old.value != value || old.of != of || old.color != color || old.ground != ground || old.back != back;
}
