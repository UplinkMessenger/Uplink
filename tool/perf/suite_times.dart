import 'dart:convert';
import 'dart:io';

/// Compare the same successful test on two releases. A case includes setup,
/// IO and runner load. These observations guide profiling, separate from
/// the repeated screen measurements in compare.dart.
typedef Case = ({String path, String name});

Map<Case, int> _passing(Map<String, dynamic> suite) {
  final times = <Case, int>{};
  for (final file in suite['files'] as List) {
    for (final row in file['tests'] as List) {
      if (row[1] != 'p') continue;
      final key = (path: file['path'] as String, name: row[0] as String);
      times[key] = (times[key] ?? 0) + (row[2] as int);
    }
  }
  return times;
}

String changes(Map<String, dynamic> current, Map<String, dynamic>? previous) {
  final now = _passing(current);
  final before = previous == null ? <Case, int>{} : _passing(previous);
  final matched = now.keys.toSet().intersection(before.keys.toSet());
  int delta(Case key) => now[key]! - before[key]!;
  final slower = matched.where((key) => delta(key) > 500 && now[key]! > before[key]! * 1.5).toList()..sort((a, b) => delta(b).compareTo(delta(a)));
  final out = StringBuffer('### Test duration changes\n\n')
    ..writeln(
      '${matched.length} passing cases compared. ${now.length - matched.length} have no passing baseline. '
      '${before.length - matched.length} earlier passes have no current passing result.',
    )
    ..writeln()
    ..writeln(
      'These times include setup, network and runner load. Investigate cases over 50% and 500 ms slower. '
      '${slower.length} crossed both thresholds.',
    );
  if (slower.isNotEmpty) {
    out.writeln('\n| Test | Prior ms | Current ms |\n|---|---:|---:|');
    for (final key in slower.take(25)) {
      final name = '${key.path} · ${key.name}'.replaceAll(RegExp(r'[\r\n|`]'), ' ');
      out.writeln('| `$name` | ${before[key]} | ${now[key]} |');
    }
  }
  return out.toString();
}

void main(List<String> args) {
  if (args.length != 3) throw ArgumentError('suite_times.dart unit|e2e CURRENT.json PREVIOUS.json');
  Map<String, dynamic>? read(String path) => jsonDecode(File(path).readAsStringSync())[args.first] as Map<String, dynamic>?;
  final prior = File(args.last);
  stdout.writeln(changes(read(args[1])!, prior.existsSync() ? read(prior.path) : null));
}
