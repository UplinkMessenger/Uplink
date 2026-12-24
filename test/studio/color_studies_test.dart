// The thirty colour studies in Uplink Studio (test/studio/color_studies.dart): all different, and all readable. Also
// checks that the picker puts the app's own colours back. Studio itself is described in tool/design-studio/README.md.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/kit/graphite.dart';
import 'package:glacier/glacier.dart' show Tokens;

import '../support/list_harness.dart';
import 'color_picker.dart';
import 'color_studies.dart';

double contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + .05) / (math.min(x, y) + .05);
}

void main() {
  testWidgets('Thirty distinct studies share no default overrides', (tester) async {
    final base = await loadSheet(tester);
    final original = Tokens.root(base, attrs: {'theme': 'dark', 'platform': 'desktop'});
    expect(original.rowMark(true, 8), isNull);
    expect(original.messageStroke(false), isNull);
    expect(studies, hasLength(30));
    expect(studies.map((s) => s.name).toSet(), hasLength(30));
    expect(
      studies.map((s) => (s.mark, s.rows, s.shape, s.panels, s.sentEdge >= 0, s.receivedEdge >= 0)).toSet().length,
      greaterThanOrEqualTo(24),
    );
    for (final study in studies) {
      final sheet = study.apply(base);
      final page = Tokens.root(sheet, attrs: study.attributes('desktop'));
      final side = page.child(classes: {'app-side'});
      final rail = page.child(classes: {'app-side', 'app-rail'});
      expect(page.graphite, isTrue);
      expect(Tokens.root(sheet, attrs: study.attributes('mobile')).graphite, isTrue);
      expect(page.color('glacier-bg').toARGB32(), 0xff000000 | study.page);
      expect(side.color('glacier-bg').toARGB32(), 0xff000000 | study.inbox);
      expect(rail.color('glacier-bg').toARGB32(), 0xff000000 | study.rail);
      void check(Tokens t, String text, String bg, [double minimum = 4.5]) {
        expect(
          contrast(t.color(text), t.color(bg)),
          greaterThanOrEqualTo(minimum),
          reason: '${study.name}: $text on $bg in ${t.classes}',
        );
      }

      for (final scope in [
        page,
        side,
        rail,
        side.child(classes: {'settingsGraphiteList'}),
        page.child(classes: {'settingsGraphiteDetail'}),
      ]) {
        for (final ink in ['app-ink', 'app-ink-2', 'app-ink-3']) {
          check(scope, ink, 'app-paper');
          check(scope, ink, 'app-paper-2');
          check(scope, ink, 'app-paper-3');
        }
        check(scope, 'glacier-focus-ring', 'app-paper', 3);
      }
      check(side, 'app-graphite-unread', 'app-paper', 3);
      check(side, 'app-tab-ink', 'app-tab-active', 3);
      check(page, 'app-on-bubble-mine', 'app-bubble-mine');
      check(page, 'app-ink', 'app-bubble-theirs');
      check(page, 'app-ink-3', 'app-graphite-compose');
      check(page, 'app-ink-3', 'app-graphite-aside');
      check(page, 'app-on-accent', 'app-accent');
      check(page, 'app-accent', 'app-paper', 3);
    }
    expect(original.color('glacier-bg').toARGB32(), 0xff151515);
  });

  testWidgets('Studio switches studies and restores the sample bubble preference', (tester) async {
    ListPhone([]).install();
    final app = AppState()..setBubble('green');
    final base = await loadSheet(tester);
    final selection = StudySelection();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, update) =>
                StudyPicker(value: selection.current, onChanged: (value) => update(() => selection.select(value, app))),
          ),
        ),
      ),
    );
    Future<void> choose(String name) async {
      await tester.tap(find.byKey(const ValueKey('studio-colors')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(name));
      await tester.pumpAndSettle();
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
    }

    await choose('Soundings');
    expect(app.bubble, 'theme');
    final first = selection.sheet(base);
    expect(selection.sheet(base), same(first));
    await choose('Cotton');
    expect(selection.sheet(base), isNot(same(first)));
    await choose('Original');
    expect(selection.sheet(base), same(base));
    expect(app.bubble, 'green');
  });
}
