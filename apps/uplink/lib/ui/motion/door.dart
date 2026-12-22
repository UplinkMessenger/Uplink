import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'motion.dart';

/// **Travel**, into something and out of it again in the same place on the screen: a call. As it opens, a ring grows out
/// of what was pressed ([from]) and the call is what is inside it; as it ends, it closes the same way into what ended it
/// ([into]), and what was there before is there already. Where neither is on the page it is the middle of it.
///
/// Turned round on its way, it goes back from where it had got to. One inside another leaves it to the outer.
class Door extends StatefulWidget {
  const Door({super.key, required this.open, required this.from, required this.into, required this.child});
  final bool open;
  final Object from, into;
  final Widget child;

  /// Milliseconds.
  static const ms = 560;

  @override
  State<Door> createState() => _DoorState();
}

class _DoorState extends State<Door> with TickerProviderStateMixin {
  final _page = GlobalKey();
  bool _within = false;
  SteadyClock? _clock;
  _Ring? _ring;
  ui.Image? _before;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _within = context.findAncestorStateOfType<_DoorState>() != null;
  }

  @override
  void didUpdateWidget(Door old) {
    super.didUpdateWidget(old);
    if (old.open == widget.open || _within) return;
    final had = _ring?.reach;
    _over();
    final box = context.findRenderObject();
    // Under another page nobody sees it, and it is not kept for when they come back.
    if (Pace.still(context) || !TickerMode.valuesOf(context).enabled || box is! RenderBox || !box.hasSize) return;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final before = _before = lastSeen(_page, ratio);
    if (before == null) return;
    final place = Places.standing(widget.open ? widget.from : widget.into);
    final at = place == null ? null : box.globalToLocal(place.center);
    final clock = _clock = SteadyClock(this, Door.ms, () => setState(_over));
    _ring = _Ring(clock.way, before, ratio, at, opens: widget.open, had: had ?? (widget.open ? 0 : 1));
  }

  void _over() {
    _clock?.dispose();
    _before?.dispose();
    _clock = null;
    _ring = null;
    _before = null;
  }

  @override
  void dispose() {
    _over();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _within
      ? widget.child
      : ApartPaint(on: _ring != null, foregroundPainter: _ring, child: RepaintBoundary(key: _page, child: widget.child));
}

class _Ring extends CustomPainter {
  _Ring(this.way, this.before, this.ratio, this.from, {required this.opens, required this.had}) : super(repaint: way);
  final Animation<double> way;
  final ui.Image before;
  final double ratio;
  final Offset? from;
  final bool opens;

  /// How far open it was as it set out.
  final double had;

  static const _opening = Cubic(.5, .05, .2, 1), _closing = Cubic(.55, .06, .25, 1);

  /// How far open it is now, of all the way.
  double get reach => opens ? had + (1 - had) * _opening.transform(way.value) : had * (1 - _closing.transform(way.value));

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    final at = from == null || !box.contains(from!) ? box.center : from!;
    final far = [box.topLeft, box.topRight, box.bottomLeft, box.bottomRight].map((c) => (c - at).distance).reduce(math.max);
    final open = far * reach;
    final all = Offset.zero & Size(before.width.toDouble(), before.height.toDouble());
    canvas
      ..save()
      ..clipRect(box)
      ..save();
    if (opens) {
      canvas
        ..clipPath(Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(box)
          ..addOval(Rect.fromCircle(center: at, radius: open)))
        ..drawImageRect(before, all, Offset.zero & all.size / ratio, Paint());
    } else {
      // In its place to the end, so what both pages have is not seen twice; the last of it, what it was ended with, goes
      // out as the ring gets there.
      canvas
        ..clipPath(Path()..addOval(Rect.fromCircle(center: at, radius: open)))
        ..drawImageRect(before, all, Offset.zero & all.size / ratio, Paint()..color = Color.fromRGBO(0, 0, 0, (open / 22).clamp(0.0, 1.0)));
    }
    canvas.restore();
    // The ring's own light, and a fainter one it has left behind it.
    final light = math.sin(math.pi * math.sqrt(opens ? reach : 1 - reach).clamp(0.0, 1.0));
    for (final (i, r) in [open, opens ? open * .84 : open * 1.14].indexed) {
      if (light <= .01 || r < 1) continue;
      final line = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = i == 0 ? 2 : 1.1
        ..color = Color.fromRGBO(255, 255, 255, light * (i == 0 ? .8 : .28));
      canvas.drawCircle(at, r, line);
      // Its own edge, for where it goes over a light page.
      if (i == 0) canvas.drawCircle(at, r + 1.5, line..strokeWidth = 1..color = Color.fromRGBO(0, 0, 0, light * .3));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Ring old) => old.before != before || old.way != way;
}
