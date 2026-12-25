// Cutting a week of messages into pieces for the summary (lib/tldr/tldr_week.dart). Rust has to cut in exactly the same
// places as Dart, or summaries already made would not be found again.

import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/tldr/dashboard.dart';

void main() {
  final date = DateTime.utc(2026, 12);
  TldrLine row(String text, int i) => (
    mine: i % 4 == 1,
    who: ['   ', 'Me', 'You', ' 😀\t Jo  ', '👋' * 100][i % 5],
    text: text, at: date.add(Duration(seconds: i)),
  );
  void check(List<TldrLine> input) {
    final expected = WeekBatch.splitDart(input);
    final got = WeekBatch.splitNative(input)!;
    expect(got.length, expected.length);
    for (final (i, actual) in got.indexed) {
      final old = expected[i];
      expect((actual.first, actual.last, actual.input), (old.first, old.last, old.input));
      expect(actual.lines, old.lines);
      expect(utf8.encode(actual.input).length, lessThanOrEqualTo(1400));
    }
  }

  test('labels, empty messages, cut positions and whitespace match the prompt cache', () {
    check([for (var i = 0; i < 85; i++) row('', i)]);
    check([for (final n in [1, 1019, 1394, 1395, 1396, 1400, 65000]) row('x' * n + '🎶\n漢字', n)]);
    final random = Random(59);
    final parts = ['@you ', 'a', ' ', '🇨🇦', '🐈', '字', '\r\n', '\u00a0', '\t', '\u2007', '\ufeff', '\u2028', '\u200b', '\u3000'];
    check([for (var i = 0; i < 260; i++) row(List.generate(random.nextInt(1150), (_) => parts[random.nextInt(parts.length)]).join(), i)]);
  }, skip: !useNativeCompute);

  test('Dart handles unpaired surrogates and unusual trim boundaries', () {
    final rows = [for (var i = 0; i < 21; i++) row(i.isEven ? '\ud800' : '\u0085a', i)];
    expect(WeekBatch.splitNative(rows), isNull);
    expect(WeekBatch.split(rows).map((b) => b.input), WeekBatch.splitDart(rows).map((b) => b.input));
  });
}
