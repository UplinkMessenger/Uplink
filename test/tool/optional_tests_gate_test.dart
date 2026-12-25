// The check that CI's Mac and native suites really ran (tool/ci/optional_tests.dart). A missing, skipped or failed case
// in the log must fail the job, since these suites can look green without their libraries.
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import '../../tool/ci/optional_tests.dart' show checkOptional, launchSuites, macSuites, optionalSuites;

void main() {
  List<String> run({List<String> expected = optionalSuites, bool finished = true, bool skip = false, bool missing = false, bool failed = false}) {
    final log = <String>[];
    var next = 0;
    for (final path in expected.skip(missing ? 1 : 0)) {
      final suite = next++;
      log.add(
        jsonEncode({
          'type': 'suite',
          'suite': {'id': suite, 'path': '/app/$path'},
        }),
      );
      for (final name in ['basic', 'native']) {
        final id = next++;
        log.add(
          jsonEncode({
            'type': 'testStart',
            'test': {'id': id, 'name': name, 'suiteID': suite, 'line': 10},
          }),
        );
        log.add(
          jsonEncode({
            'type': 'testDone',
            'testID': id,
            'hidden': false,
            'skipped': skip && name == 'native',
            'result': failed && name == 'native' ? 'error' : 'success',
          }),
        );
      }
    }
    if (finished) log.add(jsonEncode({'type': 'done', 'success': true}));
    return checkOptional(log, root: '/app', expected: expected);
  }

  for (final entry in {'mac': macSuites, 'mac-launch': launchSuites}.entries) {
    test('${entry.key} requires each suite and rejects incomplete, failed or skipped cases', () {
      final suites = entry.value;
      expect(suites, isNotEmpty);
      expect(suites.toSet(), hasLength(suites.length));
      expect(run(expected: suites), isEmpty);
      expect(run(expected: suites, missing: true).single, contains(suites.first));
      expect(run(expected: suites, skip: true), hasLength(suites.length));
      expect(run(expected: suites, failed: true), hasLength(suites.length));
      expect(run(expected: suites, finished: false).single, contains('finish'));
    });
  }

  test('a completed native test log must include every suite', () {
    expect(run(), isEmpty);
    expect(run(missing: true).single, contains(optionalSuites.first));
    expect(run(finished: false).single, contains('finish'));
  });
  test('a passing case cannot hide a skip or a failure in the same file', () {
    expect(run(skip: true), everyElement(contains('skipped')));
    expect(run(skip: true), hasLength(optionalSuites.length));
    expect(run(failed: true), hasLength(optionalSuites.length));
  });
}
