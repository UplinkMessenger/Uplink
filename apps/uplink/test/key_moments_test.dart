// The key moments (docs/motion.md, "The moments people wait for"): what is carried from page to page, a friend being
// rung, and that all of it is still where nothing may move.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/ui/call_layouts.dart';
import 'package:ghost_messaging/ui/motion/motion.dart';
import 'package:ghost_messaging/ui/space_designs/space_design.dart';
import 'package:ghost_messaging/ui/voice_screen.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/friend_calls.dart';

import 'support/call_crowd.dart';
import 'support/space_call_harness.dart';

const _face = ValueKey('face');
const _black = Color(0xFF000000);

Widget _page(Widget child, {bool still = false}) => MediaQuery(
  data: MediaQueryData(size: const Size(800, 600), disableAnimations: still),
  child: Directionality(textDirection: TextDirection.ltr, child: child),
);

/// [_face] at [at] of the window, known by [id].
Widget _left(Rect at, {Object id = 'maya'}) => Stack(children: [
  Positioned.fromRect(rect: at, child: Leaving(id: id, child: const ColoredBox(key: _face, color: _black))),
]);

Widget _middle({Object id = 'maya', Rect? Function()? orElse}) => Center(
  child: SizedBox.square(dimension: 100, child: CarriedIn(id: id, orElse: orElse, child: const ColoredBox(key: _face, color: _black))),
);

void main() {
  group('carried from page to page', () {
    const small = Rect.fromLTWH(20, 10, 40, 40), home = Rect.fromLTWH(350, 250, 100, 100);

    testWidgets('it comes out of the place it had on the page just left, ahead sideways, and lands on its own', (tester) async {
      await tester.pumpWidget(_page(_left(small)));
      await tester.pumpWidget(_page(_middle()));
      final from = tester.getRect(find.byKey(_face));
      expect(from.center.dx, closeTo(small.center.dx, .5));
      expect(from.center.dy, closeTo(small.center.dy, .5));
      expect(from.width, closeTo(40, .5));
      await tester.pump(const Duration(milliseconds: 130));
      final under = tester.getRect(find.byKey(_face));
      final along = (under.center.dx - small.center.dx) / (home.center.dx - small.center.dx);
      final down = (under.center.dy - small.center.dy) / (home.center.dy - small.center.dy);
      expect(along, inExclusiveRange(down, 1), reason: 'a curve, not a straight line');
      expect(under.width, inExclusiveRange(40, 100));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.getRect(find.byKey(_face)), home);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('a page left a while ago gives nothing; one that is still there does', (tester) async {
      await tester.pumpWidget(_page(_left(small)));
      await tester.pumpWidget(_page(const SizedBox()));
      await tester.pump();
      await tester.pump();
      await tester.pumpWidget(_page(_middle()));
      expect(tester.getRect(find.byKey(_face)), home);

      // Still drawn, as a page under the one that opens: from there.
      await tester.pumpWidget(_page(_left(small, id: 'sam')));
      expect(Places.take('sam'), small);
      // Drawn as someone else's: known by the new name, and no longer by the old.
      await tester.pumpWidget(_page(_left(small, id: 'zoe')));
      expect(Places.take('sam'), isNull);
      expect(Places.take('zoe'), small);
      // One with no size stood nowhere.
      await tester.pumpWidget(_page(_left(Rect.zero, id: 'zoe')));
      await tester.pumpWidget(_page(const SizedBox()));
      expect(Places.take('zoe'), isNull);
    });

    testWidgets('from nowhere it is told to come from somewhere, or is simply there', (tester) async {
      await tester.pumpWidget(_page(_middle(id: 'new', orElse: () => small)));
      expect(tester.getRect(find.byKey(_face)).center.dx, closeTo(small.center.dx, .5));
      await tester.pumpWidget(_page(const SizedBox()));
      await tester.pumpWidget(_page(_middle(id: 'new')));
      expect(tester.getRect(find.byKey(_face)), home);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('where nothing may move it is in its place at once', (tester) async {
      await tester.pumpWidget(_page(_left(small), still: true));
      await tester.pumpWidget(_page(_middle(), still: true));
      expect(tester.getRect(find.byKey(_face)), home);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('what follows comes up after it', (tester) async {
      Widget page({bool still = false}) => _page(const Center(child: Rises(wait: 160, child: SizedBox.square(dimension: 10, child: ColoredBox(key: _face, color: _black)))), still: still);
      await tester.pumpWidget(page());
      final under = tester.getRect(find.byKey(_face)).top;
      await tester.pump(const Duration(milliseconds: 150));
      expect(tester.getRect(find.byKey(_face)).top, under, reason: 'not yet');
      await tester.pump(const Duration(milliseconds: 120));
      expect(tester.getRect(find.byKey(_face)).top, lessThan(under));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.getRect(find.byKey(_face)).top, 295);
      expect(tester.hasRunningAnimations, isFalse);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(page(still: true));
      expect(tester.getRect(find.byKey(_face)).top, 295);
    });
  });

  group('rings going out', () {
    Widget rings(bool ringing, {bool still = false, double? corner}) => _page(
      Center(child: RepaintBoundary(child: SizedBox.square(dimension: 100, child: RingOut(ringing: ringing, color: _black, corner: corner, child: const SizedBox.expand())))),
      still: still,
    );
    final drawn = find.byType(RingOut);

    testWidgets('two and a rest, for as long as it rings; the last go on to their end', (tester) async {
      await tester.pumpWidget(rings(true));
      expect(drawn, paintsNothing, reason: 'whoever is rung is still on their way');
      await tester.pump(const Duration(milliseconds: RingOut.first + 200));
      expect(drawn, paints..rrect(style: PaintingStyle.stroke));
      await tester.pump(const Duration(milliseconds: RingOut.second));
      expect(drawn, paints..rrect()..rrect());
      await tester.pump(const Duration(milliseconds: 1600));
      expect(drawn, paintsNothing, reason: 'the rest between two pairs');
      // Round again, and answered with both on their way.
      await tester.pump(const Duration(milliseconds: RingOut.every - 1200));
      await tester.pumpWidget(rings(false));
      expect(drawn, paints..rrect());
      await tester.pumpAndSettle();
      expect(drawn, paintsNothing);
      expect(tester.hasRunningAnimations, isFalse);
      // Rung again.
      await tester.pumpWidget(rings(true));
      await tester.pump(const Duration(milliseconds: RingOut.first + 200));
      expect(drawn, paints..rrect());
    });

    testWidgets('where nothing may move one ring stands, and goes when it stops', (tester) async {
      await tester.pumpWidget(rings(true, still: true, corner: 12));
      expect(drawn, paints..rrect(rrect: RRect.fromRectAndRadius(const Rect.fromLTWH(0, 0, 100, 100).inflate(5.7), const Radius.circular(17.7))));
      expect(tester.hasRunningAnimations, isFalse);
      await tester.pumpWidget(rings(false, still: true));
      expect(drawn, paintsNothing);
      // Told to be still while they go out.
      await tester.pumpWidget(rings(true));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpWidget(rings(true, still: true));
      expect(tester.hasRunningAnimations, isFalse);
    });
  });

  group('a friend being rung', () {
    const maya = Buddy(username: 'maya', id: 'maya-1', key: '', name: 'Maya Chen');
    final channel = FriendCalls.channelWith('me-1', maya.id, maya.shown);
    final page = find.byType(CallPeople);

    SpaceCall alone(SpaceHarness h, {bool ringing = true, bool video = false, bool answered = false}) {
      final call = crowd(h, answered ? 2 : 1, myVideo: video);
      return SpaceCall(
        channel: channel, levels: call.levels, changes: call.changes, people: call.people, video: video,
        onMute: () {}, onDeafen: () {}, onVideo: () {}, onLeave: () {}, onInvite: (_) {}, onPerson: (_, _) {}, onScreen: (_) {},
        rung: (buddy: maya, channel: channel, video: video, ringing: ringing),
      );
    }

    Future<void> draw(WidgetTester tester, SpaceHarness h, SpaceCall call, {Size size = SpaceHarness.phone}) =>
        h.shoot(tester, CallGround(child: Center(child: SizedBox.fromSize(size: size, child: CallPeople(call: call, layout: CallLayout.grid, padding: EdgeInsets.zero)))), 'rung', size: SpaceHarness.phone, dark: true, choices: {CallLayout.pref: CallLayout.grid.name});

    testWidgets('they are who the page shows, and in their place once they are in', (tester) async {
      final h = await SpaceHarness.load(tester);
      addTearDown(tester.view.reset);
      await draw(tester, h, alone(h));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('call-rung')), findsOneWidget);
      expect(find.text('Calling…'), findsOneWidget);
      expect(tester.widget<RingOut>(find.byType(RingOut)).ringing, isTrue);
      // The words are clear of the furthest ring.
      final ring = tester.getRect(find.byType(RingOut)), reach = ring.height / 2 * tester.widget<RingOut>(find.byType(RingOut)).reach;
      expect(tester.getRect(find.byKey(const ValueKey('call-rung'))).top, greaterThanOrEqualTo(ring.bottom + reach - 1));
      // They rang, and were answered: nobody is rung.
      await draw(tester, h, alone(h, ringing: false));
      expect(find.text('Connecting…'), findsOneWidget);
      expect(tester.widget<RingOut>(find.byType(RingOut)).ringing, isFalse);
      await draw(tester, h, alone(h, answered: true));
      expect(find.byKey(const ValueKey('call-rung')), findsNothing);
      expect(find.byKey(const ValueKey('call-grid')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('over your own picture with your camera on; with no room for a face, their name', (tester) async {
      final h = await SpaceHarness.load(tester);
      addTearDown(tester.view.reset);
      CallPeople.debugPicture = cameraStandIn;
      addTearDown(() => CallPeople.debugPicture = null);
      await draw(tester, h, alone(h, video: true));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('call-tile-me')), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const ValueKey('call-rung'))).style!.color, const Color(0xFFFFFFFF));
      await draw(tester, h, alone(h), size: const Size(300, 90));
      expect(tester.takeException(), isNull);
      expect(find.byType(RingOut), findsNothing);
      expect(find.byKey(const ValueKey('call-rung')), findsOneWidget);
      expect(page, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('the card that rings has their face, which goes into the call', (tester) async {
      final h = await SpaceHarness.load(tester);
      addTearDown(tester.view.reset);
      Buddies.instance.all = [maya];
      addTearDown(() {
        Buddies.instance = null;
        Voice.instance.ringing = null;
      });
      Voice.instance.ringing = VoiceRing(channel, maya.shown, DateTime.now(), call: 'one', caller: maya.id);
      await h.shoot(tester, const RingCard(), 'ring-card', size: SpaceHarness.phone, dark: true);
      expect(tester.takeException(), isNull);
      expect(find.descendant(of: find.byType(RingCard), matching: find.byType(Leaving)), findsOneWidget);
      expect(Places.take(Places.friend(maya.id))?.size, const Size.square(40));
      // Whoever is not a friend any more has the telephone.
      Buddies.instance.all = [];
      await tester.pumpWidget(const SizedBox());
      await h.shoot(tester, const RingCard(), 'ring-card', size: SpaceHarness.phone, dark: true);
      expect(find.descendant(of: find.byType(RingCard), matching: find.byType(Leaving)), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    });
  });

  group('out of the world the account is made in', () {
    const world = Color(0xFF102040), app = Color(0xFFE0E0E0);
    Widget page(bool outside, {bool still = false}) => _page(
      RepaintBoundary(child: Through(outside: outside, child: SizedBox.expand(key: ValueKey(outside), child: ColoredBox(key: outside ? null : _face, color: outside ? world : app)))),
      still: still,
    );
    final through = find.byType(Through);

    testWidgets('a ring opens in it with the app inside, which comes up to its size', (tester) async {
      await tester.pumpWidget(page(true));
      expect(tester.hasRunningAnimations, isFalse);
      await tester.pumpWidget(page(false));
      expect(tester.getRect(find.byKey(_face)).width, moreOrLessEquals(800 * .9), reason: 'a little further off');
      // Drawing the app the first time took a second and a half: none of it is missed.
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.pump(const Duration(milliseconds: 1500));
      expect(through, paints..clipPath()..drawImageRect()..circle()..circle()..circle());
      expect(tester.getRect(find.byKey(_face)).width, lessThan(740));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final under = tester.getRect(find.byKey(_face)).width;
      expect(under, inExclusiveRange(740, 800));
      // Something under it is drawn again on the way: it goes on.
      await tester.pumpWidget(page(false));
      expect(tester.getRect(find.byKey(_face)).width, greaterThanOrEqualTo(under));
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(tester.getRect(find.byKey(_face)), Offset.zero & const Size(800, 600));
      expect(through, isNot(paints..circle()));
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('gone on its way, or where nothing may move, or going the other way, it leaves nothing behind', (tester) async {
      await tester.pumpWidget(page(true));
      await tester.pumpWidget(page(false));
      await tester.pumpWidget(const SizedBox());
      expect(tester.hasRunningAnimations, isFalse);
      await tester.pumpWidget(page(true, still: true));
      await tester.pumpWidget(page(false, still: true));
      expect(tester.getRect(find.byKey(_face)), Offset.zero & const Size(800, 600));
      // Signed out: the world is simply there again.
      await tester.pumpWidget(page(true));
      expect(tester.hasRunningAnimations, isFalse);
      expect(through, isNot(paints..circle()));
    });
  });

  group('into a call and out of it', () {
    const before = Color(0xFF102040), call = Color(0xFF000001);
    const join = Rect.fromLTWH(680, 20, 100, 40), leave = Rect.fromLTWH(300, 500, 50, 50);
    Widget page(bool open, {bool still = false, bool marks = true, bool within = false}) {
      final inner = Stack(children: [
        Positioned.fill(child: ColoredBox(color: open ? call : before)),
        if (marks) Positioned.fromRect(rect: open ? leave : join, child: Leaving(id: open ? Places.leave : Places.join, child: const SizedBox.expand())),
      ]);
      Widget door(Widget child) => Door(open: open, from: Places.join, into: Places.leave, child: child);
      return _page(door(within ? door(inner) : inner), still: still);
    }

    /// The ring, in the two halves of [Door]: where it is and how far open.
    (Offset, double)? ring(WidgetTester tester) {
      (Offset, double)? found;
      final paint = find.descendant(of: find.byType(Door), matching: find.byWidgetPredicate((w) => w is CustomPaint && w.foregroundPainter != null));
      if (paint.evaluate().isEmpty) return null;
      expect(paint, paints..something((method, args) {
        if (method != #drawCircle) return false;
        found = (args[0] as Offset, args[1] as double);
        return true;
      }));
      return found;
    }

    Future<void> on(WidgetTester tester, int ms) async {
      for (var i = 0; i < ms ~/ 16; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    }

    testWidgets('it opens in a ring out of what was pressed, and closes into what ended it', (tester) async {
      await tester.pumpWidget(page(false));
      expect(ring(tester), isNull);
      expect(tester.hasRunningAnimations, isFalse);
      await tester.pumpWidget(page(true));
      await tester.pump();
      // The first frame of the call took a second: none of the way is missed.
      await tester.pump(const Duration(seconds: 1));
      await on(tester, 100);
      final early = ring(tester)!;
      expect(early.$1, join.center);
      await on(tester, 120);
      expect(ring(tester)!.$2, greaterThan(early.$2));
      await on(tester, 700);
      expect(ring(tester), isNull);
      expect(tester.hasRunningAnimations, isFalse);

      await tester.pumpWidget(page(false));
      await tester.pump();
      await on(tester, 150);
      final late = ring(tester)!;
      expect(late.$1, leave.center);
      await on(tester, 100);
      expect(ring(tester)!.$2, lessThan(late.$2));
      await on(tester, 700);
      expect(ring(tester), isNull);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('turned round on its way, it goes back from where it had got to', (tester) async {
      await tester.pumpWidget(page(false, marks: false));
      await tester.pumpWidget(page(true, marks: false));
      await tester.pump();
      await on(tester, 200);
      final open = ring(tester)!;
      expect(open.$1, const Offset(400, 300), reason: 'with nothing pressed on the page, out of its middle');
      expect(open.$2, lessThan(480));
      await tester.pumpWidget(page(false, marks: false));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(ring(tester)!.$2, closeTo(open.$2, 40));
      await tester.pumpWidget(const SizedBox());
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('under another page it is not kept for when that one goes', (tester) async {
      Widget under(bool open, {bool seen = false}) => TickerMode(enabled: seen, child: page(open));
      await tester.pumpWidget(under(true));
      await tester.pumpWidget(under(false));
      await tester.pumpWidget(under(false, seen: true));
      await tester.pump(const Duration(milliseconds: 100));
      expect(ring(tester), isNull);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('one in another leaves it to the outer, and where nothing may move it is simply so', (tester) async {
      await tester.pumpWidget(page(false, within: true));
      await tester.pumpWidget(page(true, within: true));
      await tester.pump();
      await on(tester, 200);
      expect(find.descendant(of: find.byType(Door), matching: find.byType(ApartPaint)), findsOneWidget);
      expect(ring(tester), isNotNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(page(false, still: true));
      await tester.pumpWidget(page(true, still: true));
      expect(ring(tester), isNull);
      expect(tester.hasRunningAnimations, isFalse);
    });
  });

  group('what is sent is seen to arrive', () {
    const button = Rect.fromLTWH(60, 80, 20, 20), icon = Rect.fromLTWH(300, 500, 18, 18), gold = Color(0xFFFFBD65);
    const jewel = ValueKey('jewel');
    late BuildContext context;

    /// A page with Send on it at [button], and the card it goes into where [card].
    Widget chat({bool card = true, Rect from = button, Rect at = icon, bool still = false, bool done = true, bool waiting = false}) => _page(
      Overlay.wrap(child: Builder(builder: (c) {
        context = c;
        return Stack(children: [
          const Positioned.fill(child: SizedBox()),
          Positioned.fromRect(rect: from, child: const Leaving(id: Places.sending, child: SizedBox())),
          if (card)
            Positioned.fromRect(
              rect: at.inflate(12),
              child: Settled(id: Places.money('a'), waiting: waiting, done: done, color: gold, radius: 12, child: Padding(padding: const EdgeInsets.all(12), child: Leaving(id: Places.money('a'), child: const SizedBox()))),
            ),
        ]);
      })),
      still: still,
    );
    void send() => sendOver(context, from: Places.sending, to: Places.money('a'), color: gold, child: const SizedBox.square(key: jewel, dimension: 28));
    Trace said(WidgetTester tester) => tester.widget<TraceBorder>(find.byType(TraceBorder)).state;

    testWidgets('out of Send, round over the open middle, down into its card, which only then is settled', (tester) async {
      await tester.pumpWidget(chat());
      expect(said(tester), Trace.done);
      expect(tester.hasRunningAnimations, isFalse, reason: 'one that was settled before it was seen is simply there');
      send();
      await tester.pump();
      expect(tester.getCenter(find.byKey(jewel)), button.center);
      await tester.pump();
      expect(said(tester), Trace.busy);
      await tester.pump(const Duration(milliseconds: 400));
      final at = tester.getRect(find.byKey(jewel));
      expect(at.center.dy, inExclusiveRange(button.center.dy, icon.center.dy));
      final along = (at.center.dy - button.center.dy) / (icon.center.dy - button.center.dy);
      expect(at.center.dx, greaterThan(button.center.dx + along * (icon.center.dx - button.center.dx) + 40), reason: 'out to the side the window is open on');
      expect(at.width, greaterThan(28));
      // The chat moves up under it: it comes down where the card is by then.
      await tester.pumpWidget(chat(at: icon.translate(0, -60)));
      await tester.pump(const Duration(milliseconds: 390));
      expect(tester.getCenter(find.byKey(jewel, skipOffstage: false)).dy, moreOrLessEquals(icon.center.dy - 60, epsilon: 8));
      await tester.pump(const Duration(milliseconds: 40));
      expect(find.byKey(jewel), findsNothing);
      await tester.pump();
      expect(said(tester), Trace.done);
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('one from the other side goes round the other way', (tester) async {
      await tester.pumpWidget(chat(from: const Rect.fromLTWH(720, 80, 20, 20), at: const Rect.fromLTWH(500, 500, 18, 18)));
      send();
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final at = tester.getCenter(find.byKey(jewel));
      expect(at.dx, lessThan(730 - (at.dy - 90) / 419 * 221 - 40));
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('with no card to be seen it is let go of, and nothing waits for it', (tester) async {
      for (final card in [false, true]) {
        await tester.pumpWidget(chat(card: card, at: icon.translate(0, 900)));
        send();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(jewel), findsOneWidget);
        // It goes out where it is.
        await tester.pump(const Duration(milliseconds: 420));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.widget<FadeTransition>(find.ancestor(of: find.byKey(jewel), matching: find.byType(FadeTransition)).first).opacity.value, inExclusiveRange(0, 1));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        expect(find.byKey(jewel), findsNothing);
      }
      await tester.pump();
      expect(said(tester), Trace.done);
    });

    testWidgets('where nothing may move, or Send is nowhere, nothing goes', (tester) async {
      await tester.pumpWidget(chat(still: true));
      send();
      await tester.pump();
      expect(find.byKey(jewel), findsNothing);
      expect(said(tester), Trace.done);
      await tester.pumpWidget(chat());
      sendOver(context, from: 'nowhere', to: Places.money('a'), color: gold, child: const SizedBox(key: jewel));
      await tester.pump();
      expect(find.byKey(jewel), findsNothing);
    });

    testWidgets('a card that is waited for has light on its edge, for as long as anyone would watch', (tester) async {
      await tester.pumpWidget(chat(done: false, waiting: true));
      expect(said(tester), Trace.busy);
      await tester.pump(const Duration(seconds: 19));
      expect(said(tester), Trace.busy);
      await tester.pump(const Duration(seconds: 2));
      expect(said(tester), Trace.none);
      expect(tester.hasRunningAnimations, isFalse);
      await tester.pumpWidget(chat());
      expect(said(tester), Trace.done);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('what it comes down in place of is kept back until it has, and what it brings comes in with it', (tester) async {
      final home = Places.circle('c7');
      Widget page(bool joined) => _page(Overlay.wrap(child: Builder(builder: (c) {
        context = c;
        return Stack(children: [
          if (!joined)
            Positioned.fromRect(rect: const Rect.fromLTWH(400, 40, 52, 52), child: Leaving(id: Places.invite('c7'), child: const SizedBox()))
          else ...[
            Positioned.fromRect(rect: const Rect.fromLTWH(10, 300, 40, 40), child: Lands(id: home, child: const ColoredBox(key: _face, color: _black))),
            for (var i = 0; i < 3; i++)
              Positioned(left: 80, top: 100.0 + 30 * i, child: Rises(after: home, wait: 100 * i, child: SizedBox.square(key: ValueKey(i), dimension: 20))),
          ],
        ]);
      })));
      double seen() => tester.widget<Opacity>(find.ancestor(of: find.byKey(_face), matching: find.byType(Opacity)).first).opacity;
      double top(int i) => tester.getTopLeft(find.byKey(ValueKey(i))).dy;

      await tester.pumpWidget(page(false));
      sendOver(context, from: Places.invite('c7'), to: home, color: gold, child: const SizedBox.square(key: jewel, dimension: 64));
      await tester.pumpWidget(page(true));
      await tester.pump();
      expect(seen(), 0);
      await tester.pump(const Duration(milliseconds: 120));
      expect(top(0), inExclusiveRange(100, 114));
      expect(top(2), greaterThan(160 + 13));
      await tester.pump(const Duration(milliseconds: 280));
      // Across the window: the bow is upward, and stays inside it.
      final at = tester.getCenter(find.byKey(jewel));
      expect(at.dy, lessThan(66 + (426 - at.dx) / 396 * 254 - 20));
      expect(at.dy, greaterThan(0));
      await tester.pump(const Duration(milliseconds: 420));
      await tester.pump();
      expect(seen(), 1);
      expect([for (var i = 0; i < 3; i++) top(i)], [100, 130, 160]);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(tester.hasRunningAnimations, isFalse);

      // The page opened again a while after: all of it is simply there.
      await tester.pumpWidget(_page(const SizedBox()));
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpWidget(page(true));
      expect(top(2), 160);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('sent to where it is already, it only lands', (tester) async {
      await tester.pumpWidget(chat(at: button));
      send();
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.getCenter(find.byKey(jewel)), button.center);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 2));
    });
  });
}
