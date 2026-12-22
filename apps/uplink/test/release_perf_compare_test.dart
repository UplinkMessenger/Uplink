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
      compareBlocks([tail, same, tail], base, reverseCurrent: [tail, same, tail], reverseBaseline: base).failed,
      isTrue,
    );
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
    expect(compareBlocks([tail, same, tail], baseline).failed, isTrue);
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
    // Both middle estimates are 13, but the first two matched runs regressed.
    final two = compareBlocks([mid, high, low], [low, mid, high]);
    expect(two.failed, isTrue);
    expect(two.markdown, contains('slower (median 2/3, p90 0/3)'));
    final split = compareBlocks([mid, report(tail: 15000), low], [low, low, low]);
    expect(split.failed, isFalse);
    expect(split.markdown, contains('median 1/3, p90 1/3'));
  });

  test('controls require identical tracked app, dependencies, fixtures and assets', () {
    String blob(String path, {String id = 'abc'}) => '100644 blob $id\t$path\n';
    const app = 'apps/uplink';
    const sources = ['$app/lib/main.dart', '$app/test/themes_test.dart', '$app/pubspec.lock'];
    // The website now appears as one pinned submodule entry in git ls-tree.
    final tree = '${sources.map(blob).join()}160000 commit abc\tapps/website\n';
    expect(benchmarkInputs(tree + blob('README.md') + blob('.github/readme/screen.webp')), benchmarkInputs(tree));
    expect(benchmarkInputs(tree.replaceFirst('commit abc', 'commit def')), isNot(benchmarkInputs(tree)));
    for (final path in sources) {
      expect(benchmarkInputs(tree.replaceFirst(blob(path), blob(path, id: 'def'))), isNot(benchmarkInputs(tree)));
    }
    for (final path in ['$app/assets/button.png', 'packages/ui/lib/button.dart', '$app/test/support/ci_benchmark.dart', 'apps/website/public/map/world.pmtiles', 'new-input']) {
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

    String input(String path, String id) => benchmarkInputs('100644 blob $id\tapps/uplink/$path\n', sources: sources);
    for (final file in [...files, 'lib/ui/thread.dart', 'test/fixtures/example.json', 'test/fixtures/example.dart', 'assets/image.png', 'pubspec.lock']) {
      expect(input(file, 'abc'), isNot(input(file, 'def')), reason: file);
    }
    expect(input('test/other_test.dart', 'abc'), input('test/other_test.dart', 'def'));
    expect(input('test/support/other.dart', 'abc'), input('test/support/other.dart', 'def'));
    expect(benchmarkInputs('100644 blob abc\tapps/uplink/test/other_test.dart\n'), isNot(benchmarkInputs('100644 blob def\tapps/uplink/test/other_test.dart\n')));
    expect(input('test/other_test.dart', 'abc'), isNot(input('test/new_test.dart', 'abc')));
    expect(input('test/other_test.dart', 'abc'), isNot(benchmarkInputs('100755 blob abc\tapps/uplink/test/other_test.dart\n', sources: sources)));
  });

  test('controls compare the shared driver on disk while keeping the measured suites separate', () {
    String input(String revision, List<int> driver, {String fixture = 'abc', String app = 'abc'}) => benchmarkInputs(
      '100644 blob $revision\tapps/uplink/test/support/ci_benchmark.dart\n'
      '100644 blob $fixture\tapps/uplink/test/themes_test.dart\n'
      '100644 blob $app\tapps/uplink/lib/ui/thread.dart\n',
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
