// Run from apps/uplink, e.g. dart tool/ci/quality/dart_processing.dart HEAD^1
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

/// A review prompt, not a cost model. Only report calls on added lines.
Map<int, String> review(String source, Set<int> added) {
  final parsed = parseString(content: source, throwIfDiagnostics: false);
  final visitor = _Calls(
    added,
    (offset) => parsed.lineInfo.getLocation(offset).lineNumber,
  );
  parsed.unit.accept(visitor);
  return visitor.hits;
}

class _Calls extends RecursiveAstVisitor<void> {
  _Calls(this.added, this.lineAt);
  final Set<int> added;
  final int Function(int) lineAt;
  final hits = <int, String>{};

  @override
  void visitMethodInvocation(MethodInvocation node) {
    super.visitMethodInvocation(node);
    final name = node.methodName.name;
    final line = lineAt(node.methodName.offset);
    if (!added.contains(line)) return;
    final target = node.realTarget;
    if (name == 'runAside' ||
        name == 'compute' ||
        (target is SimpleIdentifier &&
            target.name == 'Isolate' &&
            (name == 'run' || name == 'spawn'))) {
      hits[line] = 'Background work';
    } else if (const {
      'encodeJpg',
      'encodePng',
      'decodeImage',
      'copyResize',
      'readAsBytesSync',
      'readAsStringSync',
    }.contains(name)) {
      hits[line] = 'Image processing or a whole-file read';
    } else if (const {
          'sort',
          'jsonDecode',
          'jsonEncode',
          'base64Decode',
          'base64Encode',
          'allMatches',
        }.contains(name) &&
        _onHotPath(node)) {
      hits[line] = 'Processing in a loop or render method';
    }
  }

  bool _onHotPath(AstNode node) {
    for (var p = node.parent; p != null; p = p.parent) {
      if (p is ForStatement ||
          p is ForElement ||
          p is WhileStatement ||
          p is DoStatement)
        return true;
      if (p is FunctionExpression || p is FunctionDeclaration) return false;
      if (p is MethodDeclaration)
        return const {
          'build',
          'paint',
          'performLayout',
          'buildTransitions',
        }.contains(p.name.lexeme);
    }
    return false;
  }
}

Set<int> addedLines(String patch) {
  final added = <int>{};
  for (final hunk in RegExp(
    r'^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@',
    multiLine: true,
  ).allMatches(patch)) {
    final first = int.parse(hunk[1]!);
    final count = int.parse(hunk[2] ?? '1');
    for (var i = 0; i < count; i++) {
      added.add(first + i);
    }
  }
  return added;
}

String _git(List<String> args) {
  final result = Process.runSync('git', args, stdoutEncoding: utf8);
  if (result.exitCode != 0)
    throw StateError('Unable to read the PR diff. Check the checkout depth.');
  return result.stdout as String;
}

String property(String value) =>
    Uri.encodeComponent(value).replaceAll('%2F', '/');

void main(List<String> args) {
  final base = args.single;
  final paths = _git([
    'diff',
    '--relative',
    '--name-only',
    '-z',
    '--diff-filter=ACMR',
    base,
    'HEAD',
    '--',
    'lib/',
  ]);
  var count = 0;
  for (final path in paths.split('\u0000')) {
    if (!path.endsWith('.dart') ||
        path.endsWith('.g.dart') ||
        path.endsWith('.freezed.dart') ||
        path.endsWith('_web.dart') ||
        path.endsWith('_stub.dart') ||
        path.startsWith('lib/web/') ||
        FileSystemEntity.isLinkSync(path))
      continue;
    final patch = _git([
      '--literal-pathspecs',
      'diff',
      '--relative',
      '--no-color',
      '--no-ext-diff',
      '-U0',
      base,
      'HEAD',
      '--',
      path,
    ]);
    final lines = addedLines(patch);
    if (lines.isEmpty) continue;
    final hits = review(File(path).readAsStringSync(), lines);
    for (final entry in hits.entries) {
      if (++count > 12) continue;
      print(
        '::warning file=apps/uplink/${property(path)},line=${entry.key},title=Dart processing review::'
        '${entry.value}. Check input size and frequency. For large workloads compare an existing native batch with Dart including transfer costs.',
      );
    }
  }
  print(
    'Dart processing review found $count candidate lines. Showing at most 12. No migration is required by this check.',
  );
}
