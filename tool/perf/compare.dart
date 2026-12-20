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

Comparison compare(Map<String, dynamic> current, Map<String, dynamic>? baseline) {
  final now = timings(current);
  final before = baseline == null ? <String, Timing>{} : timings(baseline);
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
    } else if ((a.median > b.median * 1.20 && a.median - b.median > 1000) || (a.p90 > b.p90 * 1.40 && a.p90 - b.p90 > 2000)) {
      result = 'slower';
      failed = true;
    }
    out.writeln('| $name | ${ms(a?.median)} | ${ms(b?.median)} | ${ms(a?.p90)} | ${ms(b?.p90)} | $result |');
  }
  return (markdown: out.toString(), failed: failed);
}

void main(List<String> args) {
  if (args.isEmpty || args.length > 2) throw ArgumentError('compare.dart CURRENT.json [PREVIOUS.json]');
  Map<String, dynamic> read(String path) => jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
  final result = compare(read(args.first), args.length == 2 ? read(args.last) : null);
  stdout.writeln(result.markdown);
  if (result.failed) exitCode = 1;
}
