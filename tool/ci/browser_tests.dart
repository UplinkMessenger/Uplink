// Run the offline tests which the VM silently omits. Web Audio has two
// mutually exclusive policies. A skip is acceptable only if the other
// policy actually exercises the same case. Never retry away a failure.
import 'dart:convert';
import 'dart:io';

import 'test_status.dart' show unitPaths;
import 'live_e2e.dart' show Went, Verdict, machineLog, readLog;

const sound = 'test/browser/page_sound_browser_test.dart';

List<Went> combineBrowserTests(List<Went> results, Iterable<String> expected) {
  final tests = <String, Went>{};
  for (final test in results) {
    final old = tests[test.key];
    if (old == null || old.outcome == 'skipped' || test.failed) tests[test.key] = test;
  }
  return [
    for (final test in tests.values)
      test.outcome == 'skipped' ? Went(test.file, test.name, 'failed', error: 'The browser did not exercise this case.') : test,
    for (final path in expected)
      if (!tests.values.any((t) => t.file == path)) Went(path, 'Browser coverage', 'failed', error: 'The browser did not run this file.'),
  ];
}

bool browserOnly(String path) =>
    RegExp(r'''@TestOn\(\s*['"]browser['"]\s*\)''').hasMatch(File(path).readAsStringSync());

Future<void> main(List<String> args) async {
  if (args.length != 1) throw ArgumentError('browser_tests.dart OUT.jsonl');
  final output = File(args.single);
  output.parent.createSync(recursive: true);
  final root = Directory.current.path;
  final paths = unitPaths(root).where(browserOnly).toList();
  if (!paths.contains(sound)) throw StateError('No Web Audio test found');
  // The core, which test/browser/flutter_test_config.dart opens before each of them.
  final core = await Process.run('node', ['native/core/web/build.mjs', 'web', 'test/browser']);
  if (core.exitCode != 0) throw StateError('The core did not build for a browser:\n${core.stderr}');
  final chrome =
      Platform.environment['CHROME_EXECUTABLE'] ??
      (Platform.isMacOS ? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' : 'google-chrome');
  final dir = Directory.systemTemp.createTempSync('uplink-offline-chrome-');
  final watch = Stopwatch()..start();
  final tests = <Went>[];
  try {
    final wrapper = File('${dir.path}/chrome')
      ..writeAsStringSync(r'''#!/bin/sh
exec "$QA_CHROME" "--autoplay-policy=$QA_POLICY" --mute-audio "$@"
''');
    if ((await Process.run('chmod', ['+x', wrapper.path])).exitCode != 0) throw StateError('Cannot start the Chrome wrapper');
    for (final allow in [true, false]) {
      final policy = allow ? 'no-user-gesture-required' : 'document-user-activation-required';
      final files = allow ? paths : [sound];
      final run = await Process.run(
        'flutter',
        ['test', '--no-pub', '--platform', 'chrome', '--machine', '-j', '1', ...files],
        environment: {'UPLINK_LIVE': '0', 'CHROME_EXECUTABLE': wrapper.path, 'QA_CHROME': chrome, 'QA_POLICY': policy},
      );
      stderr.write(run.stderr);
      final lines = const LineSplitter().convert(run.stdout as String);
      File('${output.path}.$policy.log').writeAsStringSync(run.stdout as String);
      final cases = readLog(lines, root: root);
      tests.addAll(cases);
      final finished = lines.any((line) => line.startsWith('{') && jsonDecode(line)['type'] == 'done');
      if (!finished || run.exitCode != 0 && !cases.any((t) => t.failed)) {
        tests.add(Went(sound, 'Chrome runner ($policy)', 'failed', error: 'Incomplete run (exit ${run.exitCode}).'));
      }
      stderr.writeln('$policy: ${cases.length} results, ${cases.where((t) => t.outcome == 'passed').length} passed');
    }
  } finally {
    dir.deleteSync(recursive: true);
  }
  final all = combineBrowserTests(tests, paths);
  output.writeAsStringSync(machineLog(all.map(Verdict.new).toList(), ms: watch.elapsedMilliseconds, browser: true));
  for (final w in all) {
    stdout.writeln('${w.outcome} ${w.file} ${w.name}');
    if (w.failed) {
      stderr.writeln(w.error);
      exitCode = 1;
    }
  }
}
