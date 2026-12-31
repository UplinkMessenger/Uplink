import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/mentions.dart';
import 'package:ghost_messaging/kit/settings_type.dart' show pageText;
import 'package:ghost_messaging/ui/chat/chat_rows.dart' show ChatSelection;
import 'package:ghost_messaging/ui/chat/flat_line.dart';
import 'package:ghost_messaging/ui/chat/mention_field.dart' show mentionStyle;
import 'package:ghost_messaging/ui/chat/mention_highlight.dart';
import 'package:ghost_messaging/ui/chat/thread.dart' show LinkedText;
import 'package:glacier/glacier.dart';

import '../../support/drawn_ink.dart';
import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';

void main() {
  testWidgets('a leading mention stays flush on a light phone layout and spoilers stay concealed', (tester) async {
    final harness = await SpaceHarness.load(tester);
    const text = '@matt @Maya ||@matt||';
    await pumpScreen(
      tester,
      harness.sheet,
      Center(
        child: SizedBox(
          width: 176,
          child: FlatLine(
            name: 'Maya',
            at: DateTime(2026),
            first: false,
            mentionsMe: true,
            face: (_) => const SizedBox.shrink(),
            body: (context, width) => const LinkedText(
              text,
              style: TextStyle(fontFamily: 'Inter Variable', fontSize: 18),
              ink: Color(0xff111317),
              mentions: [Mention(0, 5, 'matt1'), Mention(6, 5, 'maya1'), Mention(14, 5, 'matt1')],
            ),
          ),
        ),
      ),
      classicListState(),
    );
    final rich = find.descendant(of: find.byType(MentionUnderlay), matching: find.byType(RichText));
    final paragraph = tester.renderObject<RenderParagraph>(rich);
    expect(paragraph.text.toPlainText(includeSemanticsLabels: false), '@matt @Maya @matt');
    final spans = <MentionSpan>[];
    paragraph.text.visitChildren((span) {
      if (span is MentionSpan) spans.add(span);
      return true;
    });
    expect(spans.map((s) => s.text), ['@matt', '@Maya']);
    expect(spans.first.style!.color, const Color(0xff735200));
    final first = paragraph.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 5)).first;
    final second = paragraph.getBoxesForSelection(const TextSelection(baseOffset: 6, extentOffset: 11)).first;
    expect(first.left, 0);
    expect(second.top, greaterThan(first.top));
    expect(tester.takeException(), isNull);
  });

  for (final desktop in [false, true]) {
    final platform = desktop ? 'desktop' : 'mobile';
    testWidgets('Soft gold on $platform leaves attachments aligned and names selectable and tappable', (tester) async {
      final harness = await SpaceHarness.load(tester);
      ChatSelection.selectable = desktop;
      addTearDown(() => ChatSelection.selectable = null);
      Mention? pressed;
      const text = '**Hey** @matt can you check this?';
      const mention = Mention(8, 5, 'matt1');
      Widget line(bool ping) => FlatLine(
        name: 'Maya Chen',
        at: DateTime(2026, 12, 4, 14, 30),
        first: true,
        hasPhotos: true,
        mentionsMe: ping,
        face: (size) => SizedBox.square(key: ValueKey('face-$ping'), dimension: size),
        body: (context, width) {
          final t = context.tokens;
          final ink = t.color('app-ink');
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                key: ValueKey('photo-$ping'),
                width: width,
                height: 56,
                child: const ColoredBox(color: Color(0xff30353c)),
              ),
              SizedBox(height: FlatLine.captionGap(context)),
              LinkedText(
                text,
                ink: ink,
                style: pageText(t, 15, color: ink),
                mentions: const [mention],
                mentionStyle: mentionStyle(t),
                onMention: (m) => pressed = m,
              ),
            ],
          );
        },
      );
      await pumpScreen(
        tester,
        harness.sheet,
        ColoredBox(
          color: const Color(0xff111317),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: ChatSelection(
                child: Column(mainAxisSize: MainAxisSize.min, children: [line(false), line(true)]),
              ),
            ),
          ),
        ),
        AppState()..setTheme('dark'),
        platform: platform,
        size: Size(desktop ? 780 : 344, 420),
      );
      expect(find.byType(MentionUnderlay), findsOneWidget);
      final face = tester.getRect(find.byKey(const ValueKey('face-true')));
      final photo = tester.getRect(find.byKey(const ValueKey('photo-true')));
      final wash = tester.getRect(find.descendant(of: find.byType(FlatLine).last, matching: find.byType(DecoratedBox)).first);
      expect(face.left, tester.getRect(find.byKey(const ValueKey('face-false'))).left);
      expect(photo.left, tester.getRect(find.byKey(const ValueKey('photo-false'))).left);
      expect(photo.width, tester.getRect(find.byKey(const ValueKey('photo-false'))).width);
      expect(face.left - wash.left, closeTo(desktop ? 14 : 12, 0.01));
      expect(face.top - wash.top, closeTo(12, 0.01));
      expect(tester.getTopLeft(find.byType(LinkedText).last).dy - photo.bottom, closeTo(13, 0.01));
      final rich = find.descendant(of: find.byType(MentionUnderlay), matching: find.byType(RichText));
      final paragraph = tester.renderObject<RenderParagraph>(rich);
      expect(paragraph.text.toPlainText(includeSemanticsLabels: false), 'Hey @matt can you check this?');
      final label = paragraph
          .getBoxesForSelection(const TextSelection(baseOffset: 4, extentOffset: 9))
          .single
          .toRect()
          .shift(tester.getTopLeft(rich));
      final drawn = await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single);
      if (autoUpdateGoldenFiles) drawn.keep('build/soft-gold-$platform.png');
      final ground = drawn.at(wash.centerLeft + const Offset(3, 0));
      expect(ground.r, greaterThan(ground.b));
      expect(drawn.at(label.centerLeft - const Offset(5, 0)).r, greaterThan(ground.r));
      await tester.tapAt(label.center);
      await tester.pump();
      expect(pressed, mention);
      expect(tester.takeException(), isNull);
    });
  }
}
