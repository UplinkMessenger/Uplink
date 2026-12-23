/// Terminal and illustrated renderers for the Bonsai plugin:
/// - [BonsaiAsciiView]: monospace late.sh-inspired terminal art with warm frame & status line.
/// - [BonsaiVectorCanvas]: custom illustrated Flutter Canvas.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../bonsai/bonsai_form.dart';
import '../bonsai/bonsai_model.dart';
import '../bonsai/bonsai_tree.dart';
import 'interaction_motion.dart';

/// Palette tuned for both dark (deep slate like late.sh) and light Uplink themes.
@immutable
class BonsaiPalette {
  const BonsaiPalette({
    required this.frameBg,
    required this.frameBorder,
    required this.headerInk,
    required this.mutedInk,
    required this.trunk,
    required this.branch,
    required this.leaf,
    required this.leafHighlight,
    required this.blossom,
    required this.shoot,
    required this.pot,
    required this.potRim,
    required this.soil,
    required this.dead,
    required this.water,
    required this.alloy,
    required this.conduit,
  });

  factory BonsaiPalette.of(Tokens t, BonsaiHealth health) {
    final dark = t.isDark;
    final leafColor = switch (health) {
      BonsaiHealth.thriving => dark ? const Color(0xFF68B67A) : const Color(0xFF2E7D47),
      BonsaiHealth.thirsty => dark ? const Color(0xFF7FA876) : const Color(0xFF4C804A),
      BonsaiHealth.parched => dark ? const Color(0xFFC29B52) : const Color(0xFF9A6F26),
      BonsaiHealth.wilting => dark ? const Color(0xFFB37D47) : const Color(0xFF8C5324),
      BonsaiHealth.dead => dark ? const Color(0xFF7D7872) : const Color(0xFF7A736C),
    };
    final leafHi = switch (health) {
      BonsaiHealth.thriving => dark ? const Color(0xFF9AD99F) : const Color(0xFF48A162),
      BonsaiHealth.thirsty => dark ? const Color(0xFFA6C896) : const Color(0xFF6BA062),
      BonsaiHealth.parched => dark ? const Color(0xFFD6B56A) : const Color(0xFFB58A3A),
      BonsaiHealth.wilting => dark ? const Color(0xFFC99560) : const Color(0xFFA66B3B),
      BonsaiHealth.dead => dark ? const Color(0xFF8C8680) : const Color(0xFF8C857E),
    };

    return BonsaiPalette(
      // Faithful warm charcoal-indigo ground on dark (like late.sh), soft warm parchment on light.
      frameBg: dark ? const Color(0xFF1A1B26) : t.color('app-paper-2'),
      frameBorder: dark
          ? const Color(0xFF8D6840).withValues(alpha: 0.45)
          : const Color(0xFF9C7248).withValues(alpha: 0.35),
      headerInk: dark ? const Color(0xFFC58A4A) : const Color(0xFF8E5B26),
      mutedInk: dark ? const Color(0xFF8A8894) : t.color('app-ink-3'),
      trunk: dark ? const Color(0xFFC68A4A) : const Color(0xFF7B4F27),
      branch: dark ? const Color(0xFFAE7944) : const Color(0xFF6B4423),
      leaf: leafColor,
      leafHighlight: leafHi,
      blossom: dark ? const Color(0xFFF3A7BE) : const Color(0xFFD65F89),
      shoot: dark ? const Color(0xFFD8D05B) : const Color(0xFF8A9918),
      pot: dark ? const Color(0xFF9E7755) : const Color(0xFF8D6242),
      potRim: dark ? const Color(0xFFBE9570) : const Color(0xFFA97B56),
      soil: dark ? const Color(0xFF6B5D54) : const Color(0xFF5D4B3E),
      dead: dark ? const Color(0xFF7C7670) : const Color(0xFF847D76),
      alloy: dark ? const Color(0xffb3c5d5) : const Color(0xff475569),
      conduit: dark ? const Color(0xff55efff) : const Color(0xff00798e),
      water: dark ? const Color(0xFF6EC3E8) : const Color(0xFF1E84B5),
    );
  }

  final Color frameBg;
  final Color frameBorder;
  final Color headerInk;
  final Color mutedInk;
  final Color trunk;
  final Color branch;
  final Color leaf;
  final Color leafHighlight;
  final Color blossom;
  final Color shoot;
  final Color pot;
  final Color potRim;
  final Color soil;
  final Color dead;
  final Color water, alloy, conduit;

  Color colorFor(BonsaiCellKind kind) => switch (kind) {
    BonsaiCellKind.empty => const Color(0x00000000),
    BonsaiCellKind.trunk => trunk,
    BonsaiCellKind.branch => branch,
    BonsaiCellKind.leaf => leaf,
    BonsaiCellKind.leafHighlight => leafHighlight,
    BonsaiCellKind.blossom => blossom,
    BonsaiCellKind.shoot => shoot,
    BonsaiCellKind.pot => potRim,
    BonsaiCellKind.soil => soil,
    BonsaiCellKind.dead => dead,
    BonsaiCellKind.alloy => alloy,
    BonsaiCellKind.conduit => conduit,
    BonsaiCellKind.spark => blossom,
  };
}

/// late.sh-inspired monospace ASCII bonsai canvas with subtle frame and care footer.
class BonsaiAsciiView extends StatelessWidget {
  const BonsaiAsciiView({
    super.key,
    required this.state,
    required this.now,
    this.compact = false,
    this.showFooter = true,
    this.waterAnim = 0,
    this.pruneAnim = 0,
  });

  final BonsaiState state;
  final DateTime now;
  final bool compact;
  final bool showFooter;

  /// 0..1 progress of watering droplet shimmer.
  final double waterAnim;

  /// 0..1 progress of pruning snip shimmer.
  final double pruneAnim;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final health = state.healthAt(now);
    final palette = BonsaiPalette.of(t, health);
    final art = BonsaiGenerator.ascii(
      state,
      now,
      width: compact ? BonsaiGenerator.compactWidth : BonsaiGenerator.fullWidth,
      height: compact ? BonsaiGenerator.compactHeight : BonsaiGenerator.fullHeight,
    );
    const monoFamily = 'JetBrains Mono Variable';
    final fontSize = compact ? 11.0 : 13.5;
    final baseStyle = TextStyle(
      fontFamily: monoFamily,
      fontFamilyFallback: const ['monospace'],
      fontSize: fontSize,
      height: compact ? 1.08 : 1.16,
      letterSpacing: 0.4,
      color: palette.headerInk,
    );

    final spans = <TextSpan>[];
    final rows = art.grid;
    for (var y = 0; y < rows.length; y++) {
      final row = rows[y];
      var x = 0;
      while (x < row.length) {
        final kind = row[x].kind;
        final buf = StringBuffer(row[x].char);
        var next = x + 1;
        while (next < row.length && row[next].kind == kind) {
          buf.write(row[next].char);
          next++;
        }
        spans.add(
          TextSpan(
            text: buf.toString(),
            style: kind == BonsaiCellKind.empty ? null : TextStyle(color: palette.colorFor(kind)),
          ),
        );
        x = next;
      }
      if (y < rows.length - 1) spans.add(const TextSpan(text: '\n'));
    }

    final statusWord = state.statusWord(now);
    final statusColor = switch (health) {
      BonsaiHealth.thriving => palette.headerInk,
      BonsaiHealth.thirsty => palette.headerInk,
      BonsaiHealth.parched => const Color(0xFFD99B38),
      BonsaiHealth.wilting => const Color(0xFFD96B4F),
      BonsaiHealth.dead => palette.dead,
    };

    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 10 : t.space(4), vertical: compact ? t.space(2) : t.space(3)),
      decoration: BoxDecoration(
        color: palette.frameBg,
        borderRadius: BorderRadius.circular(t.radius(compact ? 'lg' : 'xl')),
        border: Border.all(color: palette.frameBorder),
      ),
      child: Stack(
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Classic late.sh header: `— bonsai ─────────`
              Row(
                children: [
                  SizedBox(
                    width: compact ? 10 : 18,
                    child: Container(height: 1, color: palette.frameBorder),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      state.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: baseStyle.copyWith(
                        fontSize: compact ? 10.5 : 12.5,
                        fontStyle: FontStyle.italic,
                        color: palette.headerInk,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(child: Container(height: 1, color: palette.frameBorder)),
                ],
              ),
              SizedBox(height: compact ? 4 : 8),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: ExcludeSemantics(
                    child: RichText(
                      textDirection: TextDirection.ltr,
                      softWrap: false,
                      text: TextSpan(style: baseStyle, children: spans),
                    ),
                  ),
                ),
              ),
              if (showFooter) ...[
                SizedBox(height: compact ? 4 : 8),
                Center(
                  child: RichText(
                    textAlign: TextAlign.center,
                    text: TextSpan(
                      style: baseStyle.copyWith(fontSize: compact ? 10.5 : 12.0),
                      children: [
                        TextSpan(
                          text: statusWord,
                          style: TextStyle(color: statusColor),
                        ),
                        TextSpan(
                          text: ' · ',
                          style: TextStyle(color: palette.mutedInk),
                        ),
                        if (state.dead) ...[
                          TextSpan(
                            text: 'r ',
                            style: TextStyle(color: palette.headerInk, fontStyle: FontStyle.italic),
                          ),
                          TextSpan(
                            text: 'replant',
                            style: TextStyle(color: palette.mutedInk, fontStyle: FontStyle.italic),
                          ),
                        ] else ...[
                          TextSpan(
                            text: 'w ',
                            style: TextStyle(
                              color: state.needsWaterAt(now) ? palette.water : palette.headerInk,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                          TextSpan(
                            text: state.wateredToday(now) ? 'watered' : 'water',
                            style: TextStyle(color: palette.mutedInk, fontStyle: FontStyle.italic),
                          ),
                          if (state.canPrune) ...[
                            TextSpan(
                              text: ' · ',
                              style: TextStyle(color: palette.mutedInk),
                            ),
                            TextSpan(
                              text: 'p ',
                              style: TextStyle(
                                color: state.needsPrune ? palette.shoot : palette.headerInk,
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                            TextSpan(
                              text: state.needsPrune ? 'prune' : 'trim',
                              style: TextStyle(color: palette.mutedInk, fontStyle: FontStyle.italic),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (waterAnim > 0 && waterAnim < 1)
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _BonsaiEffectsPainter(
                    waterProgress: waterAnim,
                    pruneProgress: 0,
                    waterColor: state.isBionic ? palette.conduit : palette.water,
                    leafColor: state.isBionic ? palette.conduit : palette.shoot,
                  ),
                ),
              ),
            ),
          if (pruneAnim > 0 && pruneAnim < 1)
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _BonsaiEffectsPainter(
                    waterProgress: 0,
                    pruneProgress: pruneAnim,
                    waterColor: state.isBionic ? palette.conduit : palette.water,
                    leafColor: state.isBionic ? palette.conduit : palette.shoot,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _BonsaiEffectsPainter extends CustomPainter {
  const _BonsaiEffectsPainter({
    required this.waterProgress,
    required this.pruneProgress,
    required this.waterColor,
    required this.leafColor,
  });

  final double waterProgress;
  final double pruneProgress;
  final Color waterColor;
  final Color leafColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (waterProgress > 0 && waterProgress < 1) {
      final alpha = (1.0 - waterProgress).clamp(0.0, 1.0);
      final paint = Paint()..color = waterColor.withValues(alpha: alpha * 0.85);
      for (var i = 0; i < 6; i++) {
        final x = size.width * (0.28 + i * 0.09);
        final y = size.height * (0.14 + ((waterProgress + i * 0.13) % 1.0) * 0.68);
        canvas.drawOval(Rect.fromCenter(center: Offset(x, y), width: 3.5, height: 6.0), paint);
      }
    }
    if (pruneProgress > 0 && pruneProgress < 1) {
      final alpha = (1.0 - pruneProgress).clamp(0.0, 1.0);
      final paint = Paint()..color = leafColor.withValues(alpha: alpha * 0.9);
      for (var i = 0; i < 5; i++) {
        final side = i.isEven ? 1.0 : -1.0;
        final x = size.width * (0.5 + side * (0.1 + pruneProgress * 0.24) + (i - 2) * 0.04);
        final y = size.height * (0.25 + pruneProgress * 0.45 + (i % 3) * 0.06);
        canvas.drawOval(Rect.fromCenter(center: Offset(x, y), width: 6.5, height: 3.5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_BonsaiEffectsPainter old) =>
      old.waterProgress != waterProgress || old.pruneProgress != pruneProgress;
}

/// Shared studio light, tabletop and inset frame for both painted views.
class BonsaiStudio extends StatelessWidget {
  const BonsaiStudio({super.key, required this.size, required this.compact, required this.child});

  final Size size;
  final bool compact;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final radius = BorderRadius.circular(t.radius(compact ? 'lg' : 'xl'));
    final paper = t.color('app-paper-2');
    return Container(
      width: size.width,
      height: size.height,
      clipBehavior: Clip.antiAlias,
      foregroundDecoration: BoxDecoration(
        border: Border.all(color: t.color('app-rule')),
        borderRadius: radius,
      ),
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: RadialGradient(
          center: const Alignment(-.18, -.25),
          radius: .9,
          colors: [
            Color.lerp(paper, t.isDark ? const Color(0xff78988e) : const Color(0xfffff9e3), t.isDark ? .3 : .68)!,
            Color.lerp(paper, const Color(0xff53756d), .09)!,
          ],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Align(
            alignment: Alignment.bottomCenter,
            child: FractionallySizedBox(
              heightFactor: .22,
              widthFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [t.color('app-ink').withValues(alpha: .055), const Color(0x00827258)],
                  ),
                ),
              ),
            ),
          ),
          RepaintBoundary(child: child),
        ],
      ),
    );
  }
}

/// Small botanical details also used as camera-facing sprites in 3D.
abstract final class BonsaiPaint {
  static const cyan = Color(0xff47f5ff);
  static const copper = Color(0xffdc8951);
  static const graphite = Color(0xff23303c);
  static const titanium = Color(0xff95acbc);

  static Color signal(BonsaiHealth health, double phase) => switch (health) {
    BonsaiHealth.thriving => cyan,
    BonsaiHealth.thirsty => Color.lerp(cyan, const Color(0xff207e91), .45 - .45 * math.cos(phase * 2 * math.pi))!,
    BonsaiHealth.parched => const Color(0xffffb635),
    BonsaiHealth.wilting => const Color(0xffff493c),
    BonsaiHealth.dead => const Color(0xff141e27),
  };

  static void glow(Canvas canvas, Offset at, double radius, Color color) {
    final paint = Paint();
    canvas.drawCircle(at, radius * 2.8, paint..color = color.withValues(alpha: color.a * .14));
    canvas.drawCircle(at, radius * 1.7, paint..color = color.withValues(alpha: color.a * .32));
    canvas.drawCircle(at, radius, paint..color = color);
    canvas.drawCircle(at, radius * .53, paint..color = const Color(0xffecffff).withValues(alpha: color.a));
  }

  static void crystal(Canvas canvas, Offset at, double radius, Color color) {
    glow(canvas, at, radius * .6, color);
    final top = at.translate(0, -radius * 1.48);
    final bottom = at.translate(0, radius * 1.2);
    final paint = Paint();
    for (final side in [-1, 1]) {
      final face = Path()..addPolygon([top, at.translate(radius * .77 * side, 0), bottom], true);
      canvas.drawPath(face, paint..color = side < 0 ? const Color(0xffefffff) : color);
    }
  }

  static void filament(Canvas canvas, Offset at, double angle, double fade) {
    final color = cyan.withValues(alpha: fade);
    canvas.drawLine(
      at,
      at + Offset.fromDirection(angle, 9),
      Paint()
        ..strokeWidth = 1.6
        ..color = color,
    );
    glow(canvas, at, 1.7, color);
  }

  static void shadow(Canvas canvas, Offset center, double width, double height) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(width, height);
    const rect = Rect.fromLTWH(-.5, -.5, 1, 1);
    canvas.drawOval(
      rect,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0x770f1211), Color(0x330f1211), Color(0x000f1211)],
          stops: [0, .56, 1],
        ).createShader(rect),
    );
    canvas.restore();
  }

  static void leaf(Canvas canvas, Offset base, double angle, double length, Color color) {
    canvas.save();
    canvas.translate(base.dx, base.dy);
    canvas.rotate(angle);
    canvas.scale(length);
    final half = Path()
      ..quadraticBezierTo(.3, -.48, 1, 0)
      ..quadraticBezierTo(.48, -.12, 0, 0);
    final blade = Path()
      ..quadraticBezierTo(.3, -.48, 1, 0)
      ..quadraticBezierTo(.46, .48, 0, 0);
    canvas.drawPath(blade, Paint()..color = color);
    canvas.drawPath(half, Paint()..color = Color.lerp(color, const Color(0xfffffbb6), .37)!.withValues(alpha: color.a));
    canvas.restore();
  }

  static void blossom(Canvas canvas, Offset at, double radius, {bool bionic = false}) {
    canvas.save();
    canvas.translate(at.dx, at.dy);
    canvas.scale(radius);
    if (bionic) glow(canvas, Offset.zero, .58, const Color(0xffff99bc));
    final petal = Path()
      ..moveTo(0, .08)
      ..cubicTo(-.7, -.52, -.29, -1.25, 0, -.87)
      ..cubicTo(.4, -1.17, .58, -.35, 0, .08);
    final paint = Paint();
    for (var i = 0; i < 5; i++) {
      canvas.drawPath(petal, paint..color = i.isEven ? const Color(0xffffd6dc) : const Color(0xffffafbb));
      canvas.rotate(math.pi * .4);
    }
    canvas.drawCircle(Offset.zero, .32, paint..color = const Color(0xffc95461));
    canvas.drawCircle(Offset.zero, .18, paint..color = bionic ? cyan : const Color(0xffffd478));
    canvas.restore();
  }

  static void drop(Canvas canvas, Offset at, double opacity) {
    canvas.save();
    canvas.translate(at.dx, at.dy);
    final drop = Path()
      ..moveTo(0, -6)
      ..cubicTo(1, -3, 5, 2, 0, 3)
      ..cubicTo(-5, 2, -1, -3, 0, -6);
    canvas.drawPath(drop, Paint()..color = const Color(0xff49b8ee).withValues(alpha: opacity * .83));
    canvas.drawCircle(const Offset(-.7, .6), .8, Paint()..color = const Color(0xfff0ffff).withValues(alpha: opacity));
    canvas.restore();
  }

  static void ripple(Canvas canvas, Offset center, double progress, double tilt) {
    if (progress <= 0 || progress >= 1) return;
    canvas.drawOval(
      Rect.fromCenter(center: center, width: progress * 39, height: progress * 39 * tilt),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = const Color(0xff9ce5ff).withValues(alpha: 1 - progress),
    );
  }
}

class BonsaiVectorCanvas extends StatelessWidget {
  const BonsaiVectorCanvas({
    super.key,
    required this.state,
    required this.now,
    this.width = 240,
    this.height = 190,
    this.compact = false,
    this.waterAnim = 0,
    this.pruneAnim = 0,
    this.allowTestPulse = false,
  });

  final BonsaiState state;
  final DateTime now;
  final double width, height, waterAnim, pruneAnim;
  final bool compact, allowTestPulse;

  @override
  Widget build(BuildContext context) {
    final health = state.healthAt(now);
    return BonsaiStudio(
      size: Size(width, height),
      compact: compact,
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            child: CustomPaint(
              painter: _BonsaiVectorPainter(
                state,
                health,
                BonsaiPalette.of(context.tokens, health),
                compact,
                waterAnim,
                pruneAnim,
              ),
            ),
          ),
          if (state.isBionic) _RimLights(health, compact, allowTestPulse: allowTestPulse),
        ],
      ),
    );
  }
}

// Keep the expensive foliage cached while only the thirsty LEDs pulse.
class _RimLights extends StatefulWidget {
  const _RimLights(this.health, this.compact, {this.allowTestPulse = false});

  final BonsaiHealth health;
  final bool compact;
  final bool allowTestPulse;

  @override
  State<_RimLights> createState() => _RimLightsState();
}

class _RimLightsState extends State<_RimLights> with SingleTickerProviderStateMixin {
  late final pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));

  @override
  void dispose() {
    pulse.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncPulse();
  }

  @override
  void didUpdateWidget(_RimLights oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.health != oldWidget.health || widget.compact != oldWidget.compact) _syncPulse();
  }

  void _syncPulse() {
    final animate =
        widget.health == BonsaiHealth.thirsty &&
        !widget.compact &&
        UiMotion.of(context) != UiMotion.off &&
        (widget.allowTestPulse || WidgetsBinding.instance is WidgetsFlutterBinding);
    if (animate && !pulse.isAnimating) pulse.repeat();
    if (!animate && pulse.isAnimating) pulse.stop();
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(painter: _RimPainter(widget.health, widget.compact, pulse));
  }
}

class _RimPainter extends CustomPainter {
  _RimPainter(this.health, this.compact, this.pulse) : super(repaint: pulse);

  final BonsaiHealth health;
  final bool compact;
  final Animation<double> pulse;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.translate(size.width / 2, size.height * .76);
    canvas.scale(math.min(size.width / 268, size.height / 220));
    final color = BonsaiPaint.signal(health, pulse.value);
    final paint = Paint()..color = const Color(0xff141e27);
    for (final x in [-18.0, -9.0, 0.0, 9.0, 18.0]) {
      final at = Offset(x, 12.5 - x * x * .0014);
      canvas.drawCircle(at, 2.35, paint);
      if (health != BonsaiHealth.dead) BonsaiPaint.glow(canvas, at, compact ? 2 : 1.45, color);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RimPainter old) => old.health != health || old.compact != compact;
}

class _BonsaiVectorPainter extends CustomPainter {
  _BonsaiVectorPainter(this.state, this.health, this.palette, this.compact, this.water, this.prune);

  final BonsaiState state;
  final BonsaiHealth health;
  final BonsaiPalette palette;
  final bool compact;
  final double water, prune;
  late final form = BonsaiForm(state, health);
  bool get dead => health == BonsaiHealth.dead;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final young = (1 - state.growthDays / 10).clamp(0.0, 1.0);
    final zoom = form.sapling ? 1.48 : 1 + .35 * young;
    final soilY = size.height * (form.sapling ? .63 : .76 - .12 * young);
    var scale = math.min(size.width / (form.sapling ? 176 : 268), size.height * zoom / 220);
    for (final shoot in form.shoots) {
      scale = math.min(scale, soilY / (shoot.tip.y + 13));
    }
    canvas.save();
    canvas.translate(size.width / 2, soilY);
    canvas.scale(scale);
    _pot(canvas);
    for (final limb in form.limbs) {
      _wood(canvas, limb);
    }
    if (form.sapling && !dead) {
      final tip = form.limbs.last.points.last;
      final at = Offset(tip.x, -tip.y);
      final wilt = health == BonsaiHealth.wilting;
      BonsaiPaint.leaf(canvas, at, wilt ? 2.8 : -2.72, 26, palette.leaf);
      BonsaiPaint.leaf(canvas, at, wilt ? .35 : -.71, 33, palette.leafHighlight);
      BonsaiPaint.leaf(canvas, at.translate(0, 1), -1.63, 13, palette.leaf);
    }
    if (!dead) {
      final pads = [...form.pads]..sort((a, b) => a.center.z.compareTo(b.center.z));
      for (final pad in pads) {
        _foliage(canvas, pad);
      }
      for (final shoot in form.shoots) {
        final base = Offset(shoot.base.x, -shoot.base.y);
        final tip = Offset(shoot.tip.x, -shoot.tip.y);
        final mid = (base + tip) * .5 + const Offset(-3, 2);
        final stem = Path()
          ..moveTo(base.dx, base.dy)
          ..quadraticBezierTo(mid.dx, mid.dy, tip.dx, tip.dy);
        if (form.bionic) {
          final wire = Paint()..style = PaintingStyle.stroke;
          canvas.drawPath(
            stem,
            wire
              ..strokeWidth = 3
              ..color = const Color(0xff16758b),
          );
          canvas.drawPath(
            stem,
            wire
              ..strokeWidth = 1.5
              ..color = BonsaiPaint.cyan,
          );
          BonsaiPaint.crystal(canvas, tip, 3.6, BonsaiPaint.cyan);
          continue;
        }
        canvas.drawPath(
          stem,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = compact ? 2.4 : 1.6
            ..color = palette.shoot,
        );
        BonsaiPaint.leaf(canvas, tip, (tip - mid).direction, 8, palette.shoot);
        BonsaiPaint.leaf(canvas, Offset.lerp(tip, mid, .32)!, (tip - mid).direction + 1.1, 8, palette.leafHighlight);
      }
    }
    if (dead || health == BonsaiHealth.wilting) {
      for (var i = 0; i < (dead ? 9 : 4); i++) {
        final at = i < 4 ? Offset(-42 + i * 22, 3) : Offset((i.isEven ? -1 : 1) * (48.0 + i * 4), 27 + i % 3 * 4);
        BonsaiPaint.leaf(canvas, at, -.5 + i * .13, 9, const Color(0xffb46732));
      }
    }
    if (!dead) _effects(canvas);
    canvas.restore();
  }

  void _pot(Canvas canvas) {
    BonsaiPaint.shadow(canvas, const Offset(5, 35), 181, 27);
    final paint = Paint();
    for (final x in [-42.0, 28.0]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x, 29, 14, 8), const Radius.circular(2)),
        paint..color = form.bionic ? BonsaiPaint.graphite : const Color(0xff512d28),
      );
    }
    final bowl = Path()
      ..moveTo(-60, 6)
      ..quadraticBezierTo(-54, 29, -44, 31)
      ..quadraticBezierTo(0, 37, 44, 31)
      ..quadraticBezierTo(54, 29, 60, 6)
      ..close();
    const glaze = LinearGradient(
      colors: [Color(0xff582e2a), Color(0xffbc6142), Color(0xff9f4734), Color(0xff532a29)],
      stops: [0, .23, .6, 1],
    );
    const alloy = LinearGradient(
      colors: [Color(0xff13212d), Color(0xff58758b), Color(0xff30485c), Color(0xff182635), Color(0xff455867)],
      stops: [0, .22, .45, .87, 1],
    );
    final ceramic = Paint()..shader = (form.bionic ? alloy : glaze).createShader(const Rect.fromLTWH(-65, 0, 130, 32));
    canvas.drawPath(bowl, ceramic);
    canvas.drawPath(
      bowl,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x990e0a13), Color(0x00ffffff), Color(0x660d0c14)],
          stops: [0, .38, 1],
        ).createShader(const Rect.fromLTWH(0, 10, 1, 24)),
    );
    canvas.drawPath(
      Path()
        ..moveTo(-50, 17)
        ..quadraticBezierTo(-38, 21, -5, 20)
        ..quadraticBezierTo(-36, 24, -50, 17),
      paint..color = const Color(0x55ffddac),
    );
    final rim = Path()
      ..moveTo(-65, 0)
      ..lineTo(-65, 6)
      ..cubicTo(-61, 18, 61, 18, 65, 6)
      ..lineTo(65, 0)
      ..close();
    if (form.bionic) {
      final band = Path()
        ..moveTo(-56, 17)
        ..quadraticBezierTo(0, 29, 56, 17);
      canvas.drawPath(
        band,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..color = BonsaiPaint.copper,
      );
      const brushed = LinearGradient(
        colors: [Color(0xff455967), Color(0xffdaedf6), Color(0xff708697), Color(0xff354756), Color(0xffa4bdc8)],
        stops: [0, .18, .38, .77, 1],
      );
      ceramic.shader = brushed.createShader(const Rect.fromLTWH(-65, 0, 130, 16));
    }
    canvas.drawPath(rim, ceramic);
    void oval(double x, double y, double rx, double ry, int color) {
      canvas.drawOval(
        Rect.fromCenter(center: Offset(x, y), width: rx * 2, height: ry * 2),
        paint..color = Color(color),
      );
    }

    oval(0, 0, 65, 10, form.bionic ? 0xffcad8de : 0xffd88359);
    oval(0, 0, 60, 8.6, form.bionic ? 0xff253745 : 0xff552f26);
    oval(0, .5, 57, 7.6, 0xff352724);
    final random = math.Random(91);
    for (var i = 0; i < 48; i++) {
      final x = random.nextDouble() * 100 - 50;
      final y = (random.nextDouble() - .68) * (12 - x.abs() * .13);
      oval(x, y, 2.7, 1.4, i.isEven ? 0xff46312a : 0xff674835);
    }
    for (final x in [-41.0, -30.0, 23.0, 35.0]) {
      oval(x, -2, 11, 4, dead ? 0xff67503a : 0xff59682e);
      for (var i = 0; i < 12; i++) {
        final at = Offset(x + random.nextDouble() * 16 - 8, -2 - random.nextDouble() * 3);
        BonsaiPaint.leaf(
          canvas,
          at,
          -2 + random.nextDouble(),
          2 + random.nextDouble() * 3,
          dead
              ? palette.dead
              : i.isEven
              ? const Color(0xff90a84a)
              : const Color(0xffbbbd69),
        );
      }
    }
    for (final (x, y, r) in const [(-46.0, .0, 5.0), (-39.0, 1.0, 3.0), (33.0, 2.0, 4.0), (42.0, 1.0, 2.4)]) {
      oval(x, y, r, r * .58, 0xff84776c);
      oval(x - .5, y - 1, r * .76, r * .32, 0xffc2b9a2);
    }
  }

  void _wood(Canvas canvas, BonsaiLimb limb) {
    final points = [for (final p in limb.points) Offset(p.x, -p.y + p.z * .16)];
    final normals = <Offset>[];
    for (var i = 0; i < points.length; i++) {
      final axis = points[math.min(i + 1, points.length - 1)] - points[math.max(0, i - 1)];
      final radius = limb.base + (limb.tip - limb.base) * i / (points.length - 1);
      normals.add(Offset(axis.dy, -axis.dx) * (radius / math.max(.01, axis.distance)));
    }
    void ribbon(double left, double right, Color color) {
      final path = Path()
        ..addPolygon([
          for (var i = 0; i < points.length; i++) points[i] + normals[i] * left,
          for (var i = points.length - 1; i >= 0; i--) points[i] + normals[i] * right,
        ], true);
      canvas.drawPath(path, Paint()..color = color);
    }

    if (form.bionic && dead) {
      ribbon(-1, 1, BonsaiPaint.graphite);
      ribbon(-.48, .82, const Color(0xff52616e));
    } else {
      ribbon(-1, 1, dead ? const Color(0xff514842) : const Color(0xff482e25));
      ribbon(-.53, .88, dead ? palette.dead : const Color(0xff89583a));
      if (limb.base < 2) return;
      ribbon(.38, .69, dead ? const Color(0xffaa9987) : const Color(0xffd2955a));
      ribbon(-.2, -.05, const Color(0x88341e1a));
      for (var i = 2; i < points.length - 2; i += 4) {
        final start = points[i - 1] + normals[i - 1] * .18;
        final end = points[i + 2] + normals[i + 2] * .29;
        final control = points[i] - normals[i] * .35;
        canvas.drawPath(
          Path()
            ..moveTo(start.dx, start.dy)
            ..quadraticBezierTo(control.dx, control.dy, end.dx, end.dy),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = .7
            ..color = const Color(0x99603924),
        );
      }
    }
    final sleeves = form.sleeves[limb];
    if (sleeves == null) return;
    ribbon(-.94, -.48, BonsaiPaint.graphite);
    ribbon(-.87, -.69, BonsaiPaint.titanium);
    ribbon(-.42, .16, const Color(0xff113844));
    if (!dead) ribbon(-.25, .02, BonsaiPaint.cyan);
    for (final i in sleeves) {
      final axis = points[i] - points[i - 1];
      final at = (points[i] + points[i - 1]) * .5;
      final r = normals[i].distance + 1.6;
      canvas.save();
      canvas.translate(at.dx, at.dy);
      canvas.rotate(axis.direction + math.pi / 2);
      final joint = Rect.fromCenter(center: Offset.zero, width: r * 2, height: r * .8);
      final paint = Paint()..color = BonsaiPaint.graphite;
      canvas.drawRRect(RRect.fromRectAndRadius(joint.inflate(1), const Radius.circular(2)), paint);
      paint.shader = const LinearGradient(
        colors: [Color(0xff536373), Color(0xffecf6fb), Color(0xff708290), Color(0xff384959)],
        stops: [0, .24, .58, 1],
      ).createShader(joint);
      canvas.drawRect(joint, paint);
      paint.shader = null;
      canvas.drawRect(Rect.fromLTWH(-r, joint.top, r * 2, 1.4), paint..color = BonsaiPaint.copper);
      canvas.drawCircle(Offset.zero, r * .3, paint..color = BonsaiPaint.graphite);
      if (!dead) BonsaiPaint.glow(canvas, Offset.zero, r * .17, BonsaiPaint.cyan);
      canvas.restore();
    }
    if (!dead && water > 0 && water < 1) {
      BonsaiPaint.glow(canvas, points[(water * (points.length - 1)).round()], 3, BonsaiPaint.cyan);
    }
  }

  void _foliage(Canvas canvas, BonsaiPad pad) {
    final random = math.Random(form.seed ^ pad.center.x.round());
    final center = Offset(pad.center.x, -pad.center.y);
    final r = pad.radius;
    final h = pad.height;
    final dark = Color.lerp(palette.leaf, const Color(0xff061d1b), .64)!;
    final mid = Color.lerp(palette.leaf, dark, .32)!;
    final sun = Color.lerp(palette.leafHighlight, const Color(0xffffed8c), .35)!;
    final paint = Paint();
    // Overlap small irregular scallops, leaving a cool fringe below each tier.
    void tuft(Offset at, double width, double height, Color color) {
      canvas.drawOval(Rect.fromCenter(center: at, width: width * 2, height: height * 2), paint..color = color);
      for (var j = 0; j < 11; j++) {
        final a = j * .571;
        final p = at + Offset(math.cos(a) * width * .88, math.sin(a) * height * .78);
        canvas.drawCircle(p, height * (.24 + random.nextDouble() * .26), paint);
      }
    }

    tuft(center.translate(0, h * .22), r * .89, h * .72, dark);
    for (var i = 0; i < 6; i++) {
      final x = (i - 2.5) * .3;
      final y = x * x * .58 - .24 + random.nextDouble() * .23;
      final at = center + Offset(r * x, h * y);
      tuft(at, r * .29, h * .58, mid);
      tuft(at.translate(-1, -h * .24), r * .26, h * .43, palette.leaf);
      tuft(at.translate(-2, -h * .45), r * .18, h * .24, palette.leafHighlight);
    }
    for (var i = 0; i < (compact ? 23 : 66); i++) {
      final x = random.nextDouble() * 1.86 - .93;
      final y = random.nextDouble() * 1.23 - .86 + x * x * .53;
      final at = center + Offset(r * x, h * y);
      final color = y < -.22
          ? sun
          : i.isEven
          ? dark
          : palette.leafHighlight;
      BonsaiPaint.leaf(canvas, at, random.nextDouble() * 2.6 - 2.9, r * (.08 + random.nextDouble() * .11), color);
    }
    if (form.bionic) {
      for (final x in [-.67, .0, .57]) {
        final at = center + Offset(r * x, h * (.42 - x * x));
        BonsaiPaint.leaf(canvas, at, -1.2 + x, r * .25, const Color(0xff1ebdc9));
        BonsaiPaint.crystal(canvas, at, compact ? 4 : 2.9, BonsaiPaint.cyan);
      }
    }
    if (form.blooming) {
      for (var i = 0; i < (form.bionic ? 2 : 3); i++) {
        final at = center + Offset((i - (form.bionic ? .5 : 1)) * r * .55, (random.nextDouble() - .6) * h);
        BonsaiPaint.blossom(canvas, at, (compact ? 6 : 4) + random.nextDouble() * 2, bionic: form.bionic);
      }
    }
  }

  void _effects(Canvas canvas) {
    if (water > 0 && water < 1) {
      for (var i = 0; i < 13; i++) {
        final t = (water - i * .029) / .56;
        if (t <= 0 || t >= 1) continue;
        final x = (i * 37 % 91 - 45).toDouble();
        BonsaiPaint.drop(canvas, Offset(x + (1 - t) * 10, -148 * (1 - t * t)), math.sin(t * math.pi));
      }
      BonsaiPaint.ripple(canvas, const Offset(17, 2), (water - .49) * 2, .22);
      BonsaiPaint.ripple(canvas, const Offset(-26, 1), (water - .66) * 3, .22);
    }
    if (prune > 0 && prune < 1) {
      for (var i = 0; i < 12 && form.pads.isNotEmpty; i++) {
        final pad = form.pads[i % form.pads.length];
        final angle = prune * 9 + i;
        final at = Offset(
          pad.center.x + math.sin(angle) * 12 + (i.isEven ? 38 : -38) * prune,
          -pad.center.y + prune * prune * (pad.center.y + 16),
        );
        if (form.bionic) {
          BonsaiPaint.filament(canvas, at, angle, 1 - prune * prune);
        } else {
          BonsaiPaint.leaf(canvas, at, angle, 10, palette.leafHighlight.withValues(alpha: 1 - prune * prune));
        }
      }
    }
  }

  @override
  bool shouldRepaint(_BonsaiVectorPainter old) =>
      old.state != state ||
      old.health != health ||
      old.compact != compact ||
      old.palette.leaf != palette.leaf ||
      old.water != water ||
      old.prune != prune;
}
