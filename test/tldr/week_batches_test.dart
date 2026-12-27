// A week of messages cut into requests of the model (WeekBatch.split).

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/tldr/dashboard.dart';

void main() {
  final date = DateTime.utc(2026, 12);
  TldrLine row(String text, int i) => (
    mine: i % 4 == 1,
    who: ['   ', 'Me', 'You', ' 😀\t Jo  ', '👋' * 100][i % 5],
    text: text, at: date.add(Duration(seconds: i)),
  );
  test('split requests keep original source offsets and isolate a final file label', () {
    final long = '🎨   a\n' * 850;
    final batches = WeekBatch.split([row(long, 0), row('Picture', 1)]);
    expect(batches.length, greaterThan(2));
    expect(batches.take(batches.length - 1).map((b) => b.lines.single.text).join(), long);
    expect(batches.last.lines.single.text, 'Picture');
    expect(batches.last.worthSummarizing, isFalse);
    expect(batches.last.first, 1);
    expect(batches.last.last, 1);
  });
  test('a week is cut where it always was, or the summaries already made would not be found', () {
    final random = Random(59), all = StringBuffer();
    final parts = ['@you ', 'a', ' ', '🇨🇦', '🐈', '字', '\r\n', '\u00a0', '\t', '\u2007', '\ufeff', '\u2028', '\u200b', '\u3000'];
    for (final week in [
      [for (var i = 0; i < 85; i++) row('', i)],
      [for (final n in [1, 1019, 1394, 1395, 1396, 1400, 65000]) row('x' * n + '🎶\n漢字', n)],
      [for (var i = 0; i < 260; i++) row(List.generate(random.nextInt(1150), (_) => parts[random.nextInt(parts.length)]).join(), i)],
      [for (var i = 0; i < 21; i++) row(i.isEven ? 'half 🎶' : '\u0085a', i)],
    ]) {
      final batches = WeekBatch.split(week);
      expect(batches.expand((b) => b.lines).map((l) => l.text).join(), week.map((l) => l.text).join());
      for (final b in batches) {
        expect(utf8.encode(b.input).length, lessThanOrEqualTo(WeekBatch.maxBytes));
        all.writeln('${b.first} ${b.last} ${jsonEncode(b.input)}');
      }
    }
    expect(sha256.convert(utf8.encode('$all')).toString(), 'dab3204bf7a6b130590be33717ca8a79a473f5753e95a23b67b46e1e375cf685');
  });
}
