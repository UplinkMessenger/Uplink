// One release qualification run. Never read a previous run or repeat a case.
// UPLINK_LIVE=1 dart tool/ci/live_once.dart <new-output-directory>
import 'dart:convert';
import 'dart:io';

import 'live_e2e.dart' show Went, completePairs, firstWithin, mediaPath, pairedSuites, relaysIn, runBatch;

Map<String, List<String>> cases() {
  final manifest = jsonDecode(File('tool/ci/live_cases.json').readAsStringSync()) as Map;
  return {for (final e in manifest.entries) e.key as String: List<String>.from(e.value as List)};
}

String exactNames(Map<String, List<String>> manifest) {
  final names = [
    for (final e in manifest.entries)
      if (e.key != mediaPath) ...e.value.map(RegExp.escape),
  ];
  return '^(?:${names.join('|')})'
      r'$';
}

List<String> problems(Map<String, List<String>> manifest, Set<String> fleet, List<Went> results) {
  final remaining = {
    for (final file in manifest.entries)
      for (final name in file.value) '${file.key}\n$name',
  };
  final issues = <String>[];
  if (remaining.length != 152 || manifest.length != 21 || fleet.length != 20) {
    issues.add('Unexpected release inventory');
  }
  for (final test in results) {
    if (test.outcome != 'passed') issues.add('${test.outcome}: ${test.key}');
    if (test.hidden || !remaining.remove(test.key)) {
      issues.add('Unexpected or repeated: ${test.key}');
    }
  }
  for (final file in pairedSuites.keys) {
    if (!completePairs(results, file, fleet)) {
      issues.add('Missing fleet coverage in $file');
    }
  }
  return [...issues, for (final key in remaining) 'Missing: $key'];
}

// Check the machine stream too. A hidden skipped setup, an error before a
// recovered result or two runs concatenated together must invalidate it.
bool cleanStream(Iterable<String> lines) {
  var started = false, done = false;
  final open = <int>{}, seen = <int>{};
  for (final line in lines) {
    if (!line.startsWith('{')) continue;
    final event = jsonDecode(line) as Map;
    if (done) return false;
    switch (event['type']) {
      case 'start':
        if (started) return false;
        started = true;
      case 'testStart':
        final id = event['test']['id'] as int;
        if (!started || !seen.add(id)) return false;
        open.add(id);
      case 'testDone':
        if (!open.remove(event['testID']) || event['result'] != 'success' || event['skipped'] != false) {
          return false;
        }
      case 'error':
        return false;
      case 'done':
        if (event['success'] != true) return false;
        done = true;
    }
  }
  return started && done && seen.isNotEmpty && open.isEmpty;
}

Future<void> main(List<String> args) async {
  final env = Platform.environment;
  if (args.length != 1 || env['UPLINK_LIVE'] != '1' || (env['UPLINK_LIVE_RELAYS'] ?? '').isNotEmpty || env.containsKey('UPLINK_TEST_HUB')) {
    throw ArgumentError('Set UPLINK_LIVE=1, remove relay overrides and provide a fresh output directory.');
  }
  if (!File(env['GHOST_P2P_LIB'] ?? '').existsSync() || !Directory('${env['UPLINK_SDK']}/js/node_modules').existsSync()) {
    throw StateError('Set GHOST_P2P_LIB and UPLINK_SDK with JS dependencies before starting.');
  }
  final manifest = cases();
  final fleet = relaysIn(File('lib/net/official_relays.dart').readAsStringSync()).keys.toSet();
  final expected = [
    for (final e in manifest.entries)
      for (final name in e.value) Went(e.key, name, 'passed'),
  ];
  if (problems(manifest, fleet, expected).isNotEmpty || manifest.keys.any((p) => !File(p).existsSync())) {
    throw StateError('The manifest does not match the fleet and suite files.');
  }
  final folder = Directory(args.single);
  if (folder.existsSync()) throw StateError('Output directory already exists.');
  folder.createSync(recursive: true);
  File('${folder.path}/started').createSync(exclusive: true);
  final root = Directory.current.path;
  final started = DateTime.now().toUtc();
  final vmLog = File('${folder.path}/vm.jsonl'), mediaLog = File('${folder.path}/media.jsonl');
  final vm = await runBatch(root, manifest.keys.where((p) => p != mediaPath).toList(), log: vmLog, within: firstWithin, nameFilter: exactNames(manifest));
  final media = await runBatch(root, const [mediaPath], log: mediaLog, media: true, within: const Duration(minutes: 15));
  final results = [...vm.went, ...media.went];
  final issues = problems(manifest, fleet, results);
  for (final log in [vmLog, mediaLog]) {
    if (!cleanStream(log.readAsLinesSync())) {
      issues.add('Unclean Flutter stream: ${log.path}');
    }
  }
  final passed = results.where((w) => !w.hidden && w.outcome == 'passed').length;
  final report = {
    'started': started.toIso8601String(),
    'ended': DateTime.now().toUtc().toIso8601String(),
    'relays': fleet.toList(),
    'passed': passed,
    'clean': issues.isEmpty,
    'issues': issues,
    'tests': [
      for (final w in results) {'file': w.file, 'name': w.name, 'outcome': w.outcome, 'ms': w.ms, 'hidden': w.hidden},
    ],
  };
  File('${folder.path}/result.json').writeAsStringSync(const JsonEncoder.withIndent('  ').convert(report));
  stdout.writeln('$passed passed, ${issues.length} issues. See ${folder.path}/result.json');
  if (issues.isNotEmpty) exitCode = 1;
}
