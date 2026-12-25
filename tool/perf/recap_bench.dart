// Times splitting a week of messages into batches for the TL;DR summary (lib/tldr/tldr_week.dart), in Rust and in Dart.
// Run with flutter test --no-pub --reporter expanded tool/perf/recap_bench.dart on a Mac or Windows.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/tldr/dashboard.dart';

void main() {
  test('plan a multilingual weekly recap including native copies and construction', () {
    final now = DateTime.utc(2026);
    for (final n in [16, 500, 5000]) {
      final rows = <TldrLine>[
        for (var i = 0; i < n; i++)
          (at: now, mine: i % 4 == 0, who: 'Member ${i % 20}',
           text: i % 71 == 70 ? 'cross a boundary  🎶🌷 漢字 ' * 95 : 'See you tomorrow $i at the community event.\n  Meet by the gate! 🎉')
      ];
      final expected = WeekBatch.splitDart(rows).map((b) => b.input).toList();
      final before = <int>[], after = <int>[];
      for (var i = 0; i < 20; i++) {
        for (final old in [i.isEven, i.isOdd]) {
          final clock = Stopwatch()..start();
          final batches = old ? WeekBatch.splitDart(rows) : WeekBatch.splitNative(rows)!;
          if (i >= 5) (old ? before : after).add(clock.elapsedMicroseconds);
          expect(batches.map((b) => b.input), expected);
        }
      }
      before.sort();
      after.sort();
      debugPrint('Recap $n messages, median us ${before[7]} -> ${after[7]}');
    }
  }, skip: !useNativeCompute);
}
