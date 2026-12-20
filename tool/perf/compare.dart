import 'dart:convert';
import 'dart:io';

/// Perf is compared on an equivalent runner with the same Dart toolchain.
/// A regression must clear both the relative and absolute noise allowances.
typedef Timing = ({int median, int p90});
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

/// Report quantiles of all 45 observations. We still compare each pair of
/// processes separately because fixture order varies between pairs.
Map<String, Timing> blockTimings(List<Report> reports) {
  if (reports.length != 3) throw const FormatException('Expected three measurement blocks');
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
    pooled[name] = (median: values[22], p90: values[40]);
  }
  return pooled;
}

Comparison compareBlocks(List<Report> current, List<Report> baseline) {
  final now = blockTimings(current), before = blockTimings(baseline);
  final counts = <String, Timing>{};
  final details = StringBuffer()
    ..writeln()
    ..writeln('Times summarize all 45 mounts. A slowdown must exceed both limits for the same metric in at least two of three matched pairs.')
    ..writeln()
    ..writeln('#### Individual block alerts');
  for (var i = 0; i < current.length; i++) {
    final a = timings(current[i]), b = timings(baseline[i]);
    final alerts = <String>[];
    for (final name in b.keys.where(a.containsKey)) {
      final median = _medianSlower(a[name]!, b[name]!);
      final p90 = _tailSlower(a[name]!, b[name]!);
      if (!median && !p90) continue;
      alerts.add('$name (${[if (median) 'median', if (p90) 'p90'].join(' + ')})');
      final prior = counts[name] ?? (median: 0, p90: 0);
      counts[name] = (median: prior.median + (median ? 1 : 0), p90: prior.p90 + (p90 ? 1 : 0));
    }
    details.writeln('- Block ${i + 1} · ${alerts.isEmpty ? 'none' : alerts.join(', ')}');
  }
  final summary = _compare(current.first, baseline.first, now, before, pairs: counts);
  return (markdown: '${summary.markdown}$details', failed: summary.failed);
}

bool _medianSlower(Timing a, Timing b) => a.median > b.median * 1.20 && a.median - b.median > 1000;
bool _tailSlower(Timing a, Timing b) => a.p90 > b.p90 * 1.40 && a.p90 - b.p90 > 2000;

Comparison compare(Report current, Report? baseline) => _compare(current, baseline, timings(current), baseline == null ? {} : timings(baseline));

Comparison _compare(Report current, Report? baseline, Map<String, Timing> now, Map<String, Timing> before, {Map<String, Timing>? pairs}) {
  if (baseline != null && current['runner'] != baseline['runner']) {
    throw ArgumentError('Different benchmark runners: ${current['runner']} and ${baseline['runner']}');
  }
  final out = StringBuffer('### Screen performance · ${current['version']}\n\n')
    ..writeln(baseline == null ? 'First measurement. No earlier release to compare.' : 'Compared with ${baseline['version']}.')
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
      final count = pairs[name] ?? (median: 0, p90: 0);
      final slower = count.median >= 2 || count.p90 >= 2;
      result = '${slower ? 'slower' : 'OK'} (median ${count.median}/3, p90 ${count.p90}/3)';
      if (slower) failed = true;
    } else if (_medianSlower(a, b) || _tailSlower(a, b)) {
      result = 'slower';
      failed = true;
    }
    out.writeln('| $name | ${ms(a?.median)} | ${ms(b?.median)} | ${ms(a?.p90)} | ${ms(b?.p90)} | $result |');
  }
  return (markdown: out.toString(), failed: failed);
}

void main(List<String> args) {
  if (args.isEmpty || args.length > 2 || (args.first == '--blocks' && args.length != 2)) {
    throw ArgumentError('compare.dart CURRENT.json [PREVIOUS.json] or compare.dart --blocks DIRECTORY');
  }
  Report read(String path) => jsonDecode(File(path).readAsStringSync()) as Report;
  List<Report> series(String prefix) => [for (var i = 1; i <= 3; i++) read('${args.last}/$prefix-$i.json')];
  final result = args.first == '--blocks'
      ? compareBlocks(series('current'), series('base'))
      : compare(read(args.first), args.length == 2 ? read(args.last) : null);
  stdout.writeln(result.markdown);
  if (result.failed) exitCode = 1;
}
