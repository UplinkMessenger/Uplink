import 'package:flutter/widgets.dart';

import '../../art/app_icon.dart';
import 'motion.dart';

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
