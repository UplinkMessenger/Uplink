// Picture caches that shrink when memory runs low and grow back slowly (lib/perf/pictures_away.dart). Linux is asked how
// much is free on a timer; other systems tell the app themselves.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/kit/picture_decode.dart' show clearPictureBytes, pictureBytes;
import 'package:ghost_messaging/perf/memory_policy.dart';
import 'package:ghost_messaging/perf/pictures_away.dart';
import 'package:ghost_messaging/ui/look/fx_cache.dart';
import 'package:ghost_messaging/ui/look/name_raster_cache.dart';

const _mib = 1 << 20;

MemorySample _sample(int availableMib, {int totalMib = 8192}) =>
    MemorySample(availableBytes: availableMib * _mib, totalBytes: totalMib * _mib);

void _lifecycle(WidgetTester tester, List<AppLifecycleState> states) {
  for (final state in states) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

/// Paints [count] distinct 1024×1024 cached entries (~4 MiB each) into [FxCache].
void _fillFxCache(int count, {int side = 1024}) {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final size = Size(side.toDouble(), side.toDouble());
  for (var i = 0; i < count; i++) {
    FxCache.paint(
      canvas,
      size,
      look: 'adaptive-look-$i',
      tick: 1,
      dpr: 1,
      bleed: EdgeInsets.zero,
      draw: (c, s) => c.drawRect(Offset.zero & s, Paint()..color = const Color(0xFF336699)),
    );
  }
  recorder.endRecording().dispose();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    PicturesAway.stop();
    FxCache.clear();
    clearPictureBytes();
    NameRasterCache.masks.clear();
    NameRasterCache.litNames.clear();
    PaintingBinding.instance.imageCache
      ..clear()
      ..maximumSizeBytes = 100 * _mib;
  });

  for (final trigger in ['hidden', 'OS pressure', 'critical sample']) {
    testWidgets('releases photo bytes and name rasters on $trigger without invalidating live images', (tester) async {
      MemoryPolicy.resetForTest(forcedLowMemory: false);
      PicturesAway.startForTest();
      const photo = 'AQID';
      final bytes = pictureBytes(photo)!;
      final caches = [NameRasterCache.masks, NameRasterCache.litNames];
      final names = [
        for (final cache in caches)
          cache.of(
            text: 'Alice',
            style: const TextStyle(fontSize: 14),
            maxLines: 1,
            maxWidth: 100,
            dpr: 1,
            scaler: TextScaler.noScaling,
            lit: cache == NameRasterCache.litNames ? const Color(0xff1188ff) : null,
          ),
      ];
      expect(caches.map((cache) => cache.count), [1, 1]);
      if (trigger == 'hidden') {
        _lifecycle(tester, [AppLifecycleState.inactive, AppLifecycleState.hidden]);
        await tester.pump(PicturesAway.after - const Duration(seconds: 1));
        expect(pictureBytes(photo), same(bytes));
        expect(caches.map((cache) => cache.count), [1, 1]);
        await tester.pump(const Duration(seconds: 1));
        _lifecycle(tester, [AppLifecycleState.inactive, AppLifecycleState.resumed]);
      } else if (trigger == 'OS pressure') {
        tester.binding.handleMemoryPressure();
      } else {
        MemoryPolicy.recordSample(_sample(400));
      }
      expect(pictureBytes(photo), isNot(same(bytes)));
      expect(caches.map((cache) => cache.count), [0, 0]);
      for (final name in names) {
        expect(name.image.width, greaterThan(0));
      }
    });
  }

  testWidgets('effect cache accounts for eviction, oversized bypass and a partial trim', (tester) async {
    const cost = 16 * 16 * 4;
    _fillFxCache(50, side: 16);
    expect(FxCache.held, 48);
    expect(FxCache.bytes, 48 * cost);
    _fillFxCache(1, side: 4097);
    expect(FxCache.bytes, 48 * cost, reason: 'an oversized picture is painted directly');
    FxCache.trim(2 * cost);
    expect(FxCache.held, 2);
    expect(FxCache.bytes, 2 * cost);
  });

  group('PicturesAway adaptive Linux sampling', () {
    testWidgets('samples asynchronously while visible, tightens caches, and recovers conservatively', (tester) async {
      MemoryPolicy.resetForTest(forcedLowMemory: false);
      var availableMib = 4096;
      var reads = 0;

      PicturesAway.startForTest(
        sampleReader: () async {
          reads++;
          return _sample(availableMib);
        },
      );

      // Initial immediate sample runs asynchronously.
      await tester.pump();
      expect(reads, 1);
      expect(MemoryPolicy.tier, MemoryTier.normal);
      expect(MemoryPolicy.constrained.value, isFalse);
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 100 * _mib);

      // Populate FxCache with 6 entries (~24 MiB, under 32 MiB normal limit).
      _fillFxCache(6);
      expect(FxCache.held, 6);
      expect(FxCache.bytes, 24 * _mib);

      // Drop available RAM to 900 MiB: first sample debounced, second sample enters saving.
      availableMib = 900;
      await tester.pump(const Duration(seconds: 15));
      expect(reads, 2);
      expect(MemoryPolicy.tier, MemoryTier.normal);

      await tester.pump(const Duration(seconds: 15));
      expect(reads, 3);
      expect(MemoryPolicy.tier, MemoryTier.saving);
      expect(MemoryPolicy.constrained.value, isTrue);
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 48 * _mib);
      expect(PicturesAway.after, const Duration(minutes: 1));
      expect(FxCache.maxBytes, 16 * _mib);
      expect(FxCache.bytes, 16 * _mib, reason: 'FxCache trims oldest entries on saving');
      expect(FxCache.held, 4);

      // Drop to critically low RAM (400 MiB): tightens immediately to critical and clears FxCache.
      availableMib = 400;
      await tester.pump(const Duration(seconds: 15));
      expect(MemoryPolicy.tier, MemoryTier.critical);
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 24 * _mib);
      expect(FxCache.held, 0);

      // Restore abundant RAM: recovers conservatively critical -> saving (45s / 3 samples),
      // then saving -> normal (another 45s / 3 samples).
      availableMib = 4096;
      await tester.pump(const Duration(seconds: 30));
      expect(MemoryPolicy.tier, MemoryTier.critical);

      await tester.pump(const Duration(seconds: 15));
      expect(MemoryPolicy.tier, MemoryTier.saving);
      expect(MemoryPolicy.constrained.value, isTrue);
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 48 * _mib);

      await tester.pump(const Duration(seconds: 45));
      expect(MemoryPolicy.tier, MemoryTier.normal);
      expect(MemoryPolicy.constrained.value, isFalse);
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 100 * _mib);

      PicturesAway.stop();
    });

    testWidgets('a blocked Linux sampler recovers gradually after the pressure cooldown', (tester) async {
      MemoryPolicy.resetForTest(forcedLowMemory: false);
      PicturesAway.startForTest(sampleReader: () async => null);
      await tester.pump();
      tester.binding.handleMemoryPressure();
      await tester.pump(const Duration(seconds: 105));
      expect(MemoryPolicy.tier, MemoryTier.critical);
      await tester.pump(const Duration(seconds: 15));
      expect(MemoryPolicy.tier, MemoryTier.saving);
      await tester.pump(const Duration(minutes: 3));
      expect(MemoryPolicy.tier, MemoryTier.normal);
      PicturesAway.stop();
    });

    testWidgets('stops sampling while hidden, debounces rapid focus flaps, and resumes cleanly', (tester) async {
      MemoryPolicy.resetForTest(forcedLowMemory: false);
      var reads = 0;

      PicturesAway.startForTest(
        sampleReader: () async {
          reads++;
          return _sample(4096);
        },
      );
      await tester.pump();
      expect(reads, 1);

      // Hide app: no periodic sampling while hidden.
      _lifecycle(tester, [AppLifecycleState.inactive, AppLifecycleState.hidden]);
      await tester.pump(const Duration(minutes: 10));
      expect(reads, 1);

      // Resume after a long time away: triggers a fresh sample immediately.
      _lifecycle(tester, [AppLifecycleState.inactive, AppLifecycleState.resumed]);
      await tester.pump();
      expect(reads, 2);

      // Rapid hide/resume flap within minSampleGap (2s) is debounced.
      await tester.pump(const Duration(milliseconds: 500));
      _lifecycle(tester, [AppLifecycleState.inactive, AppLifecycleState.hidden]);
      _lifecycle(tester, [AppLifecycleState.inactive, AppLifecycleState.resumed]);
      await tester.pump();
      expect(reads, 2, reason: 'rapid visibility flap does not trigger extra immediate sample');

      // Periodic tick still fires at sampleInterval.
      await tester.pump(const Duration(seconds: 15));
      expect(reads, 3);

      PicturesAway.stop();
    });

    testWidgets('discards stale in-flight sample results after stop or hide and prevents overlapping reads', (tester) async {
      MemoryPolicy.resetForTest(forcedLowMemory: false);
      final completers = <Completer<MemorySample?>>[];

      PicturesAway.startForTest(
        sampleReader: () {
          final c = Completer<MemorySample?>();
          completers.add(c);
          return c.future;
        },
      );
      await tester.pump();
      expect(completers, hasLength(1));

      // While first read is still pending, periodic ticks do not pile up overlapping reads.
      await tester.pump(const Duration(seconds: 30));
      expect(completers, hasLength(1));

      // Hide app while read #1 is still pending, then resolve read #1 with critical RAM.
      _lifecycle(tester, [AppLifecycleState.inactive, AppLifecycleState.hidden]);
      completers[0].complete(_sample(128));
      await tester.pump();
      expect(MemoryPolicy.tier, MemoryTier.normal, reason: 'stale result arriving while hidden is ignored');

      // Resume after minSampleGap starts a fresh read #2.
      await tester.pump(const Duration(seconds: 3));
      _lifecycle(tester, [AppLifecycleState.inactive, AppLifecycleState.resumed]);
      await tester.pump();
      expect(completers, hasLength(2));

      // Stop PicturesAway before read #2 resolves, then resolve with critical RAM.
      PicturesAway.stop();
      const resetTier = MemoryPolicy.lowMemory ? MemoryTier.saving : MemoryTier.normal;
      completers[1].complete(_sample(128));
      await tester.pump();
      expect(MemoryPolicy.tier, resetTier, reason: 'stale result arriving after stop is ignored');
      expect(MemoryPolicy.constrained.value, MemoryPolicy.lowMemory);
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 100 * _mib);
    });
  });

  group('PicturesAway OS memory pressure and fallback recovery', () {
    testWidgets('releases caches immediately on OS pressure and recovers conservatively while visible', (tester) async {
      MemoryPolicy.resetForTest(forcedLowMemory: false);
      PicturesAway.startForTest(enableFallbackRecovery: true);

      _fillFxCache(4);
      expect(FxCache.held, 4);

      tester.binding.handleMemoryPressure();
      expect(FxCache.held, 0);
      expect(MemoryPolicy.tier, MemoryTier.critical);
      expect(MemoryPolicy.constrained.value, isTrue);
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 24 * _mib);

      // Remains critical for 2 minutes; repeat pressure restarts the cooldown.
      await tester.pump(const Duration(minutes: 1, seconds: 30));
      expect(MemoryPolicy.tier, MemoryTier.critical);
      tester.binding.handleMemoryPressure();

      await tester.pump(const Duration(minutes: 1, seconds: 59));
      expect(MemoryPolicy.tier, MemoryTier.critical);
      await tester.pump(const Duration(seconds: 1));
      expect(MemoryPolicy.tier, MemoryTier.saving);
      expect(MemoryPolicy.constrained.value, isTrue);
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 48 * _mib);

      // Second step waits 3 minutes before relaxing to normal.
      await tester.pump(const Duration(minutes: 2, seconds: 59));
      expect(MemoryPolicy.tier, MemoryTier.saving);
      await tester.pump(const Duration(seconds: 1));
      expect(MemoryPolicy.tier, MemoryTier.normal);
      expect(MemoryPolicy.constrained.value, isFalse);
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 100 * _mib);

      PicturesAway.stop();
    });

    testWidgets('pauses fallback recovery while hidden and resumes once visible', (tester) async {
      MemoryPolicy.resetForTest(forcedLowMemory: false);
      PicturesAway.startForTest(enableFallbackRecovery: true);

      _lifecycle(tester, [AppLifecycleState.inactive, AppLifecycleState.hidden]);
      tester.binding.handleMemoryPressure();
      expect(MemoryPolicy.tier, MemoryTier.critical);

      // Even after 10 minutes hidden, no recovery timer fires in background.
      await tester.pump(const Duration(minutes: 10));
      expect(MemoryPolicy.tier, MemoryTier.critical);

      // Resuming steps critical -> saving, then waits 3 minutes visible before normal.
      _lifecycle(tester, [AppLifecycleState.inactive, AppLifecycleState.resumed]);
      await tester.pump(Duration.zero);
      expect(MemoryPolicy.tier, MemoryTier.saving);
      expect(MemoryPolicy.constrained.value, isTrue);

      await tester.pump(const Duration(minutes: 3));
      expect(MemoryPolicy.tier, MemoryTier.normal);
      expect(MemoryPolicy.constrained.value, isFalse);

      PicturesAway.stop();
    });

    testWidgets('no observer or timer leaks after stop', (tester) async {
      MemoryPolicy.resetForTest(forcedLowMemory: false);
      PicturesAway.startForTest(enableFallbackRecovery: true);
      tester.binding.handleMemoryPressure();
      expect(MemoryPolicy.tier, MemoryTier.critical);

      PicturesAway.stop();
      const resetTier = MemoryPolicy.lowMemory ? MemoryTier.saving : MemoryTier.normal;
      expect(PicturesAway.started, isFalse);
      expect(MemoryPolicy.tier, resetTier);
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 100 * _mib);

      _fillFxCache(2);
      tester.binding.handleMemoryPressure();
      expect(MemoryPolicy.tier, resetTier, reason: 'stopped observer does not react to pressure');
      expect(FxCache.held, 2, reason: 'stopped observer does not clear FxCache');

      _lifecycle(tester, [AppLifecycleState.inactive, AppLifecycleState.hidden]);
      await tester.pump(const Duration(minutes: 10));
      expect(FxCache.held, 2, reason: 'stopped observer does not arm hidden trim timer');
      _lifecycle(tester, [AppLifecycleState.inactive, AppLifecycleState.resumed]);
      await tester.pump();
    });
  });

  group('External cache limits and UPLINK_LOW_MEMORY ceiling', () {
    testWidgets('respects tighter external image cache limit set before start', (tester) async {
      MemoryPolicy.resetForTest(forcedLowMemory: false);
      PaintingBinding.instance.imageCache.maximumSizeBytes = 30 * _mib;

      PicturesAway.startForTest(enableFallbackRecovery: true);
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 30 * _mib);

      // Critical (24 MiB) is tighter than 30 MiB, so it lowers to 24 MiB.
      tester.binding.handleMemoryPressure();
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 24 * _mib);

      // Recovery to saving (48 MiB) and normal (100 MiB) never exceeds external 30 MiB.
      await tester.pump(const Duration(minutes: 2));
      expect(MemoryPolicy.tier, MemoryTier.saving);
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 30 * _mib);

      await tester.pump(const Duration(minutes: 3));
      expect(MemoryPolicy.tier, MemoryTier.normal);
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 30 * _mib);

      PicturesAway.stop();
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 30 * _mib);
    });

    testWidgets('respects tighter external image cache limit set after start', (tester) async {
      MemoryPolicy.resetForTest(forcedLowMemory: false);
      PicturesAway.startForTest(enableFallbackRecovery: true);
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 100 * _mib);

      // External code tightens the cache to 12 MiB (tighter than critical 24 MiB).
      PaintingBinding.instance.imageCache.maximumSizeBytes = 12 * _mib;

      tester.binding.handleMemoryPressure();
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 12 * _mib);

      await tester.pump(const Duration(minutes: 2));
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 12 * _mib);

      await tester.pump(const Duration(minutes: 3));
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 12 * _mib);

      // Hidden trim also respects external limit (never raises above 12 MiB).
      _lifecycle(tester, [AppLifecycleState.inactive, AppLifecycleState.hidden]);
      await tester.pump(const Duration(minutes: 5));
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 12 * _mib);

      _lifecycle(tester, [AppLifecycleState.inactive, AppLifecycleState.resumed]);
      PicturesAway.stop();
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 12 * _mib);
    });

    testWidgets('UPLINK_LOW_MEMORY caps policy at saving across pressure and recovery', (tester) async {
      MemoryPolicy.resetForTest(forcedLowMemory: true);
      PicturesAway.startForTest(enableFallbackRecovery: true);

      expect(MemoryPolicy.tier, MemoryTier.saving);
      expect(MemoryPolicy.constrained.value, isTrue);
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 48 * _mib);

      tester.binding.handleMemoryPressure();
      expect(MemoryPolicy.tier, MemoryTier.critical);
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 24 * _mib);

      await tester.pump(const Duration(minutes: 2));
      expect(MemoryPolicy.tier, MemoryTier.saving);
      expect(MemoryPolicy.constrained.value, isTrue);
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 48 * _mib);

      // Further time never relaxes past saving.
      await tester.pump(const Duration(minutes: 10));
      expect(MemoryPolicy.tier, MemoryTier.saving);
      expect(MemoryPolicy.constrained.value, isTrue);
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 48 * _mib);

      PicturesAway.stop();
    });
  });
}
