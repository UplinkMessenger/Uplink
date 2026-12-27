import 'package:uplink_core/uplink_core.dart' as core;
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

  core.MemoryReading? _state;

  core.MemoryReading _read({int? bytes, bool pressure = false, bool wake = false}) => core.memoryReading(
    rules: (saving: _config.enterSavingBytes, critical: _config.enterCriticalBytes,
        leaveSaving: _config.exitSavingBytes, leaveCritical: _config.exitCriticalBytes, tighten: _config.tightenSamples,
        urgent: _config.criticalTightenSamples, recover: _config.recoverSamples, hold: _config.minHoldAfterTighten.inMicroseconds,
        pressure: _config.pressureHold.inMicroseconds, fallback: _config.fallbackRecoverStep.inMicroseconds, forced: _forcedLowMemory),
    prior: _state, now: _now().microsecondsSinceEpoch, available: bytes, pressure: pressure, wake: wake,
  );

  bool _apply(core.MemoryReading reading) {
    _state = reading;
    return _setTier(MemoryTier.values[reading.tier]);
  }

  bool get forcedLowMemory => _forcedLowMemory;
  MemoryPolicyConfig get config => _config;
  MemoryTier get ceiling => _forcedLowMemory ? MemoryTier.saving : MemoryTier.normal;

  MemoryTier get tier => _tier.value;
  ValueListenable<MemoryTier> get tierListenable => _tier;

  /// True whenever forced low-memory mode or automatic saving/critical mode is active.
  ValueListenable<bool> get constrained => _constrained;

  core.PictureBudget? _budget;
  core.PictureBudget get budget => _budget ??= core.pictureBudget((
    normal: (decoded: _config.normalDecodedBytes, effects: _config.normalEffectBytes,
        after: _config.normalHiddenAfter.inMicroseconds, keep: _config.normalHiddenKeepBytes),
    saving: (decoded: _config.savingDecodedBytes, effects: _config.savingEffectBytes,
        after: _config.savingHiddenAfter.inMicroseconds, keep: _config.normalHiddenKeepBytes),
    critical: (decoded: _config.criticalDecodedBytes, effects: _config.criticalEffectBytes,
        after: _config.criticalHiddenAfter.inMicroseconds, keep: _config.criticalHiddenKeepBytes),
  ), tier.index);

  int get decodedBytes => budget.decoded;
  int get effectBytes => budget.effects;
  Duration get hiddenAfter => Duration(microseconds: budget.after);
  int get hiddenKeepBytes => budget.keep;

  /// Feeds a system RAM snapshot and returns whether the active [tier] changed.
  bool recordSample(MemorySample sample) => _apply(_read(bytes: sample.availableBytes));

  bool recordPressure() => _apply(_read(pressure: true));

  Duration? nextFallbackRecoveryDelay() {
    final delay = _read().delay;
    return delay == null ? null : Duration(microseconds: delay);
  }

  bool maybeRecoverWithoutSamples() => _apply(_read(wake: true));

  void reset({
    required bool forcedLowMemory,
    MemoryPolicyConfig config = const MemoryPolicyConfig(),
    DateTime Function()? now,
  }) {
    _forcedLowMemory = forcedLowMemory;
    _config = config;
    _now = now ?? _defaultNow;
    _state = null;
    _setTier(ceiling);
  }

  void dispose() {
    _tier.dispose();
    _constrained.dispose();
  }

  bool _setTier(MemoryTier next) {
    final clamped = _forcedLowMemory && next == MemoryTier.normal ? MemoryTier.saving : next;
    final changed = _tier.value != clamped;
    _budget = null;
    _tier.value = clamped;
    _constrained.value = _forcedLowMemory || clamped != MemoryTier.normal;
    return changed;
  }
}
