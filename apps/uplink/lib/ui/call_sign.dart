/// Call signs: a sound and a mark that are only one person's. A draft, waiting for the app's notification sound.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

/// Someone's call sign: four short notes made from their name, and the same four drawn as arcs round a circle. Read
/// round from the top the mark is the tune: further out is higher, longer is longer.
class CallSign {
  CallSign(this.name) {
    final r = _Seeded('sign $name');
    final beats = const [[.14, .14, .14, .5], [.24, .12, .24, .46], [.12, .24, .12, .56], [.2, .2, .1, .5]][(r.next() * 3.99).floor()];
    var at = 0.0, step = (r.next() * 5).floor() + 1;
    for (var i = 0; i < 4; i++) {
      notes.add((at: at, long: beats[i], step: step));
      at += beats[i];
      var by = const [-5, -4, -3, -2, 2, 3, 4, 5][(r.next() * 7.99).floor()];
      if (step + by < 0 || step + by > 7) by = -by;
      step = (step + by).clamp(0, 7);
    }
    length = at;
  }
  final String name;

  /// Off until the app's own notification sound is chosen: the notes are to be rebuilt round that sound, and the app
  /// plays nothing for them yet. Only the film turns it on (test/motion/call_sign_film.dart).
  static bool on = false;

  final notes = <({double at, double long, int step})>[];
  late final double length;

  /// The pitch of a step: five notes to the octave, so any four of them agree. The scale and the first note are to be
  /// the notification sound's own.
  static double hertz(int step) => 392 * math.pow(2, const [0, 2, 4, 7, 9, 12, 14, 16][step] / 12).toDouble();
}

/// The mark, round [child] where there is one. It sounds once as it first shows: each arc is lit with its note.
class SignMark extends StatefulWidget {
  const SignMark({super.key, required this.name, required this.size, this.child, this.colour, this.wait = 0});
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
      ..forward(from: 0);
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
    if (old.name == widget.name) return;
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
      painter: _SignPainter(_sign, _clock, widget.wait, widget.child != null, widget.colour ?? t.color('app-ink'), t.color('app-ink')),
      child: SizedBox.square(dimension: widget.size, child: widget.child == null ? null : Center(child: widget.child)),
    );
  }
}

class _SignPainter extends CustomPainter {
  _SignPainter(this.sign, this.clock, this.wait, this.round, this.colour, this.ink) : super(repaint: clock);
  final CallSign sign;
  final Animation<double> clock;
  final int wait;

  /// Round a face: all of it in the rim. By itself it has the whole circle.
  final bool round;
  final Color colour, ink;

  @override
  void paint(Canvas canvas, Size size) {
    final now = clock.value * ((clock as AnimationController).duration!.inMilliseconds / 1000) - wait / 1000;
    final middle = size.center(Offset.zero), out = size.shortestSide / 2;
    final inner = round ? out * .77 : out * .3, thick = round ? 1.7 : out * .062;
    double ring(int step) => inner + (out - inner - thick / 2) * step / 7;
    if (!round) {
      for (var s = 0; s < 8; s++) {
        canvas.drawCircle(middle, ring(s), Paint()..style = PaintingStyle.stroke..strokeWidth = .6..color = ink.withValues(alpha: .09));
      }
      canvas.drawCircle(middle, out * .05, Paint()..color = ink.withValues(alpha: .8));
    }
    const gap = .16;
    for (final n in sign.notes) {
      final from = -math.pi / 2 + n.at / sign.length * math.pi * 2 + gap / 2, sweep = n.long / sign.length * math.pi * 2 - gap;
      final said = ((now - n.at) / (n.long * .8)).clamp(0.0, 1.0), rung = now < n.at ? 0.0 : math.exp(-(now - n.at) * 4.2);
      final box = Rect.fromCircle(center: middle, radius: ring(n.step) + (round ? 0 : 1.6 * rung));
      Paint pen(double w, Color c) => Paint()..style = PaintingStyle.stroke..strokeWidth = w..strokeCap = StrokeCap.round..color = c;
      if (said <= 0) continue;
      final to = sweep * Curves.easeOut.transform(said);
      if (rung > .02) canvas.drawArc(box, from, to, false, pen(thick * 3.4, colour.withValues(alpha: .75 * rung))..maskFilter = MaskFilter.blur(BlurStyle.normal, round ? 3.5 : out * .06)..blendMode = BlendMode.plus);
      canvas.drawArc(box, from, to, false, pen(thick * (1 + .35 * rung), Color.lerp(ink.withValues(alpha: round ? .8 : .92), Color.lerp(colour, const Color(0xffffffff), .5)!, rung)!));
    }
  }

  @override
  bool shouldRepaint(_SignPainter old) => old.sign != sign || old.colour != colour;
}

/// The same numbers for the same words on every device, so a sign is the same wherever it is heard.
class _Seeded {
  _Seeded(String seed) : _at = _of(seed);
  int _at;
  static int _of(String s) {
    var h = 0x811c9dc5;
    for (final c in s.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h | 1;
  }

  double next() {
    _at ^= (_at << 13) & 0xffffffff;
    _at ^= _at >> 17;
    _at ^= (_at << 5) & 0xffffffff;
    return _at / 0xffffffff;
  }
}
