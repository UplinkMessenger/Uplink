import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../art/app_icon.dart';
import 'fold.dart';
import 'lifted.dart';
import 'pace.dart';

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

/// Your message's ticks. Each step is drawn as it happens: the clock gives way to one tick, a second is drawn beside
/// it when the message arrives, and the read colour runs along both. At rest they are the app's own icons.
class MessageTicks extends StatefulWidget {
  const MessageTicks({super.key, required this.state, required this.size, required this.stroke, required this.ink, required this.read});

  /// The message's: 'sending', 'waiting', 'sent', 'delivered' or 'read'.
  final String state;
  final double size, stroke;
  final Color ink, read;

  @override
  State<MessageTicks> createState() => _MessageTicksState();
}

class _MessageTicksState extends State<MessageTicks> with SingleTickerProviderStateMixin {
  AnimationController? _clock;
  int _from = 0;

  static int _step(String s) => switch (s) { 'sending' || 'waiting' => 0, 'delivered' => 2, 'read' => 3, _ => 1 };

  @override
  void didUpdateWidget(MessageTicks old) {
    super.didUpdateWidget(old);
    final was = _step(old.state), now = _step(widget.state);
    if (was == now) return;
    final time = Pace.time(context, now - was > 1 ? 520 : Pace.large);
    if (now < was || time == Duration.zero) {
      _clock?.value = 1;
      return;
    }
    _from = was;
    (_clock ??= AnimationController(vsync: this)
          ..addStatusListener((s) {
            if (s == AnimationStatus.completed && mounted) setState(() {});
          }))
      ..duration = time
      ..forward(from: 0);
  }

  @override
  void dispose() {
    _clock?.dispose();
    super.dispose();
  }

  Widget _icon(int step) => AppIcon(
        switch (step) { 0 => Lucide.clock, 1 => Lucide.check, _ => Lucide.checkCheck },
        size: widget.size,
        strokeWidth: widget.stroke,
        wash: false,
        color: step == 3 ? widget.read : widget.ink,
      );

  @override
  Widget build(BuildContext context) {
    final step = _step(widget.state), clock = _clock;
    if (clock == null || !clock.isAnimating) return _icon(step);
    return SizedBox.square(
      dimension: widget.size,
      child: Stack(children: [
        if (_from == 0)
          FadeTransition(
            opacity: clock.drive(Tween(begin: 1.0, end: 0.0).chain(CurveTween(curve: const Interval(0, .35)))),
            child: ScaleTransition(scale: clock.drive(Tween(begin: 1.0, end: .7).chain(CurveTween(curve: const Interval(0, .35)))), child: _icon(0)),
          ),
        Positioned.fill(child: CustomPaint(painter: _TicksPainter(clock, _from, step, widget.ink, widget.read))),
      ]),
    );
  }
}

/// The icons' own ticks as lines, on their 256 grid, so the drawing ends exactly on them.
class _TicksPainter extends CustomPainter {
  _TicksPainter(this.clock, this.from, this.to, this.ink, this.read) : super(repaint: clock);
  final Animation<double> clock;
  final int from, to;
  final Color ink, read;

  static const _one = [Offset(40, 144), Offset(96, 200), Offset(224, 72)];
  static const _first = [Offset(16, 130.3), Offset(54.4, 168), Offset(144, 80)];
  static const _second = [Offset(126, 144), Offset(150.4, 168), Offset(240, 80)];

  static double _part(double t, double a, double b) => Pace.arrive.transform(((t - a) / (b - a)).clamp(0.0, 1.0));

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 256, size.height / 256);
    final t = clock.value;
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 16
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    void draw(List<Offset> p, double much, Color color) {
      if (much <= 0) return;
      final path = Path()..addPolygon(p, false);
      final whole = path.computeMetrics().first;
      canvas.drawPath(whole.extractPath(0, whole.length * much), pen..color = color);
    }

    // The first tick is there, or is drawn; it moves over as the second comes.
    final drawn = from == 0 ? _part(t, .1, to > 1 ? .55 : 1) : 1.0;
    final pair = to < 2 ? 0.0 : from >= 2 ? 1.0 : _part(t, from == 0 ? .4 : 0, .8);
    final first = [for (var i = 0; i < 3; i++) Offset.lerp(_one[i], _first[i], pair)!];
    draw(first, drawn, ink);
    if (to >= 2) draw(_second, from >= 2 ? 1 : _part(t, from == 0 ? .5 : .2, 1), ink);
    if (to == 3) {
      final colour = _part(t, from >= 2 ? 0 : .5, 1);
      draw(first, (colour * 1.6).clamp(0, 1), read);
      draw(_second, ((colour - .3) / .7).clamp(0, 1), read);
    }
  }

  @override
  bool shouldRepaint(_TicksPainter old) => old.clock != clock || old.from != from || old.to != to || old.ink != ink || old.read != read;
}
