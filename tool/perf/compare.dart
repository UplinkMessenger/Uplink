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

/// Each block is a fresh process. A stall in one process can skew a 15-sample
/// p90. Use the middle estimate of each statistic across three fixed blocks.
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
  int middle(String name, int Function(Timing) stat) => (blocks.map((b) => stat(b[name]!)).toList()..sort())[1];
  return {
    for (final name in blocks.first.keys)
      name: (median: middle(name, (t) => t.median), p90: middle(name, (t) => t.p90)),
  };
}

Comparison compareBlocks(List<Report> current, List<Report> baseline) {
  final now = blockTimings(current), before = blockTimings(baseline);
  final summary = _compare(current.first, baseline.first, now, before);
  final out = StringBuffer(summary.markdown)
    ..writeln()
    ..writeln('Medians and p90s each use the middle of three block estimates (15 samples per block).')
    ..writeln()
    ..writeln('#### Individual block alerts');
  for (var i = 0; i < current.length; i++) {
    final a = timings(current[i]), b = timings(baseline[i]);
    final alerts = [for (final name in b.keys) if (a.containsKey(name) && _slower(a[name]!, b[name]!)) name];
    out.writeln('- Block ${i + 1} · ${alerts.isEmpty ? 'none' : alerts.join(', ')}');
  }
  return (markdown: out.toString(), failed: summary.failed);
}

bool _slower(Timing a, Timing b) =>
    (a.median > b.median * 1.20 && a.median - b.median > 1000) || (a.p90 > b.p90 * 1.40 && a.p90 - b.p90 > 2000);

Comparison compare(Report current, Report? baseline) =>
    _compare(current, baseline, timings(current), baseline == null ? {} : timings(baseline));

Comparison _compare(Report current, Report? baseline, Map<String, Timing> now, Map<String, Timing> before) {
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
    } else if (_slower(a, b)) {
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
