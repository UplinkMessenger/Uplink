import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderProxyBox, ShaderMaskLayer;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../app_seen.dart';
import '../../art/app_icon.dart';
import '../../desktop/window_size.dart';
import '../../kit/gradient_fill.dart';
import '../../l10n/words.dart';
import '../window_chrome.dart';

part 'orbit_motion.dart';
part 'orbit_launch.dart';
part 'orbit_leaving.dart';
part 'orbit_shore.dart';

/// The islands float above one continuous view of the lake. Only the form scrolls.
class OrbitScene extends StatefulWidget {
  const OrbitScene({super.key, required this.child, this.welcome = false, this.nativeWindow});

  /// A native Orbit window uses a capped timer and reserves the title strip.
  /// Embedded scenes follow the host window unless explicitly configured.
  final bool? nativeWindow;
  bool get native => nativeWindow ?? DeskWindow.supportsOrbit;

  static bool compactOf(BuildContext context) =>
      (DeskWindow.orbitWelcome.value || DeskWindow.extended) && (context.findAncestorWidgetOfExactType<OrbitScene>()?.welcome ?? false);

  final bool welcome;

  final Widget child;

  @override
  State<OrbitScene> createState() => _OrbitSceneState();
}

class _OrbitSceneState extends State<OrbitScene> with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(vsync: this, duration: const Duration(seconds: 24));
  ImageInfo? _painting;
  ui.ImageShader? _water;
  bool get _extended => widget.welcome && DeskWindow.extended;
  ImageStream? _lakeStream;
  late final _listener = ImageStreamListener(_onLake);
  bool _paused = false;
  Timer? _ambient;
  final _elapsed = Stopwatch();
  bool _reduced = false;
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    AppSeen.follow();
    AppSeen.now.addListener(_sync);
  }

  @override
  void didUpdateWidget(OrbitScene oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.native != widget.native) {
      _clock.stop();
      _ambient?.cancel();
      _ambient = null;
      _elapsed.stop();
      _sync();
    }
  }

  void _tick(Timer _) {
    _clock.value = (_elapsed.elapsedMicroseconds % 24000000) / 24000000;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context) || context.tokens.reducedMotion;
    _visible = TickerMode.valuesOf(context).enabled;
    _sync();
  }

  void _sync() {
    if (_extended || !_reduced) {
      _lakeStream ??= (_extended ? _shore : _lakeImage).resolve(createLocalImageConfiguration(context))..addListener(_listener);
    }
    final play = !_paused && !_reduced && _visible && AppSeen.now.value;
    if (!widget.native) {
      if (play && !_clock.isAnimating) _clock.repeat();
      if (!play) _clock.stop();
      return;
    }
    if (play) {
      // The lake and islands drift slowly. No display-rate ticker runs while idle.
      _elapsed.start();
      _ambient ??= Timer.periodic(const Duration(microseconds: 33333), _tick);
    } else {
      _ambient?.cancel();
      _ambient = null;
      _elapsed.stop();
    }
  }

  // Share the decoded painting with the still background and moving flowers.
  void _onLake(ImageInfo info, bool sync) {
    _water?.dispose();
    _painting?.dispose();
    if (_extended) {
      _water = ui.ImageShader(info.image, TileMode.clamp, TileMode.clamp, Matrix4.identity().storage, filterQuality: FilterQuality.low);
    }
    if (sync) {
      _painting = info;
    } else {
      setState(() => _painting = info);
    }
  }

  @override
  void dispose() {
    AppSeen.now.removeListener(_sync);
    _ambient?.cancel();
    _clock.dispose();
    _lakeStream?.removeListener(_listener);
    _water?.dispose();
    _painting?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = _reduced;
    if (widget.welcome && (DeskWindow.orbitWelcome.value || _extended)) return _compact();
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(
          child: RepaintBoundary(
            child: ColoredBox(
              color: const Color(0xff0d194a),
              child: LayoutBuilder(
                builder: (context, box) {
                  if (box.biggest.isEmpty) return const SizedBox.shrink();
                  return _scene(box.biggest, reduced);
                },
              ),
            ),
          ),
        ),
        _OrbitControls(native: widget.native, play: reduced ? const SizedBox(height: 44) : _play(), child: widget.child),
      ],
    );
  }

  // The native window supplies a narrow transparent margin at each side.
  // Only the art can paint there. Forms retain the same local coordinates.
  Widget _compact() {
    final inset = _extended ? DeskWindow.orbitMargin : 0.0;
    final width = 684 + inset * 2;
    return FittedBox(
      child: SizedBox(
        width: width,
        height: 760,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned(
              left: inset,
              top: 0,
              width: 684,
              height: 760,
              child: ExcludeSemantics(
                child: RepaintBoundary(
                  child: _extended
                      ? FittedBox(
                          child: SizedBox.fromSize(
                            size: _lake,
                            child: Stack(
                              fit: StackFit.expand,
                              clipBehavior: Clip.none,
                              children: [_landAndSky(), _islands(_lake, _reduced)],
                            ),
                          ),
                        )
                      : _scene(const Size(684, 760), _reduced),
                ),
              ),
            ),
            Positioned(
              left: inset,
              top: 0,
              width: 684,
              height: 760,
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(size: const Size(684, 760)),
                child: _OrbitControls(
                  native: widget.native,
                  play: _reduced ? const SizedBox(height: 44) : _play(),
                  child: widget.child,
                ),
              ),
            ),
            if (_extended && _painting != null)
              Positioned(
                left: inset,
                top: 0,
                width: 684,
                height: 760,
                child: IgnorePointer(
                  key: const ValueKey('orbit-foreground'),
                  child: RepaintBoundary(
                    child: CustomPaint(
                      foregroundPainter: _reduced ? null : _LakeLight(_clock, _painting!.image, null, banks: true),
                      child: RepaintBoundary(child: CustomPaint(painter: _ShoreForeground(_painting!.image))),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _landAndSky() {
    final painting = _painting?.image;
    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        if (painting != null)
          RepaintBoundary(child: CustomPaint(painter: _LakePlate(painting), isComplex: true))
        else
          const ColoredBox(color: Color(0xff071349)),
        ClipRect(
          child: CustomPaint(painter: _SkyPainter(_clock, _reduced)),
        ),
        if (!_reduced && painting != null) CustomPaint(painter: _LakeLight(_clock, painting, _water, banks: false)),
      ],
    );
  }

  Widget _play() => GlacierPressable(
    key: const ValueKey('orbit-play'),
    semanticLabel: _paused ? 'Resume island motion'.t : 'Pause island motion'.t,
    onPressed: () {
      setState(() => _paused = !_paused);
      _sync();
    },
    builder: (context, state) => SizedBox.square(
      dimension: 44,
      child: Center(
        child: Container(
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Color(state.focused ? 0xee0a1029 : 0x990a1029),
            border: Border.all(color: Color(state.focused ? 0xffffffff : 0x66ffffff)),
          ),
          child: AppIcon(_paused ? Lucide.play : Lucide.pause, size: 15, color: const Color(0xffffffff), wash: false),
        ),
      ),
    ),
  );

  Widget _scene(Size viewport, bool reduced) {
    // Keep the moon, rings and crystal shores at their painted proportions.
    // Extra space on phones and wide screens comes from the quiet central sky.
    final scale = math.min(viewport.width / _lake.width, viewport.height / _lake.height);
    final size = viewport / scale;
    return FittedBox(
      fit: BoxFit.contain,
      clipBehavior: Clip.hardEdge,
      child: SizedBox.fromSize(
        size: size,
        child: Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(child: _landscape(size)),
            CustomPaint(painter: _SkyPainter(_clock, reduced)),
            if (!reduced && _painting != null) CustomPaint(painter: _ShorePainter(_clock, _painting!.image)),
            _islands(size, reduced),
          ],
        ),
      ),
    );
  }

  Widget _landscape(Size size) {
    if (size.height <= _lake.height * 1.1) {
      return const Image(image: _lakeImage, centerSlice: Rect.fromLTRB(302, 522, 714, 690), fit: BoxFit.fill);
    }

    // Tall phones need more sky than the painting contains. Fade the sky
    // into the same midnight blue from both ends so stars stay pinpoints.
    const clear = Color(0x00ffffff), solid = Color(0xffffffff);
    return ColoredBox(
      color: const Color(0xff02104c),
      child: Stack(
        children: [
          for (final top in [true, false])
            Positioned(
              top: top ? 0 : null,
              bottom: top ? null : 0,
              left: 0,
              right: 0,
              height: _lake.height,
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (rect) => LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: top ? const [solid, clear] : const [clear, solid],
                  stops: const [.41, .54],
                ).createShader(rect),
                child: const Image(image: _lakeImage),
              ),
            ),
        ],
      ),
    );
  }

  Widget _islands(Size size, bool reduced) {
    final layers = _extended ? _macLayers : _layers;
    return Flow(
      delegate: _Islands(_clock, size, layers),
      clipBehavior: Clip.none,
      children: [for (final layer in layers) _layer(layer, reduced)],
    );
  }

  Widget _layer(_Layer layer, bool reduced) {
    final cell = layer.cell;
    final sheetWidth = layer.width * (layer.asteroid ? 3 : 2);
    final image = Image.asset(
      'assets/art/orbit/${layer.asset}.webp',
      // Share one small decode across all three rocks during login.
      cacheWidth: layer.asteroid ? 480 : null,
      fit: BoxFit.fill,
      filterQuality: FilterQuality.medium,
      color: layer.cloud ? const Color(0xe0ffffff) : null,
      colorBlendMode: BlendMode.modulate,
    );
    Widget art = cell == null
        ? image
        : ClipRect(
            child: OverflowBox(
              alignment: cell,
              minHeight: layer.height * 2,
              maxHeight: layer.height * 2,
              minWidth: sheetWidth,
              maxWidth: sheetWidth,
              child: image,
            ),
          );
    if (layer.cloud && _extended) {
      // The site's cloud atlas ends at a hard crop. Let those wisps fade
      // out entirely before the clear part of the Mac window runs out.
      art = ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (rect) => const LinearGradient(
          colors: [Color(0x00ffffff), Color(0x00ffffff), Color(0xffffffff), Color(0xffffffff), Color(0x00ffffff)],
          stops: [0, .105, .30, .85, 1],
        ).createShader(rect),
        child: art,
      );
    }
    if (!reduced && !layer.cloud && !layer.asteroid) {
      art = CustomPaint(
        foregroundPainter: _Landmarks(_clock, layer),
        child: layer == _wind ? ClipPath(clipper: const _RemoveBlades(), child: art) : art,
      );
    }
    return art;
  }
}

// Move retained layers during paint. No widget builds or layout per island per tick.
class _Islands extends FlowDelegate {
  _Islands(this.clock, this.world, this.layers) : super(repaint: clock);
  final Animation<double> clock;
  final Size world;
  final List<_Layer> layers;
  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) => BoxConstraints.tight(Size(layers[i].width, layers[i].height));
  @override
  void paintChildren(FlowPaintingContext context) {
    for (int i = 0; i < layers.length; i++) {
      final layer = layers[i];
      final point = layer.rect(world).topLeft + layer.shift(clock.value) + const Offset(-26, -34) * layer.gone;
      final matrix = Matrix4.translationValues(point.dx, point.dy, 0);
      if (layer.asteroid) {
        final half = layer.width / 2;
        matrix
          ..translateByDouble(half, half, 0, 1)
          ..rotateZ(.35 * math.sin(_turn * clock.value + layer.phase) - 1.1 * layer.gone)
          ..scaleByDouble(1 - .8 * layer.gone, 1 - .8 * layer.gone, 1, 1)
          ..translateByDouble(-half, -half, 0, 1);
      }
      context.paintChild(i, transform: matrix, opacity: 1 - layer.gone * layer.gone);
    }
  }

  @override
  bool shouldRepaint(_Islands old) => old.world != world || old.clock != clock || old.layers != layers;
}

// The header belongs to the active form. The motion control belongs to
// the scene, so replacing a form preserves both the clock and its pause state.
class _OrbitControls extends InheritedWidget {
  const _OrbitControls({required this.play, required this.native, required super.child});
  final bool native;
  final Widget play;

  @override
  bool updateShouldNotify(_OrbitControls old) => old.play != play || old.native != native;
}

class OrbitFrame extends StatelessWidget {
  const OrbitFrame({super.key, required this.action, required this.child});

  final Widget? action;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final controls = context.dependOnInheritedWidgetOfExactType<_OrbitControls>();
    // Sign-in opened directly from Settings or Admin has no welcome scene.
    if (controls == null) {
      return OrbitScene(
        child: OrbitFrame(action: action, child: child),
      );
    }
    final narrow = MediaQuery.sizeOf(context).width < 460;
    final mac = controls.native && DeskWindow.orbitWelcome.value;
    if (mac) MacChrome.sayStrip(height: 60 * DeskWindow.orbitWidth / 684, dark: true);
    return SafeArea(
      child: Column(
        children: [
          WindowDragArea(
            child: Padding(
              padding: EdgeInsetsDirectional.fromSTEB(mac ? 73 : 12 + TopBarLights.roomOf(context), 8, 16, 8),
              child: Row(
                mainAxisAlignment: narrow ? MainAxisAlignment.end : MainAxisAlignment.spaceBetween,
                children: [
                  controls.play,
                  if (action != null) Flexible(child: action!),
                ],
              ),
            ),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

// Coordinates in crystal-lake.webp. Right-side offsets start at the right
// edge. The small islands are cells of the website's sprite sheets.
const _lake = Size(1190, 1322);
const _lakeImage = AssetImage('assets/art/orbit/crystal-lake.webp');
const _west = _Layer('island', -66, .30, 277, 253, 1, 0, beacon: Offset(.616, .074));
const _east = _Layer('east', -205, .435, 251, 209, .81, 2.3, right: true, beacon: Offset(.304, .063));
const _wind = _Layer('havens', 206, .235, 126, 126, .42, 1.3, cell: Alignment.topRight, beacon: Offset(.445, .114));
const _tower = _Layer('peaks', -122, .37, 72, 72, .34, 2.6, right: true, cell: Alignment.topLeft, beacon: Offset(.56, .04));
const _falls = _Layer('havens', 116, .503, 79, 79, .54, 3.9, cell: Alignment.bottomLeft);
const _islandLayers = [
  _Layer('cirrus', -356, .494, 425, 239, .5, 1.2, right: true, cell: Alignment.bottomRight),
  _wind,
  _tower,
  _falls,
  _Layer('peaks', -222, .62, 78, 78, .48, 6.5, right: true, cell: Alignment.bottomRight),
  _west,
  _east,
];
const _macLayers = [
  ..._islandLayers,
  _Layer('debris', 18, .209, 32, 32, .48, 2.4, cell: Alignment.topRight),
  _Layer('debris', -58, .247, 70, 70, 1, .4, cell: Alignment.bottomCenter),
  _Layer('debris', -42, .474, 47, 47, .72, 4.3, cell: Alignment.topLeft),
];
const _layers = [
  _Layer('cirrus', -107, .119, 460, 259, .7, 4.5, cell: Alignment.bottomLeft),
  ..._islandLayers,
  _Layer('cirrus', -125, .36, 487, 274, .94, 2.9, cell: Alignment.bottomLeft),
];

class _Layer {
  const _Layer(
    this.asset,
    this.x,
    this.y,
    this.width,
    this.height,
    this.depth,
    this.phase, {
    this.right = false,
    this.cell,
    this.beacon = Offset.zero,
    this.gone = 0,
  });
  final String asset;
  final double x, y, width, height, depth, phase;
  final bool right;
  final Alignment? cell;
  final Offset beacon;

  /// How far a rock has tumbled off into the distance.
  final double gone;

  bool get cloud => asset == 'cirrus';
  bool get asteroid => asset == 'debris';

  Rect rect(Size size) {
    final top = y * math.min(size.height, _lake.height * 1.35);
    return Rect.fromLTWH(right ? size.width + x : x, top, width, height);
  }

  Offset light(double time, Size size) => rect(size).topLeft + beacon.scale(width, height) + shift(time);

  Offset shift(double time) {
    final angle = time * math.pi * 2;
    if (asteroid) return Offset(depth * 10 * math.cos(angle + phase), depth * 14 * math.sin(angle * 2 + phase));
    if (cloud) return Offset(32 * math.cos(angle + phase), depth * 5 * math.sin(angle * 2 + phase));
    return Offset(depth * 3 * math.cos(angle * 2 + phase), depth * 9 * math.sin(angle * 3 + phase));
  }
}

void _shootingStars(Canvas canvas, Size size, double time) {
  // Three staggered shooting stars, each visible for less than two seconds.
  for (final (x, y, delay, period, duration, span) in const [
    (.96, -.045, .66, 8, 1.65, .65),
    (.93, .03, .48, 8, 1.4, .45),
    (.63, -.02, 4.8, 12, 1.85, .55),
  ]) {
    final p = (time * 24 + delay) % period / duration;
    if (p > 1) continue;
    final alpha = math.min(1.0, math.min(4 * p, (1 - p) * 3));
    final distance = p * _lake.width * span;
    final head = Offset(x * size.width - distance, y * size.height + distance * .43);
    final tail = head + const Offset(180, -77);
    final light = const Color(0xffffffff).withValues(alpha: alpha);
    final paint = Paint()
      ..strokeWidth = 3
      ..shader = LinearGradient(
        colors: [light, const Color(0x00ffadff)],
        begin: Alignment.bottomLeft,
        end: Alignment.topRight,
      ).createShader(Rect.fromPoints(head, tail));
    canvas.pourLine(head, tail, paint);
    canvas.drawCircle(head, 4, Paint()..color = light);
  }
}

class _SkyPainter extends CustomPainter {
  _SkyPainter(this.clock, this.reduced) : super(repaint: clock);
  final Animation<double> clock;
  final bool reduced;

  @override
  void paint(Canvas canvas, Size size) {
    final time = clock.value;
    if (!reduced) _shootingStars(canvas, size, time);

    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = const Color(0x99e4edff);
    void arc(_Layer start, _Layer end) {
      final a = start.light(time, size), b = end.light(time, size);
      final mid = (a + b) / 2;
      canvas.drawPath(
        Path()
          ..moveTo(a.dx, a.dy)
          ..quadraticBezierTo(mid.dx, mid.dy + 21, b.dx, b.dy),
        line,
      );
    }

    arc(_west, _wind);
    arc(_east, _tower);
    final a = _west.light(time, size), b = _east.light(time, size);
    final link = Path()
      ..moveTo(a.dx, a.dy)
      ..quadraticBezierTo(size.width * .45, b.dy + 105, b.dx, b.dy);
    line
      ..strokeWidth = 3
      ..shader = const LinearGradient(
        colors: [Color(0xffffaeff), Color(0xff90faff), Color(0xffffcaff)],
      ).createShader(Rect.fromPoints(a, b));
    canvas.drawPath(link, line);
    if (reduced) return;

    // Painted stars and crystal tips, anchored to their nearest corner.
    final tips = [
      const Offset(107, 87),
      Offset(size.width - 205, 92),
      const Offset(107, 326),
      Offset(size.width - 264, 453),
      Offset(98, size.height - 606),
      Offset(size.width - 15, size.height - 532),
      Offset(144, size.height - 353),
      Offset(size.width - 99, size.height - 392),
    ];
    for (var i = 0; i < tips.length; i++) {
      final phase = (clock.value * 2 + i * .4417) % 1;
      if (phase > .18) continue;
      final pulse = math.sin(math.pi * phase / .18);
      final center = tips[i];
      final r = (i < 4 ? 24 : 14) * pulse;
      final paint = Paint()..color = const Color(0xffefffff).withValues(alpha: pulse);
      canvas.drawPath(
        Path()
          ..moveTo(center.dx, center.dy - r * 1.4)
          ..relativeLineTo(r * .18, r * 1.22)
          ..relativeLineTo(r * .82, r * .18)
          ..relativeLineTo(-r * .82, r * .18)
          ..relativeLineTo(-r * .18, r * 1.22)
          ..relativeLineTo(-r * .18, -r * 1.22)
          ..relativeLineTo(-r * .82, -r * .18)
          ..relativeLineTo(r * .82, -r * .18)
          ..close(),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_SkyPainter oldDelegate) => oldDelegate.clock != clock || oldDelegate.reduced != reduced;
}
