/// A voice message drawn as what was said: strands that lie together where it is quiet and open where it is loud
/// (lib/voice/voice_shape.dart). What has been heard is lit in the colour of whoever said it.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../voice/voice_shape.dart';
import '../motion/motion.dart';

class VoiceStrands extends StatefulWidget {
  const VoiceStrands({super.key, required this.shape, required this.through, this.playing = false, required this.ink, required this.colour});
  final VoiceShape shape;

  /// How far it has got, 0 to 1.
  final double through;
  final bool playing;
  final Color ink, colour;

  @override
  State<VoiceStrands> createState() => _VoiceStrandsState();
}

class _VoiceStrandsState extends State<VoiceStrands> with TickerProviderStateMixin {
  // Each moved by itself and painted, not built: a voice playing builds nothing between two of the player's words.
  late final _through = AnimationController(vsync: this, value: widget.through);
  late final _awake = AnimationController(vsync: this, value: widget.playing ? 1 : 0);
  late final _opened = AnimationController(vsync: this, value: 1);
  late List<double> _from = widget.shape.levels;

  @override
  void didUpdateWidget(VoiceStrands old) {
    super.didUpdateWidget(old);
    if (old.through != widget.through) {
      // Between two of the player's words on where it is the light runs on, and at the end it draws back.
      _through.animateTo(widget.through, duration: Pace.time(context, widget.playing ? Pace.small : Pace.large), curve: widget.playing ? Curves.linear : Pace.arrive);
    }
    if (old.playing != widget.playing) _awake.animateTo(widget.playing ? 1 : 0, duration: Pace.time(context, Pace.medium), curve: Pace.arrive);
    if (old.shape != widget.shape) {
      final at = Pace.arrive.transform(_opened.value);
      _from = [for (var i = 0; i < VoiceShape.many; i++) _from[i] + (old.shape.levels[i] - _from[i]) * at];
      _opened
        ..value = 0
        ..animateTo(1, duration: Pace.time(context, Pace.large));
    }
  }

  @override
  void dispose() {
    _through.dispose();
    _awake.dispose();
    _opened.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(size: Size.infinite, painter: _Strands(_through, _awake, _opened, _from, widget.shape.levels, widget.ink, widget.colour)),
  );
}

class _Strands extends CustomPainter {
  _Strands(this.through, this.awake, this.opened, this.from, this.to, this.ink, this.colour) : super(repaint: Listenable.merge([through, awake, opened]));
  final Animation<double> through, awake, opened;
  final List<double> from, to;
  final Color ink, colour;

  /// Strands on each side of the middle one, and how far apart the points of one are.
  static const _side = 5, _step = 2.0;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 8) return;
    final mid = size.height / 2, head = through.value * size.width, woken = awake.value, grown = Pace.arrive.transform(opened.value);
    final points = (size.width / _step).ceil() + 1, open = Float32List(points);
    double at(int i) => from[i] + (to[i] - from[i]) * grown;
    double opening(double x) {
      final place = x / size.width * (VoiceShape.many - 1), i = place.floor().clamp(0, VoiceShape.many - 2);
      final level = at(i) + (at(i + 1) - at(i)) * Curves.easeInOut.transform((place - i).clamp(0.0, 1.0));
      // Round where it has got to it opens a little more, and at both ends it is one line.
      final near = math.exp(-math.pow((x - head) / 13, 2));
      return (.5 + math.pow(level, .6) * (mid - 1) * (.86 + .3 * near * woken)) * math.pow(math.sin(math.pi * (x / size.width).clamp(0.0, 1.0)), .35);
    }

    for (var p = 0; p < points; p++) {
      open[p] = opening(math.min(p * _step, size.width));
    }
    final strands = <(double, Path)>[
      for (var k = -_side; k <= _side; k++)
        (k / _side, () {
          final path = Path();
          for (var p = 0; p < points; p++) {
            // They do not run in step: that is what makes it a sheet and not a bar chart.
            final x = math.min(p * _step, size.width), y = mid + open[p] * k / _side * (.82 + .18 * math.cos(x * .11 + k * 1.3));
            p == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
          }
          return path;
        }()),
    ];
    Paint pen(double width) => Paint()..style = PaintingStyle.stroke..strokeWidth = width..strokeJoin = StrokeJoin.round..strokeCap = StrokeCap.round;
    for (final (side, path) in strands) {
      canvas.drawPath(path, pen(1)..color = ink.withValues(alpha: .46 - .2 * side.abs()));
    }
    if (head <= .5) return;
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(-4, -10, head, size.height + 10));
    final lit = ui.Gradient.linear(Offset.zero, Offset(math.max(head, 1), 0), [colour.withValues(alpha: .85), Color.lerp(colour, ink, .55)!]);
    canvas.drawPath(strands[_side].$2, pen(9)..color = colour.withValues(alpha: .3)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7));
    for (final (side, path) in strands) {
      canvas.drawPath(path, pen(1.35 - .3 * side.abs())..shader = lit);
    }
    canvas.restore();
    final tall = opening(head) + 2;
    if (woken > 0) canvas.drawLine(Offset(head, mid - tall), Offset(head, mid + tall), pen(5)..color = colour.withValues(alpha: .55 * woken)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4));
    canvas.drawLine(Offset(head, mid - tall), Offset(head, mid + tall), pen(1.6)..color = ink);
  }

  @override
  bool shouldRepaint(_Strands old) => old.from != from || old.to != to || old.ink != ink || old.colour != colour;
}
