import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../me/call_sign.dart';

export '../../me/call_sign.dart' show CallSign;

/// The mark, round [child] where there is one. It sounds once as it first shows: each arc is lit with its note.
class SignMark extends StatefulWidget {
  const SignMark({super.key, required this.name, required this.size, this.child, this.colour, this.wait = 0, this.still = false, this.showTracks = false, this.solo});
  final bool still;
  final int? solo;
  /// Give all eight pitch guides extra contrast in the popup.
  final bool showTracks;
  final String name;
  final double size;
  final Widget? child;
  final Color? colour;
  final int wait;

  /// When each one sounded, for the film's own sound.
  static void Function(String name, int wait)? sounded;

  @override
  State<SignMark> createState() => _SignMarkState();
}

class _SignMarkState extends State<SignMark> with SingleTickerProviderStateMixin {
  late CallSign _sign = CallSign(widget.name);
  late final _clock = AnimationController(vsync: this);

  void _play() {
    _clock
      ..duration = Duration(milliseconds: widget.wait + (_sign.length * 1000).round() + 700)
      ..value = widget.still ? 1 : 0;
    if (widget.still) return;
    _clock.forward();
    SignMark.sounded?.call(widget.name, widget.wait);
  }

  @override
  void initState() {
    super.initState();
    _play();
  }

  @override
  void didUpdateWidget(SignMark old) {
    super.didUpdateWidget(old);
    if (old.name == widget.name && old.still == widget.still && old.wait == widget.wait) return;
    _sign = CallSign(widget.name);
    _play();
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return CustomPaint(
      painter: _SignPainter(_sign, _clock, widget.wait, widget.child != null, widget.showTracks, widget.solo, widget.colour ?? t.color('app-ink'), widget.colour ?? t.color('app-ink')),
      child: SizedBox.square(dimension: widget.size, child: widget.child == null ? null : Center(child: widget.child)),
    );
  }
}

class _SignPainter extends CustomPainter {
  _SignPainter(this.sign, this.clock, this.wait, this.round, this.showTracks, this.solo, this.colour, this.ink) : super(repaint: clock);
  final CallSign sign;
  final Animation<double> clock;
  final int wait;

  /// Round a face: all of it in the rim. By itself it has the whole circle.
  final bool round;
  final int? solo;
  final bool showTracks;
  final Color colour, ink;

  @override
  void paint(Canvas canvas, Size size) {
    final now = clock.value * ((clock as AnimationController).duration!.inMilliseconds / 1000) - wait / 1000;
    final middle = size.center(Offset.zero), out = size.shortestSide / 2;
    final inner = !round ? out * .3 : showTracks ? out * .48 : out * .77;
    final thick = !round ? out * .062 : math.max(1.7, out * (showTracks ? .043 : .042));
    double ring(int step) => inner + (out - inner - thick / 2) * step / 7;
    if (!round || showTracks) {
      final guide = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = showTracks ? .9 : .6
        ..color = ink.withValues(alpha: showTracks ? .18 : .09);
      for (var s = 0; s < 8; s++) {
        canvas.drawCircle(middle, ring(s), guide);
      }
    }
    if (!round) canvas.drawCircle(middle, out * .05, Paint()..color = ink.withValues(alpha: .8));
    const gap = .16;
    for (final (index, n) in sign.notes.indexed) {
      final from = -math.pi / 2 + n.at / sign.length * math.pi * 2 + gap / 2, sweep = n.long / sign.length * math.pi * 2 - gap;
      final said = solo != null ? 1.0 : ((now - n.at) / (n.long * .8)).clamp(0.0, 1.0);
      final rung = solo != null ? (solo == index ? 1.0 : 0.0) : now < n.at ? 0.0 : math.exp(-(now - n.at) * 4.2);
      final box = Rect.fromCircle(center: middle, radius: ring(n.step) + (round ? 0 : 1.6 * rung));
      Paint pen(double w, Color c) => Paint()..style = PaintingStyle.stroke..strokeWidth = w..strokeCap = StrokeCap.round..color = c;
      if (said <= 0) continue;
      final to = sweep * Curves.easeOut.transform(said);
      if (rung > .02) canvas.drawArc(box, from, to, false, pen(thick * 3.4, colour.withValues(alpha: .75 * rung))..maskFilter = MaskFilter.blur(BlurStyle.normal, round ? 3.5 : out * .06)..blendMode = BlendMode.plus);
      canvas.drawArc(box, from, to, false, pen(thick * (1 + .35 * rung), Color.lerp(ink.withValues(alpha: round ? .8 : .92), Color.lerp(colour, const Color(0xffffffff), .5)!, rung)!));
    }
  }

  @override
  bool shouldRepaint(_SignPainter old) => old.sign != sign || old.colour != colour || old.round != round || old.showTracks != showTracks || old.solo != solo;
}
