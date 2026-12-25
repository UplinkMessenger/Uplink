import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/wallet/engraved.dart';
import 'package:ghost_messaging/ui/motion/motion.dart' show Places;

import '../../support/list_harness.dart';

// Money in a chat, engraved from the payment itself (lib/ui/wallet/engraved.dart).

void main() {
  Widget card(String of, {bool done = true, Object id = 'x', String amount = '40', String? line, double wide = 320}) => Align(alignment: Alignment.topLeft, child: EngravedCard(
    of: of, id: id, done: done, color: const Color(0xffffbd65), mark: const SizedBox.square(dimension: 20), who: 'You sent Maya', amount: amount, unit: 'stardust', line: line, maxWidth: wide,
  ));
  CustomPainter lines(WidgetTester tester) => tester.widget<CustomPaint>(find.descendant(of: find.byType(Engraving), matching: find.byType(CustomPaint))).painter!;

  testWidgets('one payment has the same lines wherever it is drawn, and another has others', (tester) async {
    final sheet = await loadSheet(tester);
    Future<List<Rect>> shape(String of) async {
      final seen = <Rect>[];
      await pumpScreen(tester, sheet, KeyedSubtree(key: UniqueKey(), child: card(of)), AppState());
      lines(tester).paint(_Watched(seen), const Size(300, 150));
      return seen;
    }

    final one = await shape('a1' * 16);
    expect(one, hasLength(greaterThan(20)));
    expect(await shape('a1' * 16), one);
    expect(await shape('a1' * 15 + 'a2'), isNot(one));
  });

  testWidgets('nothing is engraved before it has gone through; then the lines are drawn, and it rests', (tester) async {
    final sheet = await loadSheet(tester);
    final done = ValueNotifier(false);
    await pumpScreen(tester, sheet, ValueListenableBuilder(valueListenable: done, builder: (_, on, _) => card('b2' * 16, done: on)), AppState());
    int drawn() {
      final seen = <Rect>[];
      lines(tester).paint(_Watched(seen), const Size(300, 150));
      return seen.length;
    }

    expect(drawn(), 0);
    done.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final some = drawn();
    await tester.pump(const Duration(milliseconds: Engraving.ms));
    expect(drawn(), greaterThan(some));
    await tester.pump(const Duration(milliseconds: 20));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('while the money is on its way over the chat the card waits for it', (tester) async {
    final sheet = await loadSheet(tester);
    Places.expect('here');
    await pumpScreen(tester, sheet, card('c3' * 16, id: 'here'), AppState());
    expect(tester.widget<Engraving>(find.byType(Engraving)).on, isFalse);
    Places.here('here');
    await tester.pump();
    expect(tester.widget<Engraving>(find.byType(Engraving)).on, isTrue);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('a long amount is drawn smaller and stays whole', (tester) async {
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, card('d4' * 16, amount: '1234567.123456', wide: 240, line: 'for the whole of it, and the coffee after'), AppState());
    expect(tester.takeException(), isNull);
    final amount = tester.getRect(find.text('1234567.123456')), box = tester.getRect(find.byType(EngravedCard));
    expect(box.width, 240);
    expect(amount.width, lessThan(box.width));
  });
}

/// Says what was drawn on it.
class _Watched implements Canvas {
  _Watched(this.seen);
  final List<Rect> seen;

  @override
  void drawPath(Path path, Paint paint) => seen.add(path.getBounds());

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
