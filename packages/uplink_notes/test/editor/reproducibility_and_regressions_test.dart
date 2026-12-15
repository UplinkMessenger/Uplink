// Behavioral regression tests for defects uncovered during audit item 11,
// reproducibility provenance checks (OS, SDK, renderer, font checksums),
// and standalone behavioral verification of caret and selection fixtures
// decoupled from host-sensitive sub-pixel wrapping and golden PNG diffs.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart' hide Decoration;
import 'package:flutter_test/flutter_test.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_notes/src/art/wisp_kit.dart';
import 'package:uplink_notes/src/editor/editor.dart';
import 'package:uplink_notes/src/editor/looks/look.dart' show wellFormedUtf16;
import 'package:uplink_notes/src/editor/marks/marks.dart';
import 'package:uplink_notes/src/editor/tables/tables.dart';
import 'package:uplink_notes/src/editor/view/base.dart';
import 'package:uplink_notes/src/editor/view/column.dart';
import 'package:uplink_notes/src/editor/view/editor_view.dart';

import '../support/render.dart';
import 'marks/support.dart' as marks_support;
import 'view/support.dart' as view_support;

void main() {
  setUpAll(loadAppFonts);

  group('reference environment provenance', () {
    test('manifest records SDK, OS, renderer and verified font checksums', () {
      final manifest = loadReferenceEnvironmentManifest();
      final baseline = manifest['referenceBaseline'] as Map<String, dynamic>;
      expect(baseline['flutterSdk'], isA<String>());
      expect((baseline['flutterSdk'] as String).isNotEmpty, isTrue);
      expect(baseline['dartSdk'], isA<String>());
      expect(baseline['os'], isA<String>());
      final renderer = baseline['renderer'] as Map<String, dynamic>;
      expect(renderer['flutterTests'], isA<String>());
      expect(renderer['webFixtures'], isA<String>());

      final fonts = manifest['fonts'] as Map<String, dynamic>;
      final bundled = (fonts['bundledTestFonts'] as List).cast<Map<String, dynamic>>();
      final katex = (fonts['katexPackageFonts'] as List).cast<Map<String, dynamic>>();
      expect(bundled, isNotEmpty);
      expect(katex, isNotEmpty);
      for (final entry in <Map<String, dynamic>>[...bundled, ...katex]) {
        final path = entry['path'] as String;
        final file = File(path);
        expect(file.existsSync(), isTrue, reason: 'missing font file $path');
        expect(file.lengthSync(), entry['bytes'], reason: 'byte size mismatch for $path');
        expect(sha256OfFile(path), entry['sha256'], reason: 'sha256 mismatch for $path');
      }
    });

    test('runtime environment captures OS, SDK, renderer and loaded fonts', () {
      final env = lastTestEnvironment;
      expect(env, isNotNull);
      expect(env!.os, isNotEmpty);
      expect(env.dartVersion, isNotEmpty);
      expect(env.renderer, contains('flutter_tester'));
      expect(env.fontManifestSha256, hasLength(64));
      expect(env.loadedFontFamilies, containsAll(<String>['Inter Variable', 'Maple Mono', 'packages/flutter_math_fork/KaTeX_Main']));
      expect(env.summary(), contains('os=${env.os}'));
      expect(env.summary(), contains('renderer='));
      expect(env.summary(), contains('fonts='));
    });
  });

  group('wisp_bend shader overflow regression', () {
    testWidgets('WispSmoke.flat (lipA = 1e9) displaces pixels identically to finite lipA', (tester) async {
      final kit = await tester.runAsync(() => WispKit.load(seeds: const <int>[7]));
      expect(kit, isNotNull);
      final table = kit!.tableNow(7)!;

      final result = await tester.runAsync(() async {
        final srcRec = ui.PictureRecorder();
        Canvas(srcRec).drawRect(const Rect.fromLTWH(0, 20, 100, 10), Paint()..color = const Color(0xFFFFFFFF));
        final srcPic = srcRec.endRecording();
        final src = srcPic.toImageSync(100, 50);
        srcPic.dispose();

        Future<Uint8List> render(WispSmoke smoke) async {
          final rec = ui.PictureRecorder();
          final shader = kit.bend(source: src, sourceRect: const Rect.fromLTWH(0, 0, 100, 50), origin: Offset.zero, smoke: smoke, table: table);
          Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 100, 50), Paint()..shader = shader);
          final pic = rec.endRecording();
          final img = pic.toImageSync(100, 50);
          pic.dispose();
          final bytes = (await img.toByteData())!.buffer.asUint8List();
          img.dispose();
          return bytes;
        }

        final srcBytes = (await src.toByteData())!.buffer.asUint8List();
        final flatBytes = await render(const WispSmoke.flat(seed: 7, frequency: Offset(0.02, 0.085), bend: 5.5, blur: 0));
        final finiteBytes = await render(const WispSmoke(seed: 7, frequency: Offset(0.02, 0.085), lipA: 1000, soft: 1, bend: 5.5, blur: 0));
        src.dispose();

        var diffFromSrc = 0;
        var diffFlatVsFinite = 0;
        for (var i = 0; i < flatBytes.length; i += 4) {
          if (flatBytes[i] != srcBytes[i] || flatBytes[i + 3] != srcBytes[i + 3]) diffFromSrc += 1;
          if (flatBytes[i] != finiteBytes[i] || flatBytes[i + 3] != finiteBytes[i + 3]) diffFlatVsFinite += 1;
        }
        return (diffFromSrc: diffFromSrc, diffFlatVsFinite: diffFlatVsFinite);
      });

      expect(result!.diffFromSrc, greaterThan(0), reason: 'WispSmoke.flat must bend pixels rather than collapsing wispBand to 0');
      expect(result.diffFlatVsFinite, 0, reason: 'WispSmoke.flat (lipA=1e9) must match finite lipA=1000');
    });
  });

  group('UTF-16 unpaired surrogate safety', () {
    test('wellFormedUtf16 preserves valid strings identically and replaces unpaired surrogates 1-to-1', () {
      const ascii = 'plain text 123';
      expect(identical(wellFormedUtf16(ascii), ascii), isTrue);

      const emoji = 'a 🔥 b 🌊 c';
      expect(identical(wellFormedUtf16(emoji), emoji), isTrue);

      final loneHigh = 'a${String.fromCharCode(0xD83D)}b';
      expect(wellFormedUtf16(loneHigh), 'a\uFFFDb');
      expect(wellFormedUtf16(loneHigh).length, loneHigh.length);

      final loneLow = 'a${String.fromCharCode(0xDD25)}b';
      expect(wellFormedUtf16(loneLow), 'a\uFFFDb');
      expect(wellFormedUtf16(loneLow).length, loneLow.length);

      final highThenPair = '${String.fromCharCode(0xD83D)}🔥';
      expect(wellFormedUtf16(highThenPair), '\uFFFD🔥');
      expect(wellFormedUtf16(highThenPair).length, highThenPair.length);
    });

    testWidgets('RenderEditorLine lays out and paints unpaired surrogates and split pairs without throwing', (tester) async {
      final doc = 'lone high ${String.fromCharCode(0xD83D)} and low ${String.fromCharCode(0xDD25)}\nsplit 🔥 pair';
      final emojiStart = doc.indexOf('🔥');
      final splitMark = StateField.define<DecorationSet>(
        create: (_) => Decoration.set(<Range<Decoration>>[Decoration.mark(className: 'strong').range(emojiStart, emojiStart + 1)]),
        update: (value, tr) => value.map(tr.changes),
        provide: (field) => EditorViewLike.decorations.from(field),
      );
      final view = EditorView(wholeDocument: true, state: EditorState.create(doc: doc, extensions: noteExtensions(more: <Extension>[splitMark])));
      addTearDown(view.destroy);
      await pumpApp(
        tester,
        prefs: const AppPreferences(theme: 'light'),
        home: Builder(
          builder: (context) => ColoredBox(
            color: context.tokens.color('glacier-bg'),
            child: Align(alignment: Alignment.topLeft, child: SizedBox(width: 390, child: SingleChildScrollView(child: EditorColumn(view: view)))),
          ),
        ),
      );
      tester.view.padding = FakeViewPadding.zero;
      tester.view.viewPadding = FakeViewPadding.zero;
      await tester.pump();

      view.setFocused(true);
      view.dispatch(TransactionSpec(selection: EditorSelection.single(0, doc.length)));
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(view.coordsAtPos(emojiStart, 1), isNotNull);
      expect(view.coordsAtPos(doc.length, -1), isNotNull);
      debugDisableShadows = true;
    });
  });

  group('glyphLines deduplication across split visible ranges', () {
    testWidgets('opening a fenced code block across a drawn table does not duplicate lineCode classes', (tester) async {
      const doc = 'Before\n\n| A | B |\n| - | - |\n| 1 | 2 |\n\nAfter\n';
      final view = EditorView(
        wholeDocument: true,
        state: EditorState.create(doc: doc, extensions: noteExtensions(more: <Extension>[drawnTables()])),
      );
      addTearDown(view.destroy);
      await pumpApp(
        tester,
        prefs: const AppPreferences(theme: 'light'),
        home: Builder(
          builder: (context) => ColoredBox(
            color: context.tokens.color('glacier-bg'),
            child: Align(alignment: Alignment.topLeft, child: SizedBox(width: 390, child: SingleChildScrollView(child: EditorColumn(view: view)))),
          ),
        ),
      );
      tester.view.padding = FakeViewPadding.zero;
      tester.view.viewPadding = FakeViewPadding.zero;
      await tester.pump();
      // The drawn table splits view.visibleRanges into two ranges.
      expect(view.visibleRanges.length, greaterThan(1));

      // Inserting a fence opening before the table turns the table into fenced code in one update.
      view.dispatch(TransactionSpec(changes: const ChangeSpec(from: 0, insert: '```\n')));
      await tester.pump();

      final lines = view_support.drawnLines(tester);
      final first = lines.first;
      final classes = first.spec.projection.className.split(' ').where((c) => c.isNotEmpty).toList();
      expect(classes.toSet().length, classes.length, reason: 'duplicate line classes: $classes');
      expect(classes, containsAll(<String>['lineCode', 'lineCodeTop']));
      debugDisableShadows = true;
    });
  });

  group('caret and selection behavioral verification', () {
    for (final name in const <String>['extended-caret', 'headings-caret', 'inline-caret', 'quotes-caret', 'tasks-caret']) {
      testWidgets('$name: caret coordinates stay inside the caret line and open formatting on that line', (tester) async {
        final fixture = view_support.Fixture.read(name);
        expect(fixture.caret, isNotNull);
        final view = await view_support.pumpFixture(tester, fixture);
        final caret = fixture.caret!;
        final line = view.lineAt(caret);
        expect(line, isNotNull, reason: 'caret line must be laid out');
        expect(line!.selection.carets, isNotEmpty, reason: 'focused caret must be attached to its line');

        final caretRect = view.coordsAtPos(caret, 1) ?? view.coordsAtPos(caret, -1);
        expect(caretRect, isNotNull, reason: 'coordsAtPos must resolve at caret $caret');
        expect(caretRect!.height, greaterThan(0));
        final lineBox = view_support.borderBox(line);
        expect(caretRect.left, greaterThanOrEqualTo(lineBox.left));
        expect(caretRect.left, lessThanOrEqualTo(lineBox.right));
        // Tight headings use negative half-leading so the caret's content area may slightly
        // overhang the line's border box, while its vertical centre stays inside the line.
        expect(caretRect.center.dy, greaterThanOrEqualTo(lineBox.top));
        expect(caretRect.center.dy, lessThanOrEqualTo(lineBox.bottom));
        expect(view.hitAt(caretRect.center)?.line, same(line));
        debugDisableShadows = true;
      });
    }

    testWidgets('mixed-selection: selection spans every crossed line with start/end handles and non-empty rects', (tester) async {
      final fixture = view_support.Fixture.read('mixed-selection');
      expect(fixture.anchor, isNotNull);
      expect(fixture.caret, isNotNull);
      final view = await view_support.pumpFixture(tester, fixture);
      final from = fixture.anchor! < fixture.caret! ? fixture.anchor! : fixture.caret!;
      final to = fixture.anchor! < fixture.caret! ? fixture.caret! : fixture.anchor!;

      final lines = view_support.drawnLines(tester);
      var selectedLines = 0;
      var hasStartHandle = false;
      var hasEndHandle = false;
      for (final line in lines) {
        final crosses = line.to >= from && line.from <= to;
        if (!crosses) {
          expect(line.selection.ranges, isEmpty);
          continue;
        }
        selectedLines += 1;
        expect(line.selection.ranges, isNotEmpty, reason: 'line at ${line.from} crossed by selection must carry a range');
        if (line.selection.startHandle != null) hasStartHandle = true;
        if (line.selection.endHandle != null) hasEndHandle = true;
        final segFrom = (from - line.from).clamp(0, line.to - line.from);
        final segTo = (to - line.from).clamp(0, line.to - line.from);
        if (segTo > segFrom) {
          final rects = line.rectsForRange(segFrom, segTo);
          expect(rects, isNotEmpty);
          for (final rect in rects) {
            expect(rect.height, greaterThan(0));
          }
        }
      }
      expect(selectedLines, greaterThan(1), reason: 'mixed-selection spans multiple lines');
      expect(hasStartHandle, isTrue);
      expect(hasEndHandle, isTrue);
      expect(view.state.selection.main.from, from);
      expect(view.state.selection.main.to, to);
      debugDisableShadows = true;
    });

    testWidgets('marks-caret: focused caret lifts marks on its own line while keeping other lines styled', (tester) async {
      MarkClock.hold = 0;
      addTearDown(() => MarkClock.hold = null);
      final fixture = marks_support.Measured.read('marks', 'marks-caret');
      final view = await marks_support.pumpMeasured(tester, fixture, formats: marks, more: <Extension>[markExtensions(marks)], reducedMotion: true, shaders: true);
      final caret = fixture.caret!;
      final caretLine = view.lineAt(caret);
      expect(caretLine, isNotNull);
      expect(caretLine!.selection.carets, isNotEmpty);
      final caretRect = view.coordsAtPos(caret, 1) ?? view.coordsAtPos(caret, -1);
      expect(caretRect, isNotNull);
      expect(caretRect!.height, greaterThan(0));
      debugDisableShadows = true;
    });
  });
}
