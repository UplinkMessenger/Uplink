part of 'orbit_scene.dart';

/// The same island transforms as sign-in, scaled for the 300 x 340 launch panel.
class OrbitLaunch extends StatefulWidget {
  const OrbitLaunch({super.key, required this.inset, required this.world, required this.grow, required this.progress});
  final double inset, grow, progress;
  final Size world;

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
    final OrbitLaunch(:world, :grow, :progress) = widget;
    final inset = widget.inset * (1 - grow);
    final scale = (world.height / 340).clamp(1.0, 1.95);
    final westWidth = 105 * scale, eastWidth = 117 * scale;
    double phase(double start, double end) =>
        Interval(start, end, curve: Curves.easeInOutCubic).transform(progress);
    final left = phase(.61, .83), right = phase(.64, .86);
    final shore = .07 * grow * world.width;
    final west = _Layer('island', (widget.inset > 0 ? inset - 24 : -12) + shore - left * (westWidth + .1 * world.width), 156 / 340 + left * .62,
        westWidth, westWidth * 695 / 760, _reduced ? 0 : .45, _west.phase, beacon: _west.beacon);
    final east = _Layer('east', (widget.inset > 0 ? 25 - inset : 18) - eastWidth - shore + right * (eastWidth + .1 * world.width), 167 / 340 + right * .59,
        eastWidth, eastWidth * 700 / 840, _reduced ? 0 : .38, _east.phase, right: true, beacon: _east.beacon);
    final layers = [
      if (widget.inset > 0) ...[
        _Layer('debris', inset - 23 + shore, 71 / 340 + .87 * phase(.54, .88), 36 * scale, 36 * scale, _reduced ? 0 : .4, .4, cell: Alignment.topLeft),
        _Layer('debris', inset - 2 + shore, 49 / 340 + .95 * phase(.52, .86), 17 * scale, 17 * scale, _reduced ? 0 : .32, 2.4, cell: Alignment.bottomRight),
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
        fit: BoxFit.fill, cacheWidth: ((layer == west ? 105 : 117) * MediaQuery.devicePixelRatioOf(context)).ceil(),
        excludeFromSemantics: true);
      return layer == east && !_reduced
          ? CustomPaint(foregroundPainter: _Landmarks(_clock, _east), child: island)
          : island;
    }

    final w = world.width - 2 * inset, h = world.height;
    // One texture per atlas. Keep all cells mounted through the compact
    // phase so the first frame of expansion doesn't wait on image decoding.
    Widget sprite(int cell, double x, double y, double size, {bool island = false}) {
      final cols = island ? 2 : 3;
      final side = size * h;
      final tile = ClipRect(child: OverflowBox(
        alignment: Alignment((cell % cols) * 2 / (cols - 1) - 1, cell < cols ? -1 : 1),
        minWidth: side * cols, maxWidth: side * cols,
        minHeight: side * 2, maxHeight: side * 2,
        child: Image.asset(island ? 'assets/art/orbit/launch-islands.webp' : 'assets/art/orbit/launch-sky.webp',
          fit: BoxFit.fill, excludeFromSemantics: true),
      ));
      return Positioned(
        left: x * w - side / 2, top: y * h - side / 2, width: side, height: side,
        // Remove the sky atlas's low-alpha matte where adjacent cells meet.
        child: island ? tile : ColorFiltered(
          colorFilter: const ColorFilter.matrix([
            1, 0, 0, 0, 0,
            0, 1, 0, 0, 0,
            0, 0, 1, 0, 0,
            0, 0, 0, 1.125, -31.875,
          ]),
          child: tile,
        ),
      );
    }

    Widget haven(int cell, double x, double y, double size) {
      final arrive = phase(.12 + .035 * cell, .39 + .025 * cell);
      final depart = phase(.57 + .035 * cell, .87 + .025 * cell);
      final direction = y < .5 ? -1 : 1;
      return sprite(cell, x + (x - .5) * depart,
        y + direction * .5 * (1 - arrive) + (1.15 - y) * depart, size, island: true);
    }

    // A row of overlapping cutouts crosses the whole window. The sky
    // ends inside the opaque bellies of the clouds, leaving both edges
    // free to show their natural contours without an opacity ramp.
    final sweep = const Interval(.44, 1, curve: Curves.easeInOutSine).transform(progress);
    const diameter = .56;
    final front = -.38 + 1.84 * sweep;
    final count = (w / (diameter * h * .41)).ceil();
    Widget billow(int i) {
      final x = i / count;
      final drift = math.sin(i * 1.7 + sweep * math.pi);
      final size = diameter + .085 * math.cos(i * 2.15);
      return sprite(3 + i % 3,
        x + (i == 0 || i == count ? 0 : .07 * drift / count),
        front - .06 + .04 * drift + .045 * (x - .5), size);
    }

    final bank = Image.asset('assets/art/orbit/launch-cloudbank.webp',
        fit: BoxFit.fill, excludeFromSemantics: true);
    return Stack(children: [
      Positioned.fill(left: inset, right: inset, child: ClipRRect(
        key: const ValueKey('launch-sky'),
        borderRadius: BorderRadius.circular(widget.inset > 0 ? 16 * (1 - grow) : 0),
        child: Stack(fit: StackFit.expand, children: [
          CustomPaint(painter: _NightSky(front.clamp(0, 1))),
          if (!_reduced && sweep == 0) CustomPaint(painter: _LaunchStars(_clock)),
          sprite(0, .2 - .12 * phase(.54, .87), .16 + .98 * phase(.54, .87), .15),
          sprite(1, .99 - .12 * grow + .14 * phase(.56, .89), .24 + .95 * phase(.56, .89), .27),
          sprite(2, .025 - .11 * phase(.56, .86), .34 + .86 * phase(.56, .86), .28),
          Positioned(left: -.08 * w, width: w * 1.16, height: h * .6,
            top: h * (.54 + .52 * phase(.68, .90)), child: bank),
          if (widget.inset > 0) ...[
            haven(0, .30, .25, .21), haven(1, .69, .19, .16),
            haven(2, .36, .72, .23), haven(3, .65, .68, .19),
          ],
          sprite(3, .02 - .18 * phase(.69, .94), .81 + .49 * phase(.69, .94), .51),
          sprite(4, .92 + .16 * phase(.73, .98), .87 + .46 * phase(.73, .98), .55),
          sprite(5, .54 - .23 * grow, 1.05 - .07 * grow + .48 * phase(.75, .96), .47),
          Opacity(opacity: 1 - grow, child: const DecoratedBox(decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [Color(0x00060f38), Color(0x38060f38), Color(0xa0081034), Color(0xb80b1036)],
              stops: [.61, .71, .82, 1],
            ),
          ))),
        ]),
      )),
      Positioned.fill(child: Flow(
        delegate: _Islands(_clock, world, layers),
        children: [for (final layer in layers) art(layer)],
      )),
      Positioned.fill(child: Opacity(opacity: 1 - phase(.4, .51), child: CustomPaint(painter: _BeaconLink(_clock, west, east, _reduced)))),
      if (sweep > 0) Positioned.fill(child: Stack(
        key: const ValueKey('launch-cloud-front'),
        children: [
          for (var i = 0; i <= count; i++) billow(i),
        ],
      )),
    ]);
  }
}

class _NightSky extends CustomPainter {
  const _NightSky(this.cutoff);
  final double cutoff;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || cutoff == 1) return;
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, size.height * cutoff, size.width, size.height));
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..shader = const LinearGradient(
      begin: Alignment.topCenter, end: Alignment.bottomCenter,
      colors: [Color(0xff090e45), Color(0xff142a87), Color(0xff546ffa), Color(0xffd48af3)],
      stops: [0, .49, .72, 1],
    ).createShader(rect));
    final random = math.Random(41);
    final paint = Paint();
    for (var i = 0; i < 450; i++) {
      final point = Offset(random.nextDouble() * size.width, random.nextDouble() * size.height);
      paint.color = const Color(0xffcbdfff).withValues(alpha: .2 + .8 * random.nextDouble());
      canvas.drawCircle(point, i % 19 == 0 ? 1.15 : .55, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_NightSky old) => old.cutoff != cutoff;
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
