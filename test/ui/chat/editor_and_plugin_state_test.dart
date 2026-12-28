// Three places where stale state could show: plugins told of reloaded phone settings, the Markdown composer
// (lib/ui/chat/markdown_field.dart) while a word is being composed, and a Notion card whose reader changed.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/notion/notion.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/chat/markdown_field.dart';
import 'package:ghost_messaging/ui/work/work_card.dart';
import 'package:ghost_messaging/ui/work/work_source.dart';
import 'package:ghost_messaging/ui/work/work_watch.dart';
import 'package:ghost_messaging/work/work_link.dart';

import '../../support/list_harness.dart';

class _Reader extends Fake implements Notion {
  _Reader([this.cached]);
  final NotionCard? cached;
  final pending = Completer<NotionCard>();
  @override
  NotionCard? kept(NotionLink link) => cached;
  @override
  Future<NotionCard> card(NotionLink link, {bool fresh = false}) => pending.future;
}

const _at = 'https://www.notion.so/original-11111111222233334444555555555555?v=1';
Widget _card(Notion reader) => WorkCard(entry: WorkEntry(WorkLink.parse(_at)!, from: CircleWork(reader, null)));

void main() {
  late ListPhone phone;
  setUp(() {
    phone = ListPhone([])..install();
  });

  testWidgets('Reloading phone settings notifies plugins after replacing read-report preferences', (t) async {
    final app = AppState();
    final prior = AppState.choicesChanged;
    addTearDown(() => AppState.choicesChanged = prior);
    final choices = <(int, bool)>[];
    AppState.choicesChanged = (changed) => choices.add((changed.pluginsStamp, changed.readReports));
    final initial = app.pluginsStamp;
    app.setReadReports(false);
    await Sms.instance.prefsWritten();
    expect(app.readReports, isFalse);
    expect(phone.prefs['read_reports'], 'off');
    expect(choices, isEmpty);
    phone.prefs['read_reports'] = 'on';
    await app.reload();
    expect(app.readReports, isTrue);
    expect(choices, [(initial + 1, true)]);
  });

  testWidgets('A spoiler remains readable on a tinted ground while composing', (tester) async {
    final editor = MarkdownController(text: 'a ||secret||');
    addTearDown(editor.dispose);
    await tester.pumpWidget(const SizedBox());
    const ink = Color(0xff152535);
    final span = editor.buildTextSpan(context: tester.element(find.byType(SizedBox)), style: const TextStyle(color: ink), withComposing: false);
    final hidden = span.children!.whereType<TextSpan>().singleWhere((s) => s.text == 'secret');
    expect(hidden.style!.backgroundColor, ink.withValues(alpha: 0.18));
    expect(span.toPlainText(), editor.text);
  });

  testWidgets('A composing word in a struck phrase keeps its strikethrough and is underlined only during input', (
    t,
  ) async {
    const input = TextEditingValue(text: '~~red blue~~', composing: TextRange(start: 6, end: 10));
    final editor = MarkdownController()..value = input;
    addTearDown(editor.dispose);
    expect(editor.drawnMentions, isEmpty);
    await t.pumpWidget(const SizedBox());
    final context = t.element(find.byType(SizedBox));
    TextSpan span(bool active) =>
        editor.buildTextSpan(context: context, style: const TextStyle(fontSize: 16), withComposing: active);
    final writing = span(true);
    expect(writing.toPlainText(), input.text);
    final pieces = writing.children!.cast<TextSpan>();
    TextDecoration line(String text) => pieces.firstWhere((e) => e.text == text).style!.decoration!;
    expect(line('red '), TextDecoration.lineThrough);
    expect(line('blue').contains(TextDecoration.underline), isTrue);
    expect(line('blue').contains(TextDecoration.lineThrough), isTrue);
    expect(
      span(false).children!.cast<TextSpan>().firstWhere((e) => e.text == 'red blue').style!.decoration,
      TextDecoration.lineThrough,
    );
    expect(editor.value, input);

    // Composing outside the marked up region should underline only the active
    // word. The adjacent struck word must retain its own decoration.
    editor.value = const TextEditingValue(text: 'blue ~~red~~', composing: TextRange(start: 0, end: 4));
    final plain = span(true).children!.cast<TextSpan>();
    expect(plain.firstWhere((e) => e.text == 'blue').style!.decoration, TextDecoration.underline);
    expect(plain.firstWhere((e) => e.text == 'red').style!.decoration, TextDecoration.lineThrough);
  });

  for (final fail in [false, true]) {
    testWidgets(
      'A pending Notion read from a previous circle cannot replace the same page in a new circle (error $fail)',
      (t) async {
        final first = _Reader(), next = _Reader();
        final current = ValueNotifier<Notion>(first);
        addTearDown(current.dispose);
        await pumpScreen(
          t,
          await loadSheet(t),
          Center(
            child: ValueListenableBuilder<Notion>(
              valueListenable: current,
              builder: (_, reader, _) => _card(reader),
            ),
          ),
          AppState(),
        );
        current.value = next;
        await t.pump();
        if (fail) {
          first.pending.completeError(const NotionError(NotionProblem.busy));
        } else {
          first.pending.complete(const NotionCard(title: 'Previous workspace', url: 'https://www.notion.so/old'));
        }
        await settle(t);
        expect(find.text('Previous workspace'), findsNothing);
        expect(find.text('Notion is busy. Try again in a moment.'), findsNothing);
        next.pending.complete(
          const NotionCard(title: 'Current board', url: 'https://www.notion.so/current', columns: []),
        );
        await settle(t);
        expect(find.text('Current board'), findsOneWidget);
        expect(find.text('Nothing in it yet'), findsOneWidget);
        expect(find.text('0 pages'), findsOneWidget);
      },
    );
  }

  testWidgets('A wide Notion board preserves status colours, limits rows and opens the resolved URL', (t) async {
    const colours = {
      'yellow': 0xffd9a514,
      'orange': 0xffe08a1e,
      'red': 0xffd9534f,
      'purple': 0xff8a5cf6,
      'pink': 0xffd6579b,
      'brown': 0xff9a6b4f,
    };
    const url = 'https://www.notion.so/Roadmap-22222222333344445555666666666666';
    final opened = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method != 'openLink') return null;
      opened.add(call.arguments['url'] as String);
      return true;
    });
    final reader = _Reader(
      NotionCard(
        title: 'Roadmap',
        url: url,
        columns: [
          for (final entry in colours.entries)
            NotionColumn(
              name: entry.key,
              colour: entry.key,
              rows: [for (var i = 1; i <= 6; i++) NotionRow(title: '${entry.key} $i', url: url)],
            ),
        ],
      ),
    );
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: _card(reader),
      ),
      AppState(),
      size: const Size(1210, 740),
    );
    expect(find.text('36 pages'), findsOneWidget);
    for (final entry in colours.entries) {
      final column = find.byKey(ValueKey('work-column-${entry.key}'));
      final chip = find.descendant(
        of: column,
        matching: find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).shape == BoxShape.circle &&
              (w.decoration as BoxDecoration).color != null,
        ),
      );
      final box = t.widget<Container>(chip).decoration! as BoxDecoration;
      expect(box.color!.toARGB32(), entry.value);
      expect(find.text('${entry.key} 4'), findsOneWidget);
      expect(find.text('${entry.key} 5'), findsNothing);
    }
    expect(find.text('and 2 more'), findsNWidgets(6));
    await t.tap(find.byKey(const ValueKey('work-card-open')));
    await settle(t);
    expect(opened, [url]);
  });
}
