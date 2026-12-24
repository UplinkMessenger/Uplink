import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import 'lifted.dart';
import 'pace.dart';
import 'passage.dart';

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

/// A picture that was waited for comes up out of the shape that kept its place. One that was there at once, from
/// memory, is simply there: a list scrolled back is not lit up again.
///
/// Give it to an image's frameBuilder: [here] once there is a frame, [sync] where it was no wait.
class PictureIn extends StatefulWidget {
  const PictureIn({super.key, required this.here, required this.sync, required this.waiting, required this.child, this.under, this.radius = 0});
  final bool here, sync;
  final Widget waiting, child;

  /// The colour of the shape it comes out of, which goes as the picture comes.
  final Color? under;
  final double radius;

  @override
  State<PictureIn> createState() => _PictureInState();
}

class _PictureInState extends State<PictureIn> with SingleTickerProviderStateMixin {
  AnimationController? _clock;

  @override
  void didUpdateWidget(PictureIn old) {
    super.didUpdateWidget(old);
    if (!widget.here || old.here || widget.sync) return;
    final time = Pace.time(context, Pace.medium);
    if (time > Duration.zero) (_clock ??= AnimationController(vsync: this)).land(time, from: 0, at: 1);
  }

  @override
  void dispose() {
    _clock?.dispose();
    super.dispose();
  }

  static double _light(double t) => Curves.easeOut.transform(t);

  @override
  Widget build(BuildContext context) {
    if (!widget.here) return widget.waiting;
    final clock = _clock, under = widget.under;
    return ApartPaint(
      clock: clock,
      painter: clock == null || under == null ? null : _Going(clock, under, widget.radius),
      child: Posed(clock: clock, way: (t) => Pose(light: _light(t)), child: widget.child),
    );
  }
}

class _Going extends CustomPainter {
  _Going(this.clock, this.color, this.radius) : super(repaint: clock);
  final Animation<double> clock;
  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final left = 1 - _PictureInState._light(clock.value);
    if (left <= 0) return;
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)), Paint()..color = color.withValues(alpha: color.a * left));
  }

  @override
  bool shouldRepaint(_Going old) => old.clock != clock || old.color != color || old.radius != radius;
}

/// A colour that eases to its next one: the ink of a thing whose ground has only just set out for it. What is beside it
/// is not painted again for it.
class Toned extends StatelessWidget {
  const Toned(this.color, {super.key, required this.builder, this.ms = Pace.small});
  final Color color;
  final int ms;
  final Widget Function(BuildContext context, Color color) builder;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<Color?>(
    tween: ColorTween(end: color),
    duration: Pace.time(context, ms),
    curve: Curves.easeOut,
    builder: (context, now, _) => Apart(on: now != null && now != color, child: builder(context, now ?? color)),
  );
}

/// **Light**, for the whole window: another theme or accent spreads from where it was chosen, with a soft edge, over
/// the one before it. Put once, under the theme and over the pages. It holds nothing while no theme changes.
class ThemeWash extends StatefulWidget {
  const ThemeWash({super.key, required this.child});
  final Widget child;

  /// How long the light takes to cross the window: milliseconds.
  static const ms = 560;

  @override
  State<ThemeWash> createState() => _ThemeWashState();
}

class _ThemeWashState extends State<ThemeWash> with SingleTickerProviderStateMixin {
  final _page = GlobalKey();
  AnimationController? _clock;
  ui.Image? _before;
  double _ratio = 1;
  Object? _look;
  Offset? _hand;
  final _down = <int>{};
  final _since = Stopwatch()..start();

  @override
  void initState() {
    super.initState();
    GestureBinding.instance.pointerRouter.addGlobalRoute(_watch);
  }

  void _watch(PointerEvent e) {
    if (e is PointerDownEvent) {
      _down.add(e.pointer);
      _hand = e.position;
    } else if (e is PointerUpEvent || e is PointerCancelEvent) {
      _down.remove(e.pointer);
    }
  }

  void _drop() {
    _before?.dispose();
    _before = null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final t = context.tokens;
    final look = (t.color('glacier-bg'), t.color('app-paper'), t.color('app-accent'));
    final was = _look;
    _look = look;
    if (was == null || was == look) return;
    // A colour being dragged about in the theme editor is shown as it goes: only a choice made is washed in.
    final quick = _since.elapsedMilliseconds < 700;
    _since.reset();
    final time = Pace.time(context, ThemeWash.ms);
    if (_down.isNotEmpty || quick || time == Duration.zero) return;
    _drop();
    _ratio = MediaQuery.devicePixelRatioOf(context);
    _before = lastSeen(_page, _ratio);
    if (_before == null) return;
    (_clock ??= AnimationController(vsync: this)
          ..addStatusListener((s) {
            if (s == AnimationStatus.completed && mounted) setState(_drop);
          }))
      ..duration = time
      ..forward(from: 0);
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_watch);
    _drop();
    _clock?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: _before == null ? null : _Wash(_clock!, _before!, _ratio, _hand),
    child: RepaintBoundary(key: _page, child: widget.child),
  );
}

class _Wash extends CustomPainter {
  _Wash(this.clock, this.before, this.ratio, this.from) : super(repaint: clock);
  final Animation<double> clock;
  final ui.Image before;
  final double ratio;
  final Offset? from;

  static const _curve = Cubic(.3, .1, .2, 1);

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    final at = from == null || !box.contains(from!) ? size.center(Offset.zero) : from!;
    final far = [box.topLeft, box.topRight, box.bottomLeft, box.bottomRight].map((c) => (c - at).distance).reduce(math.max);
    // The edge is as wide as a hand, and the last of it is past the far corner at the end.
    const soft = 180.0;
    final reach = (far + soft) * _curve.transform(clock.value);
    canvas.saveLayer(box, Paint());
    canvas.drawImageRect(before, Rect.fromLTWH(0, 0, before.width.toDouble(), before.height.toDouble()), Offset.zero & Size(before.width / ratio, before.height / ratio), Paint());
    canvas.drawRect(
      box,
      Paint()
        ..blendMode = BlendMode.dstOut
        ..shader = ui.Gradient.radial(at, math.max(reach, 1), const [Color(0xFF000000), Color(0xFF000000), Color(0x00000000)], [0, ((reach - soft) / math.max(reach, 1)).clamp(0.0, 1.0), 1]),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Wash old) => old.before != before || old.clock != clock;
}

/// **Trace**, going out: rings that leave a face while it is being rung, two and then a rest, as a phone rings. Each
/// starts at the face's own edge and is thinner and fainter the further it gets, as the logo's line is. They go for as
/// long as [ringing] says and not a frame longer; those on their way when it stops go on to their end.
class RingOut extends StatefulWidget {
  const RingOut({super.key, required this.ringing, required this.color, this.corner, this.reach = .95, required this.child});
  final bool ringing;
  final Color color;

  /// The corner of a face that is not round.
  final double? corner;

  /// How far out they go, in halves of the face.
  final double reach;
  final Widget child;

  /// From one pair to the next, how long into that the first leaves (whoever is rung is on their way to their place
  /// until then) and the second after it, and how long one ring is on its way: milliseconds.
  static const every = 2400, first = 460, second = 320, way = 1500;

  @override
  State<RingOut> createState() => _RingOutState();
}

class _RingOutState extends State<RingOut> with SingleTickerProviderStateMixin {
  AnimationController? _clock;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _follow();
  }

  @override
  void didUpdateWidget(RingOut old) {
    super.didUpdateWidget(old);
    if (old.ringing != widget.ringing) _follow();
  }

  void _follow() {
    final still = Pace.still(context);
    if (still) {
      _clock?.reset();
    } else if (widget.ringing) {
      final clock = _clock ??= AnimationController(vsync: this, duration: const Duration(milliseconds: RingOut.every));
      if (!clock.isAnimating) clock.repeat();
    } else if (_clock?.isAnimating ?? false) {
      // Nobody is rung any more: these two are the last.
      _clock!.forward().whenCompleteOrCancel(() {
        if (mounted && !widget.ringing) setState(() => _clock!.value = 0);
      });
    }
  }

  @override
  void dispose() {
    _clock?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final clock = _clock;
    return ApartPaint(
      clock: clock,
      // Where nothing may move, one ring stands round whoever is rung.
      painter: clock == null || !clock.isAnimating ? (widget.ringing ? _Rings(null, widget.color, widget.corner, widget.reach) : null) : _Rings(clock, widget.color, widget.corner, widget.reach),
      child: widget.child,
    );
  }
}

class _Rings extends CustomPainter {
  _Rings(this.clock, this.color, this.corner, this.reach) : super(repaint: clock);
  final AnimationController? clock;
  final Color color;
  final double? corner;
  final double reach;

  @override
  void paint(Canvas canvas, Size size) {
    final now = clock;
    if (now == null) return _ring(canvas, size, .12, .45);
    final ms = now.value * RingOut.every - RingOut.first;
    for (final late in const [0, RingOut.second]) {
      final t = (ms - late) / RingOut.way;
      if (t <= 0 || t >= 1) continue;
      final way = Pace.arrive.transform(t);
      _ring(canvas, size, way, (1 - t) * (late == 0 ? .75 : .5));
    }
  }

  void _ring(Canvas canvas, Size size, double way, double light) {
    final out = size.shortestSide / 2 * reach * way, box = (Offset.zero & size).inflate(out);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3 - 2.2 * way
      ..color = color.withValues(alpha: color.a * light);
    final round = corner;
    canvas.drawRRect(RRect.fromRectAndRadius(box, Radius.circular(round == null ? box.shortestSide / 2 : math.min(round + out, box.shortestSide / 2))), pen);
  }

  @override
  bool shouldRepaint(_Rings old) => old.clock != clock || old.color != color || old.corner != corner || old.reach != reach;
}
