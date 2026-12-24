import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/art/app_icon.dart' hide StardustIcon;
import 'package:ghost_messaging/art/stardust_icon.dart';
import 'package:ghost_messaging/main.dart' show ghostTypography;
import 'package:ghost_messaging/ui/motion/motion.dart';
import 'package:ghost_messaging/ui/wallet/stardust_pass.dart';
import 'package:glacier/glacier.dart';

import '../../support/space_call_harness.dart';

/// The parts of the jewel, in the order they are drawn.
const _star = 0, _crystal = 2;

void main() {
  const card = Center(
    child: SizedBox(width: 320, child: StardustPass(headline: 'Invite friends', compact: true)),
  );
  final pass = find.byType(StardustPass);
  final jewel = find.descendant(of: pass, matching: find.byType(StardustIcon)).last;
  final layers = find.descendant(of: jewel, matching: find.byType(Image));

  Offset middle(WidgetTester tester, int part) => tester.getCenter(layers.at(part));

  testWidgets('the two stars rise and sink against each other, and the words stay still', (tester) async {
    final h = await SpaceHarness.load(tester);
    await h.shoot(tester, card, 'stardust-hover');
    expect(layers, findsNWidgets(3));
    final label = find.text('Invite friends'), rest = tester.getTopLeft(label);
    final small = <double>[], large = <double>[];
    for (var i = 0; i < 48; i++) {
      small.add(middle(tester, _star).dy);
      large.add(middle(tester, _crystal).dy);
      await tester.pump(const Duration(milliseconds: 250));
    }
    double span(List<double> way) => way.reduce(math.max) - way.reduce(math.min);
    expect(span(large), greaterThan(1));
    expect(span(small), greaterThan(span(large)), reason: 'the small one has the longer arm');
    double mean(List<double> way) => way.reduce((a, b) => a + b) / way.length;
    final a = mean(small), b = mean(large);
    var together = 0.0;
    for (var i = 0; i < small.length; i++) {
      together += (small[i] - a) * (large[i] - b);
    }
    expect(together, lessThan(0), reason: 'one is up while the other is down');
    expect(tester.getTopLeft(label), rest);
  });

  testWidgets('light lies where the pointer is, and the pass itself does not lean', (tester) async {
    final h = await SpaceHarness.load(tester);
    await h.shoot(tester, card, 'stardust-hover');
    final label = find.text('Invite friends'), rest = tester.getTopLeft(label), box = tester.getRect(pass);
    final foil = find.descendant(of: pass, matching: find.byWidgetPredicate((w) => w is CustomPaint && '${w.painter.runtimeType}' == '_Foil'));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    Future<void> at(Offset point) async {
      for (var i = 0; i < 40; i++) {
        await mouse.moveTo(point + Offset(i.isEven ? 0 : .01, 0));
        await tester.pump(const Duration(milliseconds: 25));
      }
    }

    expect(tester.renderObject(foil), paintsNothing);
    await at(box.topLeft + const Offset(30, 18));
    expect(tester.renderObject(foil), paints..path()..path(style: PaintingStyle.stroke));
    expect(tester.getTopLeft(label), rest);
    await at(box.bottomRight - const Offset(30, 18));
    expect(tester.renderObject(foil), paints..path()..path());
    expect(tester.getTopLeft(label), rest);
    await at(Offset.zero);
    expect(tester.renderObject(foil), paintsNothing, reason: 'it goes out');
    await mouse.removePointer();
  });

  /// The pass as its page opens, frame by frame from the first one.
  Future<void> open(WidgetTester tester, Widget child, {TextDirection reading = TextDirection.ltr}) async {
    final h = await SpaceHarness.load(tester);
    await h.shoot(tester, const SizedBox(), 'stardust-open');
    final state = AppState();
    await tester.pumpWidget(AppScope(
      state: state,
      child: WidgetsApp(
        color: const Color(0xff000000),
        pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => b(c)),
        builder: (context, page) => GlacierTheme(
          sheet: h.sheet,
          attrs: ghostAttrs(state, 'mobile'),
          typography: ghostTypography('noto'),
          child: GlacierToastProvider(child: Directionality(textDirection: reading, child: page!)),
        ),
        home: KeyedSubtree(key: UniqueKey(), child: Center(child: SizedBox(width: 380, child: child))),
      ),
    ));
  }

  Finder round() => find.descendant(of: pass, matching: find.byWidgetPredicate((w) => w is CustomPaint && '${w.painter.runtimeType}' == '_Round'));
  Future<void> on(WidgetTester tester, int ms) async {
    for (var i = 0; i < ms; i += 20) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  for (final reading in TextDirection.values) {
    testWidgets('opened, the small star comes out from behind the large one and light closes round the edge (${reading.name})', (tester) async {
      await open(tester, const StardustPass(headline: 'Invite friends', arrives: true), reading: reading);
      await on(tester, 60);
      // Each part is a picture of the whole jewel, so what is told apart is where the small star's own middle is.
      Offset star() {
        final box = tester.renderObject<RenderBox>(layers.at(_star));
        return box.localToGlobal(SmallStar.star * box.size.width);
      }

      Offset large() {
        final box = tester.renderObject<RenderBox>(layers.at(_crystal));
        return box.localToGlobal(SmallStar.large * box.size.width);
      }

      expect((star() - large()).distance, lessThan(6), reason: 'behind it');
      expect(round(), findsOneWidget);
      expect(tester.renderObject(round()), paintsNothing, reason: 'not before the star is on its way');
      await on(tester, 700);
      expect(tester.renderObject(round()), paints..path()..path());
      final corner = tester.getRect(pass);
      final lit = <Rect>[];
      expect(tester.renderObject(round()), paints..everything((method, args) {
        if (method == #drawPath) lit.add((args[0] as Path).getBounds());
        return true;
      }));
      final first = lit.first.center.dx;
      expect(reading == TextDirection.ltr ? first > corner.width / 2 : first < corner.width / 2, isTrue, reason: 'from the small star’s own corner');
      await on(tester, 700);
      expect((star() - large()).distance, greaterThan(40), reason: 'in its place');
      expect(round(), findsNothing, reason: 'and nothing is left of the light');
    });
  }

  testWidgets('what gives the link away gets the small star, and only then its tick; another comes out after it', (tester) async {
    var gives = 0;
    var works = true;
    final icon = GlobalKey();
    await open(tester, StardustPass(
      headline: 'Invite friends',
      actions: PassGives(
        give: () async {
          gives++;
          return works;
        },
        icon: Lucide.link,
        size: 18,
        color: passInk,
        builder: (context, mark, press) => GestureDetector(key: const ValueKey('give'), behavior: HitTestBehavior.opaque, onTap: press, child: Row(children: [KeyedSubtree(key: icon, child: mark), const SizedBox(width: 200, height: 44)])),
      ),
    ));
    await on(tester, 200);
    Offset star() {
      final box = tester.renderObject<RenderBox>(layers.at(_star));
      return box.localToGlobal(SmallStar.star * box.size.width);
    }

    final home = star(), goal = tester.getCenter(find.byKey(icon));
    works = false;
    await tester.tap(find.byKey(const ValueKey('give')));
    await on(tester, 700);
    expect(gives, 1);
    expect(find.byType(DrawnTick), findsNothing, reason: 'nothing was given');
    expect((star() - home).distance, lessThan(9));

    works = true;
    await tester.tap(find.byKey(const ValueKey('give')));
    await on(tester, 300);
    expect(find.byType(DrawnTick), findsNothing, reason: 'it is still on its way');
    expect((star() - home).distance, greaterThan(20));
    var near = double.infinity;
    for (var i = 0; i < 20 && find.byType(DrawnTick).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      near = math.min(near, (star() - goal).distance);
    }
    expect(find.byType(DrawnTick), findsOneWidget);
    expect(near, lessThan(24), reason: 'the tick is drawn where the star is');

    // Pressed again while it is away: said at once, and there is no second star to send.
    await tester.tap(find.byKey(const ValueKey('give')));
    await on(tester, 100);
    expect(gives, 3);
    expect(find.byType(DrawnTick), findsOneWidget);
    await on(tester, 2800);
    expect(find.byType(DrawnTick), findsNothing);
    expect((star() - home).distance, lessThan(9), reason: 'the next friend’s star');
  });

  testWidgets('whatever waits for the star is told, though motion is turned off on its way or the pass is not there', (tester) async {
    final key = GlobalKey(), mark = GlobalKey(), still = ValueNotifier(false);
    await open(tester, ValueListenableBuilder(
      valueListenable: still,
      builder: (context, off, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: off), child: child!),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(key: mark, width: 18, height: 18),
        StardustPass(key: key, headline: 'Invite friends'),
      ]),
    ));
    await on(tester, 200);
    var landed = 0;
    StardustPass.give(key, mark.currentContext!, () => landed++);
    await on(tester, 200);
    expect(landed, 0);
    still.value = true;
    await tester.pump();
    await tester.pump();
    expect(landed, 1);
    expect(layers, findsOneWidget);
    StardustPass.give(key, mark.currentContext!, () => landed++);
    expect(landed, 2, reason: 'nothing may move: at once');
    StardustPass.give(GlobalKey(), mark.currentContext!, () => landed++);
    expect(landed, 3);
    still.value = false;
    await on(tester, 100);
    StardustPass.give(key, mark.currentContext!, () => landed++);
    await on(tester, 1000);
    expect(landed, 4, reason: 'once, as it is there');
    await on(tester, 2500);
    expect(landed, 4);
  });

  testWidgets('reduced motion and disabled tickers restore the uncut, stationary jewel', (tester) async {
    final h = await SpaceHarness.load(tester);
    final mode = ValueNotifier(0);
    await h.shoot(
      tester,
      ValueListenableBuilder<int>(
        valueListenable: mode,
        builder: (_, value, child) => TickerMode(
          enabled: value != 2,
          child: MediaQuery(
            data: MediaQueryData(disableAnimations: value == 1),
            child: child!,
          ),
        ),
        child: card,
      ),
      'stardust-still',
    );
    await tester.pump(const Duration(seconds: 1));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    final rest = tester.getTopLeft(jewel);
    for (final value in [1, 2]) {
      mode.value = value;
      await tester.pump();
      expect(layers, findsOneWidget);
      await mouse.moveTo(tester.getTopLeft(pass) + const Offset(40, 25));
      await tester.pump(const Duration(seconds: 25));
      expect(tester.getTopLeft(jewel), rest);
      expect(tester.binding.hasScheduledFrame, isFalse);
      await mouse.moveTo(Offset.zero);
      mode.value = 0;
      await tester.pump();
      expect(layers, findsNWidgets(3));
    }
    await mouse.removePointer();
  });
}
