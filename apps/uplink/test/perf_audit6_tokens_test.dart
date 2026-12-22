// The sixth performance audit, batch "tokens": what the design tokens (packages/glacier's Tokens and GlacierScope)
// cost each face, file badge and token read, counted.
//
// Each measurement prints one line, `PERF|<finding>|<what>|<number>|<unit>`. The counts are exact (debug-only
// counters in Tokens and avatar.dart, and Tokens.debugOnRead); the times are a median of several runs on whatever
// machine this is and are printed only, never held to.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/file_kinds.dart';
import 'package:ghost_messaging/kit/settings_css.dart' show appendTokenRules;
import 'package:ghost_messaging/kit/settings_kit.dart';
import 'package:ghost_messaging/sms.dart' show Person;
import 'package:ghost_messaging/ui/circles/new_circle.dart' show circleHueInk;
import 'package:ghost_messaging/ui/common/avatar.dart';
import 'package:ghost_messaging/ui/files_space/file_badge.dart';
import 'package:ghost_messaging/ui/shell.dart' show AppShell;
import 'package:glacier/glacier.dart';

import 'support/list_harness.dart';

void perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

/// The twelve colours a face can have (lib/ui/common/avatar.dart).
const hues = ['blue', 'purple', 'coral', 'green', 'amber', 'indigo', 'orange', 'cyan', 'rose', 'mint', 'magenta', 'slate'];

/// The two colours every face and badge asks its scope for (lib/kit/settings_kit.dart).
const hueInk = 'var(--hue, var(--app-ink))';
const hueWash = 'color-mix(in srgb, var(--hue, var(--app-ink)) 16%, transparent)';

/// [n] people with numbers of their own and a name, no picture.
List<Person> people(int n) => [for (var i = 0; i < n; i++) Person(address: '+1555${(1000000 + i * 7919).toString()}', name: 'Ada ${String.fromCharCode(65 + i % 26)}ell')];

/// The theme over [child], as the app's root has it, and the tokens it made.
Future<Tokens> pumpThemed(WidgetTester tester, TokenSheet sheet, Widget child, {String theme = 'dark'}) async {
  late Tokens root;
  await tester.pumpWidget(Directionality(
    textDirection: TextDirection.ltr,
    child: GlacierTheme(
      sheet: sheet,
      attrs: {'platform': 'desktop', 'theme': theme},
      child: Builder(builder: (context) {
        root = context.tokens;
        return child;
      }),
    ),
  ));
  return root;
}

/// Everything in [children] mounted at once, as a list that has them all on the screen.
Widget all(List<Widget> children) => SingleChildScrollView(child: Wrap(children: children));

/// What mounting [faces] under a theme already built costs: scopes made, and expressions read rather than remembered.
Future<({int scopes, int colors, int lens})> mountCost(WidgetTester tester, TokenSheet sheet, List<Widget> faces) async {
  tester.view.physicalSize = const Size(1600, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await pumpThemed(tester, sheet, const SizedBox());
  final reads = <String, int>{};
  Tokens.debugOnRead = (kind) => reads[kind] = (reads[kind] ?? 0) + 1;
  addTearDown(() => Tokens.debugOnRead = null);
  final before = Tokens.debugScopesMade;
  await pumpThemed(tester, sheet, all(faces));
  Tokens.debugOnRead = null;
  return (scopes: Tokens.debugScopesMade - before, colors: reads['color'] ?? 0, lens: reads['len'] ?? 0);
}

/// The middle of [runs] timings of [body], in microseconds.
double medianMicros(void Function() body, {int runs = 9}) {
  final times = <int>[];
  for (var i = 0; i < runs; i++) {
    final watch = Stopwatch()..start();
    body();
    times.add(watch.elapsedMicroseconds);
  }
  times.sort();
  return times[times.length ~/ 2].toDouble();
}

/// The fill of a face's disc and the colour of its letters, as drawn.
({Color? wash, Color? ink}) drawnFace(WidgetTester tester, Finder avatar) {
  final box = tester.widget<Container>(find.descendant(of: avatar, matching: find.byType(Container)).first);
  final letters = tester.widget<Text>(find.descendant(of: avatar, matching: find.byType(Text)).first);
  return (wash: (box.decoration! as BoxDecoration).color, ink: letters.style!.color);
}

/// A colour's name for an address and a face's letters as they were worked out before they were remembered
/// (lib/ui/common/avatar.dart at the audit's commit), to hold the remembered ones to.
String hueForAsWritten(String address) {
  final digits = address.replaceAll(RegExp(r'[^0-9a-zA-Z]'), '');
  final key = digits.length > 10 ? digits.substring(digits.length - 10) : digits;
  var h = 0;
  for (final c in key.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return hues[h % hues.length];
}

String initialsAsWritten(String label) {
  final words = label.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty && RegExp(r'[A-Za-z]').hasMatch(w[0])).toList();
  if (words.isEmpty) return '';
  if (words.length == 1) return words[0][0].toUpperCase();
  return (words.first[0] + words.last[0]).toUpperCase();
}

/// `Tokens.resolve` as it was written at the audit's commit (a pattern tried before every character), over the
/// public reads: what the quicker one must still answer, letter for letter.
String resolveAsWritten(Tokens t, Map<String, String> env, String value) {
  if (!value.contains('var(') && !value.contains('env(')) return value;
  final out = StringBuffer();
  var i = 0;
  while (i < value.length) {
    final isVar = value.startsWith('var(', i), isEnv = value.startsWith('env(', i);
    final wordBefore = i > 0 && RegExp(r'[\w-]').hasMatch(value[i - 1]);
    if ((!isVar && !isEnv) || wordBefore) {
      out.write(value[i]);
      i++;
      continue;
    }
    var depth = 1, end = i + 4;
    while (end < value.length && depth > 0) {
      if (value[end] == '(') depth++;
      if (value[end] == ')') depth--;
      end++;
    }
    final inner = value.substring(i + 4, end - 1);
    var comma = -1, d = 0;
    for (var k = 0; k < inner.length && comma < 0; k++) {
      if (inner[k] == '(') d++;
      if (inner[k] == ')') d--;
      if (inner[k] == ',' && d == 0) comma = k;
    }
    final name = (comma < 0 ? inner : inner.substring(0, comma)).trim();
    final fallback = comma < 0 ? null : inner.substring(comma + 1).trim();
    var found = isEnv ? env[name] : t.raw(name);
    found ??= fallback == null ? null : resolveAsWritten(t, env, fallback);
    out.write(found ?? '');
    i = end;
  }
  return out.toString();
}

void main() {
  // cosmetics4, convlist7, spaces26, lens-layout1: one finding reported four times. Every GlacierScope mounted, and
  // every helper that asks for a hue's ink, made its own Tokens: a pass over every rule of the sheet, and nothing
  // remembered from the last scope of the same colour.
  group('a scope of the same colour as another', () {
    testWidgets('cosmetics4: 60 faces mounted', (tester) async {
      final sheet = await loadSheet(tester);
      final cost = await mountCost(tester, sheet, [for (final p in people(60)) Avatar(people: [p], presence: false)]);
      expect(find.byType(Avatar), findsNWidgets(60));
      perf('cosmetics4', 'scopes made (each a pass over all ${sheet.rules.length} rules) to mount 60 faces', cost.scopes, 'Tokens');
      perf('cosmetics4', 'colour expressions resolved and parsed to mount 60 faces', cost.colors, 'reads');
      // One scope for each colour, and its two colours read once: 60 and 120 before scopes were kept.
      expect(cost.scopes, lessThanOrEqualTo(hues.length));
      expect(cost.colors, lessThanOrEqualTo(hues.length * 2));
    });

    testWidgets('convlist7: 120 faces mounted', (tester) async {
      final sheet = await loadSheet(tester);
      final cost = await mountCost(tester, sheet, [for (final p in people(120)) Avatar(people: [p], presence: false, size: 32)]);
      expect(find.byType(Avatar), findsNWidgets(120));
      perf('convlist7', 'scopes made to mount 120 faces', cost.scopes, 'Tokens');
      perf('convlist7', 'colour expressions resolved and parsed to mount 120 faces', cost.colors, 'reads');
      perf('convlist7', 'length expressions worked out to mount 120 faces', cost.lens, 'reads');
      // 120 and 240 before scopes were kept.
      expect(cost.scopes, lessThanOrEqualTo(hues.length));
      expect(cost.colors, lessThanOrEqualTo(hues.length * 2));
    });

    testWidgets('spaces26: 200 file badges mounted', (tester) async {
      final sheet = await loadSheet(tester);
      const kinds = FileKind.values;
      final cost = await mountCost(tester, sheet, [for (var i = 0; i < 200; i++) FileBadge(kind: kinds[i % kinds.length], size: 24)]);
      expect(find.byType(FileBadge), findsNWidgets(200));
      perf('spaces26', 'scopes made to mount 200 file badges of ${kinds.length} kinds', cost.scopes, 'Tokens');
      perf('spaces26', 'colour expressions resolved and parsed to mount 200 file badges', cost.colors, 'reads');
      // One scope for each kind's colour: 200 and 400 before scopes were kept.
      expect(cost.scopes, lessThanOrEqualTo(kinds.length));
      expect(cost.colors, lessThanOrEqualTo(kinds.length * 2));
    });

    testWidgets('lens-layout1: a hue\'s ink asked for at every build', (tester) async {
      final sheet = await loadSheet(tester);
      final root = Tokens.root(sheet, attrs: const {'platform': 'desktop', 'theme': 'dark'});
      // A row's name in its role's colour (lib/ui/circles/new_circle.dart), asked at each build of each row.
      var before = Tokens.debugScopesMade;
      for (var i = 0; i < 10000; i++) {
        circleHueInk(root, 'blue');
      }
      perf('lens-layout1', 'scopes made by 10,000 asks for one hue\'s ink (circleHueInk)', Tokens.debugScopesMade - before, 'Tokens');
      // 10,000 before scopes were kept.
      expect(Tokens.debugScopesMade - before, 1);

      // 200 scopes over the twelve hues, each read for its two colours, as 200 faces are.
      final fresh = Tokens.root(sheet, attrs: const {'platform': 'desktop', 'theme': 'dark'});
      var colors = 0;
      Tokens.debugOnRead = (kind) => colors += kind == 'color' ? 1 : 0;
      addTearDown(() => Tokens.debugOnRead = null);
      before = Tokens.debugScopesMade;
      for (var i = 0; i < 200; i++) {
        final scope = fresh.child(attrs: {'hue': hues[i % hues.length]});
        scope.colorOf(hueInk);
        scope.colorOf(hueWash);
      }
      Tokens.debugOnRead = null;
      perf('lens-layout1', 'scopes made for 200 hue scopes over 12 hues', Tokens.debugScopesMade - before, 'Tokens');
      perf('lens-layout1', 'colour expressions resolved and parsed for 200 hue scopes over 12 hues', colors, 'reads');
      perf('lens-layout1', 'an equal scope asked twice is the same Tokens', identical(fresh.child(attrs: {'hue': 'blue'}), fresh.child(attrs: {'hue': 'blue'})) ? 1 : 0, '1 = yes');
      // 200 and 400 before scopes were kept, and never the same Tokens twice.
      expect(Tokens.debugScopesMade - before, hues.length);
      expect(colors, hues.length * 2);
      expect(fresh.child(attrs: {'hue': 'blue'}), same(fresh.child(attrs: {'hue': 'blue'})));

      // A noisy timing, for scale only.
      final micros = medianMicros(() {
        for (var i = 0; i < 10000; i++) {
          settingsHue(root.child(attrs: const {'hue': 'blue'}));
        }
      });
      perf('lens-layout1', 'one ask for a hue\'s ink, median of 9 runs of 10,000 (noisy, debug VM)', (micros / 10000 * 1000).round(), 'ns');
    });
  });

  // A scope kept must still be the scope asked for: nothing drawn in another's colours, and nothing left as it was
  // when what it is drawn from changes.
  group('a kept scope is the one asked for', () {
    /// Tokens made alone from what [root] was made from, with nothing kept: what a scope read before any were kept.
    Tokens alone(Tokens root) => Tokens.root(root.sheet, attrs: root.attrs, reducedMotion: root.reducedMotion, css: root.css, typography: root.typography);

    /// One person for each of the twelve colours.
    List<Person> onePerHue() {
      final found = <String, Person>{};
      for (final p in people(400)) {
        found.putIfAbsent(hueFor(p.address), () => p);
      }
      expect(found.keys.toSet(), hues.toSet());
      return [for (final hue in hues) found[hue]!];
    }

    testWidgets('every colour of face is drawn in its own colours, light and dark', (tester) async {
      final sheet = await loadSheet(tester);
      final crowd = onePerHue();
      final seen = <String, Set<Color>>{};
      for (final theme in ['light', 'dark']) {
        // Two of each, so the second of a colour is drawn from the scope the first one made.
        final root = await pumpThemed(tester, sheet, all([for (final p in [...crowd, ...crowd]) Avatar(people: [p], presence: false)]), theme: theme);
        for (var i = 0; i < crowd.length * 2; i++) {
          final hue = hues[i % hues.length];
          final scope = alone(root).child(attrs: {'hue': hue});
          final face = drawnFace(tester, find.byType(Avatar).at(i));
          expect(face.ink, scope.colorOf(hueInk), reason: '$hue, $theme');
          expect(face.wash, scope.colorOf(hueWash), reason: '$hue, $theme');
          (seen[theme] ??= {}).add(face.ink!);
        }
      }
      // Twelve inks on each side, and none of the dark side's on the light one: the theme changed, and every face
      // with it.
      expect(seen['light'], hasLength(hues.length));
      expect(seen['dark'], hasLength(hues.length));
      expect(seen['light']!.intersection(seen['dark']!), isEmpty);
      // settings.css's own: slate is #4a5a70 on a light page and #8fa3bf on a dark one.
      expect(seen['light']!.map((c) => c.toARGB32()), contains(0xFF4A5A70));
      expect(seen['dark']!.map((c) => c.toARGB32()), contains(0xFF8FA3BF));
    });

    testWidgets('a face that becomes another person is drawn in that person\'s colour', (tester) async {
      final sheet = await loadSheet(tester);
      final crowd = onePerHue();
      final who = ValueNotifier(crowd[0]);
      addTearDown(who.dispose);
      final root = await pumpThemed(tester, sheet, ValueListenableBuilder<Person>(valueListenable: who, builder: (context, p, _) => Center(child: Avatar(people: [p], presence: false))));
      for (final (i, p) in crowd.indexed) {
        who.value = p;
        await tester.pump();
        expect(drawnFace(tester, find.byType(Avatar)).ink, alone(root).child(attrs: {'hue': hues[i]}).colorOf(hueInk), reason: hues[i]);
      }
      // And back to the first, whose scope was kept all the while.
      who.value = crowd[0];
      await tester.pump();
      expect(drawnFace(tester, find.byType(Avatar)).ink, alone(root).child(attrs: {'hue': hues[0]}).colorOf(hueInk));
    });

    testWidgets('scopes that differ are different scopes', (tester) async {
      final sheet = await loadSheet(tester);
      final root = Tokens.root(sheet, attrs: const {'platform': 'desktop', 'theme': 'dark'});
      final blue = root.child(attrs: {'hue': 'blue'});
      expect(root.child(attrs: {'hue': 'rose'}), isNot(same(blue)));
      expect(settingsHue(root.child(attrs: {'hue': 'rose'})), isNot(settingsHue(blue)));
      for (final hue in hues) {
        expect(settingsHue(root.child(attrs: {'hue': hue})), settingsHue(alone(root).child(attrs: {'hue': hue})), reason: hue);
      }
      // Nothing of its own is still an element of its own, not the page.
      expect(root.child(), isNot(same(root)));
      expect(root.child().parent, same(root));
      expect(root.child(), same(root.child()));
      // A class is not an attribute of the same name, and neither is the other's value.
      final asClass = root.child(classes: {'hue'}), asAttr = root.child(attrs: {'hue': ''});
      expect(asClass, isNot(same(asAttr)));
      expect(asClass.classes, contains('hue'));
      expect(asAttr.attrs['hue'], '');
      expect(root.child(attrs: {'hue': 'blue'}, classes: {'app-side'}), isNot(same(blue)));
      expect(root.child(attrs: {'hue': 'blue'}, classes: {'app-side'}).classes, contains('app-side'));
      // The order they are written in is not a difference.
      expect(root.child(attrs: {'hue': 'blue', 'kind': 'x'}), same(root.child(attrs: {'kind': 'x', 'hue': 'blue'})));
      expect(root.child(classes: {'app-side', 'app-rail'}), same(root.child(classes: {'app-rail', 'app-side'})));
      // Words that could be read two ways are never read as each other.
      final joined = root.child(attrs: {'hue': 'blue\u0001kind\u0001x'});
      expect(joined.attrs, {...root.attrs, 'hue': 'blue\u0001kind\u0001x'});
      expect(joined, isNot(same(root.child(attrs: {'hue': 'blue', 'kind': 'x'}))));
      expect(root.child(classes: {'a\u0002b'}).classes, {'a\u0002b'});
      // A scope under a scope is kept by the scope it is under.
      expect(blue.child(classes: {'app-side'}), same(blue.child(classes: {'app-side'})));
      expect(blue.child(classes: {'app-side'}), isNot(same(root.child(classes: {'app-side'}))));
      expect(blue.child(classes: {'app-side'}).attrs['hue'], 'blue');
      // The map a caller passes is its own to change afterwards.
      final mine = {'hue': 'green'};
      final green = root.child(attrs: mine);
      mine['hue'] = 'rose';
      expect(green.attrs['hue'], 'green');
      expect(root.child(attrs: mine).attrs['hue'], 'rose');
      expect(root.child(attrs: {'hue': 'green'}), same(green));
    });

    testWidgets('no more are kept than a few hundred, whatever values an app writes', (tester) async {
      final sheet = await loadSheet(tester);
      final root = Tokens.root(sheet, attrs: const {'platform': 'desktop', 'theme': 'dark'});
      final first = root.child(attrs: {'hue': 'blue'});
      for (var i = 0; i < 300; i++) {
        final scope = root.child(attrs: {'hue': 'made-up-$i'});
        expect(scope.attrs['hue'], 'made-up-$i');
      }
      // Let go with the rest, and made again when asked for: the same colour as ever.
      final again = root.child(attrs: {'hue': 'blue'});
      expect(again, isNot(same(first)));
      expect(settingsHue(again), settingsHue(first));
      expect(root.child(attrs: {'hue': 'blue'}), same(again));
    });

    test('rules given to the sheet after a scope was kept are in the next scope asked for', () {
      final sheet = TokenSheet.parse('''
        :root { --ink: #000000; }
        [data-hue='blue'] { --hue: #0000ff; }
      ''');
      final root = Tokens.root(sheet);
      final before = root.child(attrs: {'hue': 'blue'});
      expect(before.colorOf('var(--hue, var(--ink))').toARGB32(), 0xFF0000FF);
      expect(before.raw('late'), isNull);
      appendTokenRules(sheet, TokenSheet.parse("[data-hue='blue'] { --hue: #00ff00; --late: 1px; }").rules);
      final after = root.child(attrs: {'hue': 'blue'});
      expect(after, isNot(same(before)));
      expect(after.raw('late'), '1px');
      expect(after.colorOf('var(--hue, var(--ink))').toARGB32(), 0xFF00FF00);
      expect(root.child(attrs: {'hue': 'blue'}), same(after));
    });
  });

  // convlist7, its second half: a face works out its colour's name and its letters from the words at every build.
  group('a face built again', () {
    testWidgets('convlist7: 20 faces built 10 times over', (tester) async {
      final sheet = await loadSheet(tester);
      final crowd = people(20);
      final again = ValueNotifier(0);
      addTearDown(again.dispose);
      await pumpThemed(
        tester,
        sheet,
        ValueListenableBuilder<int>(
          valueListenable: again,
          // New widgets at each build, as a list's row makes its face again whenever the list is built.
          builder: (context, n, _) => all([for (final p in crowd) Avatar(people: [p], presence: false)]),
        ),
      );
      final hues = debugHuesWorked, letters = debugInitialsWorked;
      for (var i = 0; i < 10; i++) {
        again.value++;
        await tester.pump();
      }
      perf('convlist7', 'colour names worked out from an address in 10 rebuilds of 20 faces', debugHuesWorked - hues, 'times');
      perf('convlist7', 'letters worked out from a name in 10 rebuilds of 20 faces', debugInitialsWorked - letters, 'times');
      // Each was worked out when the face was first drawn: 200 of each while nothing was kept.
      expect(debugHuesWorked - hues, 0);
      expect(debugInitialsWorked - letters, 0);
      expect(find.text('AA'), findsOneWidget);
      expect(find.text('AT'), findsOneWidget);
    });

    test('a colour\'s name and a face\'s letters are what they were, kept or not, however many are asked', () {
      final addresses = [
        for (final p in people(1500)) p.address,
        '', ' ', '+1 (555) 010-0199', '15550100199', '0199', 'telegram:42', 'telegram:43', 'someone@example.com', 'ÅSA:östen', '😀', 'local:local',
      ];
      final labels = [
        for (var i = 0; i < 1500; i++) 'Person $i Of${String.fromCharCode(97 + i % 26)}',
        '', ' ', 'jo', 'Jo Park', '  jo   van der  park ', '+1 555 010 0199', '42 Jo', 'Jo 42', 'élan Vital', 'Élan vital', '😀 Jo', 'jo\tpark\nlane', '_x y', 'Ada Aell',
      ];
      // Twice over: the second pass is answered from what the first kept, or worked out again where that was let go.
      for (var pass = 0; pass < 2; pass++) {
        for (final address in addresses) {
          expect(hueFor(address), hueForAsWritten(address), reason: address);
        }
        for (final label in labels) {
          expect(initials(label), initialsAsWritten(label), reason: label);
        }
      }
      // The same person however their number is written, and the letters of a name's first and last words.
      expect(hueFor('+1 (555) 010-0199'), hueFor('15550100199'));
      expect(initials('  jo   van der  park '), 'JP');
      expect(initials('+1 555 010 0199'), '');
      // Asked again at once, nothing is worked out.
      hueFor('telegram:42');
      initials('Jo Park');
      final hues = debugHuesWorked, letters = debugInitialsWorked;
      hueFor('telegram:42');
      initials('Jo Park');
      expect(debugHuesWorked, hues);
      expect(debugInitialsWorked, letters);
    });
  });

  // cosmetics6: every typed read builds a string to look its answer up by, and every text style is built twice.
  group('a token read by name, and a text style', () {
    testWidgets('cosmetics6: reads by name', (tester) async {
      final sheet = await loadSheet(tester);
      final t = Tokens.root(sheet, attrs: const {'platform': 'desktop', 'theme': 'dark'});
      // Warm: each answer is already kept.
      t.color('app-ink');
      t.len('glacier-space-3');
      t.oklch('app-ink');
      t.duration('glacier-duration-fast');
      t.curve('glacier-ease-out');
      final before = Tokens.debugKeysBuilt;
      for (var i = 0; i < 2000; i++) {
        t.color('app-ink');
        t.len('glacier-space-3');
        t.oklch('app-ink');
        t.duration('glacier-duration-fast');
        t.curve('glacier-ease-out');
      }
      perf('cosmetics6', 'strings built to look up 10,000 kept reads (colour, length, oklch, time, curve)', Tokens.debugKeysBuilt - before, 'strings');
      // One for each read while every kind was kept under its kind and name written together.
      expect(Tokens.debugKeysBuilt - before, 0);

      final color = medianMicros(() {
        for (var i = 0; i < 200000; i++) {
          t.color('app-ink');
        }
      });
      final space = medianMicros(() {
        for (var i = 0; i < 200000; i++) {
          t.space(3);
        }
      });
      perf('cosmetics6', 'one kept t.color(name), median of 9 runs of 200,000 (noisy, debug VM)', (color / 200000 * 1000).round(), 'ns');
      perf('cosmetics6', 'one kept t.space(3), median of 9 runs of 200,000 (noisy, debug VM)', (space / 200000 * 1000).round(), 'ns');
    });

    test('a read by name answers as it did: each kind its own, nothing kept that was not answered', () {
      final sheet = TokenSheet.parse('''
        :root {
          --pad: 12px; --wide: 0.5em; --glacier-hairline: 1px; --app-line: 1px; --glacier-space-3: 12px; --glacier-space-40: 160px;
          --ink: #ff0000; --quick: 150ms; --ease: cubic-bezier(0.16, 1, 0.3, 1); --empty: ; --word: bold;
          --glacier-font-size-md: 14px; --glacier-radius-md: 6px; --glacier-radius-lg: calc(var(--glacier-radius-md) * 2);
          --lost: var(--none);
        }
        .night { --ink: #0000ff; --pad: 20px; --glacier-font-size-md: 18px; --word: thin; }
      ''');
      Tokens make() => Tokens.root(sheet, css: const CssContext(dpr: 2.625));
      final t = make();
      for (var pass = 0; pass < 2; pass++) {
        expect(t.len('pad'), 12);
        expect(t.len('--pad'), 12);
        expect(t.number('pad'), 12);
        expect(t.space(3), 12);
        expect(t.space(40), 160, reason: 'a step past the kit\'s scale is still read by its name');
        expect(() => t.space(7), throwsA(isA<CssFormatException>()));
        expect(() => t.space(-1), throwsA(isA<CssFormatException>()));
        expect(t.color('ink').toARGB32(), 0xFFFF0000);
        expect(t.color('--ink').toARGB32(), 0xFFFF0000);
        expect(t.oklch('ink').toColor().toARGB32(), 0xFFFF0000);
        expect(t.duration('quick'), const Duration(milliseconds: 150));
        expect(t.curve('ease'), isA<Cubic>().having((c) => [c.a, c.b, c.c, c.d], 'its four numbers', [0.16, 1, 0.3, 1]));
        expect(t.curve('ease'), same(t.curve('ease')));
        // One name read as two kinds is two answers: a time is also a number of milliseconds, a colour also an Oklch.
        expect(t.len('quick'), 150);
        expect(t.oklch('ink'), isA<Oklch>());
        expect(t.color('ink'), isA<Color>());
        // A rule's width is whole device pixels wherever it is read, and only by the names the kit knows it by.
        expect(t.len('glacier-hairline'), const CssContext(dpr: 2.625).border(1));
        expect(t.len('app-line'), closeTo(2 / 2.625, 1e-9));
        expect(t.len('--glacier-hairline'), 1);
        // A length in em is measured against the size given each time, and what was measured so is not kept.
        expect(t.len('wide', em: 10), 5);
        expect(t.len('wide', em: 30), 15);
        expect(t.len('wide'), make().len('wide'));
        expect(t.len('wide'), 8);
        // A step of a scale by its own name: each scale its own, and a step a scale has not is an error every time.
        expect(t.fontSize('md'), 14);
        expect(t.radius('md'), 6);
        expect(t.radius('lg'), 12);
        expect(() => t.fontSize('lg'), throwsA(isA<CssFormatException>()));
        expect(() => t.radius('sm'), throwsA(isA<CssFormatException>()));
        // As it stands, with its dashes or without: the words it resolves to, the empty word, or nothing at all, which
        // is an answer too.
        expect(t.raw('pad'), '12px');
        expect(t.raw('--pad'), '12px');
        expect(t.raw('glacier-radius-lg'), 'calc(6px * 2)');
        expect(t.raw('word'), 'bold');
        expect(t.raw('empty'), '');
        expect(t.raw('none'), isNull);
        expect(t.raw('--none'), isNull);
        expect(t.raw('lost'), isNull);
        expect(t.raw('md'), isNull);
        // Nothing declares it, it is empty, or it is not of the kind: an error every time, never an answer kept.
        expect(() => t.len('none'), throwsA(isA<CssFormatException>()));
        expect(() => t.color('none'), throwsA(isA<CssFormatException>()));
        expect(() => t.len('empty'), throwsA(isA<CssFormatException>()));
        expect(() => t.color('word'), throwsA(isA<CssFormatException>()));
        expect(() => t.duration('word'), throwsA(isA<CssFormatException>()));
        expect(() => t.color('pad'), throwsA(isA<CssFormatException>()));
        expect(t.len('pad'), 12);
      }
      // A scope's own value where it has one, the page's where it has not, each kept by the tokens asked.
      final night = t.child(classes: {'night'});
      expect(night.color('ink').toARGB32(), 0xFF0000FF);
      expect(night.len('pad'), 20);
      expect(night.duration('quick'), const Duration(milliseconds: 150));
      expect(night.fontSize('md'), 18);
      expect(night.radius('lg'), 12);
      expect([night.raw('word'), night.raw('pad'), night.raw('quick'), night.raw('none')], ['thin', '20px', '150ms', null]);
      expect(t.color('ink').toARGB32(), 0xFFFF0000);
      expect(t.len('pad'), 12);
      expect(t.fontSize('md'), 14);
      expect(t.raw('word'), 'bold');
    });

    testWidgets('every token of the app\'s stylesheets reads by name as it reads by value', (tester) async {
      final sheet = await loadSheet(tester);
      var colors = 0, lens = 0;
      for (final theme in ['light', 'dark']) {
        final t = Tokens.root(sheet, attrs: {'platform': 'desktop', 'theme': theme});
        final names = {for (final rule in sheet.rules) ...rule.declarations.keys};
        final fresh = Tokens.root(sheet, attrs: t.attrs);
        for (final (scale, read) in [('radius', t.radius), ('font-size', t.fontSize)]) {
          final steps = [for (final name in names) if (name.startsWith('--glacier-$scale-')) name.substring('--glacier-$scale-'.length)];
          expect(steps.length, greaterThan(5), reason: scale);
          for (final step in steps) {
            expect(read(step), fresh.len('glacier-$scale-$step'), reason: '$scale $step');
            expect(read(step), fresh.len('glacier-$scale-$step'), reason: '$scale $step, kept');
          }
        }
        for (final name in names) {
          // As it stands, by either form of its name, asked twice: what a sheet asked for it alone says.
          final word = Tokens.root(sheet, attrs: t.attrs).raw(name);
          expect([t.raw(name), t.raw(name.substring(2)), t.raw(name), t.raw(name.substring(2))], List.filled(4, word), reason: name);
          // Whichever kind the token is, read twice (worked out, then kept) and held to the expression's own answer.
          Object? of(Object? Function() read) {
            try {
              return read();
            } on CssFormatException {
              return null;
            }
          }

          final color = of(() => t.color(name));
          if (color != null) {
            expect(t.color(name), color, reason: name);
            expect(color, Tokens.root(sheet, attrs: t.attrs).colorOf('var($name)'), reason: name);
            expect(t.oklch(name).toColor(), color, reason: name);
            colors++;
          }
          final len = of(() => t.len(name));
          if (len != null && name != '--glacier-hairline' && name != '--app-line') {
            expect(t.len(name), len, reason: name);
            expect(len, Tokens.root(sheet, attrs: t.attrs).lenOf('var($name)'), reason: name);
            lens++;
          }
        }
      }
      expect(colors, greaterThan(200));
      expect(lens, greaterThan(200));
    });

    testWidgets('a step of a scale and a word are read again when the window or the sheet changes', (tester) async {
      final sheet = await loadSheet(tester);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Future<(double, double, String?, String?)> drawn(TokenSheet sheet, double width, {String theme = 'dark'}) async {
        tester.view.physicalSize = Size(width, 800);
        late (double, double, String?, String?) seen;
        final root = await pumpThemed(
          tester,
          sheet,
          Builder(builder: (context) {
            final t = context.tokens;
            seen = (t.fontSize('md'), t.radius('lg'), t.raw('app-icons'), t.raw('app-paper'));
            return const SizedBox();
          }),
          theme: theme,
        );
        // What tokens asked for nothing else say of the same four.
        Tokens alone() => Tokens.root(sheet, attrs: root.attrs, css: root.css);
        expect(root.css.vw, width);
        expect(seen, (alone().len('glacier-font-size-md'), alone().len('glacier-radius-lg'), alone().raw('--app-icons'), alone().raw('--app-paper')));
        return seen;
      }

      final wide = await drawn(sheet, 1600), narrow = await drawn(sheet, 400);
      expect(narrow.$1, lessThan(wide.$1), reason: 'the type is smaller in a narrower window');
      final light = await drawn(sheet, 400, theme: 'light');
      expect(light.$4, isNot(narrow.$4), reason: 'the page of a light theme is another colour');
      // Rules of someone's own over the app's (lib/appearance/custom_css.dart): the words and the corners are theirs.
      final own = TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --glacier-font-size-md: 30px; --glacier-radius-lg: 2px; --app-icons: pixel; }').rules]);
      expect(await drawn(own, 400), (30.0, 2.0, 'pixel', narrow.$4));
      expect(await drawn(sheet, 400), narrow, reason: 'and the app\'s own again without them');
    });

    testWidgets('cosmetics6: reads by a short name', (tester) async {
      final sheet = await loadSheet(tester);
      final t = Tokens.root(sheet, attrs: const {'platform': 'desktop', 'theme': 'dark'});
      // A step of two scales, and two words no sheet here sets, which is an answer too: every row asks for the one at
      // each build (isBevelChrome), every icon for the other.
      void read() {
        t.fontSize('md');
        t.radius('lg');
        t.raw('app-chrome-style');
        t.raw('app-icons');
      }

      // Warm: each answer is already kept.
      read();
      final before = Tokens.debugNamesBuilt;
      for (var i = 0; i < 2500; i++) {
        read();
      }
      final built = Tokens.debugNamesBuilt - before;
      perf('cosmetics6', 'names put together for 10,000 kept reads by a short name (fontSize, radius, raw)', built, 'strings');

      final size = medianMicros(() {
        for (var i = 0; i < 200000; i++) {
          t.fontSize('md');
        }
      });
      final raw = medianMicros(() {
        for (var i = 0; i < 200000; i++) {
          t.raw('app-chrome-style');
        }
      });
      perf('cosmetics6', 'one kept t.fontSize(name), median of 9 runs of 200,000 (noisy, debug VM)', (size / 200000 * 1000).round(), 'ns');
      perf('cosmetics6', 'one kept t.raw(name), median of 9 runs of 200,000 (noisy, debug VM)', (raw / 200000 * 1000).round(), 'ns');
      // One for each read before the answers were kept by the name as it was given.
      expect(built, 0);
    });

    testWidgets('cosmetics4, convlist7, cosmetics6: a window with 60 conversations opened, built again and scrolled through', (tester) async {
      final sheet = await loadSheet(tester);
      ListPhone([for (final (i, p) in people(60).indexed) ListPhone.conversation(i + 1, p.address, 'Text $i', name: p.name, minutes: i)]).install();

      // What the tokens do while [body] runs.
      Future<({int scopes, int reads, int strings, int styles})> cost(String what, Future<void> Function() body) async {
        var reads = 0;
        Tokens.debugOnRead = (_) => reads++;
        addTearDown(() => Tokens.debugOnRead = null);
        final scopes = Tokens.debugScopesMade, strings = Tokens.debugNamesBuilt + Tokens.debugKeysBuilt, styles = Tokens.debugStylesBuilt;
        await body();
        Tokens.debugOnRead = null;
        final it = (scopes: Tokens.debugScopesMade - scopes, reads: reads, strings: Tokens.debugNamesBuilt + Tokens.debugKeysBuilt - strings, styles: Tokens.debugStylesBuilt - styles);
        perf('cosmetics4', 'scopes made (each a pass over all ${sheet.rules.length} rules) to $what', it.scopes, 'Tokens');
        perf('convlist7', 'colour and length expressions resolved and parsed to $what', it.reads, 'reads');
        perf('cosmetics6', 'names and keys put together by token reads to $what', it.strings, 'strings');
        perf('cosmetics6', 'TextStyles built by token reads to $what', it.styles, 'TextStyles');
        return it;
      }

      final opened = await cost('open a window with 60 conversations', () => pumpScreen(tester, sheet, const AppShell(), AppState(), size: const Size(1200, 900), platform: 'desktop', theme: 'dark'));
      expect(find.text('Text 0'), findsOneWidget);

      // Every widget inside the window's frame, once: what one change that reaches them all costs.
      void again(Element element) {
        element.markNeedsBuild();
        element.visitChildren(again);
      }

      var builds = 0;
      debugOnRebuildDirtyWidget = (_, _) => builds++;
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      final rebuilt = await cost('build everything in that window once again', () async {
        tester.element(find.byType(AppShell)).visitChildren(again);
        await tester.pump();
      });
      debugOnRebuildDirtyWidget = null;
      perf('cosmetics6', 'widgets built to build everything in that window once again', builds, 'builds');

      // Down to the last conversation: each row that comes into view is mounted, face and all.
      final list = tester.state<ScrollableState>(find.ancestor(of: find.text('Text 0'), matching: find.byType(Scrollable)).first);
      final scrolled = await cost('scroll that window\'s list to its end', () async {
        for (var i = 0; i < 60 && find.text('Text 59').evaluate().isEmpty; i++) {
          list.position.jumpTo(math.min(list.position.pixels + 300, list.position.maxScrollExtent));
          await tester.pump(const Duration(milliseconds: 50));
        }
      });
      expect(find.text('Text 59'), findsOneWidget);
      // A scope for each colour of face, where each of the 60 rows made one of its own; and nothing put together or
      // built for what has not changed (898 strings and 181 styles before), with a little room for a read of a kind
      // that few widgets ask for (a shadow, a transition), which still writes its key.
      expect(opened.scopes + scrolled.scopes, lessThanOrEqualTo(2 * hues.length));
      expect(rebuilt.strings, lessThanOrEqualTo(40));
      expect(rebuilt.styles, lessThanOrEqualTo(10));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('cosmetics6: text styles', (tester) async {
      final sheet = await loadSheet(tester);
      final t = Tokens.root(sheet, attrs: const {'platform': 'desktop', 'theme': 'dark'});
      pageText(t, 14, weight: 'semibold');
      final before = Tokens.debugStylesBuilt;
      for (var i = 0; i < 1000; i++) {
        pageText(t, 14, weight: 'semibold');
      }
      final built = Tokens.debugStylesBuilt - before;
      perf('cosmetics6', 'TextStyles built by 1,000 asks for one text style (pageText)', built, 'TextStyles');
      perf('cosmetics6', 'the same text style asked twice is the same object', identical(pageText(t, 14), pageText(t, 14)) ? 1 : 0, '1 = yes');
      // Two for each ask while none was kept (the face, then the face with its line), and never the same object.
      expect(built, 0);
      expect(pageText(t, 14), same(pageText(t, 14)));
      final micros = medianMicros(() {
        for (var i = 0; i < 20000; i++) {
          pageText(t, 14, weight: 'semibold');
        }
      });
      perf('cosmetics6', 'one pageText(t, 14, semibold), median of 9 runs of 20,000 (noisy, debug VM)', (micros / 20000 * 1000).round(), 'ns');
    });
  });

  // cosmetics6, its second half, held to what it answered: a kept style is the style that would have been built.
  group('a kept text style is the one asked for', () {
    /// Tokens made alone from what [t] was made from, with no style kept.
    Tokens alone(Tokens t) => Tokens.root(t.sheet, attrs: t.attrs, reducedMotion: t.reducedMotion, css: t.css, typography: t.typography);
    const typography = GlacierTypography(features: [FontFeature('cv11')], fallbacks: {'Inter Variable': ['Inter Greek', 'Ghost Emoji']});

    testWidgets('whatever is asked differently is a different style, each as it was built before any were kept', (tester) async {
      final sheet = await loadSheet(tester);
      final t = Tokens.root(sheet, attrs: const {'platform': 'desktop', 'theme': 'dark'}, css: const CssContext(dpr: 2), typography: typography);
      const red = Color(0xFFFF0000);
      var asked = 0;
      final styles = <TextStyle>{};
      // Twice over: the second pass is answered from what the first kept.
      for (var pass = 0; pass < 2; pass++) {
        final askings = [
          for (final px in [11.0, 14.0, 14.5, 0.0])
            for (final weight in ['regular', 'semibold'])
              for (final mono in [false, true])
                for (final color in [null, red, red.withValues(alpha: 0.5), const Color(0xFF101010)])
                  for (final height in [null, 1.2])
                    for (final tracking in [0.0, 0.5])
                      for (final inherit in [false, true]) (px: px, weight: weight, mono: mono, color: color, height: height, tracking: tracking, inherit: inherit),
        ];
        for (final a in askings) {
          final style = t.textAt(a.px, weight: a.weight, mono: a.mono, color: a.color, height: a.height, tracking: a.tracking, inherit: a.inherit);
          final built = alone(t).textAt(a.px, weight: a.weight, mono: a.mono, color: a.color, height: a.height, tracking: a.tracking, inherit: a.inherit);
          expect(style, built, reason: '$a');
          expect(style.fontSize, a.px);
          expect(style.fontWeight, t.weight(a.weight));
          expect(style.fontFamily, a.mono ? 'JetBrains Mono Variable' : 'Inter Variable');
          expect(style.color, a.color ?? t.color('glacier-text'));
          if (a.height != null) expect(style.height, a.height);
          expect(style.letterSpacing, a.tracking);
          expect(style.inherit, a.inherit);
          styles.add(style);
          asked++;
        }
      }
      // Every asking its own style, the second pass's the first's.
      expect(styles.length, asked ~/ 2);
      // pageText is textAt, and the kit's own scale goes the same way.
      expect(pageText(t, 14, weight: 'semibold', color: red, height: 1.2, tracking: 0.5, mono: true), same(t.textAt(14, weight: 'semibold', mono: true, color: red, height: 1.2, tracking: 0.5)));
      expect(t.text('md', weight: 'medium'), alone(t).text('md', weight: 'medium'));
      expect(t.text('md', weight: 'medium'), same(t.text('md', weight: 'medium')));
      expect(t.text('md').inherit, isTrue);
      // A weight the sheet does not have is an error each time, with nothing kept for it.
      expect(() => t.textAt(14, weight: 'nonesuch'), throwsA(isA<CssFormatException>()));
      expect(() => t.textAt(14, weight: 'nonesuch'), throwsA(isA<CssFormatException>()));
    });

    testWidgets('other tokens have other styles: a theme, a scope, a density of pixels', (tester) async {
      final sheet = await loadSheet(tester);
      final dark = Tokens.root(sheet, attrs: const {'platform': 'desktop', 'theme': 'dark'});
      final light = Tokens.root(sheet, attrs: const {'platform': 'desktop', 'theme': 'light'});
      expect(pageText(dark, 14).color, dark.color('glacier-text'));
      expect(pageText(light, 14).color, light.color('glacier-text'));
      expect(pageText(light, 14).color, isNot(pageText(dark, 14).color));
      final inverse = dark.child(classes: {'app-inverse'});
      expect(pageText(inverse, 14), alone(dark).child(classes: {'app-inverse'}).textAt(14));
      expect(pageText(inverse, 14).color, inverse.color('glacier-text'));
      // A line of `normal` is rounded in device pixels: the same asking of tokens at another ratio is another line.
      final phone = Tokens.root(sheet, attrs: const {'platform': 'mobile', 'theme': 'dark'}, css: const CssContext(dpr: 2.625));
      expect(pageText(phone, 16.26), alone(phone).textAt(16.26));
      expect(pageText(phone, 16.26).height! * 16.26, closeTo(normalLineHeight(pageText(phone, 16.26), dpr: 2.625), 1e-9));
    });

    testWidgets('no more are kept than a few hundred, whatever sizes a caller works out', (tester) async {
      final sheet = await loadSheet(tester);
      final t = Tokens.root(sheet, attrs: const {'platform': 'desktop', 'theme': 'dark'});
      final first = pageText(t, 14);
      for (var i = 0; i < 600; i++) {
        expect(pageText(t, 10 + i / 100).fontSize, 10 + i / 100);
      }
      final again = pageText(t, 14);
      expect(again, isNot(same(first)));
      expect(again, first);
      expect(pageText(t, 14), same(again));
    });

    testWidgets('words drawn with a style are drawn anew when what is asked changes', (tester) async {
      final sheet = await loadSheet(tester);
      final size = ValueNotifier(14.0);
      final ink = ValueNotifier<Color?>(null);
      addTearDown(size.dispose);
      addTearDown(ink.dispose);
      Future<Tokens> pump(String theme) => pumpThemed(
            tester,
            sheet,
            ListenableBuilder(
              listenable: Listenable.merge([size, ink]),
              builder: (context, _) => Center(child: Text('words', style: pageText(context.tokens, size.value, color: ink.value))),
            ),
            theme: theme,
          );
      TextStyle drawn() => tester.renderObject<RenderParagraph>(find.byType(RichText)).text.style!;
      final dark = await pump('dark');
      expect(drawn().fontSize, 14);
      expect(drawn().color, dark.color('glacier-text'));
      size.value = 18;
      await tester.pump();
      expect(drawn().fontSize, 18);
      ink.value = const Color(0xFF00FF00);
      await tester.pump();
      expect(drawn().color, const Color(0xFF00FF00));
      ink.value = null;
      size.value = 14;
      await tester.pump();
      expect(drawn().fontSize, 14);
      expect(drawn().color, dark.color('glacier-text'));
      final light = await pump('light');
      expect(drawn().color, light.color('glacier-text'));
      expect(drawn().color, isNot(dark.color('glacier-text')));
    });

    // Last of the file: the font it brings stays for whatever runs after it.
    testWidgets('a font that arrives is measured anew: no style keeps the line of the face that stood in for it', (tester) async {
      // A face nothing has loaded yet, asked for by a sheet of this test's own over the kit's.
      final arimo = Tokens.root(TokenSheet.parse("${File('../../packages/glacier/assets/css/tokens.css').readAsStringSync()} :root { --glacier-font-sans: 'Audit Six Arimo', sans-serif; }"));
      expect(arimo.families('glacier-font-sans'), ['Audit Six Arimo']);
      final before = pageText(arimo, 16);
      final fixed = pageText(arimo, 16, height: 1.5);
      expect(pageText(arimo, 16), same(before));
      final under = normalLineGeneration;
      await tester.runAsync(() async {
        final bytes = await File('assets/fonts/ArimoVariable.ttf').readAsBytes();
        await (FontLoader('Audit Six Arimo')..addFont(Future.value(ByteData.view(bytes.buffer)))).load();
        // The engine says so in a message of its own, a moment after the font is in.
        for (var i = 0; i < 100 && normalLineGeneration == under; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      expect(normalLineGeneration, greaterThan(under), reason: 'the faces\' measures were let go when the font arrived');
      final after = pageText(arimo, 16);
      expect(after, isNot(same(before)));
      // The line is the arrived face's, as measured now, and not the stand-in's it was first given.
      expect(after.height! * 16, closeTo(normalLineHeight(after.copyWith(height: null)), 1e-9));
      expect(after.height, isNot(closeTo(before.height!, 1e-6)), reason: 'Arimo\'s line is not the test font\'s');
      expect(after, Tokens.root(arimo.sheet).textAt(16));
      expect(pageText(arimo, 16), same(after));
      // A style whose line was given is the same style as it was: nothing of it was measured.
      expect(pageText(arimo, 16, height: 1.5), fixed);
    });
  });

  // lens-layout1, its second half: resolving an expression tries a pattern before every character of it.
  group('an expression resolved', () {
    testWidgets('lens-layout1: characters tested for being part of a word', (tester) async {
      final sheet = await loadSheet(tester);
      final t = Tokens.root(sheet, attrs: const {'platform': 'desktop', 'theme': 'dark'}).child(attrs: const {'hue': 'blue'});
      final before = Tokens.debugWordTests;
      for (var i = 0; i < 1000; i++) {
        t.resolve(hueWash);
      }
      perf('lens-layout1', 'characters tested for being part of a word in 1,000 resolves of a face\'s wash (${hueWash.length} characters)', Tokens.debugWordTests - before, 'tests');
      // One for the one `var(` the expression has at its top: 37 for each resolve while every character was tried.
      expect(Tokens.debugWordTests - before, 1000);
      final micros = medianMicros(() {
        for (var i = 0; i < 20000; i++) {
          t.resolve(hueWash);
        }
      });
      perf('lens-layout1', 'one resolve of a face\'s wash, median of 9 runs of 20,000 (noisy, debug VM)', (micros / 20000 * 1000).round(), 'ns');
    });
  });

  // Kept in step with lib: the helpers above the tests must be what the app's own were.
  test('the references this file measures against are the app\'s own answers', () {
    for (final p in people(200)) {
      expect(hueFor(p.address), hueForAsWritten(p.address));
      expect(initials(p.label), initialsAsWritten(p.label));
    }
    final t = Tokens.root(TokenSheet.parse(':root { --a: 1px; --b: var(--a) var(--none, 2px); }'), env: const {'inset': '4px'});
    for (final value in ['calc(var(--a) * 2)', 'var(--b)', 'env(inset, 0px) var(--none)', 'myvar(--a) -env(inset)']) {
      expect(t.resolve(value), resolveAsWritten(t, const {'inset': '4px'}, value));
    }
  });

  // lens-layout1, its second half, held to what it answered: a `var(` or `env(` is one only where no word runs into it.
  group('an expression resolves to what it did', () {
    test('a var() or env() that is the end of a longer word is left as written', () {
      const env = {'inset': '4px'};
      final t = Tokens.root(TokenSheet.parse(':root { --a: 1px; --b: var(--a) var(--none, 2px); --ring: var(--ring); }'), env: env);
      expect(t.resolve('var(--a)'), '1px');
      expect(t.resolve('calc(var(--a) * 2)'), 'calc(1px * 2)');
      expect(t.resolve('var(--a)var(--a) var(--b)'), '1px1px 1px 2px');
      expect(t.resolve('env(inset) env(none, 0px) var(--none)x'), '4px 0px x');
      expect(t.resolve('var(--ring, 3px)'), '3px');
      // Every letter the pattern `[\\w-]` took for a word's, before a `var(` and before an `env(`: left alone.
      const word = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-';
      for (final letter in word.split('')) {
        expect(t.resolve('${letter}var(--a)'), '${letter}var(--a)', reason: letter);
        expect(t.resolve('x ${letter}env(inset)'), 'x ${letter}env(inset)', reason: letter);
      }
      // And every other letter up to U+024F, with a few beyond: not a word's, so the var() after it is one.
      final others = [for (var unit = 1; unit < 0x250; unit++) String.fromCharCode(unit), '\u2014', '\u4e2d', '\ufeff', '\u{1F600}'].where((c) => !word.contains(c) && c != '(' && c != ')');
      for (final letter in others) {
        expect(t.resolve('${letter}var(--a)'), '${letter}1px', reason: 'U+${letter.codeUnitAt(0).toRadixString(16)}');
        expect(t.resolve('${letter}env(inset)'), '${letter}4px', reason: 'U+${letter.codeUnitAt(0).toRadixString(16)}');
      }
      for (final value in ['(var(--a))', ')var(--a)', '((env(inset)))']) {
        expect(t.resolve(value), resolveAsWritten(t, env, value));
      }
    });

    testWidgets('every value the app\'s stylesheets declare, in each theme and under a hue', (tester) async {
      final sheet = await loadSheet(tester);
      const env = {'safe-area-inset-top': '24px', 'safe-area-inset-bottom': '0px'};
      var tried = 0;
      for (final theme in ['light', 'dark']) {
        final root = Tokens.root(sheet, attrs: {'platform': 'desktop', 'theme': theme}, env: env);
        for (final t in [root, root.child(attrs: {'hue': 'blue'}), root.child(classes: {'app-side'})]) {
          for (final rule in sheet.rules) {
            for (final value in rule.declarations.values) {
              expect(t.resolve(value), resolveAsWritten(t, env, value), reason: value);
              tried++;
            }
          }
        }
      }
      expect(tried, greaterThan(5000));
    });
  });
}
