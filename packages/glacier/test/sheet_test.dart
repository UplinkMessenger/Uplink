// The token sheet's parser (lib/src/tokens/sheet.dart): which rules it keeps, what each asks, and their order; and
// the kit's own stylesheet read whole.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:glacier/token_sheet.dart';

void main() {
  test('custom properties are kept, on one line, and other declarations are not', () {
    final sheet = TokenSheet.parse('''
      /* a comment { with: braces } */
      :root {
        --glacier-space-2: 8px;
        --shadow: 0 1px 2px
                  rgb(0 0 0 / 0.2);
        color: red;
      }
    ''');
    expect(sheet.rules.length, 1);
    expect(sheet.rules.single.declarations, {'--glacier-space-2': '8px', '--shadow': '0 1px 2px rgb(0 0 0 / 0.2)'});
    expect(sheet.rules.single.conditions, isEmpty);
    expect(sheet.rules.single.matches(const {}, const {}), isTrue);
  });

  test('attributes, negated attributes and classes are what a rule asks', () {
    final sheet = TokenSheet.parse('''
      [data-theme='dark'] { --a: 1; }
      :root:not([data-accent]) { --b: 2; }
      .app-inverse { --c: 3; }
      [data-split] { --d: 4; }
    ''');
    TokenRule of(String name) => sheet.rules.singleWhere((r) => r.declarations.containsKey(name));
    expect(of('--a').matches({'theme': 'dark'}, {}), isTrue);
    expect(of('--a').matches({'theme': 'light'}, {}), isFalse);
    expect(of('--b').matches({}, {}), isTrue);
    expect(of('--b').matches({'accent': 'red'}, {}), isFalse);
    expect(of('--c').matches({}, {'app-inverse'}), isTrue);
    expect(of('--c').matches({}, {}), isFalse);
    expect(of('--d').matches({'split': ''}, {}), isTrue);
    expect(of('--a').asksFor({'theme'}, {}), isTrue);
    expect(of('--a').asksFor({'accent'}, {}), isFalse);
    expect(of('--b').asksFor({'accent'}, {}), isFalse, reason: 'a :not asks for nothing a scope brings');
  });

  test('a selector list is a rule for each, and one with an element in it is left out', () {
    final sheet = TokenSheet.parse('''
      [data-theme='dark'], .night { --a: 1; }
      button { --b: 2; }
      :root:hover { --c: 3; }
    ''');
    expect(sheet.rules.length, 2);
    expect(sheet.rules.every((r) => r.declarations.containsKey('--a')), isTrue);
  });

  test('rules are in cascade order: fewer simple selectors first, then as written', () {
    final sheet = TokenSheet.parse('''
      [data-theme='dark'][data-accent='red'] { --x: both; }
      [data-theme='dark'] { --x: dark; }
      :root { --x: root; }
      [data-accent='red'] { --x: red; }
    ''');
    expect(sheet.rules.map((r) => r.declarations['--x']), ['dark', 'root', 'red', 'both']);
    expect(sheet.rules.map((r) => r.specificity), [1, 1, 1, 2]);
  });

  test('later sheets come after earlier ones at the same weight', () {
    final sheet = TokenSheet.parseAll([':root { --x: first; }', ':root { --x: second; }']);
    expect(sheet.rules.map((r) => r.declarations['--x']), ['first', 'second']);
  });

  test('of the at-rules only reduced motion is gone into', () {
    final sheet = TokenSheet.parse('''
      @import url("other.css");
      @media (prefers-reduced-motion: reduce) { :root { --motion: 0ms; } }
      @media (prefers-color-scheme: dark) { :root { --scheme: dark; } }
      @keyframes spin { from { --k: 0; } to { --k: 1; } }
      :root { --motion: 120ms; }
    ''');
    expect(sheet.rules.length, 2);
    expect(sheet.rules.where((r) => r.reducedMotion).single.declarations, {'--motion': '0ms'});
    expect(sheet.rules.any((r) => r.declarations.containsKey('--scheme') || r.declarations.containsKey('--k')), isFalse);
  });

  test("the last compound's own conditions are the rule's subject", () {
    final sheet = TokenSheet.parse('''
      [data-theme='dark'][data-accent='red'] { --one: element; }
      [data-theme='dark'] [data-hue] { --two: elements; }
    ''');
    TokenRule of(String name) => sheet.rules.singleWhere((r) => r.declarations.containsKey(name));
    expect(of('--one').subject!.map((c) => c.key), ['theme', 'accent']);
    expect(of('--two').subject!.map((c) => c.key), ['hue']);
    expect(of('--one').aboutScope({'accent'}, {}), isFalse);
    expect(of('--one').aboutScope({'accent', 'theme'}, {}), isTrue);
    expect(of('--two').aboutScope({'hue'}, {}), isTrue);
  });

  test('kept rules make the same sheet', () {
    final parsed = TokenSheet.parse(':root { --a: 1; } [data-theme="dark"] { --a: 2; }');
    final kept = TokenSheet.kept(parsed.rules);
    expect(kept.rules.map((r) => r.declarations), parsed.rules.map((r) => r.declarations));
  });

  test("the kit's own stylesheet is read: tokens at the root, and a dark theme over them", () {
    final sheet = TokenSheet.parse(File('assets/css/tokens.css').readAsStringSync());
    expect(sheet.rules.length, greaterThan(10));
    final root = <String, String>{};
    final dark = <String, String>{};
    for (final rule in sheet.rules.where((r) => !r.reducedMotion)) {
      if (rule.matches(const {'theme': 'light'}, const {})) root.addAll(rule.declarations);
      if (rule.matches(const {'theme': 'dark'}, const {})) dark.addAll(rule.declarations);
    }
    expect(root.keys.where((k) => k.startsWith('--glacier-space-')), isNotEmpty);
    expect(root.keys.every((k) => k.startsWith('--')), isTrue);
    expect(dark.entries.any((e) => root[e.key] != e.value), isTrue, reason: 'dark changes nothing');
    expect(sheet.rules.any((r) => r.reducedMotion), isTrue);
  });
}
