import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../art/app_icon.dart';
import '../art/lucide.g.dart';
import '../l10n/words.dart';

/// Flutter version of the website's Orbit scene (site-src/redesigns/islands.mjs
/// and public/design.js). The sky already includes the moon and ringed planet.
/// The smaller header uses the painted telescope and turbines from east and
/// havens, so they don't need their own tiny animation layers here.
class OrbitHeader extends StatefulWidget {
  const OrbitHeader({super.key});

  @override
  State<OrbitHeader> createState() => _OrbitHeaderState();
}

class _OrbitHeaderState extends State<OrbitHeader> with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(vsync: this, duration: const Duration(seconds: 24));
  bool _paused = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  void _sync() {
    if (MediaQuery.disableAnimationsOf(context) || context.tokens.reducedMotion) {
      _clock.reset();
    } else if (_paused) {
      _clock.stop();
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
    final reduced = MediaQuery.disableAnimationsOf(context) || context.tokens.reducedMotion;
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(
          child: RepaintBoundary(
            child: ColoredBox(
              color: const Color(0xff0d194a),
              child: LayoutBuilder(builder: (context, box) {
                if (box.biggest.isEmpty) return const SizedBox.shrink();
                final height = _width * box.maxHeight / box.maxWidth;
                return FittedBox(
                  fit: BoxFit.contain,
                  clipBehavior: Clip.hardEdge,
                  child: SizedBox(
                    width: _width,
                    height: height,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // As on the site, anchor the planet to the right and
                        // blend in the left edge on taller screens for the moon.
                        RepaintBoundary(child: Stack(fit: StackFit.expand, children: [
                          _art('sky-still', fit: BoxFit.cover, alignment: Alignment.centerRight),
                          if (height > _height)
                            ShaderMask(
                              blendMode: BlendMode.dstIn,
                              shaderCallback: (rect) => const LinearGradient(
                                colors: [Color(0xffffffff), Color(0x00ffffff)],
                                stops: [.35, .65],
                              ).createShader(rect),
                              child: _art('sky-still', fit: BoxFit.cover, alignment: Alignment.centerLeft),
                            ),
                        ])),
                        CustomPaint(painter: _SkyPainter(_clock, reduced)),
                        for (final island in _islands) _layer(island, height),
                        _layer(_mist, height),
                        _layer(_west, height),
                        _layer(_east, height),
                        _layer(_cirrus, height),
                        _layer(_clouds, height),
                      ],
                    ),
                  ),
                );
              }),
            ),
          ),
        ),
        Align(
          alignment: const Alignment(0, -.43),
          child: FractionallySizedBox(
            heightFactor: .47,
            child: Image.asset('assets/art/ghost-mark.png', semanticLabel: 'Uplink', color: const Color(0xffffffff)),
          ),
        ),
        if (!reduced)
          PositionedDirectional(
            start: 10,
            bottom: 8,
            child: GlacierPressable(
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
                      color: Color(state.hovered || state.focused ? 0xee0a1029 : 0x990a1029),
                      border: Border.all(color: Color(state.focused ? 0xffffffff : 0x66ffffff)),
                    ),
                    child: AppIcon(_paused ? Lucide.play : Lucide.pause, size: 15, color: const Color(0xffffffff), wash: false),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  // Only the transforms and connecting paths change each frame.
  Widget _layer(_Layer layer, double height) {
    final quadrant = layer.quadrant;
    final image = _art(layer.asset, cacheWidth: quadrant != null ? 384 : layer.width < 500 ? 512 : 1088);
    return Positioned.fromRect(
      rect: layer.rect(height),
      child: AnimatedBuilder(
        animation: _clock,
        builder: (context, child) => Transform.translate(offset: layer.shift(_clock.value), child: child),
        child: quadrant == null
            ? image
            : ClipRect(
                child: OverflowBox(
                  alignment: quadrant,
                  minHeight: layer.height * 2,
                  maxHeight: layer.height * 2,
                  minWidth: layer.width * 2,
                  maxWidth: layer.width * 2,
                  child: image,
                ),
              ),
      ),
    );
  }

  Image _art(String name, {int? cacheWidth, BoxFit fit = BoxFit.fill, Alignment alignment = Alignment.center}) =>
      Image.asset('assets/art/orbit/$name.webp', fit: fit, alignment: alignment, cacheWidth: cacheWidth);
}

// Positions in the website's 1672 × 941 sky. The small islands are individual
// quadrants of two sprite sheets. A beacon is a fraction of its island's size.
const _width = 1672.0, _height = 941.0;
const _west = _Layer('island', -44, 440, 414, 379, 1, 0, beacon: Offset(.616, .074));
const _east = _Layer('east', 1408, 557, 323, 269, .81, 2.3, beacon: Offset(.304, .063));
const _islands = [
  _Layer('havens', 341, 546, 117, 117, .18, 0, quadrant: Alignment.topRight, beacon: Offset(.445, .114)),
  _Layer('havens', 1211, 630, 127, 127, .25, 1.3, quadrant: Alignment.bottomRight, beacon: Offset(.772, .121)),
  _Layer('peaks', 1555, 470, 100, 100, .32, 2.6, quadrant: Alignment.topLeft, beacon: Offset(.56, .04)),
  _Layer('havens', 296, 678, 157, 157, .39, 3.9, quadrant: Alignment.bottomLeft),
  _Layer('peaks', 535, 649, 72, 72, .46, 5.2, quadrant: Alignment.bottomLeft, beacon: Offset(.694, .136)),
  _Layer('peaks', 1115, 725, 105, 105, .53, 6.5, quadrant: Alignment.bottomRight),
  _Layer('peaks', -30, 301, 117, 117, .60, 7.8, quadrant: Alignment.topRight, beacon: Offset(.723, .128)),
];
const _mist = _Layer('mist', -50, 132, 1772, 847, .62, 4.6);
const _cirrus = _Layer('cirrus', -84, 56, 1840, 875, 1.13, 5.2);
const _clouds = _Layer('clouds', -50, 19, 1772, 941, 1.36, 2.6);

class _Layer {
  const _Layer(this.asset, this.x, this.y, this.width, this.height, this.depth, this.phase, {this.quadrant, this.beacon = Offset.zero});
  final String asset;
  final double x, y, width, height, depth, phase;
  final Alignment? quadrant;
  final Offset beacon;

  // Spread the islands vertically without stretching the painted details.
  Rect rect(double skyHeight) => Rect.fromLTWH(x, y * skyHeight / _height, width, width > _width ? height * skyHeight / _height : height);
  Offset light(double time, double skyHeight) => rect(skyHeight).topLeft + beacon.scale(width, height) + shift(time);

  Offset shift(double time) {
    final angle = time * math.pi * 2;
    final drift = asset == 'cirrus' ? 32 * math.sin(angle) : 0.0;
    return Offset(drift + depth * 3 * math.cos(angle * 2 + phase), depth * 11 * math.sin(angle * 3 + phase));
  }
}

class _SkyPainter extends CustomPainter {
  _SkyPainter(this.clock, this.reduced) : super(repaint: clock);
  final Animation<double> clock;
  final bool reduced;

  @override
  void paint(Canvas canvas, Size size) {
    final time = clock.value;
    if (!reduced) {
      // Three staggered shooting stars, each visible for less than two seconds.
      for (final (x, y, delay, period, duration, span) in const [
        (.96, -.045, .66, 8, 1.65, .65),
        (.93, .03, .48, 8, 1.4, .45),
        (.63, -.02, 4.8, 12, 1.85, .55),
      ]) {
        final p = (time * 24 + delay) % period / duration;
        if (p > 1) continue;
        final alpha = math.min(1.0, math.min(4 * p, (1 - p) * 3));
        final distance = p * _width * span;
        final head = Offset(x * _width - distance, y * size.height + distance * .43);
        final tail = head + const Offset(180, -77);
        final light = const Color(0xffffffff).withValues(alpha: alpha);
        final paint = Paint()
          ..strokeWidth = 3
          ..shader = LinearGradient(colors: [light, const Color(0x00ffadff)], begin: Alignment.bottomLeft, end: Alignment.topRight).createShader(Rect.fromPoints(head, tail));
        canvas.drawLine(head, tail, paint);
        canvas.drawCircle(head, 4, Paint()..color = light);
      }
    }

    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = const Color(0x99e4edff);
    void arc(int start, int end, double bow) {
      final a = _islands[start].light(time, size.height), b = _islands[end].light(time, size.height);
      final mid = (a + b) / 2;
      final sag = math.min(size.height * .07, (b.dx - a.dx).abs() * bow);
      canvas.drawPath(Path()..moveTo(a.dx, a.dy)..quadraticBezierTo(mid.dx, mid.dy + 2 * sag, b.dx, b.dy), line);
    }

    arc(6, 0, .07);
    arc(0, 4, .085);
    arc(4, 1, .06);
    arc(1, 2, .07);
    final a = _west.light(time, size.height), b = _east.light(time, size.height);
    final link = Path()
      ..moveTo(a.dx, a.dy)
      ..quadraticBezierTo(_width * .45, math.max(a.dy, b.dy) + size.height * .125, b.dx, b.dy);
    line
      ..strokeWidth = 3
      ..shader = const LinearGradient(colors: [Color(0xffffaeff), Color(0xff90faff), Color(0xffffcaff)]).createShader(Rect.fromPoints(a, b));
    canvas.drawPath(link, line);
  }

  @override
  bool shouldRepaint(_SkyPainter oldDelegate) => oldDelegate.clock != clock || oldDelegate.reduced != reduced;
}
