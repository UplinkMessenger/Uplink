import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Keep the hit area and label still while a wash spreads from the entry point.
class SettingsHover extends StatefulWidget {
  const SettingsHover({super.key, required this.color, required this.motion, required this.active, required this.child});

  final Color color;
  final String motion;
  final bool active;
  final Widget child;

  @override
  State<SettingsHover> createState() => _SettingsHoverState();
}

class _SettingsHoverState extends State<SettingsHover> with TickerProviderStateMixin {
  late final _fill = AnimationController(vsync: this);
  late final _alpha = AnimationController(vsync: this, duration: const Duration(milliseconds: 140));
  Offset _entry = Offset.zero;
  bool _over = false;

  void _update() {
    final show = _over && !widget.active;
    if (widget.motion == 'off' || widget.active) {
      _fill.value = 1;
      _alpha.value = show ? 1 : 0;
    } else if (show) {
      _alpha.value = 1;
      _fill.duration = Duration(milliseconds: widget.motion == 'playful' ? 400 : 310);
      _fill.forward(from: 0);
    } else {
      _alpha.reverse();
    }
  }

  @override
  void didUpdateWidget(SettingsHover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active != oldWidget.active || widget.motion != oldWidget.motion) _update();
  }

  @override
  void dispose() {
    _fill.dispose();
    _alpha.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (event) {
      _entry = event.localPosition;
      _over = true;
      _update();
    },
    onExit: (_) {
      _over = false;
      _update();
    },
    child: CustomPaint(
      painter: _LiquidFill(_fill, _alpha, () => _entry, widget.color, widget.motion == 'playful'),
      child: widget.child,
    ),
  );
}

class _LiquidFill extends CustomPainter {
  _LiquidFill(this.fill, this.alpha, this.entry, this.color, this.playful) : super(repaint: Listenable.merge([fill, alpha]));

  final Animation<double> fill;
  final Animation<double> alpha;
  final Offset Function() entry;
  final Color color;
  final bool playful;

  @override
  void paint(Canvas canvas, Size size) {
    if (alpha.value == 0 || size.isEmpty) return;
    final paint = Paint()..color = color.withValues(alpha: color.a * alpha.value);
    if (fill.value >= 1) {
      canvas.drawRect(Offset.zero & size, paint);
      return;
    }
    final start = entry();
    final p = const Cubic(.22, .58, .27, 1).transform(fill.value);
    final q = math.min(1.0, p * 3.4);
    final top = start.dy * (1 - q);
    final bottom = start.dy + (size.height - start.dy) * q;
    final mid = (top + bottom) / 2;
    final spread = math.max(start.dx, size.width - start.dx) * p;
    final left = start.dx - spread, right = start.dx + spread;
    final bend = math.sin(math.pi * p) * math.min(size.height * .48, spread * .36) * (playful ? 1.35 : 1);
    final tip = start.dy < size.height / 2 ? bend : -bend;
    final shape = Path()
      ..moveTo(left + tip, top)
      ..lineTo(right - tip, top)
      ..cubicTo(right + bend * 1.7, top, right - bend * .9, (top + mid) / 2, right + bend * .25, mid)
      ..cubicTo(right + bend * 1.4, (bottom + mid) / 2, right + bend, bottom, right + tip, bottom)
      ..lineTo(left - tip, bottom)
      ..cubicTo(left - bend * 1.6, bottom, left + bend * .8, (bottom + mid) / 2, left - bend * .25, mid)
      ..cubicTo(left - bend * 1.3, (top + mid) / 2, left - bend, top, left + tip, top)
      ..close();
    canvas.drawPath(shape, paint);
  }

  @override
  bool shouldRepaint(_LiquidFill oldDelegate) => color != oldDelegate.color || playful != oldDelegate.playful;
}
