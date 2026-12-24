import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/chat/chat_rail.dart';
import 'package:ghost_messaging/ui/chat/chat_rows.dart';

import '../../support/list_harness.dart';

// The scroll bar of a long chat: the whole of it at the window's edge (lib/ui/chat/chat_spine.dart).

const _day = Duration.millisecondsPerDay;
final _now = DateTime(2026, 12, 20, 15).millisecondsSinceEpoch;

List<RailMark> _chat(int n, {int apart = _day}) => [
      for (var i = 0; i < n; i++) RailMark(id: '$i', at: _now - i * apart, who: i.isEven ? 'maya' : 'me', mine: i.isOdd, name: 'x', text: 'line $i'),
    ];

void main() {
  test('a place is a message and back again, the newest at one end and the oldest at the other', () {
    final spine = ChatSpine(_chat(200));
    expect(spine.of.first, 0);
    expect(spine.of.last, 1);
    expect(spine.at(0), 0);
    expect(spine.at(1), closeTo(199, .001));
    for (final i in [3.0, 60.5, 141.25]) {
      expect(spine.at(spine.placeOf(i)), closeTo(i, .001));
    }
  });

  test('a silent half year does not take most of it, and messages out of order never turn it back', () {
    final marks = [..._chat(100, apart: 60 * 1000), for (final m in _chat(100, apart: 60 * 1000)) RailMark(id: 'b${m.id}', at: m.at - 180 * _day, who: 'me', mine: true, text: 'x')];
    final spine = ChatSpine(marks);
    expect(spine.of[100] - spine.of[99], closeTo(.5, .02));
    final odd = ChatSpine([marks[0], marks[2], marks[1], ...marks.skip(3)]);
    for (var i = 1; i < odd.of.length; i++) {
      expect(odd.of[i], greaterThanOrEqualTo(odd.of[i - 1]));
    }
  });

  test('it is named by its month over months, by its day over days, by its time in one', () {
    expect(ChatSpine(_chat(200)).named(0), (title: 'December', under: '2026'));
    expect(ChatSpine(_chat(200, apart: _day ~/ 20)).named(0).title, isNot('December'));
    expect(ChatSpine(_chat(200, apart: 60 * 1000)).named(0).title, contains('3:00'));
  });

  group('in a chat', () {
    Future<ScrollController> open(WidgetTester tester, ValueNotifier<List<RailMark>> marks, {Future<void> Function()? whole}) async {
      final sheet = await loadSheet(tester), c = ScrollController();
      addTearDown(c.dispose);
      await pumpScreen(tester, sheet, ValueListenableBuilder(valueListenable: marks, builder: (context, m, _) => ChatRail(
        controller: c, marks: m, chat: 'maya', whole: whole,
        child: ChatListView.builder(controller: c, reverse: true, itemCount: m.length, idOf: (i) => m[i].id, itemBuilder: (_, i) => SizedBox(key: ValueKey('row-${m[i].id}'), height: 48, child: Text(m[i].text))),
      )), AppState(), size: const Size(900, 700), platform: 'desktop');
      await tester.pumpAndSettle();
      return c;
    }

    Finder bar() => find.byKey(const ValueKey('chat-spine'));

    testWidgets('a short chat keeps its ordinary bar', (tester) async {
      await open(tester, ValueNotifier(_chat(30)));
      expect(bar(), findsNothing);
    });

    testWidgets('it comes out under the pointer with the month, and goes again', (tester) async {
      await open(tester, ValueNotifier(_chat(300)));
      expect(find.text('December'), findsNothing);
      final edge = tester.getRect(bar());
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset(edge.right - 4, edge.bottom - 15));
      await mouse.moveTo(Offset(edge.right - 4, edge.bottom - 14));
      await tester.pumpAndSettle();
      expect(find.text('December'), findsOneWidget);
      expect(tester.getSize(bar()).width, greaterThan(edge.width));
      await mouse.moveTo(Offset(edge.right - 4, edge.top + 60));
      await tester.pumpAndSettle();
      expect(find.text('December'), findsNothing);
      await mouse.moveTo(const Offset(40, 40));
      await tester.pumpAndSettle();
      expect(tester.getRect(bar()), edge);
      expect(tester.hasRunningAnimations, isFalse);
      await mouse.removePointer();
    });

    testWidgets('pressed, the chat goes there; drawn along, it follows; at the foot it is at the newest', (tester) async {
      final c = await open(tester, ValueNotifier(_chat(300)));
      final edge = tester.getRect(bar()), x = edge.right - 4;
      expect(c.offset, 0);
      final mouse = await tester.startGesture(Offset(x, edge.center.dy), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(c.offset, closeTo(c.position.maxScrollExtent / 2, c.position.maxScrollExtent * .1));
      await mouse.moveTo(Offset(x, edge.top + 60));
      await tester.pumpAndSettle();
      expect(c.offset, greaterThan(c.position.maxScrollExtent * .9));
      await mouse.moveTo(Offset(x, edge.bottom - 2));
      await tester.pumpAndSettle();
      expect(c.offset, 0);
      await mouse.up();
      await tester.pumpAndSettle();
    });

    testWidgets('the rest of the chat is read in as it is used, and the month held stays under the pointer', (tester) async {
      final marks = ValueNotifier(_chat(120));
      var asked = 0;
      await open(tester, marks, whole: () async {
        asked++;
        marks.value = _chat(400);
      });
      final edge = tester.getRect(bar());
      expect(asked, 0);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset(edge.right - 4, edge.center.dy));
      await mouse.moveTo(Offset(edge.right - 4, edge.center.dy + 1));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(asked, 1);
      expect(tester.takeException(), isNull);
      await mouse.removePointer();
    });
  });
}
