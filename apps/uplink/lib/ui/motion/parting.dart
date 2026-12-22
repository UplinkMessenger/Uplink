import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'motion.dart';

/// **Travel**, for something put away that can be had back: a picture of it goes from where it stood ([from], on the
/// screen) into the button that brings it back ([into]), along the bend everything carried takes. Where there is no such
/// button it goes down into its own middle. [picture] is its owner's, who puts it away when it is [gone].
class Parting extends StatefulWidget {
  const Parting({super.key, required this.picture, required this.from, required this.into, required this.radius, required this.gone});
  final ui.Image picture;
  final Rect from;
  final Object into;
  final double radius;
  final VoidCallback gone;

  /// Milliseconds.
  static const ms = 420;

  @override
  State<Parting> createState() => _PartingState();
}

class _PartingState extends State<Parting> with TickerProviderStateMixin {
  late final _clock = SteadyClock(this, Parting.ms, widget.gone);

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(child: CustomPaint(size: Size.infinite, painter: _Going(_clock.way, widget, context)));
}

class _Going extends CustomPainter {
  _Going(this.way, this.of, this.context) : super(repaint: way);
  final Animation<double> way;
  final Parting of;
  final BuildContext context;

  @override
  void paint(Canvas canvas, Size size) {
    final t = way.value, from = of.from, to = Places.standing(of.into);
    final ahead = Pace.arrive.transform(t), after = Pace.follow.transform(t);
    final small = to == null ? .86 : to.shortestSide / from.shortestSide, k = 1 + (small - 1) * after;
    final end = (to ?? from).center;
    final at = Offset(from.center.dx + (end.dx - from.center.dx) * after, from.center.dy + (end.dy - from.center.dy) * ahead);
    // Whole until it is nearly there, where it has somewhere to go.
    final light = to == null ? 1 - Curves.easeOut.transform(math.min(1, t * 2)) : 1 - Curves.easeIn.transform(((t - .35) / .45).clamp(0.0, 1.0));
    if (light <= 0) return;
    final home = (context.findRenderObject()! as RenderBox).localToGlobal(Offset.zero);
    final now = Rect.fromCenter(center: at - home, width: from.width * k, height: from.height * k);
    canvas
      ..save()
      ..clipRRect(RRect.fromRectAndRadius(now, Radius.circular(of.radius * k)))
      ..drawImageRect(of.picture, Offset.zero & Size(of.picture.width.toDouble(), of.picture.height.toDouble()), now, Paint()
        ..filterQuality = FilterQuality.medium
        ..color = Color.fromRGBO(0, 0, 0, light))
      ..restore();
  }

  @override
  bool shouldRepaint(_Going old) => old.of.picture != of.picture || old.way != way;
}
