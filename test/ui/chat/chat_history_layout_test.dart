// A chat's list of rows (lib/ui/chat/chat_rows.dart) with thousands of messages of very different heights: the row jumped to
// must stay put while the rows around it change size.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ui/chat/chat_rows.dart';

Widget _chat(
  ScrollController scroll, {
  required int count,
  required double Function(int) height,
  bool reverse = true,
  TextDirection direction = TextDirection.ltr,
}) => Directionality(
  textDirection: direction,
  child: Align(
    alignment: Alignment.topLeft,
    child: SizedBox(
      width: 400,
      height: 600,
      child: ChatListView.builder(
        controller: scroll,
        reverse: reverse,
        padding: const EdgeInsetsDirectional.fromSTEB(12, 23, 19, 51),
        itemCount: count,
        itemBuilder: (_, i) => SizedBox(key: ValueKey(i), height: height(i)),
      ),
    ),
  ),
);

void main() {
  testWidgets('A long chat keeps its chosen row while folded sections resize around media', (tester) async {
    final c = ScrollController();
    addTearDown(c.dispose);
    // A long photo, ordinary messages, a run of folded replies and compact
    // status lines. The next page changes how far apart those sections are.
    const heights = <double>[1024, 50, 30, 0, 0, 0, 0, 0, 18, 24, 90, 16, 18, 24, 120];
    Widget history(int run, int start) =>
        _chat(c, count: 10000, height: (index) => heights[(index ~/ run + start) % heights.length]);

    await tester.pumpWidget(history(39, 4));
    final rows = RenderChatRows.under(c.position)!;
    rows.hold(c.position, 4623, shift: 130);
    await tester.pump();
    expect(rows.held?.index, 4623);
    rows.release();

    await tester.pumpWidget(history(11, 5));
    rows.hold(c.position, 4850, shift: -80);
    await tester.pump();
    expect(rows.debugNeedsLayout, isTrue, reason: 'the remaining correction waits for the next frame');
    await tester.pumpAndSettle();
    final target = find.byKey(const ValueKey(4850));
    expect(tester.getCenter(target).dy, closeTo(220, 0.01));
    expect(rows.heights.of(4850), 90);
    expect(rows.held?.index, 4850);
    expect(rows.debugNeedsLayout, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final reverse in [true, false]) {
    for (final direction in TextDirection.values) {
      testWidgets(
        'A vertical chat keeps asymmetric end padding when jumping to the last row (reverse $reverse, $direction)',
        (tester) async {
          final c = ScrollController();
          addTearDown(c.dispose);
          await tester.pumpWidget(_chat(c, count: 50, height: (_) => 60, reverse: reverse, direction: direction));
          final rows = RenderChatRows.under(c.position)!;
          expect(rows.after, reverse ? 23 : 51);
          final first = tester.getRect(find.byKey(const ValueKey(0)));
          expect(first.left, direction == TextDirection.rtl ? 19 : 12);
          expect(reverse ? 600 - first.bottom : first.top, reverse ? 51 : 23);
          rows.hold(c.position, 49);
          await tester.pumpAndSettle();
          final last = tester.getRect(find.byKey(const ValueKey(49)));
          expect(reverse ? last.top : 600 - last.bottom, reverse ? 23 : 51);
          expect(c.offset, closeTo(50 * 60 + 23 + 51 - 600, 0.01));
          expect(c.offset, c.position.maxScrollExtent);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }
}
