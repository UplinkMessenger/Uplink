// Times putting messages in order of date, in Rust and in the Dart it replaced, for chats and for network inboxes.
// Run with flutter test --no-pub --reporter expanded tool/perf/chronology_bench.dart on a Mac or Windows.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/inbox/inbox_models.dart';
import 'package:ghost_messaging/standalone/chat_row.dart';

void _compare<T>(List<T> input, int Function(T) time, Object Function(T) key) {
  List<T> previous(List<T> rows) {
    final order = {for (var i = 0; i < rows.length; i++) key(rows[i]): i};
    rows.sort((a, b) {
      final c = time(a).compareTo(time(b));
      return c != 0 ? c : order[key(a)]!.compareTo(order[key(b)]!);
    });
    return rows;
  }

  final expected = previous(input.toList());
  final before = <int>[], after = <int>[];
  for (var i = 0; i < 26; i++) {
    for (final old in [i.isEven, i.isOdd]) {
      final rows = input.toList();
      final clock = Stopwatch()..start();
      final sorted = old ? previous(rows) : nativeChronology(rows, time)!;
      if (i >= 5) (old ? before : after).add(clock.elapsedMicroseconds);
      expect(listEquals(sorted, expected), isTrue);
    }
  }
  before.sort();
  after.sort();
  debugPrint('$T, ${input.length} rows, median us ${before[10]} -> ${after[10]}');
}

void main() {
  test('stable timestamp ordering including extraction and result materialization', () {
    for (final n in [128, 2000, 20000]) {
      // Two time-ordered sources with overlapping dates and repeated timestamps.
      int at(int i) => 1700000000000 + (i % (n ~/ 2)) ~/ 2;
      _compare(List.generate(n, (i) => ChatRow(id: i, at: at(i), out: false, state: 'received', body: 'line $i')), (row) => row.at, (row) => row);
      _compare(List.generate(n, (i) => InboxMessage(id: 'message-$i', date: DateTime.fromMillisecondsSinceEpoch(at(i)), mine: false, text: 'line $i')),
          (row) => row.date.microsecondsSinceEpoch, (row) => row.id);
    }
  }, skip: !useNativeCompute);
}
