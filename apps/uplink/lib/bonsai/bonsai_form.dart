import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart' show Vector3;

import 'bonsai_model.dart';

/// Both painted views use the same tree. Y points up from the soil and Z
/// points toward the viewer in the illustration. Radii are in scene units.
typedef BonsaiLimb = ({List<Vector3> points, double base, double tip});
typedef BonsaiPad = ({Vector3 center, double radius, double height});
typedef BonsaiShoot = ({Vector3 base, Vector3 tip});

class BonsaiForm {
  BonsaiForm(BonsaiState state, this.health)
    : seed = state.seed,
      bionic = state.isBionic,
      sapling = state.growthDays == 0,
      blooming = health == BonsaiHealth.thriving && state.growthDays >= 14 && !state.needsPrune {
    final random = math.Random(seed);
    final days = state.growthDays;
    final age = (math.log(days + 1) / math.log(36)).clamp(0.0, 1.0);
    final spread = .41 + .59 * age;
    final height = 50 + 80 * age;
    final girth = 2.4 + 8.5 * age;
    final lean = (random.nextBool() ? 1 : -1) * (.8 + random.nextDouble() * .32);
    final bend = lean * spread;
    final trunk = [
      Vector3(-12 * bend, 0, 0),
      Vector3(-3 * bend, height * .16, 5 * spread),
      Vector3(9 * bend, height * .33, -2 * spread),
      Vector3(-18 * bend, height * .56, -8 * spread),
      Vector3(-13 * bend, height * .68, 0),
      Vector3(7 * bend, height * .85, 5 * spread),
      Vector3(2 * bend, height, 0),
    ];
    if (sapling) {
      trunk.removeRange(1, trunk.length);
      trunk.addAll([Vector3(4 * lean, 26, 2), Vector3(-3 * lean, 51, 0)]);
    }
    for (var i = 0; i < 7; i++) {
      final angle = i * .898 + random.nextDouble() * .4;
      final reach = Vector3(math.cos(angle), 0, math.sin(angle)) * (girth * (1.7 + random.nextDouble()));
      _limb(
        [trunk.first + Vector3(3 * bend, girth, 0), trunk.first + reach * .48 + Vector3(0, 3, 0), trunk.first + reach],
        girth * .64,
        .5,
      );
    }
    _limb(trunk, girth, 1.3, collars: const [3, 9, 16, 22]);
    if (sapling) return;

    // Stagger the pads around the trunk. Earlier branches stay put as the
    // next tier grows, even when pruning or the hydration state changes.
    final droop = health == BonsaiHealth.wilting;
    final density = droop
        ? .54
        : health == BonsaiHealth.parched
        ? .84
        : 1.0;
    void pad(Vector3 center, double radius) {
      // Leave space between tiers for the articulated branch joints.
      final size = radius * spread * density * (bionic ? .91 : 1);
      pads.add((center: center, radius: size, height: size * (bionic ? .43 : .47)));
    }

    pad(trunk.last, 43);
    for (final (day, knot, angle, reach, level, radius) in const [
      (1, 2, 3.34, 73, .41, 38),
      (2, 2, .22, 68, .54, 35),
      (4, 3, 2.36, 61, .71, 31),
      (6, 4, -.94, 55, .81, 31),
      (9, 3, 1.35, 44, .64, 24),
      (12, 2, -1.78, 64, .48, 30),
      (18, 5, .61, 43, .9, 23),
    ]) {
      if (days < day) continue;
      final a = angle + (random.nextDouble() - .5) * .28;
      final direction = Vector3(math.cos(a) * lean.sign, 0, math.sin(a));
      final end = direction * (reach * spread * (.94 + random.nextDouble() * .1))
        ..y = height * level - (droop ? 6 : 0);
      final start = trunk[knot];
      final mid = start + (end - start) * .57 + Vector3(0, -6, 4);
      final fork = start + (end - start) * .77 + Vector3(0, -2, -2);
      _limb([start, mid, fork, end], girth * .52, 1, collars: const [5, 10]);
      _limb([mid, mid + direction * 5 + Vector3(0, 9, 1), end + Vector3(0, 5, 6)], girth * .23, .6);
      pad(end, radius.toDouble());
    }

    for (final pad in pads) {
      if (health == BonsaiHealth.dead || droop) {
        for (final side in [-1, 1]) {
          final elbow = pad.center + Vector3(side * 9, 6, side * 4);
          _limb([pad.center, elbow, elbow + Vector3(side * 3, 8, 2), elbow + Vector3(side * 11, 12, 4)], 1.5, .45);
          _limb([elbow, elbow + Vector3(side * 14, 3, -6)], .95, .3);
        }
      }
    }
    if (health == BonsaiHealth.dead) return;
    for (var i = 0; i < state.overgrowth * 2; i++) {
      final pad = pads[i % pads.length];
      final a = (i ~/ pads.length) * 2.4 + (i.isEven ? .4 : 2.9) + random.nextDouble() * .7;
      final out = Vector3(math.cos(a), 0, math.sin(a));
      final base = pad.center + out * (pad.radius * .43);
      final tip = base + out * (pad.radius * .65 + 7 + random.nextDouble() * 12)
        ..y = math.min(154, pad.center.y + pad.height + 8 + random.nextDouble() * 22);
      shoots.add((base: base, tip: tip));
    }
  }

  final int seed;
  final BonsaiHealth health;
  final bool sapling, blooming, bionic;

  /// End sample of each metal sleeve on a wired limb, shared by both views.
  final sleeves = <BonsaiLimb, List<int>>{};
  final limbs = <BonsaiLimb>[];
  final pads = <BonsaiPad>[];
  final shoots = <BonsaiShoot>[];

  // Sample a Catmull-Rom spline through each fork so tubes and ribbons
  // follow the same bends without leaving gaps at the attachment points.
  void _limb(List<Vector3> knots, double base, double tip, {List<int> collars = const []}) {
    final points = <Vector3>[];
    final steps = base > 2 ? 5 : 2;
    for (var i = 0; i < knots.length - 1; i++) {
      final a = knots[i];
      final b = knots[i + 1];
      final m = (b - knots[math.max(0, i - 1)]) * .5;
      final n = (knots[math.min(knots.length - 1, i + 2)] - a) * .5;
      for (var j = 0; j < steps; j++) {
        final t = j / steps;
        final u = 1 - t;
        points.add(a * (u * u * (1 + 2 * t)) + b * (t * t * (3 - 2 * t)) + (m * u - n * t) * (t * u));
      }
    }
    final limb = (points: points..add(knots.last), base: base, tip: tip);
    limbs.add(limb);
    if (bionic && collars.isNotEmpty) sleeves[limb] = collars;
  }
}
