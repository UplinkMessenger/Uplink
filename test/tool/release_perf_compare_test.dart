// The rule that decides whether a change made the app slower (tool/perf/compare.dart). A slow CI machine must not fail
// a change, and must not hide a screen that really is slower.
import 'package:flutter_test/flutter_test.dart';

import '../../tool/perf/compare.dart';
import '../../tool/perf/suite_times.dart' show changes;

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

  test('fixed opposite orders distinguish runner drift from repeated median and tail regressions', () {
    final same = report(), slow = report(us: 15000), tail = report(tail: 17000);
    final base = List.filled(3, same), drift = List.filled(3, slow);
    final balanced = compareBlocks(drift, base, reverseCurrent: base, reverseBaseline: drift);
    expect(balanced.failed, isFalse);
    expect(balanced.markdown, contains('all 90 mounts'));
    expect(balanced.markdown, contains('12.50 | 12.50'));
    expect(
      compareBlocks([slow, slow, same], base, reverseCurrent: [slow, slow, same], reverseBaseline: base).failed,
      isTrue,
    );
    expect(
      compareBlocks([tail, tail, tail], base, reverseCurrent: [tail, same, tail], reverseBaseline: base).failed,
      isTrue,
    );
    // Eight slow mounts of 90 are above p90, so two pairs with a slow tail are not enough.
    final two = compareBlocks([tail, same, tail], base, reverseCurrent: [tail, same, tail], reverseBaseline: base);
    expect(two.failed, isFalse);
    expect(two.markdown, contains('OK, not in all mounts together (median 0/3, p90 2/3)'));
    // Three outliers in 30 are above nearest-rank p90. Four reach it.
    final one = report();
    one['samplesUs']['chat'][0] = 17000;
    expect(
      compareBlocks(List.filled(3, tail), base, reverseCurrent: List.filled(3, one), reverseBaseline: base).failed,
      isFalse,
    );
  });

  test('balanced blocks require all twelve complete reports and matching source inventories for controls', () {
    final same = report(), base = List.filled(3, same);
    expect(() => compareBlocks(base, base, reverseCurrent: base), throwsFormatException);
    for (final missing in [
      [same, same],
      [same, same, report(name: 'other')],
      [same, same, report(runner: 'other')],
      [
        same,
        same,
        {...same, 'version': 'other'},
      ],
    ]) {
      expect(() => compareBlocks(base, base, reverseCurrent: missing, reverseBaseline: base), throwsFormatException);
    }
    const files = [
      'test/support/ci_benchmark.dart',
      'test/release_ui_test.dart',
      'test/themes_test.dart',
      'test/flutter_test_config.dart',
    ];
    expect(sharedTestSources(List.filled(6, files), balanced: true), isNull);
    expect(sharedTestSources(List.filled(12, files), balanced: true), files.toSet());
    expect(
      sharedTestSources([
        ...List.filled(11, files),
        [...files, 'test/new_test.dart'],
      ], balanced: true),
      isNull,
    );
  });

  test('a single noisy block stays visible and repeated slowdowns fail', () {
    final same = report(), slow = report(us: 12001), tail = report(tail: 14001);
    final baseline = [same, same, same];
    final burst = compareBlocks([same, slow, same], baseline);
    expect(burst.failed, isFalse);
    expect(burst.markdown, contains('Block 2 · chat'));
    expect(failing(burst.markdown), isEmpty);
    expect(compareBlocks([slow, slow, same], baseline).failed, isTrue);
    expect(failing(compareBlocks([slow, slow, same], baseline).markdown).single, startsWith('| chat |'));
    expect(compareBlocks([tail, tail, tail], baseline).failed, isTrue);
    expect(compareBlocks([tail, same, tail], baseline).failed, isFalse);
    expect(compareBlocks(baseline, [slow, same, same]).failed, isFalse);
    expect(compareBlocks([slow, slow, slow], [same, slow, same]).failed, isTrue);
    expect(compareBlocks(List.filled(3, report(name: 'other')), baseline).failed, isTrue);
    expect(failing(compareBlocks(List.filled(3, report(name: 'other')), baseline).markdown).single, endsWith('| missing |'));
  });

  test('slowdowns compare the same fixture orders, with separate median and p90 counts', () {
    final low = report(us: 10000), mid = report(us: 13000), high = report(us: 16000);
    // Only pair two regressed, though the separate middle estimates are 10 and 13.
    final one = compareBlocks([low, mid, high], [low, low, high]);
    expect(one.failed, isFalse);
    expect(one.markdown, contains('median 1/3, p90 0/3'));
    final two = compareBlocks([mid, high, high], [low, mid, high]);
    expect(two.failed, isTrue);
    expect(two.markdown, contains('| slower (median 2/3, p90 0/3)'));
    // The same two are slower, but the third is as much faster: all the mounts together took the same time.
    final evened = compareBlocks([mid, high, low], [low, mid, high]);
    expect(evened.failed, isFalse);
    expect(evened.markdown, contains('OK, not in all mounts together (median 2/3, p90 0/3)'));
    expect(failing(evened.markdown), isEmpty);
    final split = compareBlocks([mid, report(tail: 15000), low], [low, low, low]);
    expect(split.failed, isFalse);
    expect(split.markdown, contains('median 1/3, p90 1/3'));
  });

  group('a hosted machine that is slow for a while', () {
    // Thirty screens of 10 to 39 ms. Every time is [machine] times longer, and [screen]'s [by] times as well.
    Map<String, dynamic> run({double machine = 1, String? screen, double by = 1}) => {
      ...report(),
      'samplesUs': {
        for (var n = 0; n < 30; n++)
          's$n': List.filled(15, ((10000 + n * 1000) * machine * ('s$n' == screen ? by : 1)).round()),
      },
    };
    final base = List.filled(3, run());
    Comparison judge(List<Map<String, dynamic>> now, List<Map<String, dynamic>> reverse) =>
        compareBlocks(now, base, reverseCurrent: reverse, reverseBaseline: base);

    test('does not fail a change, in one measurement or in two', () {
      expect(oneOffSlowness([run(), run(machine: 1.25), run()], base), [1, closeTo(1.25, .001), 1]);
      final one = judge([run(), run(machine: 1.5), run()], base);
      expect(one.failed, isFalse);
      expect(one.markdown, contains('by measurement: 0%, 50%, 0%, 0%, 0%, 0%.'));
      expect(judge([run(machine: 1.5), run(), run()], [run(), run(machine: 1.5), run()]).failed, isFalse);
    });

    test('does not hide a slow screen', () {
      final slow = run(screen: 's7', by: 1.3), busy = run(machine: 1.25, screen: 's7', by: 1.3);
      final result = judge([slow, busy, slow], [slow, slow, slow]);
      expect(result.failed, isTrue);
      expect(failing(result.markdown).single, allOf(startsWith('| s7 |'), contains('median 3/3')));
    });

    test('is told from an app that is slower on every screen', () {
      final slow = run(machine: 1.25);
      expect(oneOffSlowness(List.filled(3, slow), base), [1, 1, 1]);
      final all = judge(List.filled(3, slow), List.filled(3, slow));
      expect(all.failed, isTrue);
      expect(failing(all.markdown), hasLength(30));
      // Both measurements of two blocks are enough to say it is the app.
      expect(judge([slow, slow, run()], [slow, slow, run()]).failed, isTrue);
    });

    test('is not judged from a few screens, nor by a faster measurement', () {
      expect(oneOffSlowness([report(), report(us: 20000), report()], List.filled(3, report())), [1, 1, 1]);
      expect(oneOffSlowness([run(machine: .5), run(), run()], base), [1, 1, 1]);
    });
  });

  test('controls require identical tracked app, dependencies, fixtures and assets', () {
    String blob(String path, {String id = 'abc'}) => '100644 blob $id\t$path\n';
    const sources = ['lib/main.dart', 'test/themes_test.dart', 'pubspec.lock'];
    // The website now appears as one pinned submodule entry in git ls-tree.
    final tree = '${sources.map(blob).join()}160000 commit abc\twebsite\n';
    expect(benchmarkInputs(tree + blob('README.md') + blob('.github/readme/screen.webp')), benchmarkInputs(tree));
    expect(benchmarkInputs(tree.replaceFirst('commit abc', 'commit def')), isNot(benchmarkInputs(tree)));
    for (final path in sources) {
      expect(benchmarkInputs(tree.replaceFirst(blob(path), blob(path, id: 'def'))), isNot(benchmarkInputs(tree)));
    }
    for (final path in ['assets/button.png', 'packages/ui/lib/button.dart', 'test/support/ci_benchmark.dart', 'website/public/map/world.pmtiles', 'new-input']) {
      expect(benchmarkInputs(tree + blob(path)), isNot(benchmarkInputs(tree)));
    }
    expect(benchmarkInputs(tree.replaceFirst('100644', '100755')), isNot(benchmarkInputs(tree)));
    expect(() => benchmarkInputs(''), throwsFormatException);
    expect(() => benchmarkInputs('bad'), throwsFormatException);
  });

  test('controls require all six processes to agree on the loaded test sources', () {
    const files = ['test/support/ci_benchmark.dart', 'test/release_ui_test.dart', 'test/themes_test.dart', 'test/flutter_test_config.dart', 'test/support/list_harness.dart'];
    final inputs = List.filled(6, files);
    expect(sharedTestSources(inputs.sublist(1)), isNull);
    expect(sharedTestSources(List.filled(6, files.sublist(1))), isNull);
    expect(sharedTestSources([...inputs.take(5), [...files, 'test/new.dart']]), isNull);
    expect(sharedTestSources([...inputs.take(5), [...files.take(4), files.first]]), isNull);
    final sources = sharedTestSources([...inputs.take(5), files.reversed.toList()]);
    expect(sources, files.toSet());

    String input(String path, String id) => benchmarkInputs('100644 blob $id\t$path\n', sources: sources);
    for (final file in [...files, 'lib/ui/chat/thread.dart', 'test/fixtures/example.json', 'test/fixtures/example.dart', 'assets/image.png', 'pubspec.lock']) {
      expect(input(file, 'abc'), isNot(input(file, 'def')), reason: file);
    }
    expect(input('test/other_test.dart', 'abc'), input('test/other_test.dart', 'def'));
    expect(input('test/support/other.dart', 'abc'), input('test/support/other.dart', 'def'));
    expect(benchmarkInputs('100644 blob abc\ttest/other_test.dart\n'), isNot(benchmarkInputs('100644 blob def\ttest/other_test.dart\n')));
    expect(input('test/other_test.dart', 'abc'), isNot(input('test/new_test.dart', 'abc')));
    expect(input('test/other_test.dart', 'abc'), isNot(benchmarkInputs('100755 blob abc\ttest/other_test.dart\n', sources: sources)));
  });

  test("a base from before the app moved to the root has its suites read the same way", () {
    const sources = {'test/support/ci_benchmark.dart', 'test/themes_test.dart'};
    String input(String path, String id) => benchmarkInputs('100644 blob $id\tapps/uplink/$path\n', sources: sources, driverBytes: [1]);
    expect(input('test/support/ci_benchmark.dart', 'abc'), input('test/support/ci_benchmark.dart', 'def'));
    expect(input('test/other_test.dart', 'abc'), input('test/other_test.dart', 'def'));
    expect(input('test/themes_test.dart', 'abc'), isNot(input('test/themes_test.dart', 'def')));
    expect(input('lib/main.dart', 'abc'), isNot(benchmarkInputs('100644 blob abc\tlib/main.dart\n', sources: sources, driverBytes: [1])));
  });

  test('controls compare the shared driver on disk while keeping the measured suites separate', () {
    String input(String revision, List<int> driver, {String fixture = 'abc', String app = 'abc'}) => benchmarkInputs(
      '100644 blob $revision\ttest/support/ci_benchmark.dart\n'
      '100644 blob $fixture\ttest/themes_test.dart\n'
      '100644 blob $app\tlib/ui/thread.dart\n',
      sources: {'test/support/ci_benchmark.dart', 'test/themes_test.dart'},
      driverBytes: driver,
    );
    final first = input('abc', [1, 2]);
    expect(input('def', [1, 2]), first);
    expect(input('abc', [1, 3]), isNot(first));
    expect(input('def', [1, 2], fixture: 'def'), isNot(first));
    expect(input('def', [1, 2], app: 'def'), isNot(first));
  });

  test('controls report drift but reject missing, partial, extra or incompatible data', () {
    final base = List.filled(3, report());
    final slow = List.filled(3, report(us: 20000));
    expect(compareBlocks(slow, base).failed, isTrue);
    final control = compareBlocks(slow, base, control: true);
    expect(control.failed, isFalse);
    expect(control.markdown, contains('A/A control'));
    expect(control.markdown, contains('control drift (median 3/3, p90 3/3)'));
    final extra = report();
    extra['samplesUs']['files'] = List.filled(15, 8000);
    final both = List.filled(3, extra);
    expect(() => compareBlocks(base, both, control: true), throwsFormatException);
    expect(() => compareBlocks(both, base, control: true), throwsFormatException);
    expect(() => compareBlocks(base.take(2).toList(), base, control: true), throwsFormatException);
    expect(() => compareBlocks(List.filled(3, {...report(), 'version': '2'}), base, control: true), throwsFormatException);
    expect(() => compareBlocks(List.filled(3, report(runner: 'other')), base, control: true), throwsArgumentError);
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
