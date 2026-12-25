// The rules for the release run of the live suite (tool/ci/live_once.dart) without touching the network: every case
// counted exactly once, nothing skipped. The totals here change with tool/ci/live_cases.json.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/ci/journey_step.dart';
import '../../tool/ci/live_e2e.dart' show Went, mediaPath, relaysIn;
import '../../tool/ci/live_once.dart' show cases, cleanStream, exactNames, journeySteps, problems, withoutFiles;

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

  test('journey diagnostics retain only the latest fixed step for each case', () {
    final log = [
      for (final id in [1, 2, 4])
        {
          'type': 'testStart',
          'test': {'id': id, 'name': 'case $id'},
        },
      {'type': 'print', 'testID': 1, 'message': JourneyStep.startSender.marker},
      {'type': 'print', 'testID': 2, 'message': JourneyStep.torBootstrap.marker},
      {'type': 'print', 'testID': 2, 'message': JourneyStep.torExitCheck.marker},
      {'type': 'print', 'testID': 2, 'message': '${JourneyStep.torRelaySignIn.marker} private data'},
      {'type': 'print', 'testID': 1, 'message': JourneyStep.dial.marker},
      {'type': 'print', 'testID': 1, 'message': '${JourneyStep.decline.marker} private data'},
      {'type': 'print', 'testID': 3, 'message': JourneyStep.decline.marker},
      {'type': 'print', 'testID': 4, 'message': JourneyStep.filesUpload.marker},
      {'type': 'print', 'testID': 4, 'message': JourneyStep.filesNotification.marker},
      {'type': 'print', 'testID': 4, 'message': '${JourneyStep.filesDownload.marker} private data'},
      {'type': 'error', 'testID': 1, 'error': 'private data'},
    ];
    expect(journeySteps(log.map(jsonEncode)), {
      'case 1': JourneyStep.dial,
      'case 2': JourneyStep.torExitCheck,
      'case 4': JourneyStep.filesNotification,
    });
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
