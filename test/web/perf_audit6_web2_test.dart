// The sixth performance audit, batch "web2": what a field named `call` costs the app in a browser, counted.
//
// Each measurement prints one line, `PERF|<finding>|<what>|<number>|<unit>`. The counts are exact.
//
// dart2js lets whatever has a getter named `call` be called like a function, so the class (or the shape of record) gets
// a function for every shape of call anywhere in the app, each handing it on to the field. They are in the script the
// browser reads and sets up before the first frame, so this reads a build of it, where one is named:
//
//   node tool/build/build-web.mjs --app --out <folder>
//   UPLINK_WEB_BUILD=<folder> flutter test test/web/perf_audit6_web2_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/named_call.dart';

void perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

void main() {
  group('web21: an object with a getter named call', () {
    test('in the source', () {
      final places = gettersNamedCall();
      perf('web21', 'places that give an object a getter named call', places.length, 'places');
      // 26 classes and a record, in its type and where it is made: 28 before.
      expect(places, isEmpty);
    });

    test('which places count', () {
      for (final one in [
        'class A {\n final T call; }',
        'class A {\n final Widget chat, call; }',
        'class A {\n final int a = 1, call = 2; }',
        'abstract class A {\n T? get call; }',
        'mixin A on B {\n late void Function(int a) call; }',
        'enum A { a, b;\n final Map<String, int> call = {}; }',
        'final who =\n (id: f(id), call: s);',
        'final who = ValueNotifier<\n ({T call, String id})?>(null);',
      ]) {
        expect(linesNamedCall(one), [2], reason: one);
      }
      for (final none in [
        'class A { static final T call = 1; }',
        'class A { T call(int a) => b; }',
        'class A { A({T? call}) : _call = call; final T? _call; }',
        'class A { void f({T? call}) { final T call; g(call: call); } }',
        'enum A { a, call, b }',
        'T f() { final T call; final a = 1, call = a; }',
        'final f = ({T? call}) => g(call: call);',
        '// class A { final T call; }\nconst a = "class A { final T call; }";',
      ]) {
        expect(linesNamedCall(none), isEmpty, reason: none);
      }
    });

    final build = Platform.environment['UPLINK_WEB_BUILD'];
    test('in the script a browser reads', () {
      final script = Directory(build!).listSync().whereType<File>().singleWhere((f) => RegExp(r'^main\.dart(?:\.\w+)?\.js$').hasMatch(f.uri.pathSegments.last));
      // `$2$a$b(a,b){return this.c.$2$a$b(a,b)},` in a class, `this.gM()` in place of `this.c` in a record's.
      final handsOn = RegExp(r'^(\$[\w$]+)\(([\w$,]*)\)\{return this\.[\w$]+(?:\(\))?\.\1\(\2\)\}');
      final starts = RegExp(r'^[\w$.]+\.prototype=\{');
      var made = 0, bytes = 0;
      final each = <int>[];
      for (final line in latin1.decode(script.readAsBytesSync()).split('\n')) {
        if (starts.hasMatch(line)) {
          each.add(0);
        } else if (handsOn.hasMatch(line)) {
          made++;
          bytes += line.length + 1;
          each.last++;
        }
      }
      final many = each.where((n) => n > 100);
      perf('web21', 'functions in the script that only hand a call on to a field', made, 'functions');
      perf('web21', 'those functions', bytes, 'bytes');
      perf('web21', 'classes with more than a hundred of them', many.length, 'classes');
      perf('web21', 'the script', script.lengthSync(), 'bytes');
      for (final packed in ['gz', 'br']) {
        final file = File('${script.path}.$packed');
        if (file.existsSync()) perf('web21', 'the script as .$packed', file.lengthSync(), 'bytes');
      }
      // 27 classes with 846 each before. The few left are closures that do nothing but call another.
      expect(many, isEmpty);
      expect(made, lessThan(100));
    }, skip: build == null ? 'no web build named (UPLINK_WEB_BUILD)' : false);
  });
}
