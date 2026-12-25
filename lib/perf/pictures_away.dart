import 'dart:async';
import 'dart:math' show min;

import 'package:clock/clock.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/widgets.dart';

import '../app/app_seen.dart';
import '../kit/picture_decode.dart' show clearPictureBytes;
import 'memory_policy.dart';
import 'memory_sampler.dart';
import '../platform_info.dart';
import '../ui/look/fx_cache.dart';
import '../ui/look/name_raster_cache.dart';

/// Lets decoded pictures go while the app can't be seen, and adapts cache limits to memory pressure.
///
/// Flutter keeps up to 100 MB of pictures decoded, so that one scrolled back to is there at once, and kept them for as
/// long as the app was put away. No computer and no browser asks an app for memory. An Android phone and an iPhone do,
/// each time the app is put away, and Flutter then empties its cache; but it gives a picture's memory back only after
/// the next frame, and none is drawn of an app nobody can see, so all of it stayed until the app was opened again.
///
/// So the older pictures go once the app has been away for [after], and where pictures are let go a frame is run for
/// it. Those on the screen stay as they are; an older one is decoded again when it is scrolled back to. The pictures
/// that worn plates and frames are kept as ([FxCache]) go with them, all of them: they are drawn, not decoded.
///
/// On Linux, available RAM is sampled asynchronously from `/proc/meminfo` while visible so caches tighten before the
/// system runs low, and relax conservatively once headroom returns. On all platforms, Flutter's OS memory pressure
/// signal immediately releases caches and tightens [MemoryPolicy] while respecting any tighter external image cache
/// limit.
class PicturesAway with WidgetsBindingObserver {
  PicturesAway._({
    required MemorySampleReader? sampleReader,
    required bool enableFallbackRecovery,
    required Duration sampleInterval,
  }) : _sampleReader = sampleReader,
       _enableFallbackRecovery = enableFallbackRecovery,
       _sampleInterval = sampleInterval;

  static PicturesAway? _started;

  /// How long the app is away before its older pictures go: a look at something else costs none of them.
  static Duration get after => MemoryPolicy.hiddenAfter;

  /// How many bytes of the newest stay in normal/saving modes: a screen or two of them.
  static const most = 16 << 20;

  final MemorySampleReader? _sampleReader;
  final bool _enableFallbackRecovery;
  final Duration _sampleInterval;

  /// The time away being counted, or done; null while the app can be seen.
  Timer? _away;
  DateTime? _hiddenAt;

  /// Periodic RAM sampler while visible on Linux.
  Timer? _sampleTimer;
  DateTime? _lastSampleAttemptAt;
  int _sampleEpoch = 0;
  int _inFlightEpoch = -1;
  int _missedSamples = 0;

  /// Conservative recovery timer after OS pressure on platforms without a RAM sampler.
  Timer? _recoveryTimer;

  /// External `ImageCache.maximumSizeBytes` observed before our caps so tighter limits are always respected.
  late int _externalLimit;
  late int _appliedLimit;

  late bool _visible;
  late MemoryTier _lastTier;
  bool _handlingPressure = false;
  bool _stopped = false;

  /// Said as the app starts. Said again (a paired iPhone's start goes on as a computer's), it does nothing.
  static void start() {
    if (_started != null) return;
    final autoAdaptive = !PlatformInfo.environment.containsKey('FLUTTER_TEST');
    _startWith(
      sampleReader: autoAdaptive && PlatformInfo.isLinux ? readLinuxProcMeminfo : null,
      enableFallbackRecovery: autoAdaptive && !PlatformInfo.isLinux,
      sampleInterval: MemoryPolicy.config.sampleInterval,
    );
  }

  /// Starts [PicturesAway] with explicit adaptive sampling/recovery controls for tests.
  @visibleForTesting
  static void startForTest({
    MemorySampleReader? sampleReader,
    bool enableFallbackRecovery = false,
    Duration? sampleInterval,
  }) {
    if (_started != null) return;
    _startWith(
      sampleReader: sampleReader,
      enableFallbackRecovery: enableFallbackRecovery,
      sampleInterval: sampleInterval ?? MemoryPolicy.config.sampleInterval,
    );
  }

  static void _startWith({
    required MemorySampleReader? sampleReader,
    required bool enableFallbackRecovery,
    required Duration sampleInterval,
  }) {
    final instance = PicturesAway._(
      sampleReader: sampleReader,
      enableFallbackRecovery: enableFallbackRecovery,
      sampleInterval: sampleInterval,
    );
    final cache = PaintingBinding.instance.imageCache;
    instance._externalLimit = cache.maximumSizeBytes;
    instance._appliedLimit = cache.maximumSizeBytes;
    instance._lastTier = MemoryPolicy.tier;
    instance._visible = AppSeen.seenIn(WidgetsBinding.instance.lifecycleState);
    instance._applyImageCacheLimit();
    WidgetsBinding.instance.addObserver(instance);
    MemoryPolicy.tierListenable.addListener(instance._onPolicyChanged);
    _started = instance;
    if (instance._visible) {
      instance._startSampling();
      instance._armRecoveryTimer();
    }
  }

  @visibleForTesting
  static bool get started => _started != null;

  /// For a test: as if it had never been started.
  @visibleForTesting
  static void stop() {
    if (_started case final it?) {
      it._dispose();
    }
    _started = null;
    // ignore: invalid_use_of_visible_for_testing_member
    MemoryPolicy.resetForTest();
  }

  void _dispose() {
    _stopped = true;
    _sampleEpoch++;
    WidgetsBinding.instance.removeObserver(this);
    MemoryPolicy.tierListenable.removeListener(_onPolicyChanged);
    _away?.cancel();
    _away = null;
    _hiddenAt = null;
    _sampleTimer?.cancel();
    _sampleTimer = null;
    _recoveryTimer?.cancel();
    _recoveryTimer = null;
    final cache = PaintingBinding.instance.imageCache;
    if (cache.maximumSizeBytes == _appliedLimit) {
      cache.maximumSizeBytes = _externalLimit;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_stopped) return;
    final seen = AppSeen.seenIn(state);
    if (seen == _visible) {
      if (!seen) _armAwayTimer();
      return;
    }
    _visible = seen;
    if (seen) {
      _away?.cancel();
      _away = null;
      _hiddenAt = null;
      _startSampling();
      _armRecoveryTimer();
    } else {
      _stopSampling();
      _recoveryTimer?.cancel();
      _recoveryTimer = null;
      _hiddenAt = clock.now();
      _armAwayTimer();
    }
  }

  void _armAwayTimer() {
    _away ??= Timer(MemoryPolicy.hiddenAfter, _trim);
  }

  void _rescheduleAwayTimerIfShorter() {
    final hiddenAt = _hiddenAt;
    if (_away == null || hiddenAt == null || _visible || _stopped) return;
    final elapsed = clock.now().difference(hiddenAt);
    final remaining = MemoryPolicy.hiddenAfter - elapsed;
    _away?.cancel();
    _away = null;
    if (remaining <= Duration.zero) {
      _trim();
    } else {
      _away = Timer(remaining, _trim);
    }
  }

  void _startSampling() {
    if (_stopped || !_visible || _sampleReader == null) return;
    _sampleTimer ??= Timer.periodic(_sampleInterval, (_) {
      unawaited(_triggerSample(isPeriodic: true));
    });
    unawaited(_triggerSample(isPeriodic: false));
  }

  void _stopSampling() {
    _sampleEpoch++;
    _sampleTimer?.cancel();
    _sampleTimer = null;
  }

  Future<void> _triggerSample({required bool isPeriodic}) async {
    final reader = _sampleReader;
    if (_stopped || !_visible || reader == null) return;
    if (_inFlightEpoch == _sampleEpoch) return;
    final now = clock.now();
    if (!isPeriodic && _lastSampleAttemptAt != null && now.difference(_lastSampleAttemptAt!) < MemoryPolicy.config.minSampleGap) {
      return;
    }
    _lastSampleAttemptAt = now;
    final epoch = _sampleEpoch;
    _inFlightEpoch = epoch;
    MemorySample? sample;
    try {
      sample = await reader();
    } catch (_) {
      // A sandboxed Linux session may not expose procfs.
    } finally {
      if (_inFlightEpoch == epoch) _inFlightEpoch = -1;
    }
    if (_stopped || epoch != _sampleEpoch || !_visible) return;
    if (sample != null) {
      _missedSamples = 0;
      MemoryPolicy.recordSample(sample);
    } else if (++_missedSamples >= 3) {
      // Keep short read failures from undoing a known pressure signal.
      MemoryPolicy.maybeRecoverWithoutSamples();
    }
  }

  void _armRecoveryTimer() {
    _recoveryTimer?.cancel();
    _recoveryTimer = null;
    if (_stopped || !_visible || !_enableFallbackRecovery || _sampleReader != null) return;
    final delay = MemoryPolicy.nextFallbackRecoveryDelay();
    if (delay == null) return;
    _recoveryTimer = Timer(delay, _onFallbackRecoveryTick);
  }

  void _onFallbackRecoveryTick() {
    _recoveryTimer = null;
    if (_stopped || !_visible || !_enableFallbackRecovery || _sampleReader != null) return;
    if (!MemoryPolicy.maybeRecoverWithoutSamples()) {
      _armRecoveryTimer();
    }
  }

  void _onPolicyChanged() {
    if (_stopped) return;
    final nextTier = MemoryPolicy.tier;
    final tightened = nextTier.index > _lastTier.index;
    _lastTier = nextTier;
    _applyImageCacheLimit();
    if (tightened && !_handlingPressure) {
      if (nextTier == MemoryTier.critical) {
        _clearRetained();
        FxCache.clear();
      } else {
        FxCache.trim();
      }
      _rescheduleAwayTimerIfShorter();
    }
    _armRecoveryTimer();
  }

  int _syncExternalLimit(ImageCache cache) {
    final current = cache.maximumSizeBytes;
    if (current != _appliedLimit) {
      _externalLimit = current;
    }
    return _externalLimit;
  }

  int _effectiveLimit(ImageCache cache) => min(_syncExternalLimit(cache), MemoryPolicy.decodedBytes);

  void _applyImageCacheLimit() {
    final cache = PaintingBinding.instance.imageCache;
    final target = _effectiveLimit(cache);
    if (cache.maximumSizeBytes != target) {
      cache.maximumSizeBytes = target;
    }
    _appliedLimit = target;
  }

  void _clearRetained() {
    clearPictureBytes();
    NameRasterCache.masks.clear();
    NameRasterCache.litNames.clear();
  }

  void _trim() {
    _away = null;
    if (_stopped || _visible) return;
    _clearRetained();
    final cache = PaintingBinding.instance.imageCache;
    final limit = _effectiveLimit(cache);
    final keep = min(MemoryPolicy.hiddenKeepBytes, limit);
    if (cache.currentSizeBytes <= keep) return FxCache.clear();
    cache
      ..maximumSizeBytes = keep
      ..maximumSizeBytes = limit;
    _appliedLimit = limit;
    _free();
  }

  /// Flutter has emptied its cache. Tighten policy, schedule conservative recovery where applicable,
  /// and ask for a frame even where they have not stopped: an iPhone says this just before they do.
  @override
  void didHaveMemoryPressure() {
    if (_stopped) return;
    _clearRetained();
    _handlingPressure = true;
    try {
      MemoryPolicy.recordPressure();
      _applyImageCacheLimit();
      _rescheduleAwayTimerIfShorter();
    } finally {
      _handlingPressure = false;
    }
    _armRecoveryTimer();
    _free();
  }

  /// Runs the frame after which the pictures let go are disposed of (none where one is being drawn as it is). [FxCache]
  /// is emptied at its end, not before it: an iPhone's app put away can draw no picture, and a piece painted in that
  /// frame would keep an empty one.
  void _free() => SchedulerBinding.instance
    ..addPostFrameCallback((_) => FxCache.clear())
    ..scheduleWarmUpFrame();
}
