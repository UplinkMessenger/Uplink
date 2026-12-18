part of 'orbit_scene.dart';

/// The same island transforms as sign-in, scaled for the 300 x 340 launch panel.
class OrbitLaunch extends StatefulWidget {
  const OrbitLaunch({super.key, required this.inset});
  final double inset;

  @override
  State<OrbitLaunch> createState() => _OrbitLaunchState();
}

class _OrbitLaunchState extends State<OrbitLaunch> with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(vsync: this, duration: const Duration(seconds: 24));
  bool _reduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context) || context.tokens.reducedMotion;
    if (_reduced) {
      _clock.reset();
    } else if (!_clock.isAnimating) {
      _clock.repeat();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final inset = widget.inset;
    final world = Size(300 + 2 * inset, 340);
    final west = _Layer('island', inset > 0 ? inset - 24 : -12, 156 / 340, 105, 105 * 695 / 760,
        _reduced ? 0 : .45, _west.phase, beacon: _west.beacon);
    final east = _Layer('east', (inset > 0 ? 25 - inset : 18) - 117, 167 / 340, 117, 117 * 700 / 840,
        _reduced ? 0 : .38, _east.phase, right: true, beacon: _east.beacon);
    final layers = [
      if (inset > 0) ...[
        _Layer('debris', inset - 23, 71 / 340, 36, 36, _reduced ? 0 : .4, .4, cell: Alignment.topLeft),
        _Layer('debris', inset - 2, 49 / 340, 17, 17, _reduced ? 0 : .32, 2.4, cell: Alignment.bottomRight),
      ],
      west, east,
    ];

    Widget art(_Layer layer) {
      if (layer.asteroid) {
        return ClipRect(child: OverflowBox(
          alignment: layer.cell!,
          minWidth: layer.width * 3, maxWidth: layer.width * 3,
          minHeight: layer.height * 2, maxHeight: layer.height * 2,
          child: Image.asset('assets/art/orbit/debris.webp', cacheWidth: 240, excludeFromSemantics: true),
        ));
      }
      final island = Image.asset('assets/art/orbit/${layer.asset}.webp',
        fit: BoxFit.fill, cacheWidth: (layer.width * MediaQuery.devicePixelRatioOf(context)).ceil(),
        excludeFromSemantics: true);
      return layer == east && !_reduced
          ? CustomPaint(foregroundPainter: _Landmarks(_clock, _east), child: island)
          : island;
    }

    return Stack(children: [
      Positioned.fill(left: inset, right: inset, child: ClipRRect(
        borderRadius: BorderRadius.circular(inset > 0 ? 16 : 0),
        child: ColoredBox(color: const Color(0xff06091b), child: Stack(fit: StackFit.expand, children: [
          Image.asset(
            'assets/art/orbit/sky-still.webp', fit: BoxFit.cover,
            alignment: Alignment.centerLeft,
            cacheHeight: (340 * MediaQuery.devicePixelRatioOf(context)).ceil(),
            excludeFromSemantics: true,
          ),
          if (!_reduced) CustomPaint(painter: _LaunchStars(_clock)),
          const DecoratedBox(decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [Color(0x00060f38), Color(0x38060f38), Color(0xa0081034), Color(0xb80b1036)],
              stops: [.61, .71, .82, 1],
            ),
          )),
        ])),
      )),
      Positioned.fill(child: Flow(
        delegate: _Islands(_clock, world, layers),
        children: [for (final layer in layers) art(layer)],
      )),
      Positioned.fill(child: CustomPaint(painter: _BeaconLink(_clock, west, east, _reduced))),
    ]);
  }
}

class _LaunchStars extends CustomPainter {
  _LaunchStars(this.clock) : super(repaint: clock);
  final Animation<double> clock;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / _lake.width;
    canvas.save();
    canvas.scale(scale);
    _shootingStars(canvas, size / scale, clock.value);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LaunchStars old) => clock != old.clock;
}

/// The beam and the island transforms read the same frame of the clock.
class _BeaconLink extends CustomPainter {
  _BeaconLink(this.clock, this.west, this.east, this.reduced) : super(repaint: clock);
  final Animation<double> clock;
  final _Layer west, east;
  final bool reduced;

  @override
  void paint(Canvas canvas, Size size) {
    final start = west.light(clock.value, size);
    final end = east.light(clock.value, size);
    final control = Offset(size.width / 2, end.dy + 52);
    final path = Path()
      ..moveTo(start.dx, start.dy)
      ..quadraticBezierTo(control.dx, control.dy, end.dx, end.dy);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..shader = const LinearGradient(
        colors: [Color(0xffffaeff), Color(0xff90faff), Color(0xffffcaff)],
      ).createShader(Rect.fromPoints(start, end));
    canvas.drawPath(path, paint
      ..strokeWidth = 4
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
    canvas.drawPath(path, paint
      ..strokeWidth = 1.2
      ..maskFilter = null);
    if (reduced) return;

    // One light crosses every four seconds, brightening the receiving tower.
    final t = (clock.value * 6) % 1;
    final point = start * ((1 - t) * (1 - t)) + control * (2 * t * (1 - t)) + end * (t * t);
    final glow = Paint()
      ..color = const Color(0xcc89ecff)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);
    canvas.drawCircle(point, 4, glow);
    canvas.drawCircle(point, 1.6, Paint()..color = const Color(0xffffffff));
    for (final tower in [start, end]) {
      final phase = tower == start ? t : 1 - t;
      canvas.drawCircle(tower, 3 + 3 * math.pow(1 - phase, 9).toDouble(),
          glow..color = const Color(0xaaff66ef));
      canvas.drawCircle(tower, 1.2, Paint()..color = const Color(0xffffefff));
    }
  }

  @override
  bool shouldRepaint(_BeaconLink old) =>
      clock != old.clock || west != old.west || east != old.east || reduced != old.reduced;
}
