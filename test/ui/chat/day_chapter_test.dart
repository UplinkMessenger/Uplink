import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/chat/day_chapter.dart';

import '../../support/list_harness.dart';

// The day over its first message, a chapter where there was a conversation in it (lib/ui/chat/day_chapter.dart).

void main() {
  final now = DateTime(2026, 12, 22, 21);
  DayTalk? talk(List<DateTime> at, [Set<int> quiet = const {}]) => DayTalk.of(at.length - 1, (i) => at[i].millisecondsSinceEpoch, quiet: quiet.contains);

  test('a day is counted from its first message to its last, and no further', () {
    final at = [DateTime(2026, 12, 23, 0, 5), DateTime(2026, 12, 22, 23, 59), for (var i = 0; i < 6; i++) DateTime(2026, 12, 22, 12, 30 - i)];
    final day = talk(at)!;
    expect(day.day, DateTime(2026, 12, 22));
    expect(day.count, 7);
    expect(day.quarters.last, 1);
    expect(day.quarters[49] + day.quarters[50], 6);
    expect(day.levels.reduce((a, b) => a > b ? a : b), 1);
  });

  test('a few messages are no chapter, and what is no message is not counted', () {
    final at = [for (var i = 0; i < 6; i++) DateTime(2026, 12, 22, 12, 30 - i)];
    expect(talk(at), isNotNull);
    expect(talk(at, {1, 5}), isNull);
    expect(talk(at.take(4).toList()), isNull);
    expect(talk(at), talk(at));
  });

  testWidgets('the number, the day and how much was said, once with motion and then at rest', (tester) async {
    final sheet = await loadSheet(tester);
    Widget at(DateTime day, String chat) => DayChapter(
      chat: chat, now: now, color: const Color(0xffd08060),
      talk: talk([for (var i = 0; i < 8; i++) day.add(Duration(minutes: 600 - i))])!,
    );
    Future<void> show(Widget w) => pumpScreen(tester, sheet, KeyedSubtree(key: UniqueKey(), child: Align(alignment: Alignment.topLeft, child: w)), AppState());

    await show(at(DateTime(2026, 12, 22), 'a'));
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Tuesday, December  ·  8 messages'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('22'), findsOneWidget);
    await show(at(DateTime(2026, 12, 22), 'a'));
    expect(tester.hasRunningAnimations, isFalse, reason: 'it has opened already');

    await show(at(DateTime(2025, 3, 4), 'a'));
    expect(find.text('Tuesday'), findsOneWidget);
    expect(find.text('March 2025  ·  8 messages'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a quiet day becomes a chapter as it fills', (tester) async {
    final sheet = await loadSheet(tester), many = ValueNotifier(4);
    await pumpScreen(tester, sheet, Align(alignment: Alignment.topLeft, child: ValueListenableBuilder(valueListenable: many, builder: (_, n, _) => DayOver(
      chat: 'b', quiet: const Text('small'), talk: talk([for (var i = 0; i < n; i++) DateTime(2026, 12, 22, 12, 30 - i)]),
    ))), AppState());
    expect(find.text('small'), findsOneWidget);
    many.value = 5;
    await tester.pumpAndSettle();
    expect(find.text('small'), findsNothing);
    expect(find.byKey(const ValueKey('day-number')), findsOneWidget);
  });

  testWidgets('under another page a day still becomes a chapter, with nothing left to run', (tester) async {
    final sheet = await loadSheet(tester), many = ValueNotifier(4), under = ValueNotifier(true);
    await pumpScreen(tester, sheet, Align(alignment: Alignment.topLeft, child: ValueListenableBuilder(valueListenable: under, builder: (_, covered, _) => TickerMode(enabled: !covered, child: ValueListenableBuilder(valueListenable: many, builder: (_, n, _) => DayOver(
      chat: 'c', quiet: const Text('small'), talk: talk([for (var i = 0; i < n; i++) DateTime(2026, 12, 22, 12, 30 - i)]),
    ))))), AppState());
    many.value = 5;
    await tester.pump();
    expect(tester.takeException(), isNull);
    under.value = false;
    await tester.pump();
    expect(find.byKey(const ValueKey('day-number')), findsOneWidget);
    expect(tester.hasRunningAnimations, isFalse);
  });
}
