import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/command_search.dart';

/// Run with flutter test --no-pub tool/perf/command_search_bench.dart.
/// Times only the warm rank and match operations on synthetic input.
/// The first 24 runs warm up the VM. Rotate the order across 101 samples.
/// The assertions check result equivalence independently of host speed.
void main() {
  test('compare dense result ranking and indexed candidate filtering', () {
    final random = Random(13);
    for (final size in [1000, 10000]) {
      final input = List<int>.generate(size, (i) => i)..shuffle(random);
      int compare(int a, int b) => b.compareTo(a);
      List<int> sort() => (input.toList()..sort(compare)).take(60).toList();
      List<int> bounded() {
        final top = BestMatches<int>(60, compare);
        for (final item in input) {
          top.add(item);
        }
        return top.items;
      }

      const sender = FilterValue(Facet.from, 'p0', 'Sender 0');
      final index = FacetIndex<int>();
      for (final id in input) {
        index.add(id, [
          FilterValue(Facet.from, 'p${id % 20}', 'Sender ${id % 20}'),
          if (id % 3 == 0) withFile,
          if (id % 2 == 0) unreadValue,
        ]);
      }
      List<int> indexed() => index.matching([sender, withFile]).toList();
      List<int> scanned() => input.where((i) => index.values(i).contains(sender) && index.values(i).contains(withFile)).toList();
      expect(bounded(), sort());
      expect(indexed(), scanned());
      final blocks = [sort, bounded, scanned, indexed];
      final times = List.generate(4, (_) => <int>[]);
      var checksum = 0;
      for (var iteration = 0; iteration < 125; iteration++) {
        for (var n = 0; n < 4; n++) {
          final slot = (n + iteration) % 4;
          final sw = Stopwatch()..start();
          final hits = blocks[slot]();
          sw.stop();
          checksum += hits.first;
          if (iteration >= 24) times[slot].add(sw.elapsedMicroseconds);
        }
      }
      expect(checksum, greaterThan(0));
      for (final row in times) {
        row.sort();
      }
      // ignore: avoid_print
      print(
        'size=$size median µs [sort, bounded, scan, indexed] ${times.map((v) => v[50]).toList()}, p95 ${times.map((v) => v[95]).toList()}',
      );
    }
  });
}
