part of 'orbit_scene.dart';

/// The same island transforms as sign-in, scaled for the 300 x 340 launch panel.
///
/// Everything in it is there from the first frame, and nothing more comes in. As the panel widens to the window ([grow])
/// what is there spreads out with it, and then each piece goes in its own way ([leave], 0 to 1: [_Leaving]).
class OrbitLaunch extends StatefulWidget {
  const OrbitLaunch({super.key, required this.inset, required this.world, required this.grow, this.leave = 0});
  final double inset, grow, leave;
  final Size world;

  @override
  State<OrbitLaunch> createState() => _OrbitLaunchState();
}

class _OrbitLaunchState extends State<OrbitLaunch> with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(vsync: this, duration: const Duration(seconds: 24));
  bool _reduced = false;
  late ImageConfiguration _config;
  final _sky = _LaunchAtlas('sky'), _bank = _LaunchAtlas('cloudbank');

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _config = createLocalImageConfiguration(context);
    _sky.resolve(_config);
    _bank.resolve(_config);
    _reduced = MediaQuery.disableAnimationsOf(context) || context.tokens.reducedMotion;
    if (_reduced) {
      _clock.reset();
    } else if (!_clock.isAnimating) {
      _clock.repeat();
    }
  }

  @override
  void dispose() {
    // Only the splash uses these two. Leave shared island art and all
    // inbox images in the cache.
    for (final name in ['sky', 'cloudbank']) {
      unawaited(AssetImage('assets/art/orbit/launch-$name.webp').evict(configuration: _config));
    }
    _sky.dispose();
    _bank.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final OrbitLaunch(:world, :grow, :leave) = widget;
    final go = _Leaving(leave);
    final inset = widget.inset * (1 - grow);
    final scale = math.min(world.height / 340, world.width / 300).clamp(1.0, 1.95);
    final westWidth = 105 * scale, eastWidth = 117 * scale;
    final shore = .07 * grow * world.width;
    final west = _Layer('island', (widget.inset > 0 ? inset - 24 : -12) + shore - 14 * go.west, 156 / 340 + .035 * go.west,
        westWidth, westWidth * 695 / 760, _reduced ? 0 : .45, _west.phase, beacon: _west.beacon);
    final east = _Layer('east', (widget.inset > 0 ? 25 - inset : 18) - eastWidth - shore + 14 * go.east, 167 / 340 + .035 * go.east,
        eastWidth, eastWidth * 700 / 840, _reduced ? 0 : .38, _east.phase, right: true, beacon: _east.beacon);
    final layers = [
      if (widget.inset > 0) ...[
        _Layer('debris', inset - 23 + shore, 71 / 340, 36 * scale, 36 * scale, _reduced ? 0 : .4, .4, cell: Alignment.topLeft, gone: go.rocks),
        _Layer('debris', inset - 2 + shore, 49 / 340, 17 * scale, 17 * scale, _reduced ? 0 : .32, 2.4, cell: Alignment.bottomRight, gone: go.rocks),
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
      // Mist climbs over it as it sinks. The light on its tower is the last of it.
      return LaunchVeil.sweep(
        gone: layer == east ? go.east : go.west, from: Alignment.bottomCenter, to: Alignment.topCenter, soft: .6,
        child: layer == east && !_reduced
            ? CustomPaint(foregroundPainter: _Landmarks(_clock, _east), child: island)
            : island,
      );
    }

    final w = world.width - 2 * inset, h = world.height;
    // One texture for all six.
    Widget sprite(int cell, double x, double y, double size, {double thin = 0, double dark = 0, _Shadow? shadow}) {
      final side = size * math.min(h, w * 1.5);
      return Positioned(
        left: x * w - side / 2, top: y * h - side / 2, width: side, height: side,
        child: CustomPaint(
          key: ValueKey((_sky.name, cell)),
          painter: _LaunchTile(_sky, cell, thin: thin, dark: dark, shadow: shadow),
        ),
      );
    }

    final apart = go.clouds;
    return Stack(children: [
      Positioned.fill(left: inset, right: inset, child: ClipRRect(
        key: const ValueKey('launch-sky'),
        // Round all the way out to the window, whose own corners take over from there.
        borderRadius: BorderRadius.circular(widget.inset > 0 && grow < 1 ? 16 - 6 * grow : 0),
        child: Stack(fit: StackFit.expand, children: [
          LaunchVeil(gone: go.sky, mask: LaunchVeil._opening, child: Stack(fit: StackFit.expand, children: [
            const CustomPaint(painter: _NightSky()),
            if (!_reduced) CustomPaint(painter: _LaunchStars(_clock)),
          ])),
          CustomPaint(painter: _Stars(go.stars)),
          sprite(0, .2 - .012 * go.moon, .16 - .012 * go.moon, .15, dark: go.moon, shadow: _moonShadow),
          sprite(1, .99 - .12 * grow + .012 * go.planet, .24 - .012 * go.planet, .27, dark: go.planet, shadow: _planetShadow),
          sprite(2, .025 - .05 * apart, .34, .28, thin: go.bank),
          Positioned(left: -.08 * w, width: w * 1.16, height: h * .6, top: h * (.54 + .06 * go.bank),
            child: CustomPaint(key: ValueKey((_bank.name, 0)), painter: _LaunchTile(_bank, 0, thin: go.bank))),
          sprite(3, .02 - .06 * apart, .81 + .02 * apart, .51, thin: apart),
          sprite(4, .92 + .06 * apart, .87 + .02 * apart, .55, thin: apart),
          sprite(5, .54 - .23 * grow - .03 * apart, 1.05 - .07 * grow + .03 * apart, .47, thin: apart),
          // Fade the gradient stops directly as the canvas grows. A group
          // opacity here can allocate a new full-window surface every frame.
          if (grow < 1) GradientFill(LinearGradient(
            begin: Alignment.topCenter, end: Alignment.bottomCenter,
            colors: [
              for (final c in const [Color(0x00060f38), Color(0x38060f38), Color(0xa0081034), Color(0xb80b1036)])
                c.withValues(alpha: c.a * (1 - grow)),
            ],
            stops: const [.61, .71, .82, 1],
          )),
        ]),
      )),
      Positioned.fill(child: Flow(
        delegate: _Islands(_clock, world, layers),
        children: [for (final layer in layers) art(layer)],
      )),
      Positioned.fill(child: CustomPaint(painter: _BeaconLink(_clock, west, east, _reduced, go.beam))),
    ]);
  }
}

// Resolve each sheet once. The tiles share the frame and only draw their
// own source rectangle, so changing size doesn't require filtering a layer
// around each clipped copy of the whole sheet.
class _LaunchAtlas extends ChangeNotifier {
  _LaunchAtlas(this.name);
  final String name;
  ImageStream? _stream;
  ImageInfo? info;
  late final _listener = ImageStreamListener((frame, sync) {
    info?.dispose();
    info = frame;
    notifyListeners();
  });

  void resolve(ImageConfiguration config) {
    final stream = AssetImage('assets/art/orbit/launch-$name.webp').resolve(config);
    if (_stream?.key == stream.key) return;
    _stream?.removeListener(_listener);
    _stream = stream..addListener(_listener);
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    info?.dispose();
    super.dispose();
  }
}

class _LaunchTile extends CustomPainter {
  _LaunchTile(this.atlas, this.cell, {this.thin = 0, this.dark = 0, this.shadow}) : super(repaint: atlas);
  final _LaunchAtlas atlas;
  final int cell;

  /// How far a cloud has thinned: what is in shade goes first and its lit edges last.
  final double thin;

  /// How far [shadow] has come over it.
  final double dark;
  final _Shadow? shadow;

  /// Six to the sky's sheet; the cloud bank is a sheet by itself.
  bool get _six => atlas.name == 'sky';

  /// Takes off the low-alpha matte where the sky sheet's cells meet, and of what is left the darker the sooner. Where
  /// nothing is painted there is nothing to take, so the edges stay clean.
  ColorFilter get _filter {
    final shade = 1.5 * thin, all = Curves.easeInOut.transform(thin);
    final solid = _six ? 1.125 : 1.0;
    // The sun is behind it as it thins: rose and violet, or it would go grey over a dark app.
    final lit = 1 + .3 * thin, green = 1 - .12 * thin, glow = 26 * thin;
    return ColorFilter.matrix([
      lit, 0, 0, 0, glow,
      0, green, 0, 0, 0,
      0, 0, lit, 0, glow,
      .30 * shade, .59 * shade, .11 * shade, solid, 255 * (1 - solid - shade - all),
    ]);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final sheet = atlas.info?.image;
    if (sheet == null || size.isEmpty || thin >= 1 || dark >= 1) return;
    final width = sheet.width / (_six ? 3 : 1), height = sheet.height / (_six ? 2 : 1);
    final source = Rect.fromLTWH((cell % 3) * width, (cell ~/ 3) * height, width, height);
    final paint = Paint()..filterQuality = _six ? FilterQuality.low : FilterQuality.medium;
    if (_six || thin > 0) paint.colorFilter = _filter;
    final whole = Offset.zero & size, shadow = this.shadow;
    if (dark <= 0 || shadow == null) {
      canvas.drawImageRect(sheet, source, whole, paint);
      return;
    }
    final middle = Offset.lerp(shadow.from, shadow.to, dark)!.scale(size.width, size.height);
    final round = size.width * ui.lerpDouble(shadow.small, shadow.large, dark)!;
    final black = Color.fromRGBO(0, 0, 0, math.min(1, dark * 5));
    canvas
      ..saveLayer(whole, Paint())
      ..drawImageRect(sheet, source, whole, paint)
      ..drawCircle(middle, round, Paint()
        ..blendMode = BlendMode.dstOut
        ..shader = ui.Gradient.radial(middle, round, [black, black, const Color(0x00000000)], const [0, .72, 1]))
      ..restore();
  }

  @override
  bool shouldRepaint(_LaunchTile old) => atlas != old.atlas || cell != old.cell || thin != old.thin || dark != old.dark || shadow != old.shadow;
}

class _NightSky extends CustomPainter {
  const _NightSky();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    canvas.pourRect(rect, Paint()..shader = const LinearGradient(
      begin: Alignment.topCenter, end: Alignment.bottomCenter,
      colors: [Color(0xff090e45), Color(0xff142a87), Color(0xff546ffa), Color(0xffd48af3)],
      stops: [0, .49, .72, 1],
    ).createShader(rect));
  }

  @override
  bool shouldRepaint(_NightSky old) => false;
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
  _BeaconLink(this.clock, this.west, this.east, this.reduced, this.apart) : super(repaint: clock);
  final Animation<double> clock;
  final _Layer west, east;
  final bool reduced;

  /// How far it has parted in the middle and been reeled in to its two towers.
  final double apart;

  @override
  void paint(Canvas canvas, Size size) {
    if (apart >= 1) return;
    final start = west.light(clock.value, size);
    final end = east.light(clock.value, size);
    final control = Offset(size.width / 2, end.dy + 52);
    var path = Path()
      ..moveTo(start.dx, start.dy)
      ..quadraticBezierTo(control.dx, control.dy, end.dx, end.dy);
    if (apart > 0) {
      final whole = path.computeMetrics().first, half = whole.length / 2;
      path = whole.extractPath(0, half * (1 - apart))
        ..addPath(whole.extractPath(half * (1 + apart), whole.length), Offset.zero);
    }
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
    // It goes out as the beam opens under it.
    final lit = (1 - apart * 5).clamp(0.0, 1.0);
    final glow = Paint()
      ..color = const Color(0xff89ecff).withValues(alpha: .8 * lit)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);
    canvas.drawCircle(point, 4, glow);
    canvas.drawCircle(point, 1.6, Paint()..color = const Color(0xffffffff).withValues(alpha: lit));
    for (final tower in [start, end]) {
      final phase = tower == start ? t : 1 - t;
      canvas.drawCircle(tower, 3 + 3 * math.pow(1 - phase, 9).toDouble(),
          glow..color = const Color(0xffff66ef).withValues(alpha: .667 * (1 - apart)));
      canvas.drawCircle(tower, 1.2, Paint()..color = const Color(0xffffefff).withValues(alpha: 1 - apart));
    }
  }

  @override
  bool shouldRepaint(_BeaconLink old) =>
      clock != old.clock || west != old.west || east != old.east || reduced != old.reduced || apart != old.apart;
}
