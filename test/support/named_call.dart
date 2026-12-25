/// Finds what gives an object a getter named `call`: for the guard that keeps the app without one
/// (test/source_guards_test.dart, which says what one costs) and for what they cost (test/web/perf_audit6_web2_test.dart).
library;

import 'dart:io';

/// Every such place in the app's code and its packages', as `path:line`.
List<String> gettersNamedCall() {
  final roots = [Directory('lib'), for (final p in Directory('packages').listSync().whereType<Directory>()) Directory('${p.path}/lib')];
  final files = [for (final root in roots) ...root.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))];
  if (files.length < 300) throw StateError('only ${files.length} files to read: run from the repository root');
  return [
    for (final file in files)
      for (final line in linesNamedCall(file.readAsStringSync())) '${file.path.replaceAll('\\', '/')}:$line',
  ]..sort();
}

/// The lines of [source] that give an object a getter named `call`: a class's field or getter, or a record's named
/// field, in its type and where one is made. A static, a value of an enum, a method, a parameter and a local give none.
///
/// Read by its brackets and not line by line, since `final _Call call;` is a class's field or a function's local by
/// what it stands in.
List<int> linesNamedCall(String source) {
  if (!source.contains('call')) return const [];
  // Comments and strings blanked, each line where it was: what is left is code.
  final code = source.replaceAllMapped(_words, (m) => m[0]!.replaceAll(RegExp(r'[^\n]'), ' '));
  final found = <int>[];
  // What each bracket open here holds, where the member or the statement being read in it begins, and how many were
  // found before it.
  final open = [(_In.file, 0, 0)];
  for (final m in _marks.allMatches(code)) {
    final (holds, from, had) = open.last;
    void push(_In what) => open.add((what, m.end, found.length));
    String before() => code.substring(from, m.start).trimRight();
    bool next(String pattern) => RegExp('\\s*(?:$pattern)').matchAsPrefix(code, m.end) != null;
    // A name's place in a record: the first there, or after a comma.
    bool begins() => before().isEmpty || before().endsWith(',');
    switch (m[0]!) {
      case '':
        // A top-level declaration, whatever a string with others in it did to the brackets before it.
        open
          ..clear()
          ..add((_In.file, m.start, 0));
      case '(':
        // After a name it holds what a function takes or is given; else it may be a record.
        push(RegExp(r'(?:[\w$\])!]|[^=]>)$').hasMatch(code.substring(m.start < 2 ? 0 : m.start - 2, m.start)) ? _In.other : _In.round);
      case '{' when holds == _In.file:
        final kind = RegExp(r'\b(?:class|mixin|enum)\b').firstMatch(before())?[0];
        push(kind == null ? _In.other : kind == 'enum' ? _In.cases : _In.members);
      case '{' when holds == _In.round && begins():
        push(_In.named);
      case '{' || '[':
        push(_In.other);
      case ')' || ']' || '}':
        if (open.length > 1) open.removeLast();
        // A closure's parameters, not a record's fields.
        if (holds == _In.named && next(r'\)\s*(?:=>|\{|async\b|sync\b)')) found.length = had;
        if (m[0] == '}') open.last = (open.last.$1, m.end, open.last.$3);
      case ';':
        // After an enum's values, its members.
        open.last = (holds == _In.cases ? _In.members : holds, m.end, had);
      case _ when holds == _In.members:
        final head = before();
        final field = head.isNotEmpty && (head.endsWith(',') || !head.contains('=')) && next('[;,]|=(?![=>])');
        if (!head.contains(RegExp(r'\bstatic\b')) && (field || head.endsWith(' get'))) found.add(m.start);
      case _ when holds == _In.round ? begins() && next(':') : holds == _In.named && next('[,}]'):
        found.add(m.start);
    }
  }
  return [for (final at in found) '\n'.allMatches(source.substring(0, at)).length + 1];
}

/// What a bracket holds: the file (none is open), a class's members, an enum's values, a record's fields (or what a
/// closure takes, or an expression), those of them in braces, or anything else.
enum _In { file, members, cases, round, named, other }

final _words = RegExp("'''[\\s\\S]*?'''|\"\"\"[\\s\\S]*?\"\"\"|'(?:\\\\.|[^'\\\\\\n])*'|\"(?:\\\\.|[^\"\\\\\\n])*\"|//[^\\n]*|/\\*[\\s\\S]*?\\*/");
final _marks = RegExp(r'^(?=[\w@])|[(){}\[\];]|(?<![\w$])call(?![\w$])', multiLine: true);
