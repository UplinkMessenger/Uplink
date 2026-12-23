import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart' show GlacierTheme;
import 'package:uplink_icons/svg_path.dart' show svgPath;

import '../../art/app_icon.dart';
import 'motion.dart';

/// **Trace**, for an icon that becomes another. A front goes over it, and behind the front it is already the new one.
/// Where one is the other struck out (a microphone and the same one muted) the front runs down the stroke, so what is
/// seen is the line being drawn, and drawn back out again: the rest of the two is the same picture. Any other pair
/// changes along the reading direction. At rest it is an [AppIcon].
///
/// No clip and no layer in the painter: each picture is filled with ink that ends at the front.
class IconChange extends StatefulWidget {
  const IconChange(this.icon, {super.key, required this.size, required this.color, this.strokeWidth = 2, this.wash = true, this.any = true, this.from});
  final LucideIcon icon;

  /// What it was before it was here: it comes in as this and changes. Null, it is simply there.
  final LucideIcon? from;
  final double size, strokeWidth;
  final Color color;
  final bool wash;

  /// Whether any two icons are a change. Off, only pairs that say on and off are, for a button that is drawn again as
  /// another button.
  final bool any;

  @override
  State<IconChange> createState() => _IconChangeState();
}

class _IconChangeState extends State<IconChange> with SingleTickerProviderStateMixin {
  AnimationController? _clock;

  /// What is ahead of the front and what is behind it, where the front set out from and where it is going.
  // _change sets both before starting the first animation.
  late LucideIcon _ahead, _behind;
  double _from = 0, _to = 1;

  static const _pairs = {'play': 'pause', 'volume-2': 'volume-x'};

  /// Whether [off] is [on] struck out.
  static bool struck(LucideIcon on, LucideIcon off) => off.name == '${on.name}-off' || (on.name == 'headphones' && off.name == 'headphone-off');

  static bool _pair(LucideIcon a, LucideIcon b) => struck(a, b) || struck(b, a) || _pairs[a.name] == b.name || _pairs[b.name] == a.name;

  double get _front => _from + (_to - _from) * Pace.arrive.transform(_clock?.value ?? 1);

  bool _first = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_first && widget.from != null) _change(widget.from!, widget.icon);
    _first = false;
  }

  @override
  void didUpdateWidget(IconChange old) {
    super.didUpdateWidget(old);
    _change(old.icon, widget.icon);
  }

  void _change(LucideIcon was, LucideIcon now) {
    if (was.name == now.name) return;
    final time = Pace.time(context, Pace.large);
    // One that points a way is drawn mirrored where the text runs right to left, and one made of pixels has no edge
    // that could run over it.
    final plain = mirrored.contains(was.name) || mirrored.contains(now.name) || GlacierTheme.maybeOf(context)?.raw('app-icons')?.trim() == 'pixel';
    if (time == Duration.zero || plain || !(widget.any || _pair(was, now))) {
      _clock?.value = 1;
      return;
    }
    final moving = _clock?.isAnimating ?? false, at = _front;
    if (moving && (now.name == _ahead.name || now.name == _behind.name)) {
      // Changed back on its way: it turns round where it had got to.
      _from = at;
      _to = now.name == _ahead.name ? 0 : 1;
    } else if (struck(now, was)) {
      _ahead = now;
      _behind = was;
      _from = 1;
      _to = 0;
    } else {
      _ahead = was;
      _behind = now;
      _from = 0;
      _to = 1;
    }
    (_clock ??= AnimationController(vsync: this)
          ..addStatusListener((s) {
            if (s == AnimationStatus.completed && mounted) setState(() {});
          }))
        .land(time, from: 0, at: .7);
  }

  @override
  void dispose() {
    _clock?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final clock = _clock;
    if (clock == null || !clock.isAnimating) return AppIcon(widget.icon, size: widget.size, strokeWidth: widget.strokeWidth, wash: widget.wash, color: widget.color);
    final down = struck(_ahead, _behind), rtl = Directionality.maybeOf(context) == TextDirection.rtl;
    return ApartPaint(
      clock: clock,
      size: Size.square(widget.size),
      painter: _Front(clock, () => _front, _ahead, _behind, widget.color, widget.strokeWidth, down
          // The stroke of a struck icon, end to end, in a square of one.
          ? (const Offset(.14, .12), const Offset(.86, .88))
          : rtl ? (const Offset(1, .5), const Offset(0, .5)) : (const Offset(0, .5), const Offset(1, .5))),
    );
  }
}

class _Front extends CustomPainter {
  _Front(Listenable clock, this.front, this.ahead, this.behind, this.ink, this.stroke, this.line) : super(repaint: clock);
  final double Function() front;
  final LucideIcon ahead, behind;
  final Color ink;
  final double stroke;
  final (Offset, Offset) line;

  /// How soft the front is, of its way.
  static const _soft = .06;

  @override
  void paint(Canvas canvas, Size size) {
    final at = front().clamp(0.0, 1.0) * (1 + _soft) - _soft, clear = ink.withValues(alpha: 0);
    final stops = [at.clamp(0.0, 1.0), (at + _soft).clamp(0.0, 1.0)];
    void draw(LucideIcon icon, List<Color> inks) {
      final grid = icon.outline == null ? 24.0 : 256.0;
      final paint = Paint()
        ..color = const Color(0xFF000000)
        ..shader = ui.Gradient.linear(line.$1 * grid, line.$2 * grid, inks, stops);
      canvas.save();
      canvas.scale(size.width / grid, size.height / grid);
      if (icon.outline case final outline?) canvas.drawPath(svgPath(outline), paint);
      if (icon.shapes.isNotEmpty) {
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;
        for (final d in icon.shapes) {
          canvas.drawPath(svgPath(d), paint);
        }
      }
      canvas.restore();
    }

    draw(ahead, [clear, ink]);
    draw(behind, [ink, clear]);
  }

  @override
  bool shouldRepaint(_Front old) => old.ink != ink || old.ahead != ahead || old.behind != behind || old.line != line;
}
