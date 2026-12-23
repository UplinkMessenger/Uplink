/// Domain model and daily-care state machine for the Bonsai plugin.
///
/// Inspired by late.sh's terminal bonsai: plant a sapling, water it each day
/// to help it grow and keep its streak alive, and prune overgrown shoots when
/// the canopy gets unruly. Neglecting water for several days causes the tree
/// to parch, wilt, and eventually wither until replanted.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show immutable;

/// Hydration and vitality state of the bonsai on the current local day.
enum BonsaiHealth {
  /// Watered today — hydrated and thriving.
  thriving,

  /// Watered yesterday (or freshly planted today) — ready for today's watering.
  thirsty,

  /// Missed one full day of watering — streak broken, leaves beginning to fade.
  parched,

  /// Missed at least two full days — critical condition.
  wilting,

  /// Reached the fatal drought threshold — withered; plant a new seed to start over.
  dead,
}

/// Canopy neatness level driven by accumulated wild shoots.
enum BonsaiTrim {
  /// Clean sculpted silhouette.
  tidy,

  /// A few fresh shoots starting to poke out.
  sprouting,

  /// Clearly overgrown — pruning recommended.
  needsTrim,

  /// Tangled wild shoots — prune soon to keep growth vigorous.
  overgrown,
}

/// Visual rendering style selectable in plugin settings.
enum BonsaiStyle {
  /// Monospace terminal art inspired by late.sh.
  ascii('ascii', 'ASCII (late.sh)'),

  /// Custom vector illustration painted on a Flutter canvas.
  vector('vector', 'Vector'),

  /// An orbitable, procedural three-dimensional tree.
  threeD('3d', '3D');

  const BonsaiStyle(this.id, this.label);
  final String id;
  final String label;

  static BonsaiStyle fromId(String? raw) => switch (raw) {
        'vector' => BonsaiStyle.vector,
        '3d' => BonsaiStyle.threeD,
        _ => BonsaiStyle.ascii,
      };
}

/// Growth stage label based on total days cared for.
enum BonsaiStage {
  sapling('Sapling'),
  sprout('Young sprout'),
  juvenile('Shaping'),
  mature('Mature'),
  ancient('Ancient'),
  bionic('Bionic');

  const BonsaiStage(this.label);
  final String label;
}

/// Result of attempting a care action (water, prune, replant).
@immutable
class BonsaiActionResult {
  const BonsaiActionResult({required this.state, required this.changed, required this.message});
  final BonsaiState state;
  final bool changed;
  final String message;
}

/// Immutable, JSON-serializable state of a user's personal bonsai.
@immutable
class BonsaiState {
  const BonsaiState({
    required this.seed,
    required this.plantedDay,
    this.name = defaultName,
    this.lastWateredDay,
    this.lastPrunedDay,
    this.growthDays = 0,
    this.streak = 0,
    this.bestStreak = 0,
    this.waterCount = 0,
    this.pruneCount = 0,
    this.overgrowth = 0,
    this.dead = false,
    this.causeOfDeath,
  });

  static const defaultName = 'bonsai';
  static const maxNameLength = 24;
  static const maxOvergrowth = 8;
  static const pruneThreshold = 3;
  static const tangledThreshold = 6;

  /// Days without water before the tree dies (missed 3 full calendar days -> day 4).
  static const fatalMissDays = 4;
  static const bionicDay = 45;

  bool get isBionic => growthDays >= bionicDay;
  int get fatalMissThreshold => isBionic ? fatalMissDays + 1 : fatalMissDays;

  final int seed;
  final String name;

  /// Local calendar day `YYYY-MM-DD` when this tree was planted.
  final String plantedDay;

  /// Local calendar day `YYYY-MM-DD` when last watered, or null if never watered.
  final String? lastWateredDay;

  /// Local calendar day `YYYY-MM-DD` when last pruned, or null if never pruned.
  final String? lastPrunedDay;

  /// Total days of successful growth (drives height, branches, and blossoms).
  final int growthDays;

  /// Current consecutive daily watering streak.
  final int streak;

  /// Best streak ever reached on this device (preserved across replants).
  final int bestStreak;

  /// Lifetime watering actions for this tree.
  final int waterCount;

  /// Lifetime pruning actions for this tree.
  final int pruneCount;

  /// Accumulated unruly shoots (0..[maxOvergrowth]).
  final int overgrowth;

  /// Whether this tree has permanently withered.
  final bool dead;

  /// Optional reason recorded when the tree died.
  final String? causeOfDeath;

  /// Creates a fresh Day 0 sapling planted on [now].
  factory BonsaiState.fresh(DateTime now, {int? seed, String name = defaultName, int bestStreak = 0}) {
    final s = (seed ?? (now.microsecondsSinceEpoch ^ 0x5a3c9f1d)) & 0x7fffffff;
    return BonsaiState(
      seed: s == 0 ? 42 : s,
      name: sanitizeName(name),
      plantedDay: formatDay(now),
      bestStreak: bestStreak,
    );
  }

  /// Normalizes a user-chosen bonsai name.
  static String sanitizeName(String raw) {
    final clean = raw.replaceAll(RegExp(r'[\r\n\t]+'), ' ').trim();
    if (clean.isEmpty) return defaultName;
    if (clean.length <= maxNameLength) return clean;
    return clean.substring(0, maxNameLength).trimRight();
  }

  /// Formats a [DateTime] as local `YYYY-MM-DD`.
  static String formatDay(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Parses `YYYY-MM-DD` into a UTC date so day differences are immune to DST.
  static DateTime? parseDay(String? raw) {
    if (raw == null || raw.length != 10) return null;
    final parts = raw.split('-');
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null || m < 1 || m > 12 || d < 1 || d > 31) return null;
    return DateTime.utc(y, m, d);
  }

  /// Whole calendar days elapsed from [fromDay] to [toDay] (clamped to `>= 0`).
  static int daysBetween(String fromDay, String toDay) {
    final a = parseDay(fromDay);
    final b = parseDay(toDay);
    if (a == null || b == null) return 0;
    final diff = b.difference(a).inDays;
    return diff < 0 ? 0 : diff;
  }

  /// Days elapsed since the last watering (or since planting if never watered).
  int daysSinceCare(DateTime now) {
    final today = formatDay(now);
    final reference = lastWateredDay ?? plantedDay;
    return daysBetween(reference, today);
  }

  /// Calendar age in days since [plantedDay].
  int ageDays(DateTime now) => daysBetween(plantedDay, formatDay(now));

  /// Whether the tree has already been watered on [now]'s local calendar day.
  bool wateredToday(DateTime now) => lastWateredDay == formatDay(now);

  /// Whether the tree was pruned on [now]'s local calendar day.
  bool prunedToday(DateTime now) => lastPrunedDay == formatDay(now);

  /// Evaluates daily passage of time (e.g. broken streak or death from neglect).
  BonsaiState evaluate(DateTime now) {
    if (dead) return this;
    final gap = daysSinceCare(now);
    if (gap >= fatalMissThreshold) {
      return copyWith(
        dead: true,
        streak: 0,
        causeOfDeath: '${isBionic ? 'powered down' : 'dried out'} after $fatalMissThreshold days without water',
      );
    }
    if (gap >= 2 && streak > 0) {
      return copyWith(streak: 0);
    }
    return this;
  }

  /// Current health on [now].
  BonsaiHealth healthAt(DateTime now) {
    if (dead) return BonsaiHealth.dead;
    final gap = daysSinceCare(now);
    if (gap >= fatalMissThreshold) return BonsaiHealth.dead;
    if (wateredToday(now)) return BonsaiHealth.thriving;
    if (gap <= 1) return BonsaiHealth.thirsty;
    if (gap == 2) return BonsaiHealth.parched;
    return BonsaiHealth.wilting;
  }

  /// Current canopy trim state.
  BonsaiTrim get trim {
    if (overgrowth <= 0) return BonsaiTrim.tidy;
    if (overgrowth < pruneThreshold) return BonsaiTrim.sprouting;
    if (overgrowth < tangledThreshold) return BonsaiTrim.needsTrim;
    return BonsaiTrim.overgrown;
  }

  /// True when pruning is actively recommended.
  bool get needsPrune => !dead && overgrowth >= pruneThreshold;

  /// True when there is at least one shoot available to trim.
  bool get canPrune => !dead && overgrowth > 0;

  /// True when the tree needs watering today (and is still alive).
  bool needsWaterAt(DateTime now) {
    final h = healthAt(now);
    return h == BonsaiHealth.thirsty || h == BonsaiHealth.parched || h == BonsaiHealth.wilting;
  }

  /// True when any daily care action (water, prune, or replant) wants attention.
  bool needsAttentionAt(DateTime now) => dead || needsWaterAt(now) || needsPrune;

  /// Current botanical growth stage.
  BonsaiStage get stage {
    if (growthDays <= 0) return BonsaiStage.sapling;
    if (growthDays <= 3) return BonsaiStage.sprout;
    if (growthDays <= 10) return BonsaiStage.juvenile;
    if (growthDays <= 24) return BonsaiStage.mature;
    return isBionic ? BonsaiStage.bionic : BonsaiStage.ancient;
  }

  /// Short late.sh-style status word (`alive`, `thirsty`, `parched`, `wilting`, `dead`).
  String statusWord(DateTime now) => switch (healthAt(now)) {
        BonsaiHealth.thriving => 'alive',
        BonsaiHealth.thirsty => 'thirsty',
        BonsaiHealth.parched => 'parched',
        BonsaiHealth.wilting => 'wilting',
        BonsaiHealth.dead => 'withered',
      };

  /// Concise human-readable summary of what the bonsai needs right now.
  String careHint(DateTime now) {
    final h = healthAt(now);
    if (h == BonsaiHealth.dead) return isBionic ? 'Offline · plant a new seed' : 'Withered · replant a fresh seed';
    if (h == BonsaiHealth.wilting) return 'Wilting! Water today to save it';
    if (h == BonsaiHealth.parched) return 'Parched · needs water soon';
    if (h == BonsaiHealth.thirsty && needsPrune) return 'Needs water & pruning today';
    if (h == BonsaiHealth.thirsty) return 'Needs its daily water';
    if (isBionic) return needsPrune ? 'Trim stray filaments' : 'Hydrated · circuits online';
    if (needsPrune) return trim == BonsaiTrim.overgrown ? 'Tangled · time to prune' : 'Ready for a trim';
    return 'Watered & thriving';
  }

  /// Waters the bonsai for [now]'s calendar day.
  BonsaiActionResult water(DateTime now) {
    final current = evaluate(now);
    if (current.dead) {
      return BonsaiActionResult(
        state: current,
        changed: false,
        message: 'This bonsai has withered. Plant a new seed to start again.',
      );
    }
    final today = formatDay(now);
    if (current.lastWateredDay == today) {
      return BonsaiActionResult(
        state: current,
        changed: false,
        message: 'Already watered today. Come back tomorrow.',
      );
    }

    final consecutive = current.lastWateredDay != null && daysBetween(current.lastWateredDay!, today) == 1;
    final nextStreak = consecutive ? current.streak + 1 : 1;
    final nextBest = math.max(current.bestStreak, nextStreak);
    final nextGrowth = current.growthDays + 1;

    // Wild shoots start appearing once the tree moves past the sapling stage.
    var nextOvergrowth = current.overgrowth;
    if (nextGrowth >= 2) {
      final shootGain = _shootIncrement(current.seed, nextGrowth);
      nextOvergrowth = (nextOvergrowth + shootGain).clamp(0, maxOvergrowth);
    }

    final next = current.copyWith(
      lastWateredDay: today,
      growthDays: nextGrowth,
      streak: nextStreak,
      bestStreak: nextBest,
      waterCount: current.waterCount + 1,
      overgrowth: nextOvergrowth,
    );

    if (nextGrowth == bionicDay) {
      return BonsaiActionResult(
        state: next,
        changed: true,
        message: 'Day $bionicDay! Your tree evolved into a Bionic Bonsai!',
      );
    }
    final msg = next.needsPrune
        ? 'Watered! Day ${next.growthDays} · wild shoots could use a trim.'
        : nextStreak > 1
            ? 'Watered! Day ${next.growthDays} · $nextStreak-day streak.'
            : 'Watered! Day ${next.growthDays}.';

    return BonsaiActionResult(state: next, changed: true, message: msg);
  }

  /// Trims overgrown shoots to keep the canopy balanced.
  BonsaiActionResult prune(DateTime now) {
    final current = evaluate(now);
    if (current.dead) {
      return BonsaiActionResult(
        state: current,
        changed: false,
        message: 'Nothing left to prune. Plant a new seed to start again.',
      );
    }
    if (current.overgrowth <= 0) {
      return BonsaiActionResult(
        state: current,
        changed: false,
        message: 'Canopy is already neat and balanced.',
      );
    }

    final wasUrgent = current.needsPrune;
    final next = current.copyWith(
      overgrowth: 0,
      pruneCount: current.pruneCount + 1,
      lastPrunedDay: formatDay(now),
    );
    return BonsaiActionResult(
      state: next,
      changed: true,
      message: current.isBionic
          ? 'Trimmed the stray fiber-optic shoots.'
          : wasUrgent ? 'Pruned overgrown shoots — silhouette restored.' : 'Snipped a few stray shoots.',
    );
  }

  /// Plants a fresh sapling while preserving [bestStreak] and the bonsai's name.
  BonsaiActionResult replant(DateTime now, {int? seed}) {
    final nextSeed = seed ?? ((this.seed * 1103515245 + now.microsecondsSinceEpoch + 12345) & 0x7fffffff);
    final next = BonsaiState.fresh(
      now,
      seed: nextSeed == this.seed ? nextSeed + 1 : nextSeed,
      name: name,
      bestStreak: math.max(bestStreak, streak),
    );
    return BonsaiActionResult(
      state: next,
      changed: true,
      message: 'Planted a new bonsai sapling.',
    );
  }

  /// Renames the bonsai.
  BonsaiState rename(String newName) => copyWith(name: sanitizeName(newName));

  static int _shootIncrement(int seed, int growthDay) {
    // Deterministic rhythm: reliably reaches pruneThreshold (~3) every 2–3 waterings.
    final hash = ((seed ^ (growthDay * 2654435761)) & 0x7fffffff) % 5;
    return hash == 0 ? 2 : 1;
  }

  BonsaiState copyWith({
    int? seed,
    String? name,
    String? plantedDay,
    String? lastWateredDay,
    bool clearLastWatered = false,
    String? lastPrunedDay,
    bool clearLastPruned = false,
    int? growthDays,
    int? streak,
    int? bestStreak,
    int? waterCount,
    int? pruneCount,
    int? overgrowth,
    bool? dead,
    String? causeOfDeath,
    bool clearCause = false,
  }) =>
      BonsaiState(
        seed: seed ?? this.seed,
        name: name ?? this.name,
        plantedDay: plantedDay ?? this.plantedDay,
        lastWateredDay: clearLastWatered ? null : (lastWateredDay ?? this.lastWateredDay),
        lastPrunedDay: clearLastPruned ? null : (lastPrunedDay ?? this.lastPrunedDay),
        growthDays: growthDays ?? this.growthDays,
        streak: streak ?? this.streak,
        bestStreak: bestStreak ?? this.bestStreak,
        waterCount: waterCount ?? this.waterCount,
        pruneCount: pruneCount ?? this.pruneCount,
        overgrowth: overgrowth ?? this.overgrowth,
        dead: dead ?? this.dead,
        causeOfDeath: clearCause ? null : (causeOfDeath ?? this.causeOfDeath),
      );

  Map<String, Object?> toJson() => {
        'v': 1,
        'seed': seed,
        'name': name,
        'planted': plantedDay,
        if (lastWateredDay != null) 'watered': lastWateredDay,
        if (lastPrunedDay != null) 'pruned': lastPrunedDay,
        'growth': growthDays,
        'streak': streak,
        'best': bestStreak,
        'waters': waterCount,
        'prunes': pruneCount,
        'overgrowth': overgrowth,
        'dead': dead,
        if (causeOfDeath != null) 'cause': causeOfDeath,
      };

  String encode() => jsonEncode(toJson());

  static BonsaiState? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final planted = decoded['planted'];
      final seed = decoded['seed'];
      if (planted is! String || parseDay(planted) == null || seed is! num) return null;
      final watered = decoded['watered'];
      final pruned = decoded['pruned'];
      final name = decoded['name'];
      final cause = decoded['cause'];
      return BonsaiState(
        seed: seed.toInt().abs() == 0 ? 42 : seed.toInt().abs(),
        name: name is String ? sanitizeName(name) : defaultName,
        plantedDay: planted,
        lastWateredDay: watered is String && parseDay(watered) != null ? watered : null,
        lastPrunedDay: pruned is String && parseDay(pruned) != null ? pruned : null,
        growthDays: (decoded['growth'] as num?)?.toInt().clamp(0, 100000) ?? 0,
        streak: (decoded['streak'] as num?)?.toInt().clamp(0, 100000) ?? 0,
        bestStreak: (decoded['best'] as num?)?.toInt().clamp(0, 100000) ?? 0,
        waterCount: (decoded['waters'] as num?)?.toInt().clamp(0, 100000) ?? 0,
        pruneCount: (decoded['prunes'] as num?)?.toInt().clamp(0, 100000) ?? 0,
        overgrowth: (decoded['overgrowth'] as num?)?.toInt().clamp(0, maxOvergrowth) ?? 0,
        dead: decoded['dead'] == true,
        causeOfDeath: cause is String && cause.isNotEmpty ? cause : null,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is BonsaiState &&
      other.seed == seed &&
      other.name == name &&
      other.plantedDay == plantedDay &&
      other.lastWateredDay == lastWateredDay &&
      other.lastPrunedDay == lastPrunedDay &&
      other.growthDays == growthDays &&
      other.streak == streak &&
      other.bestStreak == bestStreak &&
      other.waterCount == waterCount &&
      other.pruneCount == pruneCount &&
      other.overgrowth == overgrowth &&
      other.dead == dead &&
      other.causeOfDeath == causeOfDeath;

  @override
  int get hashCode => Object.hash(
        seed,
        name,
        plantedDay,
        lastWateredDay,
        lastPrunedDay,
        growthDays,
        streak,
        bestStreak,
        waterCount,
        pruneCount,
        overgrowth,
        dead,
        causeOfDeath,
      );
}
