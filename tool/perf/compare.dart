import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Perf is compared on an equivalent runner with the same Dart toolchain.
/// A regression must clear both the relative and absolute noise allowances.
typedef Timing = ({int median, int p90});
typedef Alerts = ({int median, int p90, bool confirmed});
typedef Comparison = ({String markdown, bool failed});

Map<String, Timing> timings(Map<String, dynamic> report) {
  if (report['schema'] != 1 || report['runner'] is! String || report['runner'].isEmpty || report['samplesUs'] is! Map) {
    throw const FormatException('Unknown performance report');
  }
  final result = <String, Timing>{};
  for (final entry in (report['samplesUs'] as Map).entries) {
    final values = List<int>.from(entry.value as List)..sort();
    if (values.length != 15 || values.first <= 0) throw FormatException('Invalid samples for ${entry.key}');
    result[entry.key as String] = (median: values[7], p90: values[13]);
  }
  if (result.isEmpty) throw const FormatException('No measurements');
  return result;
}

typedef Report = Map<String, dynamic>;

// Each input is one complete 15-mount process. Include every observation
// from both positions in the run order before computing a block's quantiles.
Map<String, Timing> _pooled(List<Report> reports) {
  final blocks = reports.map(timings).toList();
  for (var i = 1; i < reports.length; i++) {
    if (reports[i]['runner'] != reports.first['runner'] || reports[i]['version'] != reports.first['version']) {
      throw const FormatException('Mixed runners or versions within a benchmark');
    }
    if (blocks[i].length != blocks.first.length || !blocks.first.keys.every(blocks[i].containsKey)) {
      throw const FormatException('Inconsistent screen inventory across blocks');
    }
  }
  final pooled = <String, Timing>{};
  for (final name in blocks.first.keys) {
    final values = <int>[for (final report in reports) ...List<int>.from(report['samplesUs'][name] as List)]..sort();
    final middle = values.length ~/ 2;
    final median = values.length.isOdd ? values[middle] : ((values[middle - 1] + values[middle]) / 2).round();
    pooled[name] = (median: median, p90: values[(9 * values.length + 9) ~/ 10 - 1]);
  }
  return pooled;
}

Map<String, Timing> blockTimings(List<Report> reports, {List<Report>? reverse}) {
  if (reports.length != 3 || (reverse != null && reverse.length != 3)) {
    throw const FormatException('Expected three measurement blocks for each order');
  }
  return _pooled([...reports, ...?reverse]);
}

// Only use a source inventory if every process reported the same test
// program. Missing evidence keeps the ordinary timing gate in effect.
Set<String>? sharedTestSources(List<List<String>> inventories, {bool balanced = false}) {
  if (inventories.length != (balanced ? 12 : 6)) return null;
  final sources = inventories.first.toSet();
  if (!sources.containsAll(const ['test/support/ci_benchmark.dart', 'test/release_ui_test.dart', 'test/themes_test.dart', 'test/flutter_test_config.dart'])) return null;
  for (final files in inventories) {
    if (files.length != sources.length || !files.toSet().containsAll(sources)) return null;
  }
  return sources;
}

const _driver = 'test/support/ci_benchmark.dart';

// Where the app was until it moved to the repository's root, for a base commit from before that.
const _oldRoot = 'apps/uplink/';

// Preserve paths and modes even for unrelated tests. Production files,
// dependencies, assets and imported test fixture contents always count.
String benchmarkInputs(String tree, {Set<String>? sources, List<int>? driverBytes}) {
  final testSource = RegExp(r'^test/(?:(?:\w+/)*\w+_test|support/\w+)\.dart$');
  final inputs = <String>[];
  for (final entry in const LineSplitter().convert(tree)) {
    final tab = entry.indexOf('\t');
    if (tab <= 0) throw const FormatException('Invalid git tree');
    final path = entry.substring(tab + 1);
    if (path.startsWith('.github/readme/') ||
        const {'README.md', 'docs/development/ci.md', '.github/workflows/pr-ci.yml', 'tool/perf/compare.dart', '${_oldRoot}tool/perf/compare.dart'}.contains(path)) {
      continue;
    }
    final relative = path.startsWith(_oldRoot) ? path.substring(_oldRoot.length) : path;
    // CI copies the same driver into both checkouts before running Flutter.
    // Compare the actual bytes on each side. Never substitute a suite or fixture.
    if (relative == _driver && entry.startsWith('100644 blob ') && driverBytes != null) {
      inputs.add('100644 driver ${base64Encode(driverBytes)}\t$path');
    } else if (sources != null && entry.startsWith('100644 blob ') && testSource.hasMatch(relative) && !sources.contains(relative)) {
      inputs.add('100644 unimported-test\t$path');
    } else {
      inputs.add(entry);
    }
  }
  if (inputs.isEmpty) throw const FormatException('Empty benchmark input tree');
  return inputs.join('\n');
}

String _checkoutInputs(String dir, Set<String> sources) {
  if (!Directory('$dir/.git').existsSync() && !File('$dir/.git').existsSync()) throw StateError('Missing checkout at $dir');
  final tree = Process.runSync('git', ['-C', dir, 'ls-tree', '--full-tree', '-r', 'HEAD']);
  if (tree.exitCode != 0) throw StateError('Cannot read the benchmark inputs at $dir');
  return benchmarkInputs(tree.stdout as String, sources: sources, driverBytes: [_driver, '$_oldRoot$_driver'].map((path) => File('$dir/$path')).firstWhere((file) => file.existsSync()).readAsBytesSync());
}

bool _isControl(String directory, {required bool balanced}) {
  final files = [
    for (final side in ['current', 'base', if (balanced) ...['current-reverse', 'base-reverse']])
      for (var i = 1; i <= 3; i++) File('$directory/$side-$i.json.sources.json'),
  ];
  if (files.any((file) => !file.existsSync())) return false;
  final sources = sharedTestSources([for (final file in files) List<String>.from(jsonDecode(file.readAsStringSync()) as List)], balanced: balanced);
  return sources != null && _checkoutInputs('.', sources) == _checkoutInputs('build/previous', sources);
}

// Fewer screens than this cannot tell a slow machine from a slow screen.
const _screensToJudgeAMachine = 20;

double _middle(Iterable<double> values) {
  final sorted = values.toList()..sort();
  final middle = sorted.length ~/ 2;
  return sorted.length.isOdd ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2;
}

/// How much slower the machine was during each measurement than during most of them, or 1.
///
/// A hosted machine often spends one measurement 10 to 20 percent slower, on every screen at once. What most of the
/// measurements share is not the machine but the app, so it is never taken out: a change that slows every screen counts.
List<double> oneOffSlowness(List<Report> current, List<Report> baseline) {
  final pace = <double>[];
  for (var i = 0; i < current.length; i++) {
    final a = timings(current[i]), b = timings(baseline[i]);
    final shared = b.keys.where(a.containsKey).toList();
    if (shared.length < _screensToJudgeAMachine) return List.filled(current.length, 1);
    pace.add(_middle([for (final name in shared) a[name]!.median / b[name]!.median]));
  }
  final app = max(1.0, _middle(pace));
  return [for (final p in pace) max(1.0, p / app)];
}

Report _without(double slowness, Report report) => slowness == 1
    ? report
    : {
        ...report,
        'samplesUs': {
          for (final entry in (report['samplesUs'] as Map).entries)
            entry.key: [for (final us in List<int>.from(entry.value as List)) max(1, (us / slowness).round())],
        },
      };

Comparison compareBlocks(List<Report> current, List<Report> baseline, {
  bool control = false,
  List<Report>? reverseCurrent,
  List<Report>? reverseBaseline,
}) {
  if ((reverseCurrent == null) != (reverseBaseline == null)) throw const FormatException('Incomplete reverse measurements');
  final now = blockTimings(current, reverse: reverseCurrent), before = blockTimings(baseline, reverse: reverseBaseline);
  if (control && (current.first['version'] != baseline.first['version'] || now.length != before.length || !now.keys.every(before.containsKey))) {
    throw const FormatException('Identical benchmark inputs must have matching versions and layouts');
  }
  final slowness = oneOffSlowness([...current, ...?reverseCurrent], [...baseline, ...?reverseBaseline]);
  final steady = [for (final (i, report) in [...current, ...?reverseCurrent].indexed) _without(slowness[i], report)];
  final together = _pooled(steady);
  final counts = <String, Alerts>{};
  final details = StringBuffer()
    ..writeln()
    ..writeln('Times summarize all ${reverseCurrent == null ? 45 : 90} mounts. A slowdown must exceed both limits for the same metric in at least two of three matched pairs, and show in all mounts together.')
    ..writeln('One-off machine slowness taken out before judging, by measurement: ${[for (final s in slowness) '${((s - 1) * 100).round()}%'].join(', ')}.')
    ..writeln()
    ..writeln('#### Individual block alerts');
  for (var i = 0; i < current.length; i++) {
    final a = _pooled([steady[i], if (reverseCurrent != null) steady[current.length + i]]);
    final b = _pooled([baseline[i], if (reverseBaseline != null) reverseBaseline[i]]);
    final alerts = <String>[];
    for (final name in b.keys.where(a.containsKey)) {
      final median = _medianSlower(a[name]!, b[name]!);
      final p90 = _tailSlower(a[name]!, b[name]!);
      if (!median && !p90) continue;
      alerts.add('$name (${[if (median) 'median', if (p90) 'p90'].join(' + ')})');
      final medians = (counts[name]?.median ?? 0) + (median ? 1 : 0), tails = (counts[name]?.p90 ?? 0) + (p90 ? 1 : 0);
      final all = together[name]!, prior = before[name]!;
      // Two pairs can cross a limit by chance. All the mounts together hardly do.
      final confirmed = (medians >= 2 && all.median > prior.median * 1.15) || (tails >= 2 && all.p90 > prior.p90 * 1.40);
      counts[name] = (median: medians, p90: tails, confirmed: confirmed);
    }
    details.writeln('- Block ${i + 1} · ${alerts.isEmpty ? 'none' : alerts.join(', ')}');
  }
  final summary = _compare(current.first, baseline.first, now, before, pairs: counts, control: control);
  return (markdown: '${summary.markdown}$details', failed: summary.failed);
}

bool _medianSlower(Timing a, Timing b) => a.median > b.median * 1.20 && a.median - b.median > 1000;
bool _tailSlower(Timing a, Timing b) => a.p90 > b.p90 * 1.40 && a.p90 - b.p90 > 2000;

Comparison compare(Report current, Report? baseline) => _compare(current, baseline, timings(current), baseline == null ? {} : timings(baseline));

Comparison _compare(Report current, Report? baseline, Map<String, Timing> now, Map<String, Timing> before, {Map<String, Alerts>? pairs, bool control = false}) {
  if (baseline != null && current['runner'] != baseline['runner']) {
    throw ArgumentError('Different benchmark runners: ${current['runner']} and ${baseline['runner']}');
  }
  final out = StringBuffer('### Screen performance · ${current['version']}\n\n')
    ..writeln(
      control
          ? '**A/A control.** Identical benchmark inputs. Timing alerts show runner variation. All measurements and layout checks still apply.'
          : baseline == null
          ? 'First measurement. No earlier release to compare.'
          : 'Compared with ${baseline['version']}.',
    )
    ..writeln()
    ..writeln('| Screen | Median ms | Prior ms | p90 ms | Prior ms | Result |')
    ..writeln('|---|---:|---:|---:|---:|---|');
  var failed = false;
  String ms(int? us) => us == null ? '—' : (us / 1000).toStringAsFixed(2);
  for (final name in ({...now.keys, ...before.keys}.toList()..sort())) {
    final a = now[name], b = before[name];
    var result = 'OK';
    if (a == null) {
      result = 'missing';
      failed = true;
    } else if (b == null) {
      result = 'new';
    } else if (pairs != null) {
      final count = pairs[name] ?? (median: 0, p90: 0, confirmed: false);
      final slower = count.confirmed;
      final label = !slower
          ? (count.median >= 2 || count.p90 >= 2 ? 'OK, not in all mounts together' : 'OK')
          : control
          ? 'control drift'
          : 'slower';
      result = '$label (median ${count.median}/3, p90 ${count.p90}/3)';
      if (slower && !control) failed = true;
    } else if (_medianSlower(a, b) || _tailSlower(a, b)) {
      result = 'slower';
      failed = true;
    }
    out.writeln('| $name | ${ms(a?.median)} | ${ms(b?.median)} | ${ms(a?.p90)} | ${ms(b?.p90)} | $result |');
  }
  return (markdown: out.toString(), failed: failed);
}

/// The rows of a report's table that fail it. The table goes to the run's page, which a job's log doesn't show.
List<String> failing(String markdown) => [
  for (final row in markdown.split('\n'))
    if (row.startsWith('| ') && (row.contains('| slower') || row.endsWith('| missing |'))) row,
];

void main(List<String> args) {
  final balanced = args.isNotEmpty && args.first == '--ci-balanced';
  final blocks = balanced || (args.isNotEmpty && const {'--blocks', '--ci-blocks'}.contains(args.first));
  if (args.isEmpty || args.length > 2 || (blocks && args.length != 2)) {
    throw ArgumentError('compare.dart CURRENT.json [PREVIOUS.json] or compare.dart (--blocks|--ci-blocks|--ci-balanced) DIRECTORY');
  }
  Report read(String path) => jsonDecode(File(path).readAsStringSync()) as Report;
  List<Report> series(String prefix) => [for (var i = 1; i <= 3; i++) read('${args.last}/$prefix-$i.json')];
  final control = (balanced || args.first == '--ci-blocks') && _isControl(args.last, balanced: balanced);
  final result = blocks
      ? compareBlocks(series('current'), series('base'), control: control,
          reverseCurrent: balanced ? series('current-reverse') : null,
          reverseBaseline: balanced ? series('base-reverse') : null)
      : compare(read(args.first), args.length == 2 ? read(args.last) : null);
  if (control && result.markdown.contains('| control drift ')) {
    stderr.writeln('::warning::Repeated timing differences on identical inputs. See the A/A control report.');
  }
  stdout.writeln(result.markdown);
  if (result.failed) {
    failing(result.markdown).forEach(stderr.writeln);
    exitCode = 1;
  }
}
