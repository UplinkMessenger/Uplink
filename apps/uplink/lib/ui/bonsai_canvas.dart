/// Dual visual renderers for the Bonsai plugin:
/// - [BonsaiAsciiView]: monospace late.sh-inspired terminal art with warm frame & status line.
/// - [BonsaiVectorCanvas]: custom illustrated Flutter Canvas using the exact same tree topology.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../bonsai/bonsai_model.dart';
import '../bonsai/bonsai_tree.dart';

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
      frameBorder: dark ? const Color(0xFF8D6840).withValues(alpha: 0.45) : const Color(0xFF9C7248).withValues(alpha: 0.35),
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
  final Color water;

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
        spans.add(TextSpan(
          text: buf.toString(),
          style: kind == BonsaiCellKind.empty ? null : TextStyle(color: palette.colorFor(kind)),
        ));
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
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : t.space(4),
        vertical: compact ? t.space(2) : t.space(3),
      ),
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
                  Text(
                    state.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: baseStyle.copyWith(
                      fontSize: compact ? 10.5 : 12.5,
                      fontStyle: FontStyle.italic,
                      color: palette.headerInk,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(child: Container(height: 1, color: palette.frameBorder)),
                ],
              ),
              SizedBox(height: compact ? 4 : 8),
              Center(
                child: ExcludeSemantics(
                  child: RichText(
                    textAlign: TextAlign.center,
                    text: TextSpan(style: baseStyle, children: spans),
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
                        TextSpan(text: statusWord, style: TextStyle(color: statusColor)),
                        TextSpan(text: ' · ', style: TextStyle(color: palette.mutedInk)),
                        if (state.dead) ...[
                          TextSpan(text: 'r ', style: TextStyle(color: palette.headerInk, fontStyle: FontStyle.italic)),
                          TextSpan(text: 'replant', style: TextStyle(color: palette.mutedInk, fontStyle: FontStyle.italic)),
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
                            TextSpan(text: ' · ', style: TextStyle(color: palette.mutedInk)),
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
                    waterColor: palette.water,
                    leafColor: palette.shoot,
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
                    waterColor: palette.water,
                    leafColor: palette.shoot,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Custom vector-illustrated bonsai renderer driven by the same [BonsaiVectorTree].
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
  });

  final BonsaiState state;
  final DateTime now;
  final double width;
  final double height;
  final bool compact;
  final double waterAnim;
  final double pruneAnim;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final health = state.healthAt(now);
    final palette = BonsaiPalette.of(t, health);
    final tree = BonsaiGenerator.buildVector(state, now);

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(t.radius(compact ? 'lg' : 'xl')),
        border: Border.all(color: palette.frameBorder),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: t.isDark
              ? [const Color(0xFF1F2330), const Color(0xFF161822)]
              : [
                  Color.lerp(t.color('app-paper-2'), palette.leaf, 0.06)!,
                  t.color('app-paper-2'),
                ],
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(t.radius(compact ? 'lg' : 'xl')),
        child: CustomPaint(
          painter: _BonsaiVectorPainter(
            tree: tree,
            palette: palette,
            waterProgress: waterAnim,
            pruneProgress: pruneAnim,
            compact: compact,
          ),
        ),
      ),
    );
  }
}

class _BonsaiVectorPainter extends CustomPainter {
  const _BonsaiVectorPainter({
    required this.tree,
    required this.palette,
    required this.waterProgress,
    required this.pruneProgress,
    required this.compact,
  });

  final BonsaiVectorTree tree;
  final BonsaiPalette palette;
  final double waterProgress;
  final double pruneProgress;
  final bool compact;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final potTop = h * tree.potY;

    // Soft ambient halo behind healthy foliage.
    if (tree.health == BonsaiHealth.thriving || tree.health == BonsaiHealth.thirsty) {
      final halo = Paint()
        ..shader = RadialGradient(
          colors: [palette.leaf.withValues(alpha: 0.14), palette.leaf.withValues(alpha: 0)],
        ).createShader(Rect.fromCircle(center: Offset(w * 0.5, h * 0.45), radius: math.min(w, h) * 0.48));
      canvas.drawCircle(Offset(w * 0.5, h * 0.45), math.min(w, h) * 0.48, halo);
    }

    // Subtle ground shadow under the ceramic pot.
    final potW = w * (tree.growthDays >= 10 ? 0.42 : 0.34);
    final potH = h * 0.11;
    final potRect = Rect.fromCenter(center: Offset(w * 0.5, potTop + potH * 0.42), width: potW, height: potH);
    canvas.drawOval(
      Rect.fromCenter(center: Offset(w * 0.5, potRect.bottom + 1.5), width: potW * 0.92, height: math.max(4, potH * 0.34)),
      Paint()..color = const Color(0xFF000000).withValues(alpha: 0.18),
    );

    // Draw trunk & branches.
    final woodColor = tree.health == BonsaiHealth.dead ? palette.dead : palette.trunk;
    final branchColor = tree.health == BonsaiHealth.dead ? palette.dead : palette.branch;
    for (final seg in tree.segments) {
      final p1 = Offset(seg.x1 * w, seg.y1 * h);
      final p2 = Offset(seg.x2 * w, seg.y2 * h);
      final mid = Offset((p1.dx + p2.dx) * 0.5 + (seg.depth == 0 ? 1.5 : 0), (p1.dy + p2.dy) * 0.5);
      final path = Path()
        ..moveTo(p1.dx, p1.dy)
        ..quadraticBezierTo(mid.dx, mid.dy, p2.dx, p2.dy);
      final paint = Paint()
        ..color = seg.depth == 0 ? woodColor : branchColor
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = math.max(compact ? 1.6 : 2.2, seg.thickness * math.min(w, h));
      canvas.drawPath(path, paint);
    }

    // Draw wild overgrown shoots behind/through canopy pads.
    if (tree.health != BonsaiHealth.dead && tree.shoots.isNotEmpty) {
      final shootPaint = Paint()
        ..color = palette.shoot
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = compact ? 1.3 : 1.9;
      for (final s in tree.shoots) {
        final p1 = Offset(s.x1 * w, s.y1 * h);
        final p2 = Offset(s.x2 * w, s.y2 * h);
        canvas.drawLine(p1, p2, shootPaint);
        canvas.drawCircle(p2, compact ? 1.6 : 2.3, Paint()..color = palette.shoot);
      }
    }

    // Draw layered canopy pads (when alive).
    if (tree.health != BonsaiHealth.dead) {
      for (final c in tree.clusters) {
        final center = Offset(c.cx * w, c.cy * h);
        final rx = c.rx * w;
        final ry = c.ry * h;
        // Deep underside shadow.
        canvas.drawOval(
          Rect.fromCenter(center: center.translate(0, ry * 0.22), width: rx * 1.95, height: ry * 1.65),
          Paint()..color = Color.lerp(palette.leaf, const Color(0xFF0B1410), 0.28)!,
        );
        // Main foliage body.
        canvas.drawOval(
          Rect.fromCenter(center: center, width: rx * 2.0, height: ry * 1.75),
          Paint()..color = palette.leaf,
        );
        // Upper sunlit tuft.
        canvas.drawOval(
          Rect.fromCenter(center: center.translate(-rx * 0.14, -ry * 0.24), width: rx * 1.35, height: ry * 1.12),
          Paint()..color = palette.leafHighlight.withValues(alpha: 0.78),
        );
        // Sakura blossoms on mature thriving trees.
        for (final (bx, by) in c.blossoms) {
          final bp = Offset(bx * w, by * h);
          canvas.drawCircle(bp, compact ? 2.0 : 3.2, Paint()..color = palette.blossom);
          canvas.drawCircle(bp, compact ? 0.9 : 1.3, Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: 0.75));
        }
      }
    }

    // Soil mound.
    canvas.drawOval(
      Rect.fromCenter(center: Offset(w * 0.5, potTop + 1), width: potW * 0.84, height: math.max(5, potH * 0.55)),
      Paint()..color = palette.soil,
    );

    // Tapered bonsai ceramic pot.
    final potPath = Path()
      ..moveTo(potRect.left + 2, potRect.top)
      ..lineTo(potRect.right - 2, potRect.top)
      ..lineTo(potRect.right - potW * 0.12, potRect.bottom)
      ..lineTo(potRect.left + potW * 0.12, potRect.bottom)
      ..close();
    canvas.drawPath(potPath, Paint()..color = palette.pot);

    // Pot lip/rim.
    final rimRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(potRect.left - 2, potRect.top - 2, potRect.width + 4, math.max(3.5, potH * 0.28)),
      const Radius.circular(3),
    );
    canvas.drawRRect(rimRect, Paint()..color = palette.potRim);

    // Care particle effects (water droplets / pruned leaf flutters).
    if (waterProgress > 0 && waterProgress < 1 || pruneProgress > 0 && pruneProgress < 1) {
      _BonsaiEffectsPainter(
        waterProgress: waterProgress,
        pruneProgress: pruneProgress,
        waterColor: palette.water,
        leafColor: palette.shoot,
      ).paint(canvas, size);
    }
  }

  @override
  bool shouldRepaint(_BonsaiVectorPainter old) =>
      old.tree != tree || old.palette != palette || old.waterProgress != waterProgress || old.pruneProgress != pruneProgress;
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
