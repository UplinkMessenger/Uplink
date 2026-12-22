import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import 'motion.dart';

/// Light passing once over a surface, along the reading direction: "this one". It plays when [value] changes to
/// something other than null, or at once where [onInsert]. No clip and no layer: the band is a gradient in the
/// surface's own shape (a clip in a painter once made whole windows flash).
class LightPass extends StatefulWidget {
  const LightPass({super.key, required this.child, required this.value, this.radius = 0, this.shape, this.color, this.strength = .16, this.ms = 900, this.onInsert = false, this.hold = 0});
  final Widget child;
  final Object? value;
  final double radius, strength;
  final Color? color;

  /// Corners that are not all alike; over [radius].
  final BorderRadius? shape;
  final int ms;
  final bool onInsert;

  /// A tone that stays under the light and lets go after it, 0 to 1 of [strength].
  final double hold;

  @override
  State<LightPass> createState() => _LightPassState();
}

class _LightPassState extends State<LightPass> with SingleTickerProviderStateMixin {
  AnimationController? _clock;
  bool _first = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_first && widget.onInsert && widget.value != null) _go();
    _first = false;
  }

  @override
  void didUpdateWidget(LightPass old) {
    super.didUpdateWidget(old);
    if (widget.value != old.value && widget.value != null) _go();
  }

  void _go() {
    final time = Pace.time(context, widget.ms);
    if (time == Duration.zero) return;
    // The light has left at the last of it. A tone that is held lets go until the end.
    (_clock ??= AnimationController(vsync: this)).land(time, from: 0, at: widget.hold > 0 ? 1 : .83);
  }

  @override
  void dispose() {
    _clock?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ApartPaint(
    clock: _clock,
    foregroundPainter: _clock == null
        ? null
        : _Band(_clock!, widget.color ?? context.tokens.color('app-ink'), widget.shape ?? BorderRadius.circular(widget.radius), widget.strength, widget.hold, Directionality.of(context) == TextDirection.rtl),
    child: widget.child,
  );
}

class _Band extends CustomPainter {
  _Band(this.clock, this.color, this.shape, this.strength, this.hold, this.rtl) : super(repaint: clock);
  final AnimationController clock;
  final Color color;
  final BorderRadius shape;
  final double strength, hold;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    final t = clock.value;
    if (!clock.isAnimating || size.isEmpty) return;
    final box = shape.toRRect(Offset.zero & size);
    if (hold > 0) {
      final tone = (t < .12 ? t / .12 : 1 - Curves.easeInOut.transform(((t - .35) / .65).clamp(0.0, 1.0))) * hold;
      canvas.drawRRect(box, Paint()..color = color.withValues(alpha: strength * tone));
    }
    // The band is 60% of the surface wide and leans a little, so it reads as light and not as a wiper.
    final at = -.6 + 2.2 * Curves.easeInOutCubic.transform(((t - .12) / .7).clamp(0.0, 1.0));
    final x = rtl ? 1 - at : at;
    final band = LinearGradient(
      begin: Alignment(2 * x - 1 - .6, -.4),
      end: Alignment(2 * x - 1 + .6, .4),
      colors: [color.withValues(alpha: 0), color.withValues(alpha: strength), color.withValues(alpha: 0)],
    );
    canvas.drawRRect(box, Paint()..shader = band.createShader(Offset.zero & size));
  }

  @override
  bool shouldRepaint(_Band old) => clock != old.clock || color != old.color || shape != old.shape || strength != old.strength || hold != old.hold;
}
