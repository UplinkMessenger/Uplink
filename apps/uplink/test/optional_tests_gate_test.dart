import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import '../tool/ci/optional_tests.dart' show checkOptional, optionalSuites;

void main() {
  List<String> run({bool finished = true, bool skip = false, bool missing = false, bool failed = false}) {
    final log = <String>[];
    var next = 0;
    for (final path in optionalSuites.skip(missing ? 1 : 0)) {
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
    return checkOptional(log, root: '/app');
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
