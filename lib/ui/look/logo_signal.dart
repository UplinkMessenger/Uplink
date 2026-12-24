import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../motion/motion.dart';

/// Home's answer to a pointer and a press, in place of the ground every other control has under a pointer: that one is
/// cut to a control's shape, and the logo is a bare mark, which has none. Picked by Matt of five (2026-12-22).
///
/// [pointed] at, a thin line sets out from the bubble's tail, goes up both its sides and meets over its tip; let go of,
/// it goes back the way it came. Each time [sent] goes up, a press, the line leaves the logo as a signal does: outwards
/// in the logo's own shape, a second one after it, both gone within the time any one movement has. The line does not
/// come back until the pointer has been away.
///
/// [child] is Uplink's mark as `uplinkLogoIcon` has it, as wide as this is. It is never built or painted for the line.
class LogoSignal extends StatefulWidget {
  const LogoSignal({super.key, required this.pointed, required this.sent, required this.color, this.far = 60, required this.child});
  final bool pointed;
  final int sent;
  final Color color;

  /// How far out the signal goes, on the mark's own grid (it is 246 across): less where there is less room round it.
  final double far;
  final Widget child;

  /// The line by itself, a little outside a mark [wide] across, on the mark's own [grid] about [middle].
  static final Path line = _Lines._around(8).$1;
  static const wide = 246.0, middle = Offset(128, 127.5);

  @override
  State<LogoSignal> createState() => _LogoSignalState();
}

class _LogoSignalState extends State<LogoSignal> with TickerProviderStateMixin {
  // Made when there is something to say. A logo nobody points at has no clock.
  AnimationController? _line, _out;

  /// How much of the line there was when it was sent.
  double _had = 0;

  static const _drawn = 460, _gone = 600;

  AnimationController _clock() => AnimationController(vsync: this)..addStatusListener((_) => setState(() {}));

  @override
  void didUpdateWidget(LogoSignal old) {
    super.didUpdateWidget(old);
    if (widget.sent != old.sent) _send();
    if (widget.pointed != old.pointed) _point();
  }

  void _point() {
    final line = _line ??= _clock();
    final time = Pace.time(context, _drawn);
    if (time == Duration.zero) {
      line.value = widget.pointed ? 1 : 0;
      return;
    }
    line
      ..duration = time
      ..reverseDuration = time * Pace.leaving;
    widget.pointed ? line.forward() : line.reverse();
  }

  void _send() {
    final time = Pace.time(context, _gone);
    // One on its way goes on: another begun in its place would put it out half way.
    if (time == Duration.zero || (_out?.isAnimating ?? false)) return;
    _had = _Lines.drawn(_line?.value ?? 0);
    _line?.value = 0;
    (_out ??= _clock())
      ..duration = time
      ..forward(from: 0);
  }

  @override
  void dispose() {
    _line?.dispose();
    _out?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final line = _line, out = _out, sending = out?.isAnimating ?? false;
    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        ApartPaint(
          on: sending || (line?.isAnimating ?? false),
          painter: sending || !(line?.isDismissed ?? true) ? _Lines(line, sending ? out : null, _had, widget.far, widget.color) : null,
        ),
        widget.child,
      ],
    );
  }
}

class _Lines extends CustomPainter {
  _Lines(this.line, this.out, this.had, this.far, this.color) : super(repaint: Listenable.merge([line, out]));
  final AnimationController? line, out;
  final double had, far;
  final Color color;

  /// Where the line lies while the pointer is on the logo, and how thick it is there and at the end of its way.
  static const _rest = 17.0, _thick = 8.0, _thin = 3.0;

  static double drawn(double t) => 1 - math.pow(1 - t, 2.2).toDouble();

  @override
  void paint(Canvas canvas, Size size) {
    // The mark is 246 of its grid's 256 across, and as wide as this.
    canvas
      ..save()
      ..scale(size.width / 246)
      ..translate(-5, -5);
    final sent = out?.value;
    if (sent != null) {
      final first = (sent / .8).clamp(0.0, 1.0), second = ((sent - .2) / .8).clamp(0.0, 1.0);
      double at(double from, double to, double t) => from + (to - from) * t;
      // What was not drawn yet when it was sent is drawn as it goes.
      _draw(canvas, at(_rest, far, Pace.arrive.transform(first)), at(_thick, _thin, first), 1 - first, had + (1 - had) * drawn((sent / .25).clamp(0.0, 1.0)));
      if (second > 0) _draw(canvas, at(4, far * .68, Pace.arrive.transform(second)), at(_thick, _thin, second), .7 * (1 - second), 1);
    }
    final here = drawn(line?.value ?? 0);
    if (here > 0) _draw(canvas, _rest, _thick, 1, here);
    canvas.restore();
  }

  /// The bubble's outline, [gap] outside it: [much] of the way from its tail, up both sides, to its tip.
  void _draw(Canvas canvas, double gap, double width, double light, double much) {
    if (light <= .004) return;
    final (edge, tail) = _around(gap);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..color = color.withValues(alpha: color.a * light);
    if (much >= 1) {
      canvas.drawPath(edge, pen);
      return;
    }
    final m = edge.computeMetrics().first;
    canvas.drawPath(m.extractPath(tail * (1 - much), tail + (m.length - tail) * much), pen);
  }

  /// The bubble in straight edges, clockwise from its tip, on the grid `uplinkLogoIcon` is drawn on; the tail's place in it.
  static const _bubble = [Offset(110, 33), Offset(110, 60.5), Offset(175, 60.5), Offset(251, 128), Offset(238, 194), Offset(73, 194), Offset(75, 222), Offset(49, 197), Offset(26, 197), Offset(5, 176), Offset(31, 60.5), Offset(84, 60.5)];
  static const _tail = 6;

  static Offset _to(Offset a, Offset b) => (b - a) / (b - a).distance;

  /// The bubble so much larger all round, its corners rounded, from its tip; and how far along it the tail is. Its two
  /// sharp points stay points, shorter than edges carried on to where they meet would have them.
  static (Path, double) _around(double gap) {
    const n = 12;
    final out = [
      for (var i = 0; i < n; i++)
        () {
          final a = _to(_bubble[(i + n - 1) % n], _bubble[i]), b = _to(_bubble[i], _bubble[(i + 1) % n]);
          final away = Offset(a.dy + b.dy, -a.dx - b.dx), long = away.distance;
          return _bubble[i] + away / long * math.min(1.75, 2 / long) * gap;
        }(),
    ];
    final round = 9 + gap * .35, path = Path();
    var tail = 0.0;
    for (var i = 0; i < n; i++) {
      final p = out[i], a = out[(i + n - 1) % n], b = out[(i + 1) % n], back = _to(p, a), on = _to(p, b);
      final turn = math.acos((back.dx * on.dx + back.dy * on.dy).clamp(-1.0, 1.0));
      final r = math.min(round / math.tan(turn / 2) * .9, math.min((a - p).distance, (b - p).distance) * .45);
      final from = p + back * r, to = p + on * r;
      if (i == 0) {
        path.moveTo(from.dx, from.dy);
      } else {
        path.lineTo(from.dx, from.dy);
        if (i == _tail) tail = path.computeMetrics().first.length;
      }
      path.quadraticBezierTo(p.dx, p.dy, to.dx, to.dy);
    }
    return (path..close(), tail);
  }

  @override
  bool shouldRepaint(_Lines old) => old.line != line || old.out != out || old.had != had || old.far != far || old.color != color;
}
