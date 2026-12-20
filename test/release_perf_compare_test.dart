import 'package:flutter_test/flutter_test.dart';

import '../tool/perf/compare.dart';
import '../tool/perf/suite_times.dart' show changes;

void main() {
  test('duration trends only compare successful cases from the same file', () {
    Map<String, dynamic> suite(int slow, String state) => {
      'files': [
        for (final file in ['a', 'b'])
          {
            'path': file,
            'tests': [
              ['search', file == 'a' ? 'p' : state, slow],
              ['tiny', 'p', slow ~/ 10],
            ],
          },
      ],
    };
    final trend = changes(suite(2000, 's'), suite(1000, 'p'));
    expect(trend, contains('3 passing cases compared'));
    expect(trend, contains('1 crossed both'));
    expect(trend, contains('a · search'));
    expect(trend, isNot(contains('b · search')));
    expect(changes(suite(1000, 'p'), null), contains('4 have no passing baseline'));
  });

  Map<String, dynamic> report({int us = 10000, int? tail, String runner = 'linux', String name = 'chat'}) => {
    'schema': 1,
    'runner': runner,
    'version': '1',
    'samplesUs': {
      name: [for (var i = 0; i < 15; i++) i < 2 ? (tail ?? us) : us],
    },
  };

  test('benchmarks use sorted medians and nearest-rank p90, with absolute noise floors', () {
    final first = report();
    expect(compare(first, null).markdown, contains('First measurement'));
    expect(timings(report(tail: 16000))['chat'], (median: 10000, p90: 16000));
    expect(compare(report(us: 12000), first).failed, isFalse);
    expect(compare(report(us: 12001), first).failed, isTrue);
    expect(compare(report(tail: 14001), first).failed, isTrue);
    expect(compare(report(us: 1400), report(us: 500)).failed, isFalse);
  });

  test('a single noisy block stays visible and repeated slowdowns fail', () {
    final same = report(), slow = report(us: 12001), tail = report(tail: 14001);
    final baseline = [same, same, same];
    final burst = compareBlocks([same, slow, same], baseline);
    expect(burst.failed, isFalse);
    expect(burst.markdown, contains('Block 2 · chat'));
    expect(compareBlocks([slow, slow, same], baseline).failed, isTrue);
    expect(compareBlocks([tail, same, tail], baseline).failed, isTrue);
    expect(compareBlocks(baseline, [slow, same, same]).failed, isFalse);
    expect(compareBlocks([slow, slow, slow], [same, slow, same]).failed, isTrue);
    expect(compareBlocks(List.filled(3, report(name: 'other')), baseline).failed, isTrue);
  });

  test('slowdowns compare the same fixture orders, with separate median and p90 counts', () {
    final low = report(us: 10000), mid = report(us: 13000), high = report(us: 16000);
    // Only pair two regressed, though the separate middle estimates are 10 and 13.
    final one = compareBlocks([low, mid, high], [low, low, high]);
    expect(one.failed, isFalse);
    expect(one.markdown, contains('median 1/3, p90 0/3'));
    // Both middle estimates are 13, but the first two matched runs regressed.
    final two = compareBlocks([mid, high, low], [low, mid, high]);
    expect(two.failed, isTrue);
    expect(two.markdown, contains('slower (median 2/3, p90 0/3)'));
    final split = compareBlocks([mid, report(tail: 15000), low], [low, low, low]);
    expect(split.failed, isFalse);
    expect(split.markdown, contains('median 1/3, p90 1/3'));
  });

  test('the three-block table reports the 23rd and 41st of all 45 mounts', () {
    final blocks = [
      for (var block = 0; block < 3; block++)
        {
          ...report(),
          'samplesUs': {
            'chat': [for (var i = 15; i > 0; i--) block * 15 + i],
          },
        },
    ];
    expect(blockTimings(blocks)['chat'], (median: 23, p90: 41));
  });

  test('every block must be complete, comparable and from one version', () {
    final a = report();
    expect(() => blockTimings([a, a]), throwsFormatException);
    expect(() => blockTimings([a, report(name: 'new'), a]), throwsFormatException);
    expect(() => blockTimings([a, a, report(runner: 'other')]), throwsFormatException);
    expect(
      () => blockTimings([
        a,
        a,
        {...a, 'version': '2'},
      ]),
      throwsFormatException,
    );
    expect(() => blockTimings([report(us: 0), a, a]), throwsFormatException);
    expect(() => compareBlocks([a, a, a], List.filled(3, report(runner: 'other'))), throwsArgumentError);
  });

  test('a missing, empty, incompatible or partial series cannot pass as an improvement', () {
    expect(compare(report(name: 'files'), report()).failed, isTrue);
    expect(() => compare(report(runner: 'mac'), report()), throwsArgumentError);
    expect(() => timings(report(us: 0)), throwsFormatException);
    expect(() => timings({...report(), 'samplesUs': {}}), throwsFormatException);
    expect(
      () => timings({
        ...report(),
        'samplesUs': {
          'chat': [1, 2, 3],
        },
      }),
      throwsFormatException,
    );
  });
}
