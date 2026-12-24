// Sorting messages by time in Rust (lib/compute/native_compute.dart) gives the same order as Dart, ties included. Short
// lists are left to Dart.

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';

void main() {
  test('chronology leaves small inputs to Dart', () {
    expect(nativeChronology([1, 0], (v) => v), isNull);
  });
  test('linked and imported rows keep identity and order across ties and signed timestamps', () {
    final rng = Random(13);
    for (final n in [128, 257, 10000]) {
      final rows = List.generate(n, (i) => (i: i, at: (rng.nextInt(11) - 5) * 1000000000000 + i % 2));
      final expected = rows.toList()..sort((x, y) => x.at == y.at ? x.i.compareTo(y.i) : x.at.compareTo(y.at));
      final actual = nativeChronology(rows, (row) => row.at)!;
      expect(actual, expected);
      expect(rows.indexed.every((entry) => entry.$1 == entry.$2.i), isTrue);
    }
    final objects = List.generate(512, (_) => Object());
    final sameTime = nativeChronology(objects, (_) => 0)!;
    for (var i = 0; i < objects.length; i++) {
      expect(identical(objects[i], sameTime[i]), isTrue);
    }
  }, skip: !useNativeCompute);
}
