import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph, debugOnProfilePaint;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/topics/chat_topics.dart';
import 'package:ghost_messaging/ai/local_ai.dart';
import 'package:ghost_messaging/sms.dart' show Person;
import 'package:ghost_messaging/ui/chat/chat_rail.dart';
import 'package:ghost_messaging/ui/chat/chat_rows.dart';
import 'package:ghost_messaging/art/app_icon.dart' show AppIcon, Lucide;
import 'package:ghost_messaging/ui/common/common.dart' show Avatar, Choice, IconTap;
import 'package:ghost_messaging/ui/chat/flat_line.dart';
import 'package:glacier/glacier.dart';

import '../../support/list_harness.dart';
import '../../support/topic_chat.dart';

// Matt, 2026-11-25: "in the right hand of the chat gutter add this same style of chat scrolling to show frequency of
// messages and who differently sent messages etc". Then, the same day: "Lets remove the popover for the summarized
// messages on the chat map for now and remove the tap and hold just allow scrolling normally it's a bit glitchy though
// when getting to the top or bottom dont change the main size of the chatmap scroll it up and down as we go back
// through history". Then, 2026-11-26: "when clicking something far up it doesn't go all the way to the message because
// it's still loading i assume and it's overall still kind of glitchy and i can't click and drag through it, please keep
// the same looks but do a revamp to make it far more performant and smooth", and of the held drag: "it scrolls in
// reverse when touching holding and scrolling". lib/ui/chat/chat_rail.dart, over lib/ui/chat/chat_rows.dart. Run with
// --update-goldens, the pictures are build/chat-rail/*.png.

const _minute = 60 * 1000;
final _now = DateTime(2026, 11, 25, 15).millisecondsSinceEpoch;

/// A chat, newest first: three bursts, a day apart, between Maya and oneself.
List<RailMark> _chat({int each = 20}) => [
      for (var day = 0; day < 3; day++)
        for (var i = 0; i < each; i++)
          RailMark(
            id: '$day-$i',
            at: _now - day * 24 * 60 * _minute - i * _minute ~/ 2,
            who: i.isEven ? 'maya' : 'me',
            mine: i.isOdd,
            name: i.isEven ? 'Maya Chen' : 'You',
            text: 'day $day line ${each - i}',
          ),
    ];

Future<void> _fonts() async {
  final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
  await loader.load();
}

/// A group's chat over a week, for a picture: busy evenings, a quiet day, three people and oneself.
List<RailMark> _week() {
  const people = [('maya', 'Maya Chen'), ('sam', 'Sam Okafor'), ('me', 'You'), ('lee', 'Lee Park')];
  const said = [
    'are we still on for Friday?', 'yes! 7 at the usual place', 'I can bring the projector', 'who has the cable though',
    'me, it is in the car', 'perfect', 'running ten late', 'no rush, the table is ours till 9', 'ok ordering for everyone',
    'get the dumplings', 'photos from last night are up', 'that one of Sam is going on the wall',
  ];
  final out = <RailMark>[];
  var at = _now;
  var k = 0;
  for (var burst = 0; burst < 7; burst++) {
    final n = [34, 6, 22, 3, 41, 12, 18][burst];
    for (var i = 0; i < n; i++, k++) {
      final p = people[(k * 7 + burst + (i ~/ 3)) % people.length];
      out.add(RailMark(at: at, who: p.$1, mine: p.$1 == 'me', name: p.$2, text: said[(said.length - 1 - (k % said.length))]));
      at -= (i % 5 == 4 ? 9 : 1) * _minute ~/ (burst.isEven ? 2 : 1);
    }
    at -= [5, 19, 3, 26, 14, 40, 8][burst] * 60 * _minute;
  }
  return out;
}

void main() {
  group('the lines', () {
    test('one for each message while they fit, a long line in a burst and a short one alone', () {
      final marks = [
        for (var i = 0; i < 9; i++) RailMark(at: _now - i * 20 * 1000, who: 'maya', mine: false),
        RailMark(at: _now - 3 * 60 * _minute, who: 'me', mine: true),
      ];
      final ticks = ChatRail.ticksOf(marks, 40);
      expect(ticks, hasLength(10));
      expect(ticks.first.rate, 1, reason: 'nine within minutes');
      expect(ticks.last.rate, 0, reason: 'alone, hours before');
      expect(ticks.last.mine, isTrue);
      expect(ticks.first.who, 'maya');
    });

    test('more messages than lines: each line is several, and whoever wrote most of them', () {
      final marks = [
        for (var i = 0; i < 300; i++) RailMark(at: _now - i * _minute, who: i < 150 ? (i % 3 == 0 ? 'me' : 'maya') : 'me', mine: i < 150 ? i % 3 == 0 : true),
      ];
      final ticks = ChatRail.ticksOf(marks, 50);
      expect(ticks, hasLength(50));
      expect(ticks.first.who, 'maya');
      expect(ticks.first.mine, isFalse);
      expect(ticks.last.who, 'me');
      expect(ticks.last.mine, isTrue);
    });

    test('nothing for nothing', () {
      expect(ChatRail.ticksOf(const [], 10), isEmpty);
      expect(ChatTopics.sectionsOf(const []), isEmpty);
    });
  });

  test('events have a place on the map but do not open or describe a section', () {
    final marks = [
      RailMark(at: _now, who: 'maya', mine: false, name: 'Maya', text: 'ok'),
      RailMark(at: _now - 1000, who: '', mine: false, text: 'Maya joined', quiet: true),
      RailMark(at: _now - 2000, who: 'me', mine: true, text: 'bring the charger'),
    ];
    final section = ChatTopics.sectionsOf(marks).single;
    expect(section.count, 2);
    expect(section.reply(marks)?.text, 'ok');
    expect(ChatTopics.chunksOf(marks).single.lines, 'You: bring the charger\nMaya: ok');
    expect(ChatTopics.sectionsOf([marks[1]]), isEmpty);
  });

  group('in a chat', () {
    /// A chat's list with its map, 700 by 600 with rows 48 tall unless [tall] says, or [row] makes them. [marks] can
    /// be given again, as when older messages are loaded or a new one comes. Every row built is noted in [built]. A
    /// row is keyed by its message's place from the oldest (`row-1` the oldest), which no newer message changes.
    Future<ScrollController> openOn(WidgetTester tester, ValueNotifier<List<RailMark>> marks, {bool expandMap = true, double Function(int i)? tall, Widget Function(int fromOldest)? row, ScrollPhysics? physics, List<int>? built, Size size = const Size(700, 600), AppState? app, String theme = 'light', String chat = 'test', Choice? Function(String)? follow}) async {
      final sheet = await loadSheet(tester);
      final c = ScrollController();
      addTearDown(c.dispose);
      await pumpScreen(
        tester,
        sheet,
        ValueListenableBuilder<List<RailMark>>(
          valueListenable: marks,
          builder: (context, m, _) => ChatRail(
            controller: c,
            marks: m,
            chat: chat,
            follow: follow,
            child: ChatListView.builder(
              controller: c,
              reverse: true,
              physics: physics,
              padding: const EdgeInsets.only(left: 12, right: ChatRail.gutter),
              itemCount: m.length,
              // A message by its place from the oldest, as its row is keyed.
              idOf: (i) => m.length - i,
              itemBuilder: (context, i) {
                built?.add(i);
                final made = row?.call(m.length - i);
                return made != null ? KeyedSubtree(key: ValueKey('row-${m.length - i}'), child: made) : SizedBox(key: ValueKey('row-${m.length - i}'), height: tall?.call(i) ?? 48, child: Text(m[i].text));
              },
            ),
          ),
        ),
        app ?? AppState(),
        size: size,
        theme: theme,
        platform: 'desktop',
      );
      await tester.pump();
      await tester.pump();
      final toggle = find.byKey(const ValueKey('chat-map-toggle'));
      if (expandMap && toggle.evaluate().isNotEmpty) {
        await tester.tap(toggle);
        await tester.pump();
      }
      return c;
    }

    Future<ScrollController> open(WidgetTester tester, List<RailMark> marks, {double Function(int i)? tall, List<int>? built}) => openOn(tester, ValueNotifier(marks), tall: tall, built: built);

    final rail = find.byKey(const ValueKey('chat-rail'));
    RailPainter painter(WidgetTester tester) => tester.widget<CustomPaint>(find.descendant(of: rail, matching: find.byType(CustomPaint))).painter! as RailPainter;

    /// [n] messages a minute apart, newest first.
    List<RailMark> long(int n) => [for (var i = 0; i < n; i++) RailMark(at: _now - i * _minute, who: i.isEven ? 'maya' : 'me', mine: i.isOdd, name: i.isEven ? 'Maya Chen' : 'You', text: 'line ${n - i}')];

    setUpAll(_fonts);

    testWidgets('a picture of a week of a group', (tester) async {
      await open(tester, _week());
      expect(rail, findsOneWidget);
      if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/chat-rail/week.png'));
    });

    testWidgets('a short chat has no map', (tester) async {
      await open(tester, _chat(each: 2));
      expect(rail, findsNothing);
    });

    testWidgets('the map is at the right, and a press on it goes there', (tester) async {
      final c = await open(tester, _chat());
      expect(rail, findsOneWidget);
      expect(tester.getRect(rail).right, 700);
      expect(c.offset, 0);
      if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/chat-rail/rail.png'));
      // Its top is the oldest end.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getRect(rail).topCenter + const Offset(0, 2));
      addTearDown(mouse.removePointer);
      await mouse.down(tester.getRect(rail).topCenter + const Offset(0, 2));
      await mouse.up();
      await settle(tester);
      expect(c.offset, greaterThan(c.position.maxScrollExtent - 60), reason: 'at the oldest');
      // And a finger's press does the same: its foot is newer, and once the map is back there, the newest.
      for (var k = 0; k < 2; k++) {
        await tester.tapAt(tester.getRect(rail).bottomCenter - const Offset(0, 2));
        await settle(tester);
      }
      expect(c.offset, 0, reason: 'the newest');
    });

    testWidgets('a press goes to the message pressed, exactly, however tall the rows between', (tester) async {
      // Rows of very different heights, so a guess by the scroll's share of its length lands somewhere else.
      final marks = _chat();
      await open(tester, marks, tall: (i) => i < 20 ? 30 : (i < 40 ? 140 : 60));
      final box = tester.getRect(rail);
      // The 40th message from the newest (39, counted from 0), by where its line is.
      await tester.tapAt(Offset(box.center.dx, box.top + painter(tester).yOf(39)));
      await settle(tester);
      final row = find.byKey(ValueKey('row-${marks.length - 39}'));
      expect(row, findsOneWidget);
      expect(tester.getRect(row).center.dy, closeTo(300, 1), reason: 'in the middle of the screen');
    });

    testWidgets('one preview at a time and no card over empty space at the foot', (tester) async {
      final c = await open(tester, _chat());
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(rail));
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(rail) + const Offset(0, 1));
      await settle(tester);
      expect(find.byKey(const ValueKey('chat-rail-preview')), findsOneWidget);
      await mouse.moveTo(const Offset(100, 300));
      await tester.pump();
      // Held at its foot, where the chat is already: nothing moves, nothing opens.
      final size = tester.getSize(rail);
      final touch = await tester.startGesture(tester.getRect(rail).bottomCenter - const Offset(0, 2));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await settle(tester);
      expect(find.byKey(const ValueKey('chat-rail-preview')), findsNothing);
      expect(c.offset, 0);
      expect(tester.getSize(rail), size);
      await touch.up();
      await settle(tester);
      expect(find.byKey(const ValueKey('chat-rail-preview')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the map swells under a mouse over it and under a finger scrolling over it, and settles once they go', (tester) async {
      final c = await open(tester, long(300));
      final box = tester.getRect(rail);
      final rest = [for (var i = 0; i < 80; i++) painter(tester).yOf(i)];
      expect([for (var i = 0; i < 80; i++) painter(tester).growOf(i)], everyElement(1.0));
      // A mouse over the middle: the line under it is the largest, those far off are as they were.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(100, 300));
      addTearDown(mouse.removePointer);
      const under = 30;
      await mouse.moveTo(Offset(box.center.dx, box.top + rest[under]));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final p = painter(tester);
      expect(p.growOf(under), closeTo(ChatRail.magnifyMost, 0.05));
      expect(p.yOf(under), closeTo(rest[under], 0.01), reason: 'the line under the pointer stays where it is');
      expect(p.growOf(under + 20), lessThan(p.growOf(under + 4)));
      expect(p.growOf(under + 40), closeTo(1, 0.01));
      expect(p.yOf(under) - p.yOf(under + 1), greaterThan(ChatRail.pitch * 1.8), reason: 'further apart under it');
      expect(p.yOf(under + 1) - p.yOf(under + 2), greaterThan(p.yOf(under + 15) - p.yOf(under + 16)));
      expect(c.offset, 0, reason: 'a mouse over it scrolls nothing');
      if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/chat-rail/swell.png'));
      await mouse.moveTo(const Offset(100, 300));
      await settle(tester);
      expect(painter(tester).growOf(under), 1);
      // A finger drawn over it scrolls the chat, and the swell goes with the finger.
      final touch = await tester.startGesture(Offset(box.center.dx, box.top + 200));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(painter(tester).growOf(_nearest(painter(tester), 200)), greaterThan(2));
      for (var k = 0; k < 6; k++) {
        await touch.moveBy(const Offset(0, 20));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(c.offset, greaterThan(60), reason: 'still scrolls the chat');
      await tester.pump(const Duration(milliseconds: 300));
      final q = painter(tester), at = _nearest(q, 320);
      expect(q.yOf(at), closeTo(320, ChatRail.pitch * ChatRail.magnifyMost), reason: 'under the finger where it is now');
      expect(q.growOf(at), greaterThan(2));
      await touch.up();
      await settle(tester);
      expect([for (var i = 0; i < 300; i += 9) painter(tester).growOf(i)], everyElement(1.0));
      expect(tester.takeException(), isNull);
    });

    // Matt, 2026-11-26: "i'd like to be able to tap and hold to initate the scrolling mechanic and click and hold as well";
    // then: "i can't click and drag through it", and "in the current chat map it scrolls in reverse when touching
    // holding and scrolling".
    for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.mouse]) {
      testWidgets('taken hold of with a ${kind.name} and drawn along: the chat is at the message under the pointer, UP the map OLDER, the map itself still', (tester) async {
        final c = await open(tester, long(300));
        c.jumpTo(48.0 * 100);
        await settle(tester);
        final box = tester.getRect(rail);
        final p0 = painter(tester);
        final at0 = p0.place(p0.tall).at;
        final y0 = p0.tall / 2;
        final under = _nearest(p0, y0);
        Finder row(int mark) => find.byKey(ValueKey('row-${300 - mark}'));
        final g = await tester.createGesture(kind: kind);
        if (kind == PointerDeviceKind.mouse) await g.addPointer(location: Offset(box.center.dx, box.top + y0));
        await g.down(Offset(box.center.dx, box.top + y0));
        if (kind == PointerDeviceKind.touch) {
          await tester.pump(const Duration(milliseconds: 200));
          expect(c.offset, closeTo(48.0 * 100, 0.01), reason: 'a finger not yet held long enough moves nothing');
          await tester.pump(ChatRail.holdFor);
        }
        await settle(tester);
        expect(tester.getRect(row(under)).center.dy, closeTo(300, 1), reason: 'held: the message whose line is under the pointer is in the middle');
        final held = c.offset;
        // Up the map by ten lines: ten messages OLDER, and further up the chat.
        for (var k = 0; k < 10; k++) {
          await g.moveBy(const Offset(0, -ChatRail.pitch));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await settle(tester);
        expect(tester.getRect(row(under + 10)).center.dy, closeTo(300, 1), reason: 'ten lines up the map is ten messages older');
        expect(c.offset, closeTo(held + 480, 1));
        expect(painter(tester).place(p0.tall).at, closeTo(at0, 0.01), reason: 'the map itself has not moved under the pointer');
        // (Taken hold of at its middle, so no further from the pointer than half a line, swollen as lines there are.)
        expect(painter(tester).yOf(under + 10), closeTo(y0 - 10 * ChatRail.pitch, ChatRail.pitch / 2 * ChatRail.magnifyMost + 0.5), reason: 'that message\'s line is the one under the pointer');
        expect(painter(tester).seen.lo, lessThan(under + 10));
        expect(painter(tester).seen.hi, greaterThan(under + 10), reason: 'and it is one of the bright ones');
        // Half a line more is half a message more: the chat goes with the pointer, not a message at a time.
        await g.moveBy(const Offset(0, -ChatRail.pitch / 2));
        await settle(tester);
        expect(c.offset, closeTo(held + 480 + 24, 1));
        await g.moveBy(const Offset(0, ChatRail.pitch / 2));
        // Down the map past where it began: newer.
        for (var k = 0; k < 25; k++) {
          await g.moveBy(const Offset(0, ChatRail.pitch));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await settle(tester);
        expect(tester.getRect(row(under - 15)).center.dy, closeTo(300, 1), reason: 'fifteen lines under where it began is fifteen messages newer');
        expect(painter(tester).place(p0.tall).at, closeTo(at0, 0.01));
        // Let go: the chat stays, and the map glides back to its frame on what is on the screen.
        final left = c.offset;
        await g.up();
        if (kind == PointerDeviceKind.mouse) await g.removePointer();
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 100));
        final gliding = painter(tester).place(p0.tall).at;
        expect(gliding, lessThan(at0));
        await settle(tester);
        expect(c.offset, left);
        final p1 = painter(tester);
        expect(p1.place(p1.tall).at, lessThan(gliding), reason: 'it glided, it did not jump');
        expect(p1.yOf(under - 15), closeTo(p1.tall / 2, ChatRail.pitch), reason: 'what is on the screen is in the map\'s middle again');
        expect(tester.takeException(), isNull);
      });
    }

    // A mouse's button had to be held still for 300 ms first,
    // within 18 px: pressed and drawn at once, as anyone does, nothing happened at all.
    testWidgets('a mouse pressed and drawn along at once, with no wait, takes the chat with it', (tester) async {
      final c = await open(tester, long(300));
      c.jumpTo(48.0 * 100);
      await settle(tester);
      final box = tester.getRect(rail);
      final y0 = painter(tester).tall / 2;
      final under = _nearest(painter(tester), y0);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset(box.center.dx, box.top + y0));
      addTearDown(mouse.removePointer);
      await mouse.down(Offset(box.center.dx, box.top + y0));
      await tester.pump(const Duration(milliseconds: 8));
      await mouse.moveBy(const Offset(0, -40), timeStamp: const Duration(milliseconds: 30));
      await tester.pump(const Duration(milliseconds: 16));
      await mouse.moveBy(const Offset(3, -80), timeStamp: const Duration(milliseconds: 60));
      await tester.pump(const Duration(milliseconds: 16));
      expect(c.offset, greaterThan(48.0 * 100 + 600), reason: 'already well on the way, 60 ms after the press');
      await settle(tester);
      expect(tester.getRect(find.byKey(ValueKey('row-${300 - (under + 20)}'))).center.dy, closeTo(300, 1), reason: '120 up the map is twenty messages older');
      await mouse.up();
      await settle(tester);
      expect(c.offset, closeTo(48.0 * (under + 20) + 24 - 300, 1), reason: 'and it stays there');
      expect(tester.takeException(), isNull);
    });

    testWidgets('returning to the centre before reaching the end stops automatic scrolling', (tester) async {
      final c = await open(tester, long(900));
      c.jumpTo(48.0 * 300);
      await settle(tester);
      final box = tester.getRect(rail);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: box.center);
      addTearDown(mouse.removePointer);
      await mouse.down(box.center);
      await settle(tester);
      final start = painter(tester).place(box.height).at;
      await mouse.moveTo(Offset(box.center.dx, box.top + 6));
      for (var frame = 0; frame < 45; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(painter(tester).place(box.height).at, greaterThan(start + ChatRail.pitch));
      await mouse.moveTo(box.center);
      await settle(tester);
      final stopped = c.offset;
      expect(stopped, inExclusiveRange(0, c.position.maxScrollExtent));
      await tester.pump(const Duration(seconds: 1));
      expect(c.offset, closeTo(stopped, 0.1));
      await mouse.up();
      await settle(tester);
    });

    testWidgets('a pointer crossing during a touch leaves no magnification after both leave', (tester) async {
      final c = await open(tester, long(200));
      final centre = tester.getCenter(rail);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(100, 300));
      addTearDown(mouse.removePointer);
      final finger = await tester.startGesture(centre);
      await mouse.moveTo(centre);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(painter(tester).growOf(_nearest(painter(tester), 300)), greaterThan(1.5));
      await finger.cancel();
      await settle(tester);
      await mouse.moveTo(const Offset(100, 300));
      await settle(tester);
      expect(c.offset, 0);
      expect([for (var i = 0; i < 200; i += 8) painter(tester).growOf(i)], everyElement(1.0));
      expect(tester.takeException(), isNull);
    });

    testWidgets('held near the map\'s top or foot, or past it, the map rolls on: one hold goes through the whole chat', (tester) async {
      final c = await open(tester, long(900));
      c.jumpTo(48.0 * 300);
      await settle(tester);
      final box = tester.getRect(rail);
      final p0 = painter(tester);
      final at0 = p0.place(p0.tall).at;
      final topLine = _nearest(p0, 0);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: box.center);
      addTearDown(mouse.removePointer);
      await mouse.down(box.center);
      await settle(tester);
      // To just under the map's top: inside the zone that rolls it.
      await mouse.moveTo(Offset(box.center.dx, box.top + 6));
      for (var f = 0; f < 60; f++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final rolled = painter(tester).place(p0.tall).at;
      expect(rolled, greaterThan(at0 + 20 * ChatRail.pitch), reason: 'the map has rolled toward older messages under a pointer that is still');
      expect(painter(tester).seen.lo, greaterThan(topLine), reason: 'and the chat with it, past what the map showed when it was taken hold of');
      // Past the top it rolls faster.
      await mouse.moveTo(Offset(box.center.dx, box.top - 40));
      final before = painter(tester).place(p0.tall).at;
      for (var f = 0; f < 60; f++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(painter(tester).place(p0.tall).at - before, greaterThan(rolled - at0));
      // Held there, it comes to the oldest message and rests.
      for (var f = 0; f < 600 && c.offset < c.position.maxScrollExtent; f++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await settle(tester);
      expect(c.offset, closeTo(c.position.maxScrollExtent, 1), reason: 'the oldest end');
      expect(find.byKey(const ValueKey('row-1')), findsOneWidget);
      // Back in the middle it rolls no more; at the foot it rolls back toward the newest.
      await mouse.moveTo(box.center);
      await settle(tester);
      final rested = painter(tester).place(p0.tall).at;
      await tester.pump(const Duration(milliseconds: 300));
      expect(painter(tester).place(p0.tall).at, rested);
      await mouse.moveTo(Offset(box.center.dx, box.bottom - 4));
      for (var f = 0; f < 60; f++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(painter(tester).place(p0.tall).at, lessThan(rested - 20 * ChatRail.pitch));
      await mouse.up();
      await settle(tester);
      expect(tester.takeException(), isNull);
    });

    // Among rows of very different heights (a few lines of talk among pictures) the map's guesses at
    // where an unbuilt row was went back and forth, fourteen times, and ended hundreds of pixels from the message with
    // hundreds of rows built on the way.
    testWidgets('a press among rows of very different heights ends on the message, with only what is near it built', (tester) async {
      for (final tall in <double Function(int)>[
        (i) => i % 9 == 8 ? 28.0 : 320.0,
        (i) => (i ~/ 40).isEven ? 28.0 : 320.0,
        (i) => (i ~/ 25).isEven ? 320.0 : 28.0,
        (i) => i < 26 ? 28.0 : 240.0 + (i * 37 % 80),
      ]) {
        final built = <int>[];
        final c = await open(tester, long(420), tall: tall, built: built);
        for (final to in [0.02, 0.3, 0.97, 0.5, 0.0]) {
          final box = tester.getRect(rail);
          final p = painter(tester);
          final y = (p.tall * to).clamp(1.0, p.tall - 1);
          final mark = _nearest(p, y);
          built.clear();
          await tester.tapAt(Offset(box.center.dx, box.top + p.yOf(mark)));
          await settle(tester);
          final row = find.byKey(ValueKey('row-${420 - mark}'));
          expect(row, findsOneWidget, reason: 'message $mark is built');
          final r = tester.getRect(row);
          final atEnd = c.offset <= 0.5 || c.offset >= c.position.maxScrollExtent - 0.5;
          if (!atEnd) expect(r.center.dy, closeTo(300, 1), reason: 'message $mark in the middle of the screen');
          expect(r.bottom > 0 && r.top < 600, isTrue, reason: 'message $mark on the screen');
          expect(built.length, lessThan(90), reason: 'only what is near it and on the short run in to it');
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a press ends on the message though what is under it grows after, as a picture that loads does', (tester) async {
      final marks = ValueNotifier(long(420));
      // Every third message is 40 tall when first built and 240 a moment later.
      final c = await openOn(tester, marks, row: (k) => k % 3 == 0 ? const _Grows(from: 40, to: 240) : SizedBox(height: 30.0 + k % 50));
      await tester.pump(const Duration(milliseconds: 300));
      final box = tester.getRect(rail);
      final p = painter(tester);
      final mark = _nearest(p, 12);
      await tester.tapAt(Offset(box.center.dx, box.top + p.yOf(mark)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      // On its way; then everything round it loads.
      await settle(tester);
      await tester.pump(const Duration(milliseconds: 400));
      await settle(tester);
      final r = tester.getRect(find.byKey(ValueKey('row-${420 - mark}')));
      expect(r.center.dy, closeTo(300, 1), reason: 'still in the middle after what is under it grew');
      // And it is let go once the chat is scrolled by hand.
      await tester.drag(find.byType(ChatListView), const Offset(0, 60));
      await settle(tester);
      expect(tester.getRect(find.byKey(ValueKey('row-${420 - mark}'))).center.dy, greaterThan(340));
      expect(c.offset, greaterThan(0));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a press runs the chat in to the message: near at once, then the last of the way', (tester) async {
      final c = await open(tester, long(300));
      final box = tester.getRect(rail);
      final p = painter(tester);
      final mark = _nearest(p, 20);
      expect(mark, greaterThan(70), reason: 'far: some eighty messages up');
      final to = 48.0 * mark + 24 - 300;
      await tester.tapAt(Offset(box.center.dx, box.top + p.yOf(mark)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(c.offset, greaterThan(to - ChatRail.runway - 1), reason: 'put near at once: no further off than the runway');
      expect(c.offset, lessThan(to - 100), reason: 'and not yet there');
      final seen = <double>[c.offset];
      for (var f = 0; f < 20; f++) {
        await tester.pump(const Duration(milliseconds: 16));
        seen.add(c.offset);
      }
      for (var i = 1; i < seen.length; i++) {
        expect(seen[i], greaterThanOrEqualTo(seen[i - 1]), reason: 'only ever toward it');
      }
      expect(c.offset, closeTo(to, 0.5), reason: 'there, in a quarter of a second');
      // Scrolled by a wheel on the way, the run is given up: the chat is the person's.
      await tester.tapAt(Offset(box.center.dx, tester.getRect(rail).bottom - 10));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      final mid = c.offset;
      c.position.pointerScroll(120);
      await settle(tester);
      expect(c.offset, closeTo(mid + 120, 40), reason: 'left where the wheel put it, not run on to the foot');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a new message while one is held: the map does not move, and the chat stays on the message held', (tester) async {
      final marks = ValueNotifier(long(300));
      await openOn(tester, marks);
      final box = tester.getRect(rail);
      final p = painter(tester);
      final mark = _nearest(p, p.tall * 0.3);
      await tester.tapAt(Offset(box.center.dx, box.top + p.yOf(mark)));
      await settle(tester);
      final key = ValueKey('row-${300 - mark}');
      final was = tester.getRect(find.byKey(key));
      expect(was.center.dy, closeTo(300, 1));
      final lines = [for (final i in [mark - 20, mark, mark + 20]) painter(tester).yOf(i)];
      // Two more at the foot: every message is two further up the list.
      marks.value = [
        RailMark(at: _now + 2 * _minute, who: 'maya', mine: false, name: 'Maya Chen', text: 'line 302'),
        RailMark(at: _now + _minute, who: 'me', mine: true, name: 'You', text: 'line 301'),
        ...marks.value,
      ];
      await tester.pump();
      expect(tester.getRect(find.byKey(ValueKey('row-${300 - mark}'))), was, reason: 'the message held has not moved on the screen');
      expect([for (final i in [mark - 20, mark, mark + 20]) painter(tester).yOf(i + 2)], lines, reason: 'nor has any line of the map');
      await settle(tester);
      expect(tester.getRect(find.byKey(ValueKey('row-${300 - mark}'))), was);
      expect([for (final i in [mark - 20, mark, mark + 20]) painter(tester).yOf(i + 2)], lines);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a new message under an active map drag preserves the grabbed row until release', (tester) async {
      final marks = ValueNotifier(long(300));
      await openOn(tester, marks);
      final box = tester.getRect(rail);
      final p = painter(tester);
      final mark = _nearest(p, box.height * 0.45);
      final at = Offset(box.center.dx, box.top + p.yOf(mark));
      final mouse = await tester.startGesture(at, kind: PointerDeviceKind.mouse);
      await settle(tester);
      final selected = find.byKey(ValueKey('row-${300 - mark}'));
      final before = tester.getRect(selected);
      marks.value = [RailMark(at: _now + _minute, who: 'maya', mine: false, name: 'Maya', text: 'line 301'), ...marks.value];
      await tester.pump();
      expect(tester.getRect(selected), before);
      await mouse.moveTo(at - const Offset(80, 0));
      await mouse.up();
      await settle(tester);
      expect(tester.getRect(selected).center.dy, closeTo(before.center.dy, 1));
      expect(find.byKey(const ValueKey('chat-rail-preview')), findsNothing);
    });

    testWidgets('a replacement list controller drives the map and pointer cancellation releases it', (tester) async {
      final first = ScrollController(), next = ScrollController();
      addTearDown(first.dispose);
      addTearDown(next.dispose);
      final current = ValueNotifier(first);
      final marks = _chat();
      await pumpScreen(
        tester, await loadSheet(tester),
        ValueListenableBuilder<ScrollController>(
          valueListenable: current,
          builder: (context, controller, _) => ChatRail(
            controller: controller, marks: marks, chat: 'test',
            child: ChatListView.builder(
              controller: controller, reverse: true, itemCount: marks.length,
              idOf: (i) => marks.length - i,
              itemBuilder: (_, i) => SizedBox(height: 42, child: Text(marks[i].text)),
            ),
          ),
        ),
        AppState(), size: const Size(700, 600), platform: 'desktop',
      );
      final toggle = find.byKey(const ValueKey('chat-map-toggle'));
      if (toggle.evaluate().isNotEmpty) await tester.tap(toggle);
      await settle(tester);
      current.value = next;
      await settle(tester);
      expect(first.hasClients, isFalse);
      expect(next.hasClients, isTrue);
      final at = tester.getCenter(rail);
      await tester.sendEventToBinding(PointerScrollEvent(position: at, kind: PointerDeviceKind.mouse, scrollDelta: const Offset(0, -200)));
      await tester.sendEventToBinding(PointerScrollInertiaCancelEvent(position: at, kind: PointerDeviceKind.mouse));
      await settle(tester);
      expect(next.offset, 200);
      final finger = await tester.startGesture(at);
      await finger.cancel();
      await settle(tester);
      expect(next.offset, 200);
      expect(find.byKey(const ValueKey('chat-rail-preview')), findsNothing);
    });

    testWidgets('a wheel turned over the map scrolls the chat', (tester) async {
      final c = await open(tester, _week());
      expect(c.offset, 0);
      // Up the page, toward what is older: the chat is drawn bottom up, so its scroll grows.
      await tester.sendEventToBinding(PointerScrollEvent(position: tester.getCenter(rail), kind: PointerDeviceKind.mouse, scrollDelta: const Offset(0, -300)));
      await settle(tester);
      expect(c.offset, closeTo(300, 1));
      await tester.sendEventToBinding(PointerScrollEvent(position: tester.getCenter(rail), kind: PointerDeviceKind.mouse, scrollDelta: const Offset(0, 500)));
      await settle(tester);
      expect(c.offset, closeTo(0, 1));
    });

    testWidgets('two fingers on a trackpad over the map scroll the chat too', (tester) async {
      final c = await open(tester, _week());
      final at = tester.getCenter(rail);
      final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
      await pad.panZoomStart(at);
      await pad.panZoomUpdate(at, pan: const Offset(0, 60));
      await pad.panZoomUpdate(at, pan: const Offset(0, 260));
      await pad.panZoomEnd();
      await settle(tester);
      expect(c.offset, greaterThan(150));
    });

    testWidgets('a finger drawn over the map scrolls the chat as it does over the chat, with its glide after, and a finger put down stops the glide', (tester) async {
      final c = await open(tester, long(300));
      // Down the screen: toward what is older.
      await tester.drag(rail, const Offset(0, 200));
      await tester.pump();
      expect(c.offset, inInclusiveRange(170, 200), reason: 'the chat goes with the finger');
      await settle(tester);
      final rested = c.offset;
      await tester.fling(rail, const Offset(0, 200), 2500);
      final let = c.offset;
      expect(let, greaterThan(rested + 150));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 100));
      expect(c.offset, greaterThan(let + 50), reason: 'it glides on once let go');
      final touch = await tester.startGesture(tester.getCenter(rail));
      await tester.pump(const Duration(milliseconds: 16));
      final stopped = c.offset;
      await tester.pump(const Duration(milliseconds: 100));
      expect(c.offset, stopped, reason: 'held where the finger came down');
      await touch.moveBy(const Offset(0, -80));
      await touch.up();
      await settle(tester);
      expect(tester.takeException(), isNull);
    });

    // The map fitted every message into its height: 60
    // messages were 9 apart, 200 were 6 apart and several to a line, so a page of older ones drew it all again.
    testWidgets('older messages extend the top-right map without moving the first frame or changing its pitch', (tester) async {
      final marks = ValueNotifier(long(50));
      final c = await openOn(tester, marks);
      expect(painter(tester).ticks, hasLength(50), reason: 'a line a message');
      expect(painter(tester).yOf(0) - painter(tester).yOf(1), ChatRail.pitch);
      c.jumpTo(c.position.maxScrollExtent);
      await settle(tester);
      final box = tester.getRect(rail);
      // All of it fits: in the map's middle, not at its foot.
      final tall = painter(tester).tall;
      expect(painter(tester).yOf(0), tall / 2 + 50 * ChatRail.pitch / 2 - ChatRail.pitch / 2);
      expect(painter(tester).yOf(49), tall / 2 - 50 * ChatRail.pitch / 2 + ChatRail.pitch / 2);
      for (final n in [200, 500]) {
        final was = [for (final i in [0, 30, 49]) painter(tester).yOf(i)];
        marks.value = long(n);
        await tester.pump();
        expect([for (final i in [0, 30, 49]) painter(tester).yOf(i)], was, reason: 'no line jumps');
        await settle(tester);
        expect(tester.getRect(rail).topRight, box.topRight);
        expect(tester.getRect(rail).height, 540, reason: 'grows to the fixed viewport limit, then scrolls');
        expect(painter(tester).ticks, hasLength(n), reason: 'still a line a message');
        expect(painter(tester).yOf(0) - painter(tester).yOf(1), ChatRail.pitch, reason: 'as far apart as they were');
        // Glided on to its frame: what is on the screen (the oldest dozen or so of the fifty) in its middle.
        expect(painter(tester).yOf(44), closeTo(painter(tester).tall / 2, ChatRail.pitch * 1.5));
      }
    });

    testWidgets('a chat longer than the map: the map is a frame on what is on the screen, moved with the chat, smoothly, and rests at each end', (tester) async {
      final marks = ValueNotifier(long(300));
      final c = await openOn(tester, marks);
      final size = tester.getSize(rail);
      final tall = painter(tester).tall;
      expect(tall, 540, reason: 'nine tenths of the chat\'s height, in whole lines');
      expect(painter(tester).yOf(0), tall - ChatRail.pitch / 2, reason: 'the newest at its foot');
      // Near the newest end the map rests at its foot.
      c.jumpTo(48.0 * 20);
      await settle(tester);
      expect(painter(tester).yOf(0), tall - ChatRail.pitch / 2);
      // Further back: what is on the screen (12.5 rows, from 120 up) is in the map's middle.
      c.jumpTo(48.0 * 120);
      await settle(tester);
      expect(painter(tester).yOf(126), closeTo(tall / 2, ChatRail.pitch));
      final was = painter(tester).yOf(100);
      c.jumpTo(48.0 * 120 + 20);
      await tester.pump();
      expect(painter(tester).yOf(100), closeTo(was + ChatRail.pitch * 20 / 48, 0.01), reason: 'by exactly as much as the chat was scrolled');
      final held = painter(tester).yOf(100);
      c.jumpTo(48.0 * 110);
      await settle(tester);
      expect(painter(tester).yOf(100), closeTo(held - ChatRail.pitch * (10 + 20 / 48), 0.01), reason: 'back down, and the map with it');
      // The oldest end: its line at the map's top, and no further.
      c.jumpTo(c.position.maxScrollExtent);
      await settle(tester);
      expect(painter(tester).yOf(299), ChatRail.pitch / 2);
      expect(tester.getSize(rail), size);
      // Older ones loaded there: nothing jumps, the map glides on to put what is on the screen in its middle, and
      // scrolling on up takes it up with it.
      marks.value = long(450);
      await tester.pump();
      expect(painter(tester).yOf(299), ChatRail.pitch / 2);
      await settle(tester);
      expect(painter(tester).yOf(294), closeTo(tall / 2, ChatRail.pitch));
      expect(tester.getSize(rail), size);
      final up = painter(tester).yOf(299);
      c.jumpTo(c.offset + 48);
      await settle(tester);
      expect(painter(tester).yOf(299), closeTo(up + ChatRail.pitch, 0.01));
      // And the newest end again.
      c.jumpTo(0);
      await settle(tester);
      expect(painter(tester).yOf(0), tall - ChatRail.pitch / 2);
      expect(tester.getSize(rail), size);
    });

    testWidgets('pulled past an end, as a phone\'s list can be, the map does not move or change its size', (tester) async {
      final c = await openOn(tester, ValueNotifier(long(300)), physics: const BouncingScrollPhysics());
      final size = tester.getSize(rail);
      c.jumpTo(c.position.maxScrollExtent);
      await settle(tester);
      final top = painter(tester).yOf(299);
      // A finger pulling the oldest end down past where it stops.
      final touch = await tester.startGesture(const Offset(200, 200));
      await touch.moveBy(const Offset(0, 30));
      await touch.moveBy(const Offset(0, 120));
      await tester.pump();
      expect(c.offset, greaterThan(c.position.maxScrollExtent + 20), reason: 'pulled past the end');
      expect(painter(tester).yOf(299), top);
      expect(tester.getSize(rail), size);
      await touch.up();
      await settle(tester);
      // And the newest end.
      c.jumpTo(0);
      await settle(tester);
      final foot = painter(tester).yOf(0);
      final pull = await tester.startGesture(const Offset(200, 400));
      await pull.moveBy(const Offset(0, -30));
      await pull.moveBy(const Offset(0, -120));
      await tester.pump();
      expect(c.offset, lessThan(-20));
      expect(painter(tester).yOf(0), foot);
      expect(tester.getSize(rail), size);
      await pull.up();
      await settle(tester);
    });

    // Asked 2026-12-13: the map understands topics (lib/topics/chat_topics.dart). A group moves from a new game to Maya's dog
    // to being broke and back to the game: four stretches on the map, the game's two in one colour, each named, and a
    // press on a name goes to where that stretch begins.
    group('topics', () {
      late List<String> asked;
      setUp(() {
        asked = [];
        ChatTopics.instance.debugReset();
        LocalAi.instance.debugReset();
        ChatTopics.debugOn = () => true;
        LocalAi.debugCalls = (method, args) async {
          if (method != 'summarize') return null;
          asked.add(args['text'] as String);
          return nameTopic(args['text'] as String);
        };
      });
      tearDown(() {
        ChatTopics.debugOn = null;
        LocalAi.debugCalls = null;
        ChatTopics.instance.debugReset();
      });

      /// The chat open, and its pieces named by the time the model has answered.
      Future<(ScrollController, List<RailMark>)> openNamed(WidgetTester tester) async {
        final marks = topicMarks(_now);
        final c = await open(tester, marks);
        expect(painter(tester).topics, isEmpty, reason: 'nothing until the model has answered: the chat never waits');
        await tester.pump(ChatTopics.settle + const Duration(milliseconds: 50));
        for (var k = 0; k < 20; k++) {
          await tester.pump();
        }
        return (c, marks);
      }

      Future<TestGesture> hover(WidgetTester tester, {int? mark}) async {
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(10, 10));
        addTearDown(mouse.removePointer);
        final box = tester.getRect(rail);
        await mouse.moveTo(Offset(box.center.dx, box.top + (mark == null ? box.height / 2 + 1 : painter(tester).yOf(mark))));
        await settle(tester);
        return mouse;
      }

      final card = find.byKey(const ValueKey('chat-rail-preview'));
      final fold = find.byKey(const ValueKey('chat-rail-toggle'));
      final bookmark = find.byKey(const ValueKey('chat-rail-bookmark'));
      final outline = find.byKey(const ValueKey('chat-rail-topics'));
      Finder toggle(String id) => find.byKey(ValueKey('chat-topic-toggle-$id'));
      Finder folded(String id) => find.byKey(ValueKey('chat-fold-$id'));

      testWidgets('secondary menu jumps, bookmarks and folds using the selected section opening', (tester) async {
        final app = AppState();
        final followed = <String>[];
        final c = await openOn(tester, ValueNotifier(_chat(each: 12)), app: app,
          follow: (id) => Choice('Follow', Lucide.clock, () => followed.add(id)));
        Future<void> choose(String action) async {
          final box = tester.getRect(rail);
          final at = Offset(box.center.dx, box.top + painter(tester).yOf(15));
          await tester.tapAt(at, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
          await settle(tester);
          expect(find.text('Jump to section'), findsOneWidget);
          await tester.tap(find.text(action));
          await settle(tester);
        }

        await choose('Follow');
        expect(followed, ['1-11']);
        await choose('Bookmark');
        expect(app.choice('map_bookmarks_test', ''), '["1-11"]');
        await tester.tap(outline);
        await settle(tester);
        expect(find.byWidgetPredicate((w) => w is AppIcon && w.semanticLabel == 'Bookmarked'), findsOneWidget);
        await tester.tap(find.byWidgetPredicate((w) => w is IconTap && w.label == 'Close'));
        await settle(tester);
        await choose('Remove bookmark');
        expect(app.choice('map_bookmarks_test', ''), isNot(contains('1-11')));
        await choose('Collapse topic');
        expect(painter(tester).collapsed, {23});
        await choose('Expand topic');
        expect(painter(tester).collapsed, isEmpty);
        await choose('Jump to section');
        expect(c.offset, greaterThan(0));
        expect(find.byKey(const ValueKey('row-13')), findsOneWidget);
      });

      testWidgets('with motion off, the map previews a topic and jumps to its folded row', (tester) async {
        final marks = ValueNotifier(_chat(each: 12));
        await openOn(tester, marks, app: AppState()..setMotion('off'));
        final mouse = await hover(tester, mark: 15);
        expect(card, findsOneWidget);
        await tester.tap(fold);
        await settle(tester);
        expect(painter(tester).collapsed, {23});
        await mouse.moveTo(const Offset(10, 10));
        await settle(tester);
        expect(card, findsNothing);
        final box = tester.getRect(rail);
        await tester.tapAt(Offset(box.center.dx, box.top + painter(tester).yOf(15)));
        await settle(tester);
        expect(folded('1-11'), findsOneWidget);
        expect(painter(tester).collapsed, {23});
      });

      testWidgets('a long press on the preview offers actions for its own topic', (tester) async {
        final followed = <String>[];
        await openOn(tester, ValueNotifier(_chat(each: 12)),
          follow: (id) => Choice('Follow', Lucide.clock, () => followed.add(id)));
        final mouse = await hover(tester, mark: 15);
        await mouse.moveTo(tester.getCenter(card));
        await settle(tester);
        await tester.longPress(card);
        await settle(tester);
        expect(find.text('Jump to section'), findsOneWidget);
        expect(find.text('Collapse topic'), findsOneWidget);
        expect(find.text('Bookmark'), findsWidgets);
        await tester.tap(find.text('Follow'));
        await settle(tester);
        expect(followed, ['1-11']);
      });

      testWidgets('outline can close without a jump or jump straight to a topic', (tester) async {
        final (controller, _) = await openNamed(tester);
        await tester.tap(outline);
        await settle(tester);
        expect(find.text('Chat topics'), findsOneWidget);
        await tester.tap(find.byWidgetPredicate((widget) => widget is IconTap && widget.label == 'Close'));
        await settle(tester);
        expect(find.text('Chat topics'), findsNothing);
        expect(controller.offset, 0);
        await tester.tap(outline);
        await settle(tester);
        await tester.tap(find.text("Maya's dog").last);
        await settle(tester);
        expect(find.text('Chat topics'), findsNothing);
        expect(controller.offset, greaterThan(0));
      });

      testWidgets('a rejected recap leaves attributed quotes in the fold and outline', (tester) async {
        LocalAi.debugCalls = (method, args) async => 'Meet at 8:00.';
        final marks = [
          for (final (i, text) in ['Thanks!', '5:30 at the cafe', 'Where?', 'Meet today?', 'Hey'].indexed)
            RailMark(id: 'c$i', at: _now - i * 1000, who: i.isEven ? 'sam' : 'lee', mine: false, name: i.isEven ? 'Sam' : 'Lee', text: text),
          ..._chat(each: 5).skip(5),
        ];
        await openOn(tester, ValueNotifier(marks), size: const Size(360, 480));
        await settle(tester);
        await tester.tap(outline);
        await settle(tester);
        expect(find.text('Lee: Meet today?'), findsOneWidget);
        expect(find.text('Lee: 5:30 at the cafe'), findsOneWidget);
        await tester.tap(toggle('c4'));
        await settle(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(tester);
        for (final quote in ['Lee: Meet today?', 'Lee: 5:30 at the cafe']) {
          expect(find.descendant(of: folded('c4'), matching: find.text(quote)), findsOneWidget);
        }
        expect(find.text('Meet at 8:00.'), findsNothing);
        if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/chat-rail/quotes.png'));
      });

      testWidgets('the first paint, partial recaps and older pages keep the same section colours', (tester) async {
        final answers = List.generate(4, (_) => Completer<String?>());
        var next = 0;
        LocalAi.debugCalls = (method, args) async => answers[next++].future;
        final marks = ValueNotifier(topicMarks(_now));
        await openOn(tester, marks);
        final initial = painter(tester).colors;
        expect(initial.values.toSet(), hasLength(3));
        expect(initial[39], initial[7], reason: 'both game sections match before a model answers');
        expect(painter(tester).topics, isEmpty);
        await tester.pump(ChatTopics.settle);
        for (var i = 0; i < answers.length; i++) {
          // Wait for this foreground request, including its pacing break.
          // Complete only the active one so partial results are exercised.
          for (var tick = 0; next <= i && tick < 21; tick++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(next, i + 1);
          answers[i].complete(i == 2 ? null : 'The same vague wording');
          await tester.pump();
          await tester.pump();
          expect(painter(tester).colors, initial, reason: 'after answer $i');
        }
        expect(painter(tester).topics, hasLength(3));
        marks.value = [...marks.value, RailMark(id: 'earlier', at: _now - 86400000, who: 'lee', mine: false, text: 'Pizza?')];
        await tester.pump();
        for (final e in initial.entries) {
          expect(painter(tester).colors[e.key], e.value);
        }
      });

      testWidgets('moving inside a section keeps preview text still on the pixel grid without rebuilding or repainting it', (tester) async {
        await openNamed(tester);
        final mouse = await hover(tester);
        final box = tester.getRect(rail);
        final before = tester.getTopLeft(card);
        final words = find.descendant(of: card, matching: find.byType(Text));
        final elements = words.evaluate().toSet();
        final paragraphs = elements.map((e) => e.findRenderObject()).whereType<RenderParagraph>().toSet();
        expect(paragraphs, isNotEmpty);
        var builds = 0, paints = 0, offGrid = 0;
        final onBuild = debugOnRebuildDirtyWidget, onPaint = debugOnProfilePaint;
        debugOnRebuildDirtyWidget = (e, _) {
          if (elements.contains(e)) builds++;
        };
        debugOnProfilePaint = (o) {
          if (paragraphs.contains(o)) paints++;
        };
        try {
          for (var i = 1; i <= 24; i++) {
            await mouse.moveTo(box.center + Offset(0, 1 + .41 * i));
            await tester.pump(const Duration(milliseconds: 16));
            final y = tester.getTopLeft(card).dy * tester.view.devicePixelRatio;
            if ((y - y.round()).abs() > .001) offGrid++;
          }
        } finally {
          debugOnRebuildDirtyWidget = onBuild;
          debugOnProfilePaint = onPaint;
        }
        expect(words.evaluate().toSet(), elements);
        expect(tester.getTopLeft(card).dy, greaterThan(before.dy + 8));
        expect((builds, paints, offGrid), (0, 0, 0));
      });

      testWidgets('restart restores only this chat’s folds, even across partial pages and new replies', (tester) async {
        ListPhone([]).install();
        ChatTopics.debugOn = () => false;
        final all = topicMarks(_now);
        Future<void> reopen(String chat, ValueNotifier<List<RailMark>> marks) async {
          await tester.pumpWidget(const SizedBox.shrink());
          final app = AppState();
          await app.load();
          await openOn(tester, marks, chat: chat, app: app);
          await settle(tester);
        }

        const chat = 'inbox:slack:general';
        await reopen(chat, ValueNotifier(all));
        await tester.tap(outline);
        await settle(tester);
        for (final id in ['msg-12', 'msg-32']) {
          await tester.tap(toggle(id));
          await settle(tester);
        }
        expect(painter(tester).collapsed, {27, 7});
        await reopen('inbox:discord:general', ValueNotifier(all));
        expect(painter(tester).collapsed, isEmpty);
        final fresh = RailMark(id: 'fresh', at: _now + _minute, mine: true, who: 'me', text: 'One more thing');
        final page = ValueNotifier([fresh, ...all.take(20)]);
        await reopen(chat, page);
        expect(painter(tester).collapsed, {8});
        expect(find.text('One more thing'), findsOneWidget);
        await tester.tap(folded('msg-32'));
        await settle(tester);
        page.value = [fresh, ...all];
        await settle(tester);
        expect(painter(tester).collapsed, {28}, reason: 'expanding a newer fold preserves older, unloaded ones');
        await reopen(chat, ValueNotifier(all));
        expect(painter(tester).collapsed, {27});
        await tester.tap(outline);
        await settle(tester);
        await tester.tap(find.text('Expand all'));
        await settle(tester);
        await reopen(chat, ValueNotifier(all));
        expect(painter(tester).collapsed, isEmpty);
        expect(asked, isEmpty);
      });

      testWidgets('one icon opens the map and closing it keeps the folds', (tester) async {
        ChatTopics.debugOn = () => false;
        await openOn(tester, ValueNotifier(topicMarks(_now)), size: const Size(390, 590), expandMap: false);
        final column = find.byKey(const ValueKey('chat-brackets'));
        final icon = find.byKey(const ValueKey('chat-map-toggle'));
        expect(rail, findsNothing);
        expect(outline, findsNothing);
        expect(find.byKey(const ValueKey('chat-map-strip')), findsNothing);
        final last = find.byKey(const ValueKey('row-40'));
        await tester.tapAt(Offset(tester.getCenter(column).dx, tester.getCenter(last).dy));
        await settle(tester);
        expect(folded('msg-32'), findsOneWidget);
        await tester.tap(icon);
        await settle(tester);
        expect(painter(tester).collapsed, {7});
        expect(tester.getRect(column).right, lessThanOrEqualTo(tester.getRect(rail).left));
        await tester.tap(icon);
        await settle(tester);
        expect(rail, findsNothing);
        expect(folded('msg-32'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('Topics is visible without hover, folds independently, and can restore the whole chat', (tester) async {
        ChatTopics.debugOn = () => false;
        final marks = ValueNotifier(topicMarks(_now));
        await openOn(tester, marks, size: const Size(320, 480));
        expect(find.text('Topics'), findsOneWidget);
        expect(find.text('Collapse'), findsNothing);
        await tester.tap(outline);
        await settle(tester);
        expect(find.text('Collapse'), findsNWidgets(4));
        expect(tester.getRect(toggle('msg-12')).right, lessThanOrEqualTo(320));
        await tester.tap(toggle('msg-12'));
        await settle(tester);
        expect(folded('msg-12'), findsOneWidget);
        expect(painter(tester).collapsed, {27});
        await tester.tap(toggle('msg-32'));
        await settle(tester);
        expect(painter(tester).collapsed, {27, 7});
        expect(folded('msg-32'), findsOneWidget);
        expect(find.byKey(const ValueKey('row-40')), findsNothing);
        await tester.tap(toggle('msg-12'));
        await settle(tester);
        expect(painter(tester).collapsed, {7});
        expect(find.byKey(const ValueKey('row-13')), findsOneWidget);
        await tester.tap(find.text('Expand all'));
        await settle(tester);
        expect(painter(tester).collapsed, isEmpty);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(tester);
        expect(find.text('Chat topics'), findsNothing);
        expect(tester.takeException(), isNull);
        expect(asked, isEmpty);
      });

      testWidgets('the preview folds the selected exchange, a tap on its row shows its messages', (tester) async {
        final (c, _) = await openNamed(tester);
        final mouse = await hover(tester);
        final action = find.byKey(const ValueKey('chat-rail-toggle'));
        await mouse.moveTo(tester.getCenter(action));
        await settle(tester);
        expect(find.text('Collapse'), findsOneWidget);
        await tester.tap(action);
        await settle(tester);
        expect(card, findsNothing);
        expect(folded('msg-12'), findsOneWidget);
        expect(find.text("Maya's dog"), findsOneWidget);
        expect(find.byKey(const ValueKey('row-13')), findsNothing);
        final top = tester.getTopLeft(folded('msg-12')).dy;
        expect(top, inInclusiveRange(0, 500));
        expect(c.position.maxScrollExtent, lessThan(40 * 48 - 600 - 350));
        await tester.tap(folded('msg-12'));
        await settle(tester);
        expect(folded('msg-12'), findsNothing);
        expect(tester.getTopLeft(find.byKey(const ValueKey('row-13'))).dy, closeTo(top, 1));
        expect(find.text(topicTalk[13].$2), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('a direct message jump opens only its own topic and system events stay visible', (tester) async {
        ChatTopics.debugOn = () => false;
        final marks = ValueNotifier(_chat(each: 8)..insert(4, RailMark(at: _now - 2 * _minute, who: '', mine: false, quiet: true, text: 'Sam joined')));
        final c = await openOn(tester, marks);
        await tester.tap(outline);
        await settle(tester);
        for (final id in ['1-7', '0-7']) {
          await tester.tap(toggle(id));
          await settle(tester);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(tester);
        expect(find.text('Sam joined'), findsOneWidget);
        expect(folded('0-7'), findsOneWidget);
        ChatRail.revealMessage(c, '0-3');
        await settle(tester);
        expect(folded('0-7'), findsNothing);
        expect(find.text('day 0 line 5'), findsOneWidget);
        expect(folded('1-7'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('a closed last topic never swallows new replies or loses its way back when the chat fits', (tester) async {
        ChatTopics.debugOn = () => false;
        final marks = ValueNotifier(_chat(each: 5));
        final c = await openOn(tester, marks);
        await tester.tap(outline);
        await settle(tester);
        await tester.tap(toggle('0-4'));
        await settle(tester);
        expect(c.position.maxScrollExtent, 0);
        expect(outline, findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(tester);
        marks.value = [RailMark(at: _now + _minute, id: 'new', who: 'maya', mine: false, text: 'still on for Friday'), ...marks.value];
        await settle(tester);
        expect(find.text('still on for Friday'), findsOneWidget);
        expect(folded('0-4'), findsOneWidget);
        expect(find.byKey(const ValueKey('row-15')), findsNothing);
        expect(painter(tester).collapsed, {5});
        marks.value = [...marks.value]..removeAt(3);
        await settle(tester);
        expect(folded('0-4'), findsNothing);
        expect(painter(tester).collapsed, isEmpty);
        expect(tester.takeException(), isNull);
      });

      testWidgets('a summary replaces just the excerpt and is invalidated by a mid-section edit', (tester) async {
        const summary = 'Maya’s beagle swallowed a sock. The vet says he’ll be fine, and Maya is sending a picture of him wearing the cone.';
        final answer = Completer<String?>();
        LocalAi.debugCalls = (method, args) async {
          if (method != 'summarize') return null;
          final text = args['text'] as String;
          if (text.contains('an update')) return 'Maya sent an update.';
          return text.contains('sock') ? answer.future : null;
        };
        final marks = ValueNotifier(topicMarks(_now));
        await openOn(tester, marks, theme: 'dark', size: const Size(650, 392), row: (n) {
          final mark = marks.value[marks.value.length - n];
          return Builder(builder: (context) {
            final t = context.tokens;
            return ColoredBox(
              color: t.color('app-paper'),
              child: Padding(
                padding: EdgeInsets.zero,
                child: FlatLine(
                  name: mark.author,
                  at: DateTime.fromMillisecondsSinceEpoch(mark.at),
                  first: true,
                  face: (size) => Avatar(people: [Person(address: mark.who, name: mark.name)], size: size, presence: false),
                  body: (_, _) => Text(mark.text, style: t.textAt(14, color: t.color('app-ink'))),
                ),
              ),
            );
          });
        });
        final mouse = await hover(tester);
        expect(card, findsOneWidget);
        final center = tester.getCenter(card);
        expect(find.text(summary), findsNothing);
        answer.complete('Summary: $summary');
        await settle(tester);
        expect(find.text(summary), findsOneWidget);
        expect(tester.widget<Text>(find.text(summary)).maxLines, 8);
        expect(tester.widget<Text>(find.text(summary)).semanticsLabel, 'On-device summary. $summary');
        expect(tester.getCenter(card), center);
        expect(tester.getRect(card).right, lessThan(tester.getRect(rail).left));
        if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/chat-rail/summary.png'));

        await mouse.moveTo(tester.getCenter(fold));
        await settle(tester);
        await tester.tap(fold);
        await mouse.moveTo(const Offset(10, 10));
        await settle(tester);
        final folded = find.byKey(const ValueKey('chat-fold-msg-12'));
        expect(tester.widget<Text>(find.descendant(of: folded, matching: find.text(summary))).semanticsLabel, 'On-device summary. $summary');
        if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/chat-rail/folded.png'));

        final m = marks.value[24];
        marks.value = [...marks.value]..[24] = RailMark(id: m.id, at: m.at, who: m.who, mine: m.mine, name: m.name, text: 'an update about the dog');
        await tester.pump();
        expect(find.text(summary), findsNothing);
        await tester.pump(ChatTopics.settle);
        await settle(tester);
        expect(find.descendant(of: folded, matching: find.text('Maya sent an update.')), findsOneWidget);
      });

      testWidgets('four bands, with one preview beside the active section', (tester) async {
        final (_, marks) = await openNamed(tester);
        final topics = painter(tester).topics;
        expect(topics.map((t) => t.label), ['New game', "Maya's dog", 'Being broke', 'New game']);
        expect(topics.map((t) => t.group), [0, 1, 2, 0]);
        expect([for (final t in topics) marks.length - 1 - t.oldest], topicStarts);
        // Each band from its stretch's first line to its last, the oldest at the top.
        for (final t in topics) {
          final band = painter(tester).bandOf(t)!;
          expect(band.top, lessThan(painter(tester).yOf(t.oldest)));
          expect(band.foot, greaterThan(painter(tester).yOf(t.newest)));
        }
        expect(card, findsNothing);
        final mouse = await hover(tester);
        expect(card, findsOneWidget);
        expect(find.text("Maya's dog"), findsOneWidget);
        expect(find.text('Maya Chen: unrelated but my dog ate a whole sock today'), findsOneWidget);
        expect(find.text('Being broke'), findsNothing);
        expect(find.text('New game'), findsNothing);
        final box = tester.getRect(rail);
        expect(tester.getRect(card).right, lessThan(box.left));
        expect(tester.getRect(card).center.dy, closeTo(box.center.dy + 1, 1));
        await mouse.moveTo(tester.getCenter(card));
        await settle(tester);
        expect(card, findsOneWidget);
        if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/chat-rail/topics.png'));
      });

      testWidgets('a press on the preview goes to where its section begins', (tester) async {
        final (c, marks) = await openNamed(tester);
        final topics = painter(tester).topics;
        final mouse = await hover(tester);
        for (final k in [1, 2, 0]) {
          await mouse.moveTo(const Offset(10, 10));
          await settle(tester);
          final box = tester.getRect(rail);
          await mouse.moveTo(Offset(box.center.dx, box.top + painter(tester).yOf(topics[k].oldest - 2)));
          await settle(tester);
          expect(find.byKey(ValueKey('topic-${topics[k].oldest}')), findsOneWidget);
          await mouse.moveTo(tester.getCenter(card));
          await settle(tester);
          await tester.tap(card);
          await settle(tester);
          final row = find.byKey(ValueKey('row-${marks.length - topics[k].oldest}'));
          expect(row, findsOneWidget);
          if (k == 0) {
            // The chat's very first message: as far up as the chat goes.
            expect(c.offset, closeTo(c.position.maxScrollExtent, 1));
            expect(tester.getRect(row).top, closeTo(0, 1));
          } else {
            expect(tester.getRect(row).center.dy, closeTo(300, 1), reason: '${topics[k].label}: its first message in the middle of the screen');
          }
          expect(tester.widget<Text>(find.descendant(of: row, matching: find.byType(Text))).data, topicTalk[topicStarts[k]].$2);
        }
      });

      testWidgets('without a model the preview quotes an exchange and never requests a summary', (tester) async {
        ChatTopics.debugOn = () => false;
        await openNamed(tester);
        expect(asked, isEmpty);
        expect(painter(tester).topics, isEmpty);
        await hover(tester);
        expect(find.text('Being broke'), findsNothing);
        expect(find.text('Maya Chen: unrelated but my dog ate a whole sock today'), findsOneWidget);
        expect(find.text('Sam Okafor: oh no is the dog ok'), findsOneWidget);
        expect(card, findsOneWidget);
        expect(asked, isEmpty);
      });

      testWidgets('fold a topic into its existing summary and expand back to its messages', (tester) async {
        final (controller, _) = await openNamed(tester);
        final requests = asked.length;
        final mouse = await hover(tester);
        await mouse.moveTo(tester.getCenter(fold));
        await settle(tester);
        await tester.tap(fold);
        await mouse.moveTo(const Offset(10, 10));
        await settle(tester);
        final folded = find.byKey(const ValueKey('chat-fold-msg-12'));
        expect(folded, findsOneWidget);
        expect(find.descendant(of: folded, matching: find.text("Maya's dog")), findsOneWidget);
        expect(find.text(topicTalk[15].$2), findsNothing);
        expect(find.text(topicTalk[22].$2), findsOneWidget);
        if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/chat-rail/light.png'));
        expect(asked.length, requests);
        final extent = controller.position.maxScrollExtent;
        await tester.tap(folded);
        await settle(tester);
        expect(folded, findsNothing);
        expect(find.text(topicTalk[15].$2), findsOneWidget);
        expect(controller.position.maxScrollExtent, greaterThan(extent));
      });

      testWidgets('offline fold survives a shift but opens for a new message in the section', (tester) async {
        ChatTopics.debugOn = () => false;
        final marks = ValueNotifier(_chat(each: 12));
        await openOn(tester, marks, size: const Size(340, 540), theme: 'dark');
        final mouse = await hover(tester, mark: 15);
        await mouse.moveTo(tester.getCenter(fold));
        await settle(tester);
        await tester.tap(fold);
        await mouse.moveTo(const Offset(10, 10));
        await settle(tester);
        final folded = find.byKey(const ValueKey('chat-fold-1-11'));
        expect(folded, findsOneWidget);
        expect(find.text('You: day 1 line 1'), findsOneWidget);
        if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/chat-rail/narrow.png'));
        marks.value = [RailMark(id: 'fresh', at: _now + _minute, who: 'me', mine: true, text: 'fresh'), ...marks.value];
        await settle(tester);
        expect(folded, findsOneWidget);
        marks.value = [...marks.value]..insert(16, RailMark(id: 'added', at: marks.value[16].at, who: 'me', mine: true, text: 'added'));
        await settle(tester);
        expect(folded, findsNothing);
        expect(asked, isEmpty);
      });

      testWidgets('the bookmark stays on the opening across new messages and toggles without jumping', (tester) async {
        ChatTopics.debugOn = () => false;
        final app = AppState();
        final marks = ValueNotifier(_chat(each: 12));
        final c = await openOn(tester, marks, app: app);
        final mouse = await hover(tester);
        await mouse.moveTo(tester.getCenter(bookmark));
        await settle(tester);
        await tester.tap(bookmark);
        await settle(tester);
        expect(c.offset, 0);
        expect(painter(tester).saved, {23});
        expect(app.choice('map_bookmarks_test', ''), '["1-11"]');
        await mouse.moveTo(const Offset(20, 20));
        await settle(tester);
        expect(card, findsNothing);
        marks.value = [RailMark(id: 'fresh', at: _now + _minute, who: 'me', mine: true, text: 'fresh'), ...marks.value];
        await settle(tester);
        expect(painter(tester).saved, {24});
        await mouse.moveTo(tester.getCenter(rail));
        await settle(tester);
        await tester.tap(bookmark);
        await settle(tester);
        expect(painter(tester).saved, isEmpty);
      });

      testWidgets('an arrival at a section boundary never flashes the neighbouring section', (tester) async {
        ChatTopics.debugOn = () => false;
        final marks = ValueNotifier(_chat(each: 12));
        await openOn(tester, marks);
        await hover(tester, mark: 12);
        expect(find.byKey(const ValueKey('topic-23')), findsOneWidget);
        marks.value = [RailMark(id: 'fresh', at: _now + _minute, who: 'me', mine: true, text: 'fresh'), ...marks.value];
        // Check the first frame, before the hit test of the repainted map takes effect.
        await tester.pump();
        expect(find.byKey(const ValueKey('topic-24')), findsOneWidget);
        await settle(tester);
      });

      testWidgets('an incoming message while the pointer is on the card keeps the bookmark target', (tester) async {
        ChatTopics.debugOn = () => false;
        final marks = ValueNotifier(_chat(each: 12));
        final app = AppState();
        await openOn(tester, marks, app: app);
        final mouse = await hover(tester, mark: 12);
        await mouse.moveTo(tester.getCenter(bookmark));
        await settle(tester);
        expect(find.byKey(const ValueKey('topic-23')), findsOneWidget);
        marks.value = [RailMark(id: 'fresh', at: _now + _minute, who: 'me', mine: true, text: 'fresh'), ...marks.value];
        await settle(tester);
        expect(find.byKey(const ValueKey('topic-24')), findsOneWidget);
        await tester.tap(bookmark);
        await settle(tester);
        expect(app.choice('map_bookmarks_test', ''), '["1-11"]');
      });

      testWidgets('the preview follows the section under a still pointer when scrolling through older history', (tester) async {
        ChatTopics.debugOn = () => false;
        final c = await open(tester, long(800));
        await hover(tester);
        final before = tester.widget<Text>(find.descendant(of: card, matching: find.byType(Text)).first).data;
        c.jumpTo(48 * 550);
        await settle(tester);
        final p = painter(tester);
        final section = p.sectionAt[_nearest(p, p.tall / 2 + 1)]!;
        final title = tester.widget<Text>(find.descendant(of: card, matching: find.byType(Text)).first).data!;
        expect(section.oldest, greaterThan(ChatTopics.reach));
        expect(title, isNot(before));
        expect(title, endsWith('line ${800 - section.oldest}'));
      });

      testWidgets('no card during a normal swipe, a clamped card on a hold over a narrow chat', (tester) async {
        ChatTopics.debugOn = () => false;
        await openOn(tester, ValueNotifier(long(200)), size: const Size(320, 480));
        final box = tester.getRect(rail);
        final swipe = await tester.startGesture(box.center);
        await swipe.moveBy(const Offset(0, 65));
        await settle(tester);
        expect(card, findsNothing);
        await swipe.up();
        await settle(tester);
        final touch = await tester.startGesture(box.topCenter + const Offset(0, 4));
        await tester.pump(ChatRail.holdFor + const Duration(milliseconds: 5));
        await settle(tester);
        expect(card, findsOneWidget);
        expect(tester.getRect(card).top, greaterThanOrEqualTo(box.top));
        expect(tester.getRect(card).left, greaterThanOrEqualTo(0));
        await touch.up();
        await tester.pump(const Duration(seconds: 3));
        await settle(tester);
        expect(card, findsNothing);
      });
    });
  });
}

/// A row that is [from] tall when first built and [to] tall 150 ms later, as one whose picture loads.
class _Grows extends StatefulWidget {
  const _Grows({required this.from, required this.to});
  final double from, to;

  @override
  State<_Grows> createState() => _GrowsState();
}

class _GrowsState extends State<_Grows> {
  late double _tall = widget.from;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 150), () => setState(() => _tall = widget.to));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(height: _tall);
}

/// The message whose line is drawn nearest [y] down the map.
int _nearest(RailPainter p, double y) {
  var best = 0;
  for (var i = 1; i < p.ticks.length; i++) {
    if ((p.yOf(i) - y).abs() < (p.yOf(best) - y).abs()) best = i;
  }
  return best;
}
