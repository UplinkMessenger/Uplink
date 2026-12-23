import 'package:flutter/foundation.dart' show ValueListenable, visibleForTesting;

import 'memory_policy_controller.dart';
import 'memory_sampler.dart';

export 'memory_policy_controller.dart' show MemoryPolicyConfig, MemoryTier;
export 'memory_sampler.dart' show MemorySample;

/// Adaptive memory policy for client caches.
///
/// Opt in to a permanent low-memory ceiling with `--dart-define=UPLINK_LOW_MEMORY=true`.
/// When enabled, `UPLINK_LOW_MEMORY` acts as an upper ceiling ([MemoryTier.saving]):
/// the policy can still tighten further to [MemoryTier.critical] under acute pressure
/// and recovers back only to [MemoryTier.saving].
///
/// Subscribe to [constrained] to react whenever forced low-memory mode or automatic
/// memory saving is active.
abstract final class MemoryPolicy {
  static const bool lowMemory = bool.fromEnvironment('UPLINK_LOW_MEMORY');

  static final MemoryPolicyController _controller = MemoryPolicyController(forcedLowMemory: lowMemory);

  /// Current policy configuration.
  static MemoryPolicyConfig get config => _controller.config;

  /// Current active memory tier.
  static MemoryTier get tier => _controller.tier;

  /// Notifies listeners whenever [tier] changes.
  static ValueListenable<MemoryTier> get tierListenable => _controller.tierListenable;

  /// True when forced low-memory mode (`UPLINK_LOW_MEMORY=true`) or automatic
  /// saving/critical pressure is active.
  ///
  /// The returned listenable instance is stable across policy resets so long-lived
  /// subscribers (such as SMS and remote chat caches) can attach once.
  static ValueListenable<bool> get constrained => _controller.constrained;

  /// Decoded image cache byte budget for the current tier.
  static int get decodedBytes => _controller.decodedBytes;

  /// Painted effect cache byte budget for the current tier.
  static int get effectBytes => _controller.effectBytes;

  /// How long the app stays hidden before trimming older decoded images.
  static Duration get hiddenAfter => _controller.hiddenAfter;

  /// How many bytes of newest decoded images to keep after being hidden for [hiddenAfter].
  static int get hiddenKeepBytes => _controller.hiddenKeepBytes;

  /// Feeds a system RAM availability sample and returns whether [tier] changed.
  static bool recordSample(MemorySample sample) => _controller.recordSample(sample);

  /// Records an OS memory pressure signal from Flutter and returns whether [tier] changed.
  static bool recordPressure() => _controller.recordPressure();

  /// Delay until the next conservative recovery step when running without a RAM sampler,
  /// or `null` when already at the policy ceiling.
  static Duration? nextFallbackRecoveryDelay() => _controller.nextFallbackRecoveryDelay();

  /// Advances one conservative recovery step on platforms without a RAM sampler
  /// once the hold window has elapsed.
  static bool maybeRecoverWithoutSamples() => _controller.maybeRecoverWithoutSamples();

  /// Resets the shared policy state in place for tests without replacing listenables.
  @visibleForTesting
  static void resetForTest({
    bool? forcedLowMemory,
    MemoryPolicyConfig config = const MemoryPolicyConfig(),
    DateTime Function()? now,
  }) {
    _controller.reset(
      forcedLowMemory: forcedLowMemory ?? lowMemory,
      config: config,
      now: now,
    );
  }
}
