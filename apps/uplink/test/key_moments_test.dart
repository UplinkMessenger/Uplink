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
}
