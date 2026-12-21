import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart' show Layer, ContainerLayer, LeaderLayer;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/appearance/accent.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/ui/message_hover_bar.dart';
import 'package:glacier/glacier.dart';

// A message's actions at its top corner while the mouse is over it (GMFB-127, tintin: "mby add actions on the right top
// corner of the message instead of only being at right click"). lib/ui/message_hover_bar.dart.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the mouse over a message brings up its bar; each button does what its menu line does', (tester) async {
    final accents = (await tester.runAsync(AccentSheets.load))!;
    final app = AppState()..setLook(Look.values.first);
    final done = <String>[];
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: GlacierTheme(
        sheet: accents.of(app),
        attrs: ghostAttrs(app, 'desktop'),
        child: Overlay(initialEntries: [
          OverlayEntry(
            builder: (_) => Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: const EdgeInsets.only(top: 80),
                child: SizedBox(
                  width: 600,
                  // A one-line message, shorter than the bar: the bar still takes every press.
                  height: 20,
                  child: MessageHoverBar(
                    quick: const ['👍', '❤️', '😂'],
                    onReact: (e) => done.add('react $e'),
                    onMoreReactions: () => done.add('more reactions'),
                    onReply: () => done.add('reply'),
                    onThread: () => done.add('thread'),
                    onEdit: () => done.add('edit'),
                    onMore: () => done.add('more'),
                    child: const ColoredBox(key: ValueKey('message'), color: Color(0xFF888888)),
                  ),
                ),
              ),
            ),
          ),
        ]),
      ),
    ));
    expect(find.byKey(const ValueKey('message-hover-bar')), findsNothing, reason: 'nothing until the mouse comes');

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(find.byKey(const ValueKey('message'))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.byKey(const ValueKey('message-hover-bar')), findsNothing, reason: 'not before the mouse has rested half a second');
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('message-hover-bar')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 150)); // Let the bar finish sliding into place.
    final bar = tester.getRect(find.byKey(const ValueKey('message-hover-bar')));
    final message = tester.getRect(find.byKey(const ValueKey('message')));
    expect(bar.right, lessThan(message.right), reason: 'at the top right corner, in from the edge');
    expect(bar.top, lessThan(message.top), reason: 'standing over the message\'s top edge');

    // The mouse goes from the message onto the bar, through the part past the message's edge: the bar stays.
    await mouse.moveTo(Offset(bar.center.dx, bar.top + 2));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('message-hover-bar')), findsOneWidget);

    // The + after the quick reactions, for the emoji picker (GMFB-175).
    expect(tester.getCenter(find.byKey(const ValueKey('hover-react-more'))).dx, greaterThan(tester.getCenter(find.byKey(const ValueKey('hover-react-😂'))).dx));
    final actions = find.descendant(of: find.byKey(const ValueKey('message-hover-bar')), matching: find.byType(GlacierPressable));
    final targets = [for (var i = 0; i < actions.evaluate().length; i++) tester.getRect(actions.at(i))];
    for (final rect in targets) {
      await mouse.moveTo(rect.center);
      await tester.pump();
      final highlight = find.descendant(of: actions, matching: find.byWidgetPredicate(
        (w) => w is DecoratedBox && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color != null,
      ));
      expect(tester.getRect(highlight), rect.deflate(1));
      expect(rect.size, targets.first.size);
      expect(rect.center.dy, bar.center.dy);
      expect(tester.getRect(find.byKey(const ValueKey('message-hover-bar'))), bar);
    }
    expect(targets.first.left - bar.left, closeTo(bar.right - targets.last.right, .01));
    expect(targets.first.left - bar.left, closeTo(targets.first.top - bar.top, .01));
    for (final (key, said) in [('hover-react-❤️', 'react ❤️'), ('hover-react-more', 'more reactions'), ('hover-reply', 'reply'), ('hover-thread', 'thread'), ('hover-edit', 'edit'), ('hover-more', 'more')]) {
      await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('message'))));
      await tester.pump(MessageHoverBar.showAfter);
      await tester.tap(find.byKey(ValueKey(key)), kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(done.last, said);
      expect(find.byKey(const ValueKey('message-hover-bar')), findsNothing, reason: 'a press closes the bar');
    }

    // The mouse gone: so is the bar.
    await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('message'))));
    await tester.pump();
    await mouse.moveTo(const Offset(5, 400));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('message-hover-bar')), findsNothing);
    await mouse.removePointer();
  });

  for (final direction in TextDirection.values) {
    testWidgets('the full toolbar stays usable in a narrow thread ($direction)', (tester) async {
      final accents = (await tester.runAsync(AccentSheets.load))!;
      final app = AppState()..setLook(Look.orbit);
      var picked = false;
      const thread = ValueKey('narrow-thread');
      const bubble = ValueKey('short-bubble');
      await tester.pumpWidget(Directionality(
        textDirection: direction,
        child: GlacierTheme(
          sheet: accents.of(app),
          attrs: ghostAttrs(app, 'desktop'),
          child: Overlay(initialEntries: [
            OverlayEntry(builder: (_) => Center(child: SizedBox(
              key: thread, width: 172,
              child: MessageHoverBar(
                quick: const ['👍', '❤️', '😂'],
                onReact: (_) {}, onMoreReactions: () {}, onReply: () {}, onEdit: () {}, onThread: () {},
                onMore: () => picked = true,
                child: const Row(children: [
                  MessageHoverAnchor(mine: false, child: SizedBox(
                    key: bubble, width: 90, height: 32, child: ColoredBox(color: Color(0xff888888)),
                  )),
                ]),
              ),
            ))),
          ]),
        ),
      ));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(find.byKey(bubble)));
      addTearDown(mouse.removePointer);
      await tester.pump(MessageHoverBar.showAfter);
      await tester.pump(const Duration(milliseconds: 200));
      final toolbar = find.byKey(const ValueKey('message-hover-bar'));
      final bounds = tester.getRect(toolbar);
      final area = tester.getRect(find.byKey(thread));
      expect(bounds.left, greaterThan(area.left));
      expect(bounds.right, lessThan(area.right));
      final items = find.descendant(of: toolbar, matching: find.byType(GlacierPressable));
      expect(items, findsNWidgets(8));
      expect(tester.getRect(items.at(3)).top, tester.getRect(items.first).top);
      expect(tester.getRect(items.at(4)).top, greaterThan(tester.getRect(items.first).top));
      expect(tester.getRect(items.at(4)).top, tester.getRect(items.last).top);
      for (var i = 0; i < 8; i++) {
        final item = tester.getRect(items.at(i));
        expect(bounds.contains(item.topLeft), isTrue);
        expect(bounds.contains(item.bottomRight), isTrue);
        await mouse.moveTo(item.center);
        await tester.pump();
        expect(tester.getRect(toolbar), bounds);
      }
      await tester.tap(items.last, kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(picked, isTrue);
    });
  }

  // A mouse passing over messages on its way elsewhere brings none up.
  testWidgets('a mouse passing over brings up nothing', (tester) async {
    final accents = (await tester.runAsync(AccentSheets.load))!;
    final app = AppState()..setLook(Look.values.first);
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: GlacierTheme(
        sheet: accents.of(app),
        attrs: ghostAttrs(app, 'desktop'),
        child: Overlay(initialEntries: [
          OverlayEntry(
            builder: (_) => Column(children: [
              for (var i = 0; i < 6; i++) SizedBox(width: 300, height: 40, child: MessageHoverBar(onMore: () {}, child: ColoredBox(key: ValueKey('message-$i'), color: const Color(0xFF888888)))),
            ]),
          ),
        ]),
      ),
    ));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(find.byKey(const ValueKey('message-0'))));
    for (var i = 1; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 300));
      await mouse.moveTo(tester.getCenter(find.byKey(ValueKey('message-$i'))));
      expect(find.byKey(const ValueKey('message-hover-bar')), findsNothing, reason: 'message ${i - 1} only passed over');
    }
    await mouse.moveTo(const Offset(5, 590));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('message-hover-bar')), findsNothing, reason: 'the mouse gone before the last one\'s half second');
    await mouse.removePointer();
  });

  testWidgets('a touch never brings it up', (tester) async {
    final accents = (await tester.runAsync(AccentSheets.load))!;
    final app = AppState()..setLook(Look.values.first);
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: GlacierTheme(
        sheet: accents.of(app),
        attrs: ghostAttrs(app, 'desktop'),
        child: Overlay(initialEntries: [
          OverlayEntry(builder: (_) => Center(child: SizedBox(width: 300, height: 40, child: MessageHoverBar(onMore: () {}, child: const ColoredBox(key: ValueKey('message'), color: Color(0xFF888888)))))),
        ]),
      ),
    ));
    await tester.tap(find.byKey(const ValueKey('message')));
    await tester.pump();
    expect(find.byKey(const ValueKey('message-hover-bar')), findsNothing);
  });

  // GMFB-137, tintin: "edit message feature?": a pencil on one's own message, none on anyone else's.
  testWidgets('a pencil only where the message may be changed', (tester) async {
    final accents = (await tester.runAsync(AccentSheets.load))!;
    final app = AppState()..setLook(Look.values.first);
    Future<void> show({VoidCallback? onEdit}) async {
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: GlacierTheme(
          sheet: accents.of(app),
          attrs: ghostAttrs(app, 'desktop'),
          child: Overlay(initialEntries: [
            OverlayEntry(builder: (_) => Center(child: SizedBox(width: 300, height: 40, child: MessageHoverBar(onMore: () {}, onEdit: onEdit, child: const ColoredBox(key: ValueKey('message'), color: Color(0xFF888888)))))),
          ]),
        ),
      ));
    }

    await show();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(find.byKey(const ValueKey('message'))));
    await tester.pump(MessageHoverBar.showAfter);
    expect(find.byKey(const ValueKey('message-hover-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('hover-edit')), findsNothing, reason: 'someone else\'s');
    await mouse.removePointer();
    await tester.pumpWidget(const SizedBox());
    await show(onEdit: () {});
    await mouse.addPointer(location: tester.getCenter(find.byKey(const ValueKey('message'))));
    await tester.pump(MessageHoverBar.showAfter);
    expect(find.byKey(const ValueKey('hover-edit')), findsOneWidget, reason: 'one\'s own');
    await mouse.removePointer();
  });

  testWidgets('A horizontal row finds its vertical viewport and follows a replaced scroll position', (tester) async {
    final accents = (await tester.runAsync(AccentSheets.load))!;
    final app = AppState()..setLook(Look.values.first);
    final scroll = ScrollController();
    final bounce = ValueNotifier(false);
    addTearDown(scroll.dispose);
    addTearDown(bounce.dispose);
    var more = 0;
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: GlacierTheme(
        sheet: accents.of(app),
        attrs: ghostAttrs(app, 'desktop'),
        child: Overlay(initialEntries: [
          OverlayEntry(builder: (_) => Column(children: [
            const SizedBox(height: 90),
            Expanded(child: ValueListenableBuilder(
              valueListenable: bounce,
              builder: (_, ios, _) => SingleChildScrollView(
                key: const ValueKey('timeline'),
                controller: scroll,
                physics: ios ? const BouncingScrollPhysics() : const ClampingScrollPhysics(),
                child: Column(children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: 940, height: 230,
                      child: MessageHoverBar(
                        quick: const ['👍'],
                        onReact: (_) {},
                        onMore: () => more++,
                        child: const ColoredBox(key: ValueKey('wide'), color: Color(0xFF888888)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 1150),
                ]),
              ),
            )),
          ])),
        ]),
      ),
    ));
    final viewport = tester.getRect(find.byKey(const ValueKey('timeline')));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(find.byKey(const ValueKey('wide'))));
    await tester.pump(MessageHoverBar.showAfter);
    final bar = find.byKey(const ValueKey('message-hover-bar'));
    expect(tester.getRect(bar).top, greaterThanOrEqualTo(viewport.top));
    final old = scroll.position;
    bounce.value = true;
    await tester.pump();
    expect(scroll.position, isNot(same(old)));
    scroll.jumpTo(80);
    await tester.pump();
    expect(tester.getRect(bar).top, greaterThanOrEqualTo(viewport.top));
    expect(tester.getRect(bar).right, lessThanOrEqualTo(viewport.right));
    await tester.tap(find.byKey(const ValueKey('hover-more')), kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(more, 1);
    await mouse.removePointer();
  });

  testWidgets('the bar stays inside the list, off the chat\'s header, at the top and as the list scrolls', (tester) async {
    final accents = (await tester.runAsync(AccentSheets.load))!;
    final app = AppState()..setLook(Look.values.first);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final done = <String>[];
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: GlacierTheme(
        sheet: accents.of(app),
        attrs: ghostAttrs(app, 'desktop'),
        child: Overlay(initialEntries: [
          OverlayEntry(
            builder: (_) => Column(children: [
              const SizedBox(key: ValueKey('header'), height: 60),
              Expanded(
                child: ListView(key: const ValueKey('list'), controller: scroll, children: [
                  for (var i = 0; i < 6; i++)
                    SizedBox(
                      height: 200,
                      child: MessageHoverBar(
                        quick: const ['👍'],
                        onReact: (_) {},
                        onMore: () => done.add('more $i'),
                        child: ColoredBox(key: ValueKey('message $i'), color: const Color(0xFF888888)),
                      ),
                    ),
                ]),
              ),
            ]),
          ),
        ]),
      ),
    ));
    final list = tester.getRect(find.byKey(const ValueKey('list')));
    Rect bar() => tester.getRect(find.byKey(const ValueKey('message-hover-bar')));

    // The first message, at the list's very top: half the bar stood over the header.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(find.byKey(const ValueKey('message 0'))));
    await tester.pump(MessageHoverBar.showAfter);
    expect(bar().top, greaterThanOrEqualTo(list.top), reason: 'not over the header');
    expect(bar().top, lessThan(list.top + 20), reason: 'just inside the list, over the message');

    // Scrolled partly up under the header, the mouse still on it: the bar goes no higher than the list's top, frame by
    // frame, with no rebuild of its own.
    for (final by in [30.0, 90.0, 150.0]) {
      scroll.jumpTo(by);
      await tester.pump();
      expect(tester.getRect(find.byKey(const ValueKey('message 0'))).top, lessThan(list.top));
      expect(bar().top, greaterThanOrEqualTo(list.top), reason: 'scrolled $by: not over the header');
      expect(bar().top, lessThan(list.top + 20));
    }

    // Moved, it still takes its presses where it is drawn.
    await tester.tap(find.byKey(const ValueKey('hover-more')), kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(done, ['more 0']);

    // A message lower down, with room above it, keeps its bar over its top edge as before.
    scroll.jumpTo(0);
    await tester.pump();
    await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('message 1'))));
    await tester.pump(MessageHoverBar.showAfter);
    final second = tester.getRect(find.byKey(const ValueKey('message 1')));
    expect(bar().top, lessThan(second.top));
    expect(bar().bottom, greaterThan(second.top));
    await mouse.removePointer();
  });

  for (final (mine, bubbleWidth, says) in [(false, 120.0, 'received'), (true, 120.0, 'sent'), (false, 560.0, 'received, the row too narrow beside it')]) {
    testWidgets('the bar goes by the bubble: $says', (tester) async {
      final accents = (await tester.runAsync(AccentSheets.load))!;
      final app = AppState()..setLook(Look.values.first);
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: GlacierTheme(
          sheet: accents.of(app),
          attrs: ghostAttrs(app, 'desktop'),
          child: Overlay(initialEntries: [
            OverlayEntry(
              builder: (_) => Align(
                alignment: Alignment.topLeft,
                child: Padding(
                  padding: const EdgeInsets.only(top: 80),
                  child: SizedBox(
                    width: 600,
                    child: MessageHoverBar(
                      quick: const ['👍', '❤️', '😂'],
                      onReact: (_) {},
                      onReply: () {},
                      onMore: () {},
                      child: Row(mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start, children: [
                        MessageHoverAnchor(mine: mine, child: SizedBox(key: const ValueKey('bubble'), width: bubbleWidth, height: 40, child: const ColoredBox(color: Color(0xFF888888)))),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ]),
        ),
      ));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(find.byKey(const ValueKey('bubble'))));
      await tester.pump(MessageHoverBar.showAfter);
      final bar = tester.getRect(find.byKey(const ValueKey('message-hover-bar')));
      final bubble = tester.getRect(find.byKey(const ValueKey('bubble')));
      expect(bar.top, lessThan(bubble.top), reason: 'over the bubble\'s top edge');
      if (bubbleWidth > 500) {
        expect(bar.right, lessThan(bubble.right), reason: 'no room beside it: turned back over the bubble\'s top right');
        expect(bar.right, greaterThan(bubble.right - 40));
      } else if (mine) {
        expect(bar.right, lessThan(bubble.left + 20), reason: 'at the sent bubble\'s top left, reaching out to the left');
        expect(bar.right, greaterThan(bubble.left));
      } else {
        expect(bar.left, greaterThan(bubble.right - 20), reason: 'at the received bubble\'s top right, not the row\'s far end');
        expect(bar.left, lessThan(bubble.right));
        expect(bar.right, lessThan(500));
      }
      await mouse.removePointer();
    });
  }

  // Matt, 2026-12-04: "Scrolling on the general chat ... is incredibly laggy" (since 0.13.15 gave each bubble a second
  // link for the bar): a leader is a layer of its own, cutting the chat's picture apart at every message on every frame.
  testWidgets('no layer of its own until the mouse brings the bar up, and none again once it has gone', (tester) async {
    final accents = (await tester.runAsync(AccentSheets.load))!;
    final app = AppState()..setLook(Look.values.first);
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: GlacierTheme(
        sheet: accents.of(app),
        attrs: ghostAttrs(app, 'desktop'),
        child: Overlay(initialEntries: [
          OverlayEntry(
            builder: (_) => Column(children: [
              for (var i = 0; i < 20; i++)
                SizedBox(
                  width: 600,
                  height: 24,
                  child: MessageHoverBar(
                    onMore: () {},
                    child: Row(children: [MessageHoverAnchor(mine: false, child: SizedBox(key: ValueKey('bubble-$i'), width: 120, height: 20, child: const ColoredBox(color: Color(0xFF888888))))]),
                  ),
                ),
            ]),
          ),
        ]),
      ),
    ));
    int leaders() {
      var n = 0;
      void walk(Layer? l) {
        for (; l != null; l = l.nextSibling) {
          if (l is LeaderLayer) n++;
          if (l is ContainerLayer) walk(l.firstChild);
        }
      }
      walk(tester.binding.renderViews.first.debugLayer);
      return n;
    }

    expect(leaders(), 0, reason: 'twenty messages, nothing hovered: drawn as one picture');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(find.byKey(const ValueKey('bubble-3'))));
    await tester.pump(MessageHoverBar.showAfter);
    expect(find.byKey(const ValueKey('message-hover-bar')), findsOneWidget);
    expect(leaders(), 2, reason: 'the hovered message\'s row and bubble, for the bar to follow');
    await mouse.moveTo(const Offset(700, 590));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('message-hover-bar')), findsNothing);
    expect(leaders(), 0);
    await mouse.removePointer();
  });
}

