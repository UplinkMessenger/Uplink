// When the app cuts its caches because memory is short, and when it lets them grow again
// (lib/perf/memory_policy_controller.dart). One low reading changes nothing unless it is critical.

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/perf/memory_policy.dart';
import 'package:ghost_messaging/perf/memory_policy_controller.dart';

const _mib = 1 << 20;

MemorySample _sample(int availableMib, {int totalMib = 8192}) =>
    MemorySample(availableBytes: availableMib * _mib, totalBytes: totalMib * _mib);

void main() {
  group('MemoryPolicyController', () {
    late DateTime now;
    DateTime clock() => now;
    void advance(Duration d) => now = now.add(d);

    setUp(() {
      now = DateTime.utc(2026, 12, 23, 12, 0, 0);
    });

    test('starts in normal tier when forcedLowMemory is false', () {
      final controller = MemoryPolicyController(forcedLowMemory: false, now: clock);
      addTearDown(controller.dispose);

      expect(controller.tier, MemoryTier.normal);
      expect(controller.constrained.value, isFalse);
      expect(controller.decodedBytes, 100 * _mib);
      expect(controller.effectBytes, 32 * _mib);
      expect(controller.hiddenAfter, const Duration(minutes: 5));
      expect(controller.hiddenKeepBytes, 16 * _mib);
      expect(controller.nextFallbackRecoveryDelay(), isNull);
    });

    test('debounces transient low-RAM dips before tightening to saving', () {
      final controller = MemoryPolicyController(forcedLowMemory: false, now: clock);
      addTearDown(controller.dispose);

      // Single dip below 1024 MiB does not tighten.
      expect(controller.recordSample(_sample(900)), isFalse);
      expect(controller.tier, MemoryTier.normal);
      expect(controller.constrained.value, isFalse);

      // Healthy reading resets the low streak.
      advance(const Duration(seconds: 15));
      expect(controller.recordSample(_sample(2048)), isFalse);
      expect(controller.tier, MemoryTier.normal);

      // Another single dip still does not tighten.
      advance(const Duration(seconds: 15));
      expect(controller.recordSample(_sample(900)), isFalse);
      expect(controller.tier, MemoryTier.normal);

      // Second consecutive low sample enters saving.
      advance(const Duration(seconds: 15));
      expect(controller.recordSample(_sample(950)), isTrue);
      expect(controller.tier, MemoryTier.saving);
      expect(controller.constrained.value, isTrue);
      expect(controller.decodedBytes, 48 * _mib);
      expect(controller.effectBytes, 16 * _mib);
      expect(controller.hiddenAfter, const Duration(minutes: 1));
    });

    test('tightens immediately to critical when available RAM is critically low', () {
      final controller = MemoryPolicyController(forcedLowMemory: false, now: clock);
      addTearDown(controller.dispose);

      expect(controller.recordSample(_sample(512)), isTrue);
      expect(controller.tier, MemoryTier.critical);
      expect(controller.constrained.value, isTrue);
      expect(controller.decodedBytes, 24 * _mib);
      expect(controller.effectBytes, 8 * _mib);
      expect(controller.hiddenAfter, const Duration(seconds: 30));
      expect(controller.hiddenKeepBytes, 8 * _mib);
    });

    test('hysteresis prevents flapping inside dead bands and enforces hold + consecutive recovery samples', () {
      final controller = MemoryPolicyController(forcedLowMemory: false, now: clock);
      addTearDown(controller.dispose);

      // Enter saving.
      controller.recordSample(_sample(900));
      advance(const Duration(seconds: 15));
      expect(controller.recordSample(_sample(900)), isTrue);
      expect(controller.tier, MemoryTier.saving);

      // Samples in hysteresis dead band [1024, 1536) never recover.
      for (var i = 0; i < 6; i++) {
        advance(const Duration(seconds: 15));
        expect(controller.recordSample(_sample(1400)), isFalse);
        expect(controller.tier, MemoryTier.saving);
      }

      // Three fast healthy samples before minHoldAfterTighten are still blocked if freshly tightened.
      final fresh = MemoryPolicyController(forcedLowMemory: false, now: clock);
      addTearDown(fresh.dispose);
      fresh.recordSample(_sample(900));
      fresh.recordSample(_sample(900));
      expect(fresh.tier, MemoryTier.saving);
      for (var i = 0; i < 3; i++) {
        advance(const Duration(seconds: 10));
        expect(fresh.recordSample(_sample(2048)), isFalse);
      }
      expect(fresh.tier, MemoryTier.saving, reason: 'only 30s elapsed, below 45s hold');
      advance(const Duration(seconds: 15));
      expect(fresh.recordSample(_sample(2048)), isTrue);
      expect(fresh.tier, MemoryTier.normal);

      // Recovery streak resets if a reading drops back into the dead band.
      advance(const Duration(seconds: 15));
      expect(controller.recordSample(_sample(2048)), isFalse);
      advance(const Duration(seconds: 15));
      expect(controller.recordSample(_sample(2048)), isFalse);
      advance(const Duration(seconds: 15));
      expect(controller.recordSample(_sample(1500)), isFalse, reason: 'below exitSavingBytes resets streak');
      advance(const Duration(seconds: 15));
      expect(controller.recordSample(_sample(2048)), isFalse);
      advance(const Duration(seconds: 15));
      expect(controller.recordSample(_sample(2048)), isFalse);
      advance(const Duration(seconds: 15));
      expect(controller.recordSample(_sample(2048)), isTrue);
      expect(controller.tier, MemoryTier.normal);
      expect(controller.constrained.value, isFalse);
    });

    test('recovers conservatively one tier at a time from critical to saving to normal', () {
      final controller = MemoryPolicyController(forcedLowMemory: false, now: clock);
      addTearDown(controller.dispose);

      expect(controller.recordSample(_sample(400)), isTrue);
      expect(controller.tier, MemoryTier.critical);

      // Inside critical dead band [512, 768) does not recover.
      for (var i = 0; i < 4; i++) {
        advance(const Duration(seconds: 15));
        expect(controller.recordSample(_sample(700)), isFalse);
      }
      expect(controller.tier, MemoryTier.critical);

      // Even with 4 GiB available, first step goes only to saving (not straight to normal).
      advance(const Duration(seconds: 15));
      expect(controller.recordSample(_sample(4096)), isFalse);
      advance(const Duration(seconds: 15));
      expect(controller.recordSample(_sample(4096)), isFalse);
      advance(const Duration(seconds: 15));
      expect(controller.recordSample(_sample(4096)), isTrue);
      expect(controller.tier, MemoryTier.saving);
      expect(controller.constrained.value, isTrue);

      // Second step requires another hold + 3 consecutive samples >= 1536 MiB.
      advance(const Duration(seconds: 15));
      expect(controller.recordSample(_sample(4096)), isFalse);
      advance(const Duration(seconds: 15));
      expect(controller.recordSample(_sample(4096)), isFalse);
      advance(const Duration(seconds: 15));
      expect(controller.recordSample(_sample(4096)), isTrue);
      expect(controller.tier, MemoryTier.normal);
      expect(controller.constrained.value, isFalse);
    });

    test('OS memory pressure tightens immediately, enforces cooldown, and recovers conservatively', () {
      final controller = MemoryPolicyController(forcedLowMemory: false, now: clock);
      addTearDown(controller.dispose);

      expect(controller.recordPressure(), isTrue);
      expect(controller.tier, MemoryTier.critical);
      expect(controller.constrained.value, isTrue);

      // Healthy samples during 2-minute pressure hold cannot recover yet.
      for (var i = 0; i < 7; i++) {
        advance(const Duration(seconds: 15));
        expect(controller.recordSample(_sample(4096)), isFalse);
      }
      expect(controller.tier, MemoryTier.critical);

      // Repeat pressure resets cooldown.
      expect(controller.recordPressure(), isFalse, reason: 'already critical');
      advance(const Duration(seconds: 90));
      expect(controller.maybeRecoverWithoutSamples(), isFalse);
      expect(controller.nextFallbackRecoveryDelay(), const Duration(seconds: 30));

      // After full 2-minute hold, fallback steps critical -> saving.
      advance(const Duration(seconds: 30));
      expect(controller.nextFallbackRecoveryDelay(), Duration.zero);
      expect(controller.maybeRecoverWithoutSamples(), isTrue);
      expect(controller.tier, MemoryTier.saving);
      expect(controller.constrained.value, isTrue);

      // Next fallback step waits fallbackRecoverStep (3 minutes) before saving -> normal.
      expect(controller.nextFallbackRecoveryDelay(), const Duration(minutes: 3));
      advance(const Duration(minutes: 2, seconds: 59));
      expect(controller.maybeRecoverWithoutSamples(), isFalse);
      advance(const Duration(seconds: 1));
      expect(controller.maybeRecoverWithoutSamples(), isTrue);
      expect(controller.tier, MemoryTier.normal);
      expect(controller.constrained.value, isFalse);
      expect(controller.nextFallbackRecoveryDelay(), isNull);
    });

    test('UPLINK_LOW_MEMORY acts as a ceiling: tightens to critical and recovers only to saving', () {
      final controller = MemoryPolicyController(forcedLowMemory: true, now: clock);
      addTearDown(controller.dispose);

      expect(controller.tier, MemoryTier.saving);
      expect(controller.ceiling, MemoryTier.saving);
      expect(controller.constrained.value, isTrue);
      expect(controller.decodedBytes, 48 * _mib);
      expect(controller.effectBytes, 16 * _mib);
      expect(controller.hiddenAfter, const Duration(minutes: 1));
      expect(controller.nextFallbackRecoveryDelay(), isNull);

      // Can tighten further to critical on pressure or very low RAM.
      expect(controller.recordPressure(), isTrue);
      expect(controller.tier, MemoryTier.critical);
      expect(controller.decodedBytes, 24 * _mib);
      expect(controller.constrained.value, isTrue);

      // Recovers back to saving, never to normal.
      advance(const Duration(minutes: 2));
      expect(controller.maybeRecoverWithoutSamples(), isTrue);
      expect(controller.tier, MemoryTier.saving);
      expect(controller.constrained.value, isTrue);
      expect(controller.nextFallbackRecoveryDelay(), isNull);

      // Abundant RAM samples still never relax above saving.
      for (var i = 0; i < 6; i++) {
        advance(const Duration(seconds: 30));
        expect(controller.recordSample(_sample(16384)), isFalse);
      }
      expect(controller.tier, MemoryTier.saving);
      expect(controller.constrained.value, isTrue);
    });
  });

  group('MemoryPolicy.constrained listenable', () {
    tearDown(MemoryPolicy.resetForTest);

    test('keeps a stable ValueListenable instance and notifies only on boolean transitions', () {
      var now = DateTime.utc(2026, 12, 23, 12, 0, 0);
      MemoryPolicy.resetForTest(forcedLowMemory: false, now: () => now);

      final listenable = MemoryPolicy.constrained;
      final events = <bool>[];
      void onChange() => events.add(listenable.value);
      listenable.addListener(onChange);
      addTearDown(() => listenable.removeListener(onChange));

      expect(listenable.value, isFalse);

      // Enter saving: false -> true.
      MemoryPolicy.recordSample(_sample(900));
      now = now.add(const Duration(seconds: 15));
      MemoryPolicy.recordSample(_sample(900));
      expect(events, [true]);

      // Tighten saving -> critical: stays true, no redundant notification.
      MemoryPolicy.recordPressure();
      expect(MemoryPolicy.tier, MemoryTier.critical);
      expect(events, [true]);

      // Recover critical -> saving: stays true, no redundant notification.
      now = now.add(const Duration(minutes: 2));
      expect(MemoryPolicy.maybeRecoverWithoutSamples(), isTrue);
      expect(MemoryPolicy.tier, MemoryTier.saving);
      expect(events, [true]);

      // Recover saving -> normal: true -> false.
      now = now.add(const Duration(minutes: 3));
      expect(MemoryPolicy.maybeRecoverWithoutSamples(), isTrue);
      expect(MemoryPolicy.tier, MemoryTier.normal);
      expect(events, [true, false]);

      // Resetting in place preserves the exact listenable object and notifies listeners.
      MemoryPolicy.resetForTest(forcedLowMemory: true, now: () => now);
      expect(identical(MemoryPolicy.constrained, listenable), isTrue);
      expect(events, [true, false, true]);
    });
  });
}
