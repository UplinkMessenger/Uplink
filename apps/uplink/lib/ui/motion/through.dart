import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'motion.dart';

/// **Travel**, all the way in: from the world an account is made in to the app itself. The world comes past you while a
/// ring opens in the middle of it, and the app is what is inside the ring, coming up to its size as the ring goes by.
/// Once for each account, so it takes longer than anything inside the app does.
///
/// [outside] is whether [child] is still that world. What is left is a picture of it, so it is never drawn twice; the
/// clock only starts once the app is drawn, and never makes up for a frame that took long.
class Through extends StatefulWidget {
  const Through({super.key, required this.outside, required this.child});
  final bool outside;
  final Widget child;

  /// Milliseconds; and the most it goes on in one frame.
  static const ms = 1000, step = 34;

  @override
  State<Through> createState() => _ThroughState();
}

class _ThroughState extends State<Through> with TickerProviderStateMixin {
  final _page = GlobalKey();
  AnimationController? _way;
  Ticker? _ticker;
  ui.Image? _world;
  Duration _last = Duration.zero;

  @override
  void didUpdateWidget(Through old) {
    super.didUpdateWidget(old);
    if (!old.outside || widget.outside || Pace.still(context)) return;
    _over();
    _world = lastSeen(_page, MediaQuery.devicePixelRatioOf(context));
    if (_world == null) return;
    _way = AnimationController(vsync: this);
    _ticker = createTicker(_on);
    final ticker = _ticker;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(ticker, _ticker)) ticker!.start();
    });
  }

  void _on(Duration now) {
    final by = math.min((now - _last).inMicroseconds, Through.step * 1000);
    _last = now;
    _way!.value += by / (Through.ms * 1000);
    if (_way!.value >= 1) setState(_over);
  }

  void _over() {
    _ticker?.dispose();
    _way?.dispose();
    _world?.dispose();
    _ticker = null;
    _way = null;
    _world = null;
    _last = Duration.zero;
  }

  @override
  void dispose() {
    _over();
    super.dispose();
  }

  // The app is a little further off, and arrives as the ring reaches the edge of the window.
  static Pose _nearer(double t) {
    final k = .9 + .1 * Pace.arrive.transform(((t - .12) / .88).clamp(0.0, 1.0));
    return Pose(wide: k, tall: k);
  }

  @override
  Widget build(BuildContext context) => ApartPaint(
    on: _world != null,
    foregroundPainter: _world == null ? null : _Ring(_way!, _world!),
    child: RepaintBoundary(key: _page, child: Posed(clock: _way, way: _nearer, child: widget.child)),
  );
}

class _Ring extends CustomPainter {
  _Ring(this.way, this.world) : super(repaint: way);
  final Animation<double> way;
  final ui.Image world;

  static const _opens = Cubic(.62, .02, .2, 1), _passes = Cubic(.5, 0, .6, 1);

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size, at = box.center;
    final far = size.bottomRight(Offset.zero).distance / 2 + 40;
    final t = way.value, open = far * _opens.transform(t);
    // The window may grow as the app comes into it: the world covers it whatever its size.
    final near = math.max(size.width / world.width, size.height / world.height) * (1 + .7 * _passes.transform(t));
    canvas
      ..save()
      ..clipRect(box)
      ..save()
      ..clipPath(Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(box)
        ..addOval(Rect.fromCircle(center: at, radius: open)))
      ..drawImageRect(world, Offset.zero & Size(world.width.toDouble(), world.height.toDouble()), Rect.fromCenter(center: at, width: world.width * near, height: world.height * near), Paint()..filterQuality = FilterQuality.low)
      ..restore();
    // The ring's own light, and two fainter ones it has left behind it, still on their way out through the world.
    for (final (i, behind) in const [0.0, .16, .34].indexed) {
      final r = open * (1 + behind * (1 - t));
      final light = (1 - i * .34) * math.sin(math.pi * math.sqrt(t));
      if (light <= .01) continue;
      canvas.drawCircle(at, r, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (i == 0 ? 2.4 : 1.2) * (1 - .5 * t)
        ..color = Color.fromRGBO(255, 255, 255, light * (i == 0 ? .95 : .5)));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Ring old) => old.world != world || old.way != way;
}
