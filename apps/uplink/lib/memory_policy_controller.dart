import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;

import 'memory_sampler.dart';

/// Operating memory tier from least to most constrained.
enum MemoryTier {
  /// Standard cache budgets (only reachable when `UPLINK_LOW_MEMORY` is false).
  normal,

  /// Reduced cache budgets (automatic saving, or the ceiling when `UPLINK_LOW_MEMORY` is true).
  saving,

  /// Tightest budgets during acute OS memory pressure or critically low RAM.
  critical,
}

/// Thresholds, hysteresis bands, debounce counts, hold windows, and cache budgets
/// for [MemoryPolicyController].
class MemoryPolicyConfig {
  const MemoryPolicyConfig({
    this.sampleInterval = const Duration(seconds: 15),
    this.minSampleGap = const Duration(seconds: 2),
    this.enterSavingBytes = 1024 << 20,
    this.exitSavingBytes = 1536 << 20,
    this.enterCriticalBytes = 512 << 20,
    this.exitCriticalBytes = 768 << 20,
    this.tightenSamples = 2,
    this.criticalTightenSamples = 1,
    this.recoverSamples = 3,
    this.minHoldAfterTighten = const Duration(seconds: 45),
    this.pressureHold = const Duration(minutes: 2),
    this.fallbackRecoverStep = const Duration(minutes: 3),
    this.normalDecodedBytes = 100 << 20,
    this.savingDecodedBytes = 48 << 20,
    this.criticalDecodedBytes = 24 << 20,
    this.normalEffectBytes = 32 << 20,
    this.savingEffectBytes = 16 << 20,
    this.criticalEffectBytes = 8 << 20,
    this.normalHiddenAfter = const Duration(minutes: 5),
    this.savingHiddenAfter = const Duration(minutes: 1),
    this.criticalHiddenAfter = const Duration(seconds: 30),
    this.normalHiddenKeepBytes = 16 << 20,
    this.criticalHiddenKeepBytes = 8 << 20,
  }) : assert(enterCriticalBytes > 0),
       assert(enterCriticalBytes < exitCriticalBytes),
       assert(exitCriticalBytes < enterSavingBytes),
       assert(enterSavingBytes < exitSavingBytes),
       assert(tightenSamples >= 1),
       assert(criticalTightenSamples >= 1),
       assert(recoverSamples >= 1);

  final Duration sampleInterval;
  final Duration minSampleGap;

  final int enterSavingBytes;
  final int exitSavingBytes;
  final int enterCriticalBytes;
  final int exitCriticalBytes;

  final int tightenSamples;
  final int criticalTightenSamples;
  final int recoverSamples;

  final Duration minHoldAfterTighten;
  final Duration pressureHold;
  final Duration fallbackRecoverStep;

  final int normalDecodedBytes;
  final int savingDecodedBytes;
  final int criticalDecodedBytes;

  final int normalEffectBytes;
  final int savingEffectBytes;
  final int criticalEffectBytes;

  final Duration normalHiddenAfter;
  final Duration savingHiddenAfter;
  final Duration criticalHiddenAfter;

  final int normalHiddenKeepBytes;
  final int criticalHiddenKeepBytes;
}

/// Stateful adaptive memory policy engine.
///
/// Tracks consecutive sample streaks, hysteresis bands, minimum hold windows,
/// and OS memory pressure cooldowns. When [forcedLowMemory] is true, [MemoryTier.saving]
/// acts as an upper ceiling: the policy may tighten to [MemoryTier.critical] and
/// recover back to [MemoryTier.saving], never relaxing to [MemoryTier.normal].
class MemoryPolicyController {
  MemoryPolicyController({
    required bool forcedLowMemory,
    MemoryPolicyConfig config = const MemoryPolicyConfig(),
    DateTime Function()? now,
  }) : _forcedLowMemory = forcedLowMemory,
       _config = config,
       _now = now ?? _defaultNow,
       _tier = ValueNotifier<MemoryTier>(forcedLowMemory ? MemoryTier.saving : MemoryTier.normal),
       _constrained = ValueNotifier<bool>(forcedLowMemory);

  static DateTime _defaultNow() => clock.now();

  bool _forcedLowMemory;
  MemoryPolicyConfig _config;
  DateTime Function() _now;

  final ValueNotifier<MemoryTier> _tier;
  final ValueNotifier<bool> _constrained;

  int _savingLowStreak = 0;
  int _criticalLowStreak = 0;
  int _recoverStreak = 0;
  DateTime? _lastTightenedAt;
  DateTime? _lastPressureAt;
  DateTime? _lastStepChangeAt;

  bool get forcedLowMemory => _forcedLowMemory;
  MemoryPolicyConfig get config => _config;
  MemoryTier get ceiling => _forcedLowMemory ? MemoryTier.saving : MemoryTier.normal;

  MemoryTier get tier => _tier.value;
  ValueListenable<MemoryTier> get tierListenable => _tier;

  /// True whenever forced low-memory mode or automatic saving/critical mode is active.
  ValueListenable<bool> get constrained => _constrained;

  int get decodedBytes => switch (_tier.value) {
    MemoryTier.normal => _config.normalDecodedBytes,
    MemoryTier.saving => _config.savingDecodedBytes,
    MemoryTier.critical => _config.criticalDecodedBytes,
  };

  int get effectBytes => switch (_tier.value) {
    MemoryTier.normal => _config.normalEffectBytes,
    MemoryTier.saving => _config.savingEffectBytes,
    MemoryTier.critical => _config.criticalEffectBytes,
  };

  Duration get hiddenAfter => switch (_tier.value) {
    MemoryTier.normal => _config.normalHiddenAfter,
    MemoryTier.saving => _config.savingHiddenAfter,
    MemoryTier.critical => _config.criticalHiddenAfter,
  };

  int get hiddenKeepBytes => switch (_tier.value) {
    MemoryTier.normal => _config.normalHiddenKeepBytes,
    MemoryTier.saving => _config.normalHiddenKeepBytes,
    MemoryTier.critical => _config.criticalHiddenKeepBytes,
  };

  /// Feeds a system RAM snapshot and returns whether the active [tier] changed.
  bool recordSample(MemorySample sample) {
    final now = _now();
    final available = sample.availableBytes;

    if (available <= _config.enterCriticalBytes) {
      _criticalLowStreak++;
      _savingLowStreak++;
      _recoverStreak = 0;
    } else if (available <= _config.enterSavingBytes) {
      _criticalLowStreak = 0;
      _savingLowStreak++;
      _recoverStreak = 0;
    } else {
      _criticalLowStreak = 0;
      _savingLowStreak = 0;
    }

    if (_tier.value != MemoryTier.critical && _criticalLowStreak >= _config.criticalTightenSamples) {
      _lastTightenedAt = now;
      _lastStepChangeAt = now;
      _recoverStreak = 0;
      return _setTier(MemoryTier.critical);
    }

    if (_tier.value == MemoryTier.normal && _savingLowStreak >= _config.tightenSamples) {
      _lastTightenedAt = now;
      _lastStepChangeAt = now;
      _recoverStreak = 0;
      return _setTier(MemoryTier.saving);
    }

    if (_tier.value == ceiling) {
      _recoverStreak = 0;
      return false;
    }

    final (exitBytes, nextTier) = switch (_tier.value) {
      MemoryTier.critical => (_config.exitCriticalBytes, MemoryTier.saving),
      MemoryTier.saving => (_config.exitSavingBytes, MemoryTier.normal),
      MemoryTier.normal => (0, MemoryTier.normal),
    };

    if (available < exitBytes) {
      _recoverStreak = 0;
      return false;
    }

    _recoverStreak++;
    final earliest = _earliestSampleRecoveryAt();
    if (_recoverStreak >= _config.recoverSamples && (earliest == null || !now.isBefore(earliest))) {
      _recoverStreak = 0;
      _lastStepChangeAt = now;
      return _setTier(nextTier);
    }

    return false;
  }

  /// Reacts immediately to an OS memory pressure signal from Flutter.
  ///
  /// Tightens to [MemoryTier.critical] and restarts pressure cooldowns.
  /// Returns whether [tier] changed.
  bool recordPressure() {
    final now = _now();
    _lastPressureAt = now;
    _lastTightenedAt = now;
    _lastStepChangeAt = now;
    _savingLowStreak = 0;
    _criticalLowStreak = 0;
    _recoverStreak = 0;
    return _setTier(MemoryTier.critical);
  }

  /// Delay until the next conservative recovery step on platforms without a RAM sampler.
  ///
  /// Returns `null` when already at [ceiling].
  Duration? nextFallbackRecoveryDelay() {
    if (_tier.value == ceiling) return null;
    final eligibleAt = _fallbackRecoveryAt();
    if (eligibleAt == null) return null;
    final remaining = eligibleAt.difference(_now());
    return remaining.isNegative ? Duration.zero : remaining;
  }

  /// Advances one conservative recovery step when running without a RAM sampler
  /// and the hold window has elapsed.
  bool maybeRecoverWithoutSamples() {
    final delay = nextFallbackRecoveryDelay();
    if (delay == null || delay > Duration.zero) return false;
    final nextTier = switch (_tier.value) {
      MemoryTier.critical => MemoryTier.saving,
      MemoryTier.saving => ceiling,
      MemoryTier.normal => MemoryTier.normal,
    };
    _recoverStreak = 0;
    _lastStepChangeAt = _now();
    return _setTier(nextTier);
  }

  /// Resets state in place without replacing [tierListenable] or [constrained] instances.
  void reset({
    required bool forcedLowMemory,
    MemoryPolicyConfig config = const MemoryPolicyConfig(),
    DateTime Function()? now,
  }) {
    _forcedLowMemory = forcedLowMemory;
    _config = config;
    _now = now ?? _defaultNow;
    _savingLowStreak = 0;
    _criticalLowStreak = 0;
    _recoverStreak = 0;
    _lastTightenedAt = null;
    _lastPressureAt = null;
    _lastStepChangeAt = null;
    _setTier(ceiling);
  }

  void dispose() {
    _tier.dispose();
    _constrained.dispose();
  }

  DateTime? _earliestSampleRecoveryAt() {
    DateTime? earliest;
    void requireAt(DateTime candidate) {
      if (earliest == null || candidate.isAfter(earliest!)) earliest = candidate;
    }

    if (_lastTightenedAt case final t?) requireAt(t.add(_config.minHoldAfterTighten));
    if (_lastStepChangeAt case final t?) requireAt(t.add(_config.minHoldAfterTighten));
    if (_lastPressureAt case final t?) requireAt(t.add(_config.pressureHold));
    return earliest;
  }

  DateTime? _fallbackRecoveryAt() {
    final base = _lastStepChangeAt ?? _lastPressureAt ?? _lastTightenedAt;
    if (base == null) return null;
    return switch (_tier.value) {
      MemoryTier.critical => base.add(_config.pressureHold),
      MemoryTier.saving => base.add(_config.fallbackRecoverStep),
      MemoryTier.normal => null,
    };
  }

  bool _setTier(MemoryTier next) {
    final clamped = _forcedLowMemory && next == MemoryTier.normal ? MemoryTier.saving : next;
    final changed = _tier.value != clamped;
    _tier.value = clamped;
    _constrained.value = _forcedLowMemory || clamped != MemoryTier.normal;
    return changed;
  }
}
