/// Money in a chat, engraved as a banknote is: a rosette and a band of fine lines, worked out from the payment itself.
/// No two payments have the same ones, and one payment has the same on both phones. The lines are drawn once it is
/// known to have gone through and not before, so a card with nothing on it is still waiting.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../kit/settings_type.dart' show bigText, pageText;
import '../motion/motion.dart';

class EngravedCard extends StatelessWidget {
  const EngravedCard({super.key, required this.of, required this.id, required this.done, required this.color, required this.mark, required this.who, required this.amount, required this.unit, this.line, this.maxWidth = 320});

  /// What the lines are worked out from: something only this payment has, and that both sides know.
  final String of;

  /// What the card is known by where the money is on its way to it ([sendOver]).
  final Object id;

  /// It went through.
  final bool done;
  final Color color;

  /// The coin's own face, beside [who] it went to or came from.
  final Widget mark;
  final String who, amount, unit;
  final String? line;
  final double maxWidth;

  /// Its width where the chat has the room.
  static const wide = 300.0;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens, end = Directionality.of(context) == TextDirection.rtl ? -1.0 : 1.0;
    final ground = Color.lerp(t.color('app-paper-2'), color, done ? .05 : 0)!, rich = t.isDark ? Color.lerp(color, const Color(0xffffffff), .16)! : Color.lerp(color, const Color(0xff000000), .3)!;
    return Container(
      width: math.min(maxWidth, wide),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: ground, borderRadius: BorderRadius.circular(t.radius('lg'))),
      foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(t.radius('lg')), border: Border.all(color: Color.lerp(t.color('app-rule'), color, done ? .28 : 0)!)),
      child: Stack(children: [
        Positioned.fill(child: ValueListenableBuilder(
          valueListenable: Places.coming,
          builder: (context, coming, _) => Engraving(of: of, on: done && !coming.contains(id), color: rich, ground: ground, end: end),
        )),
        Padding(
          padding: EdgeInsets.fromLTRB(t.space(4), t.space(3), t.space(4), t.space(6)),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Leaving(id: id, child: Opacity(opacity: done ? 1 : .55, child: mark)),
              SizedBox(width: t.space(2)),
              Expanded(child: Text(who, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color('app-ink-2')))),
            ]),
            SizedBox(height: t.space(3)),
            // A long one is drawn smaller, and is never cut: it is how much was paid.
            FractionallySizedBox(widthFactor: .8, child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(amount, maxLines: 1, style: bigText(t, 44, 320, t.color(done ? 'app-ink' : 'app-ink-2'))),
            )),
            SizedBox(height: t.space(1)),
            Text(unit, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: done ? rich : t.color('app-ink-3'))),
            if (line != null) ...[
              SizedBox(height: t.space(2)),
              Text(line!, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.4)),
            ],
          ]),
        ),
      ]),
    );
  }
}

/// The lines alone. [on]: drawn. Where that turns true while it is looked at, they are drawn one after the other; where
/// it was so from the start they are simply there.
class Engraving extends StatefulWidget {
  const Engraving({super.key, required this.of, required this.on, required this.color, required this.ground, this.end = 1});
  final String of;
  final bool on;
  final Color color, ground;

  /// Which side the rosette is on: 1 the right, -1 the left.
  final double end;

  static const ms = 1100;

  @override
  State<Engraving> createState() => _EngravingState();
}

class _EngravingState extends State<Engraving> with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(vsync: this, duration: const Duration(milliseconds: Engraving.ms), value: widget.on ? 1 : 0);
  late _Lines _lines = _Lines(widget.of);

  @override
  void didUpdateWidget(Engraving old) {
    super.didUpdateWidget(old);
    if (old.of != widget.of) {
      _lines = _Lines(widget.of);
      _clock.value = widget.on ? 1 : 0;
    } else if (old.on != widget.on) {
      if (!widget.on) {
        _clock.value = 0;
      } else if (Pace.still(context)) {
        _clock.value = 1;
      } else {
        _clock.forward();
      }
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(child: CustomPaint(painter: _EngravingPainter(_lines, _clock, widget.color, widget.ground, widget.end)));
}

/// The lines of one payment, as paths round their own middle: worked out once.
class _Lines {
  _Lines(String of) {
    var h = 0x811c9dc5;
    // Worked out by hand: a string's own hashCode is another number on another device.
    for (final c in of.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    // Five numbers from 0 to 1, each by itself.
    double at(int i) {
      var x = (h ^ (i * 0x9e3779b1)) & 0xffffffff;
      x = ((x ^ (x >> 15)) * 0x2c1b3c6d) & 0xffffffff;
      x = ((x ^ (x >> 12)) * 0x297a2d39) & 0xffffffff;
      return ((x ^ (x >> 15)) & 0xffffff) / 0x1000000;
    }

    final lobes = 6 + (at(1) * 8).floor(), wave = 2 + (at(2) * 4).floor(), deep = .1 + .11 * at(3), twist = .12 + .16 * at(4), counter = .08 + .12 * at(5);
    phase = at(6) * 2 * math.pi;
    length = 16 + 10 * at(7);
    for (var k = 0; k < rings; k++) {
      final r0 = .13 + .029 * k, path = Path();
      for (var i = 0; i <= steps; i++) {
        final a = i / steps * 2 * math.pi, r = r0 * (1 + deep * math.sin(lobes * a + k * twist) + deep * .5 * math.sin(lobes * wave * a - k * counter));
        final x = math.cos(a + phase) * r, y = math.sin(a + phase) * r;
        i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
      }
      rosette.add(path..close());
    }
  }

  static const rings = 22, steps = 200, bands = 9;

  /// One line many times over, each turned a little past the last; one across is the height of the card.
  final rosette = <Path>[];
  late final double phase, length;

  List<Path>? _band;
  Size? _bandOf;

  /// The band along the foot: waves that cross as they go.
  List<Path> band(Size size) {
    if (_bandOf == size) return _band!;
    _bandOf = size;
    return _band = [
      for (var k = 0; k < bands; k++)
        () {
          final path = Path();
          for (var x = 0.0; x <= size.width + 3; x += 3) {
            final y = size.height - 11 + 6 * math.sin(x / length + k * .5) * math.cos(x / 67 + k * .16 + phase);
            x == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
          }
          return path;
        }(),
    ];
  }
}

class _EngravingPainter extends CustomPainter {
  _EngravingPainter(this.lines, this.clock, this.color, this.ground, this.end) : super(repaint: clock);
  final _Lines lines;
  final Animation<double> clock;
  final Color color, ground;
  final double end;

  static double _part(double v, double from, double to) => ((v - from) / (to - from)).clamp(0.0, 1.0);

  @override
  void paint(Canvas canvas, Size size) {
    final v = Curves.easeOutCubic.transform(clock.value);
    if (v == 0) return;
    final unit = 148.0, mid = Offset(size.width / 2 + end * (size.width / 2 - 62), math.min(size.height / 2, 78));
    final pen = Paint()..style = PaintingStyle.stroke;
    for (var k = 0; k < _Lines.rings; k++) {
      final shown = _part(v, k / 34, k / 34 + .34);
      if (shown == 0) break;
      canvas
        ..save()
        ..translate(mid.dx, mid.dy)
        ..scale(unit * end, unit)
        ..rotate((1 - v) * (.2 + .03 * k));
      pen
        ..strokeWidth = .7 / unit
        // The outermost go thin, toward the words.
        ..color = color.withValues(alpha: .5 * shown * (1 - .55 * k / _Lines.rings));
      canvas
        ..drawPath(lines.rosette[k], pen)
        ..restore();
    }
    final to = size.width * _part(v, .08, .9);
    canvas
      ..save()
      ..clipRect(end > 0 ? Rect.fromLTWH(0, 0, to, size.height) : Rect.fromLTWH(size.width - to, 0, to, size.height));
    pen
      ..strokeWidth = .7
      ..color = color.withValues(alpha: .3);
    for (final path in lines.band(size)) {
      canvas.drawPath(path, pen);
    }
    canvas.restore();
    // Where the words are the lines are only a tint.
    final from = Offset(end > 0 ? 0 : size.width, 0), far = Offset(end > 0 ? size.width : 0, 0);
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height - 20), Paint()..shader = ui.Gradient.linear(from, far, [ground.withValues(alpha: .94), ground.withValues(alpha: .8), ground.withValues(alpha: 0)], const [.2, .44, .74]));
  }

  @override
  bool shouldRepaint(_EngravingPainter old) => old.lines != lines || old.color != color || old.ground != ground || old.end != end;
}
