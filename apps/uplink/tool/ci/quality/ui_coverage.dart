// Run from the app root with the tool/ci/quality package resolved.
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';

import '../../coverage.dart' show readLcov;

/// Inventory the actual render methods, including private State classes,
/// painters and render objects. Constructors and imports don't count as hits.
Iterable<({String name, int entry, int start, int end})> surfaces(String source) sync* {
  final parsed = parseString(content: source);
  int line(int offset) => parsed.lineInfo.getLocation(offset).lineNumber;
  for (final declaration in parsed.unit.declarations) {
    if (declaration is! ClassDeclaration) continue;
    final owner = declaration.namePart.typeName.lexeme;
    for (final member in declaration.body.members.whereType<MethodDeclaration>()) {
      if (member.body is EmptyFunctionBody || member.isStatic) continue;
      final method = member.name.lexeme;
      if (!const {'build', 'buildWithChild', 'paint', 'createRenderObject', 'performLayout', 'buildTransitions', 'buildPage'}.contains(method)) {
        continue;
      }
      if (!member.metadata.any((m) => m.name.name == 'override') && !(member.parameters?.toSource().contains('BuildContext') ?? false)) continue;
      yield (
        name: '$owner.$method',
        entry: line(member.metadata.firstOrNull?.offset ?? member.name.offset),
        start: line(member.body.offset),
        end: line(member.body.end - 1),
      );
    }
  }
}

/// A barrel export or palette of static constants has no executable lines.
bool _declarationsOnly(String source) =>
    parseString(content: source).unit.declarations
        .every((d) => d is ClassDeclaration && d.body.members.every((m) => m is FieldDeclaration && m.isStatic && m.fields.isConst));

Map<String, dynamic> audit(Map<String, String> sources, Map<String, Map<int, int>> lcov, {Map<String, dynamic>? previous}) {
  final methods = <String, dynamic>{};
  final files = <String, dynamic>{};
  final regressions = <String>[];
  final before = previous?['methods'] as Map?;
  if (previous != null && (previous['schema'] != 1 || before == null || before.isEmpty)) {
    throw const FormatException('Invalid UI baseline');
  }
  for (final path in sources.keys.toList()..sort()) {
    final lines = lcov[path] ?? const <int, int>{};
    final members = surfaces(sources[path]!).toList();
    if (members.isEmpty && !path.startsWith('lib/ui/') && !path.startsWith('lib/desktop/ui/') && !path.startsWith('lib/kit/')) continue;
    final missing = [
      for (final n in lines.keys)
        if (lines[n] == 0) n,
    ]..sort();
    files[path] = {
      'lines': lines.length,
      'hit': lines.length - missing.length,
      'missed': missing,
      if (lines.isEmpty && members.isEmpty && _declarationsOnly(sources[path]!)) 'declarationsOnly': true,
    };
    for (final m in members) {
      final key = '$path#${m.name}';
      var total = 0, hit = 0;
      for (var n = m.start; n <= m.end; n++) {
        final count = lines[n];
        if (count == null) continue;
        total++;
        if (count > 0) hit++;
      }
      // A build returning a const widget can have only the entry counter,
      // which the Dart VM places on @override. Never use a constructor hit.
      final entryOnly = total == 0 && lines.containsKey(m.entry);
      if (entryOnly) {
        total = 1;
        if (lines[m.entry]! > 0) hit++;
      }
      // Keep a regression red until fixed, including when it was introduced
      // by a brand-new component. No data is never equivalent to coverage.
      final old = before?[key] as Map?;
      final required = hit > 0 || old?['required'] == true || (before != null && old == null);
      if (required && hit == 0) regressions.add(key);
      methods[key] = {'line': m.start, 'lines': total, 'hit': hit, 'required': required, if (entryOnly) 'entryLine': m.entry};
    }
  }
  if (methods.isEmpty) throw StateError('No UI methods discovered');
  return {'schema': 1, 'methods': methods, 'files': files, 'regressions': regressions};
}

String summary(Map<String, dynamic> data) {
  final methods = data['methods'] as Map<String, dynamic>;
  final files = data['files'] as Map<String, dynamic>;
  final regressions = data['regressions'] as List;
  final missed = methods.keys.where((k) => methods[k]['hit'] == 0).toList();
  final unknown = missed.where((k) => methods[k]['lines'] == 0).length;
  final loc = files.values.fold<int>(0, (sum, f) => sum + (f['lines'] as int));
  final covered = files.values.fold<int>(0, (sum, f) => sum + (f['hit'] as int));
  final absent = files.keys.where((k) => files[k]['lines'] == 0 && files[k]['declarationsOnly'] != true).toList();
  final byGap = files.keys.toList()..sort((a, b) => (files[b]['missed'] as List).length.compareTo((files[a]['missed'] as List).length));
  return [
    '### UI coverage',
    '',
    '${methods.length - missed.length} of ${methods.length} render methods reached. '
        '${missed.length - unknown} unexecuted, $unknown without line data. '
        '${regressions.length} new or previously reached methods missing.',
    '',
    '$covered of $loc measured UI lines executed. ${absent.length} UI files lack executable line data.',
    for (final k in absent.take(10)) '- No line data for `$k`',
    '',
    'A hit requires a body line or, for bodies without counters, a method entry. This measures execution only. The JSON lists every method and missed file line.',
    '',
    if (regressions.isNotEmpty) ...[for (final k in regressions.take(30)) '- Missing `$k`', ''],
    '| Largest gaps | Hit | Measured |',
    '|---|---:|---:|',
    for (final k in byGap.where((k) => files[k]['missed'].isNotEmpty).take(25)) '| `$k` | ${files[k]['hit']} | ${files[k]['lines']} |',
    '',
  ].join('\n');
}

bool passes(Map<String, dynamic> data, {bool requireMethods = false, bool strict = false}) {
  final methods = (data['methods'] as Map).values;
  if (methods.every((m) => m['hit'] == 0) || (data['regressions'] as List).isNotEmpty) return false;
  if ((strict || requireMethods) && methods.any((m) => m['hit'] == 0)) return false;
  return !strict ||
      (data['files'] as Map).values.every((f) => f['declarationsOnly'] == true || f['lines'] > 0 && f['hit'] == f['lines']);
}

/// What [passes] refuses, a line each. The summary goes to the run's page, which a job's log doesn't show.
List<String> refused(Map<String, dynamic> data, {bool requireMethods = false, bool strict = false}) => [
  for (final key in data['regressions'] as List) 'Render method not reached again: $key',
  if (strict || requireMethods)
    for (final m in (data['methods'] as Map).entries)
      if (m.value['hit'] == 0) 'Render method not reached: ${m.key}',
  if (strict)
    for (final f in (data['files'] as Map).entries)
      if (f.value['declarationsOnly'] != true)
        if (f.value['lines'] == 0) 'No line data: ${f.key}' else if ((f.value['missed'] as List).isNotEmpty) 'Lines not run: ${f.key}:${(f.value['missed'] as List).join(',')}',
];

void main(List<String> args) {
  final inventory = args.length == 2 && args.first == '--inventory';
  final strict = args.contains('--strict');
  final requireMethods = args.contains('--require-methods');
  final positional = inventory ? [args.last, '-'] : args.where((a) => a != '--strict' && a != '--require-methods').toList();
  if (!inventory && positional.length < 3) {
    throw ArgumentError('ui_coverage.dart [--require-methods|--strict] OUT.json PREVIOUS.json|- LCOV.info ...');
  }
  final output = File(positional.first);
  final previous = positional[1] == '-' ? null : jsonDecode(File(positional[1]).readAsStringSync()) as Map<String, dynamic>;
  final lines = <String, Map<int, int>>{};
  for (final name in positional.skip(2)) {
    final input = readLcov(File(name).readAsLinesSync());
    if (input.values.every((v) => v.isEmpty)) throw FormatException('No line data in $name');
    for (final file in input.entries) {
      final dest = lines.putIfAbsent(file.key, () => {});
      file.value.forEach((line, count) => dest[line] = (dest[line] ?? 0) + count);
    }
  }
  final sources = {
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('.dart') && !file.path.endsWith('.g.dart')) file.path.replaceAll(r'\', '/'): file.readAsStringSync(),
  };
  final data = audit(sources, lines, previous: previous);
  output.parent.createSync(recursive: true);
  if (inventory) {
    final methods = data['methods'] as Map;
    output.writeAsStringSync(jsonEncode({for (final e in methods.entries) e.key: e.value['line']}));
    stdout.writeln('${methods.length} render methods, ${(data['files'] as Map).length} UI files. No execution data.');
    return;
  }
  output.writeAsStringSync(jsonEncode(data));
  stdout.writeln(summary(data));
  if (!passes(data, requireMethods: requireMethods, strict: strict)) {
    refused(data, requireMethods: requireMethods, strict: strict).forEach(stderr.writeln);
    exitCode = 1;
  }
}
