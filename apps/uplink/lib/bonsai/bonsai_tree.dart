/// Deterministic procedural bonsai generator producing both late.sh-inspired
/// colored ASCII art and matching vector geometry from the same [BonsaiState].
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show immutable;

import 'bonsai_model.dart';

/// Semantic role of one character cell in the ASCII canvas, used for colorizing.
enum BonsaiCellKind {
  empty,
  trunk,
  branch,
  leaf,
  leafHighlight,
  blossom,
  shoot,
  pot,
  soil,
  alloy,
  conduit,
  spark,
  dead,
}

@immutable
class BonsaiCell {
  const BonsaiCell(this.char, this.kind);
  final String char;
  final BonsaiCellKind kind;

  static const empty = BonsaiCell(' ', BonsaiCellKind.empty);
}

/// Complete ASCII art frame for the bonsai.
@immutable
class BonsaiAsciiArt {
  const BonsaiAsciiArt({
    required this.grid,
    required this.width,
    required this.height,
  });

  final List<List<BonsaiCell>> grid;
  final int width;
  final int height;

  /// Plain-text rows without ANSI codes.
  List<String> get lines => [
        for (final row in grid) row.map((c) => c.char).join().trimRight(),
      ];

  /// Trimmed non-empty vertical slice suitable for compact cards or chat messages.
  List<String> get trimmedLines {
    final all = lines;
    var first = 0;
    while (first < all.length && all[first].trim().isEmpty) {
      first++;
    }
    var last = all.length - 1;
    while (last >= first && all[last].trim().isEmpty) {
      last--;
    }
    if (first > last) return const ['|', '[=====]'];
    return all.sublist(first, last + 1);
  }
}

/// Normalized vector primitives (coordinates in 0..1 space, origin top-left)
/// derived from the exact same tree topology as the ASCII renderer.
@immutable
class BonsaiBranchSegment {
  const BonsaiBranchSegment({
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
    required this.thickness,
    required this.depth,
  });
  final double x1, y1, x2, y2;
  final double thickness;
  final int depth;
}

@immutable
class BonsaiCanopyCluster {
  const BonsaiCanopyCluster({
    required this.cx,
    required this.cy,
    required this.rx,
    required this.ry,
    required this.tone,
    required this.blossoms,
  });
  final double cx, cy, rx, ry;
  final int tone;
  final List<(double, double)> blossoms;
}

@immutable
class BonsaiShootTwig {
  const BonsaiShootTwig({
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
  });
  final double x1, y1, x2, y2;
}

@immutable
class BonsaiVectorTree {
  const BonsaiVectorTree({
    required this.segments,
    required this.clusters,
    required this.shoots,
    required this.health,
    required this.growthDays,
    required this.potY,
  });

  final List<BonsaiBranchSegment> segments;
  final List<BonsaiCanopyCluster> clusters;
  final List<BonsaiShootTwig> shoots;
  final BonsaiHealth health;
  final int growthDays;
  final double potY;
}

/// Generates deterministic ASCII art and matching vector geometry for a bonsai.
abstract final class BonsaiGenerator {
  static const int fullWidth = 27;
  static const int fullHeight = 14;
  static const int compactWidth = 17;
  static const int compactHeight = 7;

  /// Generates the full late.sh-inspired ASCII representation.
  static BonsaiAsciiArt ascii(
    BonsaiState state,
    DateTime now, {
    int width = fullWidth,
    int height = fullHeight,
  }) {
    final health = state.healthAt(now);
    final grid = List.generate(height, (_) => List<BonsaiCell>.filled(width, BonsaiCell.empty));
    final cx = width ~/ 2;
    final potRow = height - 1;
    final baseRow = potRow - 1;

    void put(int x, int y, String ch, BonsaiCellKind kind, {bool overwrite = true}) {
      if (x < 0 || x >= width || y < 0 || y >= potRow) return;
      if (!overwrite && grid[y][x].kind != BonsaiCellKind.empty) return;
      grid[y][x] = BonsaiCell(ch, kind);
    }

    // Pot on the bottom row: classic late.sh `[=====]` (wider on mature full canvas).
    final potInner = width >= 23 && state.growthDays >= 10 ? '=======' : '=====';
    final bionic = state.isBionic;
    final powered = bionic && health != BonsaiHealth.dead;
    final pot = bionic ? (width >= 23 ? '[<=====>]' : '[==+==]') : '[$potInner]';
    final potStart = cx - (pot.length ~/ 2);
    for (var i = 0; i < pot.length; i++) {
      final px = potStart + i;
      if (px >= 0 && px < width) {
        final isRim = i == 0 || i == pot.length - 1;
        final metal = powered && '<+>'.contains(pot[i]) ? BonsaiCellKind.conduit : BonsaiCellKind.alloy;
        grid[potRow][px] = BonsaiCell(pot[i], bionic ? metal : isRim ? BonsaiCellKind.pot : BonsaiCellKind.soil);
      }
    }

    // Day 0 fresh sapling — exact iconic silhouette from late.sh!
    if (state.growthDays <= 0) {
      final stemKind = health == BonsaiHealth.dead ? BonsaiCellKind.dead : BonsaiCellKind.trunk;
      put(cx, baseRow, '|', stemKind);
      if (health == BonsaiHealth.thriving) {
        put(cx, baseRow - 1, '.', BonsaiCellKind.leafHighlight);
      } else if (health == BonsaiHealth.dead) {
        put(cx - 1, baseRow, '.', BonsaiCellKind.dead);
      }
      return BonsaiAsciiArt(grid: grid, width: width, height: height);
    }

    // Build shared normalized vector topology and rasterize it into the ASCII grid.
    final vector = buildVector(state, now);
    final rng = _SeededRng(state.seed ^ (state.growthDays * 7919));
    final trunkKind = health == BonsaiHealth.dead ? BonsaiCellKind.dead : BonsaiCellKind.trunk;
    final branchKind = health == BonsaiHealth.dead ? BonsaiCellKind.dead : BonsaiCellKind.branch;

    // 1. Rasterize trunk and branches.
    for (final seg in vector.segments) {
      final x1 = (seg.x1 * (width - 1)).round();
      final y1 = (seg.y1 * (potRow - 1)).round();
      final x2 = (seg.x2 * (width - 1)).round();
      final y2 = (seg.y2 * (potRow - 1)).round();
      final steps = math.max((x2 - x1).abs(), (y2 - y1).abs()).clamp(1, 32);
      final dx = x2 - x1;
      final dy = y2 - y1;
      final glyph = _branchGlyph(dx.toDouble(), dy.toDouble(), seg.depth == 0);
      final kind = seg.depth == 0 ? trunkKind : branchKind;
      for (var i = 0; i <= steps; i++) {
        final t = i / steps;
        final gx = (x1 + dx * t).round();
        final gy = (y1 + dy * t).round();
        if (bionic && seg.depth == 0) {
          put(gx, gy, i == 0 ? '+' : glyph, powered ? BonsaiCellKind.conduit : BonsaiCellKind.alloy);
          put(gx - 1, gy, glyph, BonsaiCellKind.alloy, overwrite: false);
        } else if (bionic) {
          final joint = i == 0 || i == steps;
          final line = gy == (y1 + dy * ((i - 1) / steps)).round() ? '=' : glyph;
          put(gx, gy, joint ? '+' : line, joint && powered ? BonsaiCellKind.conduit : BonsaiCellKind.alloy);
        } else {
          put(gx, gy, glyph, kind);
        }
        if (seg.depth == 0 && seg.thickness >= 0.042 && gy >= baseRow - 1) {
          put(gx - 1, gy, '/', kind, overwrite: false);
          put(gx + 1, gy, '\\', kind, overwrite: false);
        }
      }
    }
    // Anchor stem neatly above the pot center.
    if (bionic) {
      for (var y = (vector.segments.first.y1 * baseRow).round(); y <= baseRow; y++) {
        put(cx - 1, y, '[', BonsaiCellKind.alloy);
        put(cx, y, y == baseRow ? '|' : '+', powered ? BonsaiCellKind.conduit : BonsaiCellKind.alloy);
        put(cx + 1, y, ']', BonsaiCellKind.alloy);
      }
    } else {
      put(cx, baseRow, '|', trunkKind);
    }

    // 2. Rasterize foliage clouds (unless dead).
    if (health != BonsaiHealth.dead) {
      final leafChars = switch (health) {
        BonsaiHealth.thriving => bionic ? const ['&', '%', '@', '&', '~'] : const ['&', '&', '@', '*', '~', '%'],
        BonsaiHealth.thirsty => const ['&', '*', '~', '&', '@'],
        BonsaiHealth.parched => const ['*', '~', ';', ','],
        BonsaiHealth.wilting => const [';', '.', ','],
        BonsaiHealth.dead => const <String>[],
      };
      final density = switch (health) {
        BonsaiHealth.thriving => 1.0,
        BonsaiHealth.thirsty => 0.92,
        BonsaiHealth.parched => 0.72,
        BonsaiHealth.wilting => 0.50,
        BonsaiHealth.dead => 0.0,
      };

      for (final cluster in vector.clusters) {
        final ccx = cluster.cx * (width - 1);
        final ccy = cluster.cy * (potRow - 1);
        final rx = math.max(1.2, cluster.rx * (width - 1));
        final ry = math.max(0.9, cluster.ry * (potRow - 1));
        final minX = (ccx - rx).floor();
        final maxX = (ccx + rx).ceil();
        final minY = (ccy - ry).floor();
        final maxY = (ccy + ry).ceil();
        for (var y = minY; y <= maxY; y++) {
          for (var x = minX; x <= maxX; x++) {
            final nx = (x - ccx) / rx;
            final ny = (y - ccy) / ry;
            final dist = nx * nx + ny * ny;
            if (dist > 1.08) continue;
            if (rng.nextDouble() > density && dist > 0.35) continue;
            // Keep main trunk anchor visible near pot.
            if (y == baseRow && (x - cx).abs() <= 1) continue;
            final ch = leafChars[rng.nextInt(leafChars.length)];
            final kind = (ny < -0.15 || cluster.tone == 1) && health == BonsaiHealth.thriving
                ? BonsaiCellKind.leafHighlight
                : BonsaiCellKind.leaf;
            put(x, y, ch, kind);
          }
        }
        if (powered) put(ccx.round(), ccy.round(), 'o', BonsaiCellKind.conduit);
        // Blossoms on mature/ancient healthy trees.
        if (health == BonsaiHealth.thriving) {
          for (final (bx, by) in cluster.blossoms) {
            final gx = (bx * (width - 1)).round();
            final gy = (by * (potRow - 1)).round();
            put(gx, gy, '*', powered ? BonsaiCellKind.conduit : BonsaiCellKind.blossom);
          }
        }
      }

      // 3. Unruly overgrown shoots poking outward — visually signals pruning!
      for (final shoot in vector.shoots) {
        final sx = (shoot.x2 * (width - 1)).round();
        final sy = (shoot.y2 * (potRow - 1)).round();
        final mx = (((shoot.x1 + shoot.x2) * 0.5) * (width - 1)).round();
        final my = (((shoot.y1 + shoot.y2) * 0.5) * (potRow - 1)).round();
        final dx = shoot.x2 - shoot.x1;
        final dy = shoot.y2 - shoot.y1;
        final tipGlyph = dx.abs() < 0.03
            ? '|'
            : dx > 0
                ? (dy < -0.02 ? '/' : '~')
                : (dy < -0.02 ? '\\' : '~');
        if (powered) {
          put(mx, my, tipGlyph, BonsaiCellKind.conduit, overwrite: false);
          put(sx, sy, '*', BonsaiCellKind.spark);
        } else {
          put(mx, my, tipGlyph, BonsaiCellKind.shoot, overwrite: false);
          put(sx, sy, rng.nextInt(2) == 0 ? tipGlyph : "'", BonsaiCellKind.shoot);
        }
      }
    } else {
      // Fallen dry specks beside the withered trunk.
      put(cx - 2, baseRow, '.', BonsaiCellKind.dead, overwrite: false);
      put(cx + 2, baseRow, ',', BonsaiCellKind.dead, overwrite: false);
    }

    return BonsaiAsciiArt(grid: grid, width: width, height: height);
  }

  /// Generates normalized vector geometry for the ASCII rasterizer.
  static BonsaiVectorTree buildVector(BonsaiState state, DateTime now) {
    final health = state.healthAt(now);
    const potY = 0.88;
    const baseX = 0.50;
    const baseY = 0.85;

    final segments = <BonsaiBranchSegment>[];
    final clusters = <BonsaiCanopyCluster>[];
    final shoots = <BonsaiShootTwig>[];

    if (state.growthDays <= 0) {
      segments.add(const BonsaiBranchSegment(
        x1: baseX,
        y1: baseY,
        x2: baseX,
        y2: 0.72,
        thickness: 0.024,
        depth: 0,
      ));
      if (health != BonsaiHealth.dead) {
        clusters.add(const BonsaiCanopyCluster(
          cx: baseX,
          cy: 0.69,
          rx: 0.045,
          ry: 0.035,
          tone: 1,
          blossoms: [],
        ));
      }
      return BonsaiVectorTree(
        segments: segments,
        clusters: clusters,
        shoots: shoots,
        health: health,
        growthDays: state.growthDays,
        potY: potY,
      );
    }

    final rng = _SeededRng(state.seed);
    // Smooth logarithmic maturity curve: rapid early progress, graceful ancient silhouette by day 30+.
    final maturity = (math.log(state.growthDays + 1) / math.log(36)).clamp(0.16, 1.0);
    final lean = (rng.nextDouble() - 0.5) * 0.16;
    // Separate the cybernetic tiers so even the chat grid has space for
    // couplers between the pads and the main conduit.
    final bionic = state.isBionic;
    final trunkHeight = bionic ? .64 : 0.16 + maturity * 0.36;
    final trunkSteps = state.growthDays < 3 ? 2 : (state.growthDays < 8 ? 3 : 4);
    final baseThick = 0.024 + maturity * 0.034;

    var curX = baseX;
    var curY = baseY;
    final branchAnchors = <(double, double, double)>[]; // (x, y, side)

    for (var i = 1; i <= trunkSteps; i++) {
      final frac = i / trunkSteps;
      // Classic gentle S-curve (Moyogi informal upright bonsai).
      final curve = math.sin(frac * math.pi * 1.15) * (0.04 + maturity * 0.06) * (lean >= 0 ? 1 : -1);
      final nextX = (baseX + lean * frac * 0.6 + curve).clamp(0.28, 0.72);
      final nextY = (baseY - trunkHeight * frac).clamp(0.24, baseY - 0.05);
      final thick = baseThick * (1.0 - frac * 0.45);
      segments.add(BonsaiBranchSegment(
        x1: curX,
        y1: curY,
        x2: nextX,
        y2: nextY,
        thickness: thick,
        depth: 0,
      ));
      if (bionic || i >= 2 || trunkSteps == 2) {
        final side = (i.isEven ? 1.0 : -1.0) * (lean >= 0 ? 1.0 : -1.0);
        branchAnchors.add((nextX, nextY, side));
      }
      curX = nextX;
      curY = nextY;
    }

    // Crown apex pad.
    final crownRx = bionic ? .18 : 0.09 + maturity * 0.14;
    final crownRy = bionic ? .085 : 0.055 + maturity * 0.065;
    final hasBlossoms = health == BonsaiHealth.thriving && state.growthDays >= 14 && !state.needsPrune;

    List<(double, double)> makeBlossoms(double cx, double cy, double rx, double ry, int maxCount) {
      if (!hasBlossoms || maxCount <= 0) return const [];
      final count = state.growthDays >= 25 ? maxCount : math.max(1, maxCount ~/ 2);
      return [
        for (var i = 0; i < count; i++)
          (
            (cx + (rng.nextDouble() * 1.4 - 0.7) * rx).clamp(0.08, 0.92),
            (cy + (rng.nextDouble() * 1.1 - 0.65) * ry).clamp(0.08, potY - 0.08),
          ),
      ];
    }

    final crownCx = curX;
    final crownCy = (curY - 0.03).clamp(0.14, 0.72);
    clusters.add(BonsaiCanopyCluster(
      cx: crownCx,
      cy: crownCy,
      rx: crownRx,
      ry: crownRy,
      tone: 1,
      blossoms: makeBlossoms(crownCx, crownCy, crownRx, crownRy, 4),
    ));

    // Lateral branches and foliage pads.
    final branchCount = bionic ? 3 : state.growthDays < 2
        ? 1
        : state.growthDays < 5
            ? 2
            : state.growthDays < 12
                ? 3
                : 4;

    for (var b = 0; b < branchCount; b++) {
      final anchor = branchAnchors[b % branchAnchors.length];
      final side = bionic || b.isEven ? anchor.$3 : -anchor.$3;
      final reach = (0.11 + maturity * 0.21) * (0.78 + rng.nextDouble() * 0.35);
      final rise = (0.04 + maturity * 0.09) * (0.65 + rng.nextDouble() * 0.45);
      final endX = bionic ? .5 + side * (.33 - b * .035) : (anchor.$1 + side * reach).clamp(0.14, 0.86);
      final endY = (anchor.$2 - (bionic ? .06 : rise)).clamp(0.16, 0.74);

      segments.add(BonsaiBranchSegment(
        x1: anchor.$1,
        y1: anchor.$2,
        x2: endX,
        y2: endY,
        thickness: baseThick * 0.44,
        depth: 1,
      ));

      // Secondary sub-twig on juvenile+ trees.
      if (state.growthDays >= 5 && !bionic) {
        final midX = (anchor.$1 + endX) * 0.55;
        final midY = (anchor.$2 + endY) * 0.55;
        final subX = (midX + side * reach * 0.42).clamp(0.12, 0.88);
        final subY = (midY - rise * 0.72).clamp(0.14, 0.72);
        segments.add(BonsaiBranchSegment(
          x1: midX,
          y1: midY,
          x2: subX,
          y2: subY,
          thickness: baseThick * 0.26,
          depth: 2,
        ));
      }

      final padRx = bionic ? .15 : (0.075 + maturity * 0.115) * (0.85 + rng.nextDouble() * 0.25);
      final padRy = bionic ? .08 : (0.045 + maturity * 0.05) * (0.85 + rng.nextDouble() * 0.2);
      clusters.add(BonsaiCanopyCluster(
        cx: endX,
        cy: (endY - 0.015).clamp(0.14, 0.74),
        rx: padRx,
        ry: padRy,
        tone: b % 2,
        blossoms: makeBlossoms(endX, endY - 0.015, padRx, padRy, 2),
      ));
    }

    // Wild overgrown shoots extending beyond canopy pads when overgrowth > 0.
    if (health != BonsaiHealth.dead && state.overgrowth > 0) {
      final shootCount = (state.overgrowth * 2).clamp(2, 14);
      final shootRng = _SeededRng(state.seed ^ 0x4f1bbcdc);
      for (var i = 0; i < shootCount; i++) {
        final pad = clusters[i % clusters.length];
        final angle = -math.pi * (0.12 + shootRng.nextDouble() * 0.76);
        final startX = pad.cx + math.cos(angle) * pad.rx * 0.75;
        final startY = pad.cy + math.sin(angle) * pad.ry * 0.75;
        final len = 0.06 + (state.overgrowth / BonsaiState.maxOvergrowth) * 0.08 + shootRng.nextDouble() * 0.04;
        final endX = (startX + math.cos(angle) * len).clamp(0.05, 0.95);
        final endY = (startY + math.sin(angle) * len).clamp(0.05, potY - 0.08);
        shoots.add(BonsaiShootTwig(x1: startX, y1: startY, x2: endX, y2: endY));
      }
    }

    return BonsaiVectorTree(
      segments: segments,
      clusters: clusters,
      shoots: shoots,
      health: health,
      growthDays: state.growthDays,
      potY: potY,
    );
  }

  /// Formats a clean fenced ASCII snapshot ready to paste into a chat composer.
  static String chatSnapshot(BonsaiState state, DateTime now) {
    final evaluated = state.evaluate(now);
    final art = ascii(evaluated, now, width: 23, height: 11);
    final title = evaluated.name;
    final dashCount = math.max(3, 21 - title.length - 4);
    final header = evaluated.isBionic ? '- $title ${'-' * dashCount}' : '— $title ${'─' * dashCount}';

    final parts = <String>[
      'day ${evaluated.growthDays}',
      if (evaluated.isBionic) 'bionic',
      evaluated.statusWord(now),
      if (evaluated.streak > 0) '${evaluated.streak}d streak',
      if (evaluated.needsPrune) 'needs trim',
    ];
    final footer = parts.join(evaluated.isBionic ? ' | ' : ' · ');

    final buf = StringBuffer()
      ..writeln('```')
      ..writeln(header);
    for (final line in art.trimmedLines) {
      buf.writeln(line);
    }
    buf
      ..writeln(footer)
      ..write('```');
    return buf.toString();
  }

  static String _branchGlyph(double dx, double dy, bool isTrunk) {
    if (dx.abs() < 0.6) return '|';
    if (dy.abs() < 0.45) return isTrunk ? '|' : '_';
    if ((dx > 0 && dy < 0) || (dx < 0 && dy > 0)) return '/';
    return '\\';
  }
}

/// Tiny deterministic LCG PRNG so identical seeds produce identical trees on every platform.
class _SeededRng {
  _SeededRng(int seed) : _state = (seed & 0x7fffffff) == 0 ? 1 : (seed & 0x7fffffff);
  int _state;

  int nextInt(int max) {
    _state = (_state * 1103515245 + 12345) & 0x7fffffff;
    return max <= 1 ? 0 : (_state >> 8) % max;
  }

  double nextDouble() => nextInt(100000) / 100000.0;
}
