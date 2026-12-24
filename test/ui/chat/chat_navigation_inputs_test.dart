// Moving about a chat by pointer, wheel and keys: the map at its side (lib/ui/chat/chat_rail.dart), its rows
// (lib/ui/chat/chat_rows.dart) and a stack of photos (lib/ui/people/photo_stack.dart), read left to right and right to left.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/topics/chat_topics.dart';
import 'package:ghost_messaging/ui/chat/chat_rail.dart';
import 'package:ghost_messaging/ui/chat/chat_rows.dart';
import 'package:ghost_messaging/ui/people/photo_stack.dart';

import '../../support/list_harness.dart';
import '../../support/topic_chat.dart';

void main() {
  test('Inserting new rows before a folded topic keeps measured heights with their original messages', () {
    final heights = RowHeights(guess: 40)
      ..resize(4)
      ..set(0, 44)
      ..set(1, 0)
      ..set(2, 60)
      ..set(3, 76);
    expect(heights.guess, 60);
    heights.unshift(2);
    expect(heights.length, 6);
    expect(heights.whole, 300);
    expect(heights.before(3), 164);
    expect(heights.at(164), 4);
    expect(heights.known(0), isFalse);
    expect(heights.known(3), isTrue);
    heights.resize(3);
    heights.resize(6);
    expect(heights.guess, 60);
    expect(heights.of(5), 76);
    expect(heights.whole, 300);
  });
  testWidgets('A list with no length estimate scrolls to the final row and respects its trailing padding', (t) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await pumpScreen(
      t,
      await loadSheet(t),
      CustomScrollView(
        controller: controller,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.only(bottom: 27),
            sliver: SliverChatRows(
              after: 27,
              delegate: SliverChildBuilderDelegate(
                (c, i) => i >= 20 ? null : SizedBox(height: 60, child: Text('Line $i')),
              ),
            ),
          ),
        ],
      ),
      AppState(),
      size: const Size(600, 400),
    );
    final rows = t.renderObject<RenderChatRows>(find.byType(SliverChatRows));
    expect(rows.after, 27);
    expect(find.text('Line 0'), findsOneWidget);
    await t.drag(find.byType(CustomScrollView), const Offset(0, -1000));
    await settle(t);
    expect(find.text('Line 19'), findsOneWidget);
    expect(find.text('Line 20'), findsNothing);
    expect(controller.position.maxScrollExtent, 827);
  });
  for (final direction in TextDirection.values) {
    testWidgets('A focused album follows the reading direction and wraps with the arrow keys ($direction)', (t) async {
      final photos = [
        for (var i = 1; i <= 3; i++)
          ChatPhoto(
            name: 'Photo $i',
            build: (size, fit) => Focus(autofocus: true, child: SizedBox.fromSize(size: size)),
          ),
      ];
      await pumpScreen(
        t,
        await loadSheet(t),
        Center(child: PhotoStack(photos: photos)),
        AppState(),
        direction: direction,
        platform: 'desktop',
      );
      expect(find.text('Photo 1'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await settle(t);
      expect(find.text(direction == TextDirection.rtl ? 'Photo 3' : 'Photo 2'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await settle(t);
      expect(find.text('Photo 1'), findsOneWidget);
    });
  }
  testWidgets('Hovering a topic bracket highlights its rail section without folding or scrolling', (t) async {
    ChatTopics.instance.debugReset();
    ChatTopics.debugOn = () => false;
    addTearDown(() {
      ChatTopics.debugOn = null;
      ChatTopics.instance.debugReset();
    });
    final marks = topicMarks(DateTime(2026, 12, 1).millisecondsSinceEpoch);
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await pumpScreen(
      t,
      await loadSheet(t),
      ChatRail.timeline(
        controller: controller,
        chat: 'local:brackets',
        marks: marks,
        itemCount: marks.length,
        itemBuilder: (_, i) => SizedBox(height: 48, child: Text('Line $i')),
      ),
      AppState(),
      size: const Size(700, 600),
      platform: 'desktop',
    );
    await t.tap(find.byKey(const ValueKey('chat-map-toggle')));
    await settle(t);
    final rail = find.byKey(const ValueKey('chat-rail'));
    final column = find.byKey(const ValueKey('chat-brackets'));
    final custom = find.descendant(of: rail, matching: find.byType(CustomPaint));
    RailPainter painter() => t.widget<CustomPaint>(custom.first).painter! as RailPainter;
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(1, 1));
    await mouse.moveTo(Offset(t.getCenter(column).dx, t.getCenter(find.text('Line 2')).dy));
    await settle(t);
    expect(painter().linked.value?.oldest, 7);
    expect(painter().collapsed, isEmpty);
    await mouse.moveTo(const Offset(10, 10));
    await settle(t);
    expect(painter().linked.value, isNull);
    expect(controller.offset, 0);
    await mouse.removePointer();
  });
}
