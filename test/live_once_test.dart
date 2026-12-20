import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../tool/ci/live_e2e.dart' show Went, mediaPath, relaysIn;
import '../tool/ci/live_once.dart' show cases, cleanStream, exactNames, problems, withoutFiles;

void main() {
  final inventory = cases();
  final fleet = relaysIn(File('lib/net/official_relays.dart').readAsStringSync()).keys.toSet();
  final all = [
    for (final entry in inventory.entries)
      for (final title in entry.value) Went(entry.key, title, 'passed'),
  ];

  test('the release filter selects all 142 VM cases by full title and no media', () {
    final names = RegExp(exactNames(inventory));
    expect(all.where((w) => names.hasMatch(w.name)), hasLength(142));
    for (final w in all) {
      expect(names.hasMatch(w.name), w.file != mediaPath, reason: w.name);
      expect(names.hasMatch('${w.name} copy'), isFalse);
    }
    expect(names.hasMatch('a throwaway key'), isFalse);
  });

  test('one full fleet run requires the original pairs and each case exactly once', () {
    expect(problems(inventory, fleet, all), isEmpty);
    expect(problems(inventory, fleet, [...all, all.first]), isNotEmpty);
    expect(problems(inventory, fleet, [all.first, ...all.sublist(0, all.length - 1)]), isNotEmpty);
    expect(problems(inventory, fleet, [Went(all.first.file, all.first.name, 'skipped'), ...all.skip(1)]), isNotEmpty);
    expect(problems(inventory, fleet, [Went(all.first.file, '(setUpAll)', 'failed', hidden: true), ...all]), isNotEmpty);
    expect(problems(inventory, fleet.difference({'jnb'}), all), isNotEmpty);
  });

  test('deferring Files leaves exactly 131 distinct cases and never qualifies the full suite', () {
    final selected = withoutFiles(inventory);
    final results = all.where((w) => selected.containsKey(w.file)).toList();
    expect(selected.length, 19);
    expect(results, hasLength(131));
    expect(results.where((w) => w.file == mediaPath), hasLength(10));
    expect(problems(selected, fleet, results, deferFiles: true), isEmpty);
    expect(problems(selected, fleet, results), isNotEmpty);
    expect(problems(selected, fleet, all, deferFiles: true), isNotEmpty);
    expect(problems(selected, fleet, results.skip(1).toList(), deferFiles: true), isNotEmpty);
    expect(problems(selected, fleet, [...results, results.first], deferFiles: true), isNotEmpty);
    expect(() => withoutFiles({...inventory, 'test/live/files_live_test.dart': []}), throwsStateError);
    expect(inventory, hasLength(21));
  });

  test('a successful footer cannot conceal errors, hidden skips or a second run', () {
    final log = [
      {'type': 'start'},
      {
        'type': 'testStart',
        'test': {'id': 7},
      },
      {'type': 'testDone', 'testID': 7, 'skipped': false, 'result': 'success', 'hidden': true},
      {'type': 'done', 'success': true},
    ];
    expect(cleanStream(log.map(jsonEncode)), isTrue);
    expect(cleanStream(log.take(3).map(jsonEncode)), isFalse);
    expect(cleanStream([...log, ...log].map(jsonEncode)), isFalse);
    expect(cleanStream([log.first, log[1], log.last].map(jsonEncode)), isFalse);
    expect(
      cleanStream(
        [
          log.first,
          log[1],
          {...log[2], 'skipped': true},
          log.last,
        ].map(jsonEncode),
      ),
      isFalse,
    );
    expect(
      cleanStream(
        [
          log.first,
          log[1],
          {'type': 'error'},
          log[2],
          log.last,
        ].map(jsonEncode),
      ),
      isFalse,
    );
  });
}
