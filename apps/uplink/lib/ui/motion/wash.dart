import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import 'motion.dart';
import 'passage.dart';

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
