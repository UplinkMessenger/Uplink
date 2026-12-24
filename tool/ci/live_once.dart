// One release qualification run. Never read a previous run or repeat a case.
// UPLINK_LIVE=1 dart tool/ci/live_once.dart [--without-files] <new-output-directory>
import 'dart:convert';
import 'dart:io';

import 'journey_step.dart';
import 'live_e2e.dart' show Went, completePairs, firstWithin, mediaPath, pairedSuites, relaysIn, runBatch;

Map<String, List<String>> cases() {
  final manifest = jsonDecode(File('../../tool/ci/live_cases.json').readAsStringSync()) as Map;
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

const _fileSuites = {'test/live/files_live_test.dart': 11, 'test/live/files_fleet_live_test.dart': 10};

Map<String, List<String>> withoutFiles(Map<String, List<String>> manifest) {
  if (manifest.length != 21 || _fileSuites.entries.any((e) => manifest[e.key]?.length != e.value)) {
    throw StateError('Unexpected Files inventory');
  }
  return Map.fromEntries(manifest.entries.where((e) => !_fileSuites.containsKey(e.key)));
}

List<String> problems(Map<String, List<String>> manifest, Set<String> fleet, List<Went> results, {bool deferFiles = false}) {
  final remaining = {
    for (final file in manifest.entries)
      for (final name in file.value) '${file.key}\n$name',
  };
  final issues = <String>[];
  if (remaining.length != (deferFiles ? 131 : 152) ||
      manifest.length != (deferFiles ? 19 : 21) ||
      _fileSuites.keys.any((file) => manifest.containsKey(file) == deferFiles) ||
      fleet.length != 20) {
    issues.add('Unexpected release inventory');
  }
  for (final test in results) {
    if (test.outcome != 'passed') issues.add('${test.outcome}: ${test.key}');
    if (test.hidden || !remaining.remove(test.key)) {
      issues.add('Unexpected or repeated: ${test.key}');
    }
  }
  for (final file in pairedSuites.keys) {
    if (deferFiles && _fileSuites.containsKey(file)) continue;
    if (!completePairs(results, file, fleet)) {
      issues.add('Missing fleet coverage in $file');
    }
  }
  return [...issues, for (final key in remaining) 'Missing: $key'];
}

// Match whole, fixed phase markers. Never publish arbitrary print messages,
// stack traces, account identifiers, payloads or transport errors.
Map<String, JourneyStep> journeySteps(Iterable<String> lines) {
  final names = <int, String>{};
  final steps = <String, JourneyStep>{};
  for (final line in lines) {
    if (!line.startsWith('{')) continue;
    final event = jsonDecode(line) as Map;
    if (event['type'] == 'testStart') {
      names[event['test']['id'] as int] = event['test']['name'] as String;
    } else if (event['type'] == 'print') {
      final step = JourneyStep.byMarker[event['message']];
      final name = names[event['testID']];
      if (name != null && step != null) steps[name] = step;
    }
  }
  return steps;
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
  final deferFiles = args.length == 2 && args.first == '--without-files';
  if ((!deferFiles && args.length != 1) || args.last.startsWith('--') ||
      env['UPLINK_LIVE'] != '1' || (env['UPLINK_LIVE_RELAYS'] ?? '').isNotEmpty || env.containsKey('UPLINK_TEST_HUB')) {
    throw ArgumentError('Set UPLINK_LIVE=1, remove relay overrides and provide a fresh output directory.');
  }
  if (!File(env['GHOST_P2P_LIB'] ?? '').existsSync() || !Directory('${env['UPLINK_SDK']}/js/node_modules').existsSync()) {
    throw StateError('Set GHOST_P2P_LIB and UPLINK_SDK with JS dependencies before starting.');
  }
  final inventory = cases();
  final manifest = deferFiles ? withoutFiles(inventory) : inventory;
  final fleet = relaysIn(File('lib/net/official_relays.dart').readAsStringSync()).keys.toSet();
  final expected = [
    for (final e in manifest.entries)
      for (final name in e.value) Went(e.key, name, 'passed'),
  ];
  if (problems(manifest, fleet, expected, deferFiles: deferFiles).isNotEmpty || manifest.keys.any((p) => !File(p).existsSync())) {
    throw StateError('The manifest does not match the fleet and suite files.');
  }
  final folder = Directory(args.last);
  if (folder.existsSync()) throw StateError('Output directory already exists.');
  folder.createSync(recursive: true);
  File('${folder.path}/started').createSync(exclusive: true);
  final root = Directory.current.path;
  final started = DateTime.now().toUtc();
  final vmLog = File('${folder.path}/vm.jsonl'), mediaLog = File('${folder.path}/media.jsonl');
  final vm = await runBatch(root, manifest.keys.where((p) => p != mediaPath).toList(), log: vmLog, within: firstWithin, nameFilter: exactNames(manifest));
  final media = await runBatch(root, const [mediaPath], log: mediaLog, media: true, within: const Duration(minutes: 15));
  final results = [...vm.went, ...media.went];
  final issues = problems(manifest, fleet, results, deferFiles: deferFiles);
  for (final log in [vmLog, mediaLog]) {
    if (!cleanStream(log.readAsLinesSync())) {
      issues.add('Unclean Flutter stream: ${log.path}');
    }
  }
  final passed = results.where((w) => !w.hidden && w.outcome == 'passed').length;
  final steps = journeySteps(vmLog.readAsLinesSync());
  final report = {
    'started': started.toIso8601String(),
    'ended': DateTime.now().toUtc().toIso8601String(),
    'relays': fleet.toList(),
    'passed': passed,
    'expected': expected.length,
    'deferred': deferFiles ? _fileSuites : const <String, int>{},
    'selectedPassed': issues.isEmpty,
    'clean': !deferFiles && issues.isEmpty,
    'issues': issues,
    'tests': [
      for (final w in results)
        {
          'file': w.file,
          'name': w.name,
          'outcome': w.outcome,
          'ms': w.ms,
          'hidden': w.hidden,
          if (w.failed && w.failedAt != null) 'failedAt': w.failedAt,
          if (w.failed && steps.containsKey(w.name)) 'step': steps[w.name]!.name,
        },
    ],
  };
  File('${folder.path}/result.json').writeAsStringSync(const JsonEncoder.withIndent('  ').convert(report));
  stdout.writeln('$passed passed, ${issues.length} issues. See ${folder.path}/result.json');
  if (issues.isNotEmpty) exitCode = 1;
}
