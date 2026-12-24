// Run on a shipping target with flutter test --no-pub tool/perf/topic_group_bench.dart.
// The two implementations see the same synthetic marks. A cold run clears
// ChatTopics' text caches. A warm run repeats the pass on that same history.
// The reset and implementation controls are test-only. This harness times
// just grouping, excluding model, rendering and mark construction.
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/topics/chat_topics.dart';
import 'package:ghost_messaging/ui/chat/chat_rail.dart' show RailMark;

RailMark _mark(int i) => RailMark(
  id: '$i',
  at: 1770000000000 + 30000 * i,
  who: 'person${i % 3}',
  mine: i % 3 == 0,
  text: i % 6 == 0
      ? 'Can we update the schedule for the next flight to Berlin on Friday $i?'
      : 'Boarding pass for flight $i, seat ${i % 120}. Please meet at the gate before the deadline!',
);

void main() {
  test('cold and warm chat map sections with complete order and group agreement', () {
    expect(useNativeCompute, isTrue, reason: 'Run on macOS, Windows or Android.');
    addTearDown(() {
      ChatTopics.debugDartSections = false;
      ChatTopics.instance.debugReset();
    });

    for (final size in [120, 400, 3000, 10000, 50000]) {
      final marks = [for (var i = size; i > 0; i--) _mark(i)];
      final times = List.generate(4, (_) => <int>[]);
      final before = ChatTopics.debugNativeSections;
      List<(int, int, int, int)>? reference;
      const iterations = 14;
      for (var round = 0; round < iterations; round++) {
        for (final dart in [round.isEven, round.isOdd]) {
          ChatTopics.instance.debugReset();
          ChatTopics.debugDartSections = dart;
          for (final warm in [false, true]) {
            final timer = Stopwatch()..start();
            final sections = ChatTopics.sectionsOf(marks);
            timer.stop();
            final actual = [for (final s in sections) (s.oldest, s.newest, s.count, s.group)];
            reference ??= actual;
            expect(actual, reference);
            if (round >= 3) times[(dart ? 0 : 2) + (warm ? 1 : 0)].add(timer.elapsedMicroseconds);
          }
        }
      }
      expect(ChatTopics.debugNativeSections - before, iterations * 2);
      for (final samples in times) {
        samples.sort();
      }
      // ignore: avoid_print
      print('marks=$size median µs [Dart cold, Dart warm, native cold, native warm] ${times.map((s) => s[s.length ~/ 2]).toList()}');
    }
  });
}
