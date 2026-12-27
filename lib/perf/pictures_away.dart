import 'dart:async';
import 'package:uplink_core/uplink_core.dart' as core;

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

  Timer? _away, _sampleTimer, _recoveryTimer;
  core.PictureWatch? _watch;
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
    WidgetsBinding.instance.addObserver(instance);
    MemoryPolicy.tierListenable.addListener(instance._onPolicyChanged);
    _started = instance;
    instance._signal('start');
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
    WidgetsBinding.instance.removeObserver(this);
    MemoryPolicy.tierListenable.removeListener(_onPolicyChanged);
    _signal('stop');
    _stopped = true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _signal('visibility', visible: AppSeen.seenIn(state));

  void _onPolicyChanged() => _signal('policy');

  Future<void> _sample(int epoch) async {
    MemorySample? sample;
    try {
      sample = await _sampleReader!();
    } catch (_) {
      // A sandboxed session may not expose procfs.
    }
    _signal(sample == null ? 'miss' : 'read', epoch: epoch, sample: sample);
  }

  void _signal(String action, {bool? visible, int? epoch, MemorySample? sample}) {
    if (_stopped) return;
    final cache = PaintingBinding.instance.imageCache;
    final plan = core.pictureWatch(_watch, (
      action: action, now: clock.now().microsecondsSinceEpoch, visible: visible ?? AppSeen.seenIn(WidgetsBinding.instance.lifecycleState),
      epoch: epoch ?? 0, current: cache.maximumSizeBytes, held: cache.currentSizeBytes, tier: MemoryPolicy.tier.index,
      budget: (decoded: MemoryPolicy.decodedBytes, effects: MemoryPolicy.effectBytes, after: MemoryPolicy.hiddenAfter.inMicroseconds,
          keep: MemoryPolicy.hiddenKeepBytes),
      sampler: _sampleReader != null, fallback: _enableFallbackRecovery, gap: MemoryPolicy.config.minSampleGap.inMicroseconds,
      armed: _away != null, pressure: _handlingPressure, recovery: MemoryPolicy.nextFallbackRecoveryDelay()?.inMicroseconds,
    ));
    _watch = plan.watch;
    if (plan.update) {
      if (plan.schedule) {
        _sampleTimer ??= Timer.periodic(_sampleInterval, (_) => _signal('timer'));
      } else {
        _sampleTimer?.cancel();
        _sampleTimer = null;
      }
      _recoveryTimer?.cancel();
      _recoveryTimer = null;
      if (plan.recovery case final delay?) {
        _recoveryTimer = Timer(Duration(microseconds: delay), () => _signal('recover'));
      }
    }
    if (plan.cancel) {
      _away?.cancel();
      _away = null;
    }
    if (plan.delay case final delay?) {
      _away = Timer(Duration(microseconds: delay), () {
        _away = null;
        _signal('trim');
      });
    }
    if (plan.clear) _clearRetained();
    if (plan.trim case final keep?) cache.maximumSizeBytes = keep;
    if (plan.apply && cache.maximumSizeBytes != plan.watch.limit) {
      cache.maximumSizeBytes = plan.watch.limit;
    }
    switch (plan.effects) {
      case 'trim': FxCache.trim();
      case 'clear': FxCache.clear();
    }
    if (plan.frame) _free();
    if (plan.sample) unawaited(_sample(plan.watch.epoch));
    if (plan.record) MemoryPolicy.recordSample(sample!);
    if (plan.recover && !MemoryPolicy.maybeRecoverWithoutSamples()) _signal('retry');
  }

  void _clearRetained() {
    clearPictureBytes();
    NameRasterCache.masks.clear();
    NameRasterCache.litNames.clear();
  }

  @override
  void didHaveMemoryPressure() {
    if (_stopped) return;
    _handlingPressure = true;
    try {
      MemoryPolicy.recordPressure();
      _signal('pressure');
    } finally {
      _handlingPressure = false;
    }
  }

  /// Runs the frame after which the pictures let go are disposed of (none where one is being drawn as it is). [FxCache]
  /// is emptied at its end, not before it: an iPhone's app put away can draw no picture, and a piece painted in that
  /// frame would keep an empty one.
  void _free() => SchedulerBinding.instance
    ..addPostFrameCallback((_) => FxCache.clear())
    ..scheduleWarmUpFrame();
}
