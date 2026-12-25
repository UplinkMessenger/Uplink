import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/dialup/bevel.dart';
import 'package:ghost_messaging/ui/motion/motion.dart';
import 'package:glacier/glacier.dart';

import '../../support/hover.dart';
import '../../support/list_harness.dart';

/// The one hover (packages/glacier hover.dart, docs/app/motion.md): what it looks like where the pointer is, how it goes from
/// one thing to the next, and that it costs nothing at rest.
void main() {
  const night = Color(0xFF101010), white = Color(0xFFFFFFFF);
  Finder key(String k) => find.byKey(ValueKey(k));

  Future<StateSetter> stage(WidgetTester tester, Widget Function() child, {String motion = 'subtle', Color page = night, TextDirection reads = TextDirection.ltr, String theme = 'dark'}) async {
    late StateSetter set;
    await pumpScreen(tester, await loadSheet(tester), Directionality(textDirection: reads, child: RepaintBoundary(
      key: const ValueKey('page'),
      child: ColoredBox(color: page, child: Align(alignment: Alignment.topLeft, child: StatefulBuilder(builder: (_, s) {
        set = s;
        return child();
      }))),
    )), AppState()..set('interface_motion', motion)..setTheme(theme), platform: 'desktop', theme: theme, size: const Size(800, 600));
    await settle(tester);
    return set;
  }

  Future<TestGesture> hand(WidgetTester tester) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(700, 560));
    addTearDown(mouse.removePointer);
    await tester.pump();
    return mouse;
  }

  Future<void> to(WidgetTester tester, TestGesture mouse, Offset at, [int ms = 0]) async {
    await mouse.moveTo(at);
    await tester.pump();
    if (ms > 0) await tester.pump(Duration(milliseconds: ms));
  }

  /// How light the page is at each of [spots], from 0 to 255.
  Future<List<int>> tone(WidgetTester tester, List<Offset> spots) async {
    final box = tester.renderObject<RenderRepaintBoundary>(key('page'));
    return (await tester.runAsync(() async {
      final image = await box.toImage();
      final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      final got = [for (final p in spots) data.getUint8((p.dy.round() * image.width + p.dx.round()) * 4 + 1)];
      image.dispose();
      return got;
    }))!;
  }

  Widget row(String k, {Color? color, double height = 40, double width = 200, VoidCallback? onPressed, Widget? child}) => GlacierPressable(
    key: ValueKey(k), onPressed: onPressed ?? () {},
    builder: (_, _) => Container(width: width, height: height, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(10)), child: child),
  );
  Widget list(int n, {Color? color, double gap = 2}) => Column(mainAxisSize: MainAxisSize.min, children: [for (var i = 0; i < n; i++) Padding(padding: EdgeInsets.only(bottom: gap), child: row('$i', color: color))]);
  void still() => expect(SchedulerBinding.instance.hasScheduledFrame, isFalse, reason: 'nothing ticks at rest');

  testWidgets('it comes up in the shape of what is pointed at, holds still, and goes out again', (tester) async {
    await stage(tester, () => list(3));
    final mouse = await hand(tester);
    const middle = Offset(150, 20), corner = Offset(0, 0), beside = Offset(150, 62);
    expect(await tone(tester, [middle, beside]), [16, 16]);
    await to(tester, mouse, middle, 40);
    final first = (await tone(tester, [middle])).single;
    expect(first, greaterThan(16));
    await settle(tester);
    final [on, edge, next] = await tone(tester, [middle, corner, beside]);
    expect(on, greaterThan(first));
    expect(on, inInclusiveRange(24, 34), reason: 'a quiet tone, not a light');
    expect((edge, next), (16, 16), reason: 'its corners are the row\'s, and the next row has none');
    expect(hoverGround(key('0')), tester.getRect(key('0')));
    still();
    await to(tester, mouse, const Offset(600, 400), 60);
    expect((await tone(tester, [middle])).single, on, reason: 'a hand on its way across a gap keeps it');
    await tester.pump(const Duration(milliseconds: 90));
    expect((await tone(tester, [middle])).single, inExclusiveRange(16, on));
    await settle(tester);
    expect(await tone(tester, [middle]), [16]);
    still();
  });

  testWidgets('from one row to the next it is one ground, its front edge first', (tester) async {
    await stage(tester, () => list(4));
    final mouse = await hand(tester);
    await to(tester, mouse, const Offset(100, 20));
    await settle(tester);
    await to(tester, mouse, const Offset(100, 62), 80);
    final way = hoverGround(key('1'))!;
    expect(hoverGround(key('0')), isNull, reason: 'one ground, not two');
    expect(way.bottom, greaterThan(70), reason: 'the front edge is nearly there');
    expect(way.top, lessThan(24), reason: 'the back edge has hardly left');
    // It is over both rows and what is between them.
    final [a, between, b] = await tone(tester, const [Offset(150, 34), Offset(150, 41), Offset(150, 60)]);
    expect({a, between, b}, hasLength(1));
    expect(a, greaterThan(16));
    await settle(tester);
    expect(hoverGround(key('1')), tester.getRect(key('1')));
    expect((await tone(tester, const [Offset(150, 20)])).single, 16);
    still();

    // A quick hand misses a row: it goes over that one too.
    await to(tester, mouse, const Offset(100, 146), 40);
    expect(hoverGround(key('3'))!.top, lessThan(120));
    // Turned back on its way, it goes from where it is.
    final here = hoverGround(key('3'))!;
    await to(tester, mouse, const Offset(100, 104), 20);
    expect(hoverGround(key('2'))!.top, closeTo(here.top, 24));
    await settle(tester);
    expect(hoverGround(key('2')), tester.getRect(key('2')));
    still();
  });

  testWidgets('far away, or of another kind, it goes out here and comes up there', (tester) async {
    await stage(tester, () => SizedBox.expand(child: Stack(children: [
      list(1),
      Positioned(left: 400, top: 300, child: row('far')),
      Positioned(left: 0, top: 48, child: row('small', width: 60)),
    ])));
    final mouse = await hand(tester);
    for (final (from, on) in [('0', 'far'), ('far', '0'), ('0', 'small')]) {
      await to(tester, mouse, tester.getCenter(key(from)));
      await settle(tester);
      await to(tester, mouse, tester.getCenter(key(on)), 40);
      expect(tester.getRect(key(on)).contains(hoverGround(key(on))!.center), isTrue);
      expect(hoverGround(key(on))!.width, closeTo(tester.getSize(key(on)).width, 9));
      expect(hoverGround(key(from)), tester.getRect(key(from)), reason: 'still going where it was');
      await settle(tester);
      expect(hoverGround(key(from)), isNull);
    }
    still();
  });

  testWidgets('it is seen on a solid button, on the page and in the light alike', (tester) async {
    Future<(int, int)> change(String k, TestGesture mouse) async {
      final at = tester.getCenter(key(k)) + const Offset(40, 0), rest = (await tone(tester, [at])).single;
      await to(tester, mouse, at);
      await settle(tester);
      return (rest, (await tone(tester, [at])).single);
    }

    Widget pair() => Column(children: [row('solid', color: white), const SizedBox(height: 40), row('dark', color: const Color(0xFF222222)), const SizedBox(height: 40), row('bare')]);
    await stage(tester, pair);
    final mouse = await hand(tester);
    final (white0, white1) = await change('solid', mouse);
    final (dark0, dark1) = await change('dark', mouse);
    final (bare0, bare1) = await change('bare', mouse);
    expect(white0 - white1, inInclusiveRange(15, 30));
    expect(dark1 - dark0, inInclusiveRange(7, 18));
    expect(bare1 - bare0, inInclusiveRange(7, 18));

    // A black page in a light theme, as a call is: light on the dark still.
    await stage(tester, pair, theme: 'light', page: const Color(0xFF000000));
    await to(tester, mouse, const Offset(700, 560));
    await settle(tester);
    final (call0, call1) = await change('bare', mouse);
    expect(call1 - call0, inInclusiveRange(15, 30));
    await stage(tester, pair, theme: 'light', page: white);
    await to(tester, mouse, const Offset(700, 560));
    await settle(tester);
    final (page0, page1) = await change('bare', mouse);
    expect(page0 - page1, inInclusiveRange(5, 14));
  });

  testWidgets('it leaves a solid button in that one\'s own tone, and crosses the gap in the page\'s', (tester) async {
    await stage(tester, () => Row(children: [row('a', color: white, width: 100), const SizedBox(width: 10), row('b', color: white, width: 100)]));
    final mouse = await hand(tester);
    await to(tester, mouse, const Offset(50, 20));
    await settle(tester);
    await to(tester, mouse, const Offset(160, 20), 100);
    final [left, gap, right] = await tone(tester, const [Offset(94, 6), Offset(105, 6), Offset(124, 6)]);
    expect(left, inInclusiveRange(225, 240));
    expect(right, left);
    expect(gap, inInclusiveRange(23, 34));
    await settle(tester);
    expect(await tone(tester, const [Offset(94, 6), Offset(105, 6)]), [255, 16]);
    still();
  });

  testWidgets('a button in a row has the pointer to itself, and a whole row keeps it', (tester) async {
    Widget inner() => Align(alignment: Alignment.centerRight, child: row('inner', width: 30, height: 30));
    await stage(tester, () => Column(children: [
      row('outer', child: inner()),
      const SizedBox(height: 60),
      HoverTarget(key: const ValueKey('whole'), whole: true, child: Container(width: 200, height: 40, decoration: BoxDecoration(borderRadius: BorderRadius.circular(10)), child: Align(alignment: Alignment.centerRight, child: row('kept', width: 30, height: 30)))),
    ]));
    final mouse = await hand(tester);
    await to(tester, mouse, const Offset(40, 20));
    await settle(tester);
    expect(hoverGround(key('outer')), tester.getRect(key('outer')));
    await to(tester, mouse, tester.getCenter(key('inner')));
    await settle(tester);
    expect(hoverGround(key('inner')), tester.getRect(key('inner')));
    expect(HoverGround.shown(find.descendant(of: key('outer'), matching: find.byType(HoverGround)).evaluate().first), isNull);
    await to(tester, mouse, tester.getCenter(key('kept')));
    await settle(tester);
    expect(HoverGround.shown(find.descendant(of: key('whole'), matching: find.byType(HoverGround)).evaluate().first)?.rect, tester.getRect(key('whole')));
    expect(hoverGround(key('kept')), isNotNull);
  });

  testWidgets('it takes the shape it finds, or the one it is told, or none', (tester) async {
    Widget press(String k, Widget child, {VoidCallback? on}) => Padding(padding: const EdgeInsets.all(30), child: GlacierPressable(key: ValueKey(k), onPressed: on ?? () {}, builder: (_, _) => child));
    Widget box(double w, double h, [Widget? child]) => SizedBox(width: w, height: h, child: child);
    await stage(tester, () => Wrap(children: [
      press('disc', box(44, 44, Center(child: Container(width: 32, height: 32, decoration: const BoxDecoration(shape: BoxShape.circle))))),
      press('clip', ClipRRect(borderRadius: BorderRadius.circular(12), child: ColoredBox(color: white, child: box(80, 40)))),
      press('oval', ClipOval(child: box(40, 40))),
      press('pill', DecoratedBox(decoration: const ShapeDecoration(shape: StadiumBorder(), color: white), child: box(80, 30))),
      press('square', DecoratedBox(decoration: ShapeDecoration(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6))), child: box(80, 40))),
      press('word', const Text('Try again', style: TextStyle(fontSize: 14, height: 1.2))),
      press('line', const SizedBox(height: 40, child: Center(widthFactor: 1, child: Text('Add a code', style: TextStyle(fontSize: 14, height: 1.2))))),
      press('padded', const SizedBox(height: 40, child: Padding(padding: EdgeInsets.symmetric(horizontal: 12), child: Center(widthFactor: 1, child: Text('Add a code', style: TextStyle(fontSize: 14, height: 1.2)))))),
      press('plain', box(90, 50)),
      press('told', HoverShape(radius: 9, inset: const EdgeInsets.all(5), child: box(90, 50))),
      press('mark', TravelMark(on: false, color: white, radius: 9, inset: const EdgeInsets.all(3), child: box(90, 50))),
      press('none', HoverShape.none(child: box(90, 50))),
      press('bevel', Bevel(child: box(90, 50))),
    ]));
    final mouse = await hand(tester);
    Future<Rect?> ground(String k) async {
      await to(tester, mouse, tester.getCenter(key(k)));
      await settle(tester);
      return hoverGround(key(k));
    }

    Rect of(String k) => tester.getRect(key(k));
    expect(await ground('disc'), of('disc').deflate(6));
    for (final k in ['clip', 'oval', 'pill', 'square', 'padded', 'plain']) {
      expect(await ground(k), of(k), reason: k);
    }
    expect(await ground('word'), const EdgeInsets.symmetric(horizontal: 6, vertical: 3).inflateRect(of('word')));
    expect(await ground('line'), const EdgeInsets.symmetric(horizontal: 6).inflateRect(of('line')), reason: 'its words reach its sides');
    expect(await ground('told'), of('told').deflate(5));
    expect(await ground('mark'), of('mark').deflate(3));
    expect(await ground('none'), isNull);
    expect(await ground('bevel'), isNull, reason: 'Dial-Up\'s pieces answer in their own way');
    expect(const Bevel().hoverInset, EdgeInsets.zero);
    still();
  });

  testWidgets('what cannot be pressed has none, and one that stops being pressable loses it', (tester) async {
    var on = true;
    final set = await stage(tester, () => Column(children: [
      GlacierPressable(key: const ValueKey('a'), onPressed: on ? () {} : null, builder: (_, _) => const SizedBox(width: 100, height: 40)),
      const SizedBox(height: 40),
      HoverTarget(key: const ValueKey('b'), enabled: on, child: const SizedBox(width: 100, height: 40, child: ColoredBox(color: white))),
    ]));
    final mouse = await hand(tester);
    for (final k in ['a', 'b']) {
      on = true;
      set(() {});
      await to(tester, mouse, tester.getCenter(key(k)));
      await settle(tester);
      expect(hoverGround(key(k)), isNotNull);
      set(() => on = false);
      await settle(tester);
      expect(hoverGround(key(k)), isNull, reason: k);
      await to(tester, mouse, const Offset(600, 400));
      await to(tester, mouse, tester.getCenter(key(k)));
      await settle(tester);
      expect(hoverGround(key(k)), isNull);
    }
  });

  testWidgets('a box that is written in has it until it has the keyboard', (tester) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await stage(tester, () => HoverTarget(key: const ValueKey('box'), writing: focus, child: Focus(focusNode: focus, child: Container(width: 200, height: 80, decoration: BoxDecoration(color: const Color(0xFF222222), borderRadius: BorderRadius.circular(8))))));
    final mouse = await hand(tester);
    await to(tester, mouse, tester.getCenter(key('box')));
    await settle(tester);
    expect(hoverGround(key('box')), tester.getRect(key('box')));
    focus.requestFocus();
    await settle(tester);
    expect(hoverGround(key('box')), isNull);
    focus.unfocus();
    await settle(tester);
    expect(hoverGround(key('box')), isNotNull);
    still();
  });

  testWidgets('where nothing moves it is there, and gone, at once', (tester) async {
    await stage(tester, () => list(3), motion: 'off');
    final mouse = await hand(tester);
    await to(tester, mouse, const Offset(100, 20));
    expect(hoverGround(key('0')), tester.getRect(key('0')));
    still();
    await to(tester, mouse, const Offset(100, 62));
    expect(hoverGround(key('1')), tester.getRect(key('1')));
    expect(hoverGround(key('0')), isNull);
    await to(tester, mouse, const Offset(600, 400));
    expect(hoverGround(key('1')), isNull);
    still();
  });

  testWidgets('either of the two can go away while it is on its way', (tester) async {
    var shown = {0, 1};
    final set = await stage(tester, () => Column(children: [for (final i in [0, 1]) if (shown.contains(i)) KeyedSubtree(key: ValueKey('at$i'), child: row('$i', color: white))]));
    final mouse = await hand(tester);
    for (final gone in [{0}, {1}, {0, 1}]) {
      set(() => shown = {0, 1});
      await settle(tester);
      await to(tester, mouse, const Offset(600, 400));
      await settle(tester);
      await to(tester, mouse, const Offset(100, 20));
      await settle(tester);
      await to(tester, mouse, const Offset(100, 60), 60);
      set(() => shown = {0, 1}.difference(gone));
      await settle(tester);
      expect(tester.takeException(), isNull);
      still();
    }
  });

  testWidgets('what it is over is neither built, laid out nor painted for it', (tester) async {
    var built = 0, painted = 0;
    await stage(tester, () => Column(children: [for (final i in [0, 1, 2]) GlacierPressable(
      key: ValueKey('$i'), onPressed: () {},
      builder: (_, _) => RepaintBoundary(child: Builder(builder: (_) {
        built++;
        return CustomPaint(painter: _Count(() => painted++), child: const SizedBox(width: 200, height: 40));
      })),
    )]));
    final mouse = await hand(tester);
    await to(tester, mouse, const Offset(100, 20), 20);
    await to(tester, mouse, const Offset(100, 60), 20);
    built = painted = 0;
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect((built, painted), (0, 0));
    await settle(tester);
  });

  testWidgets('read from the right, it goes from one to the other just the same', (tester) async {
    await stage(tester, () => Row(children: [row('a', width: 60), const SizedBox(width: 4), row('b', width: 60)]), reads: TextDirection.rtl);
    final mouse = await hand(tester);
    await to(tester, mouse, tester.getCenter(key('a')));
    await settle(tester);
    await to(tester, mouse, tester.getCenter(key('b')), 80);
    final way = hoverGround(key('b'))!, a = tester.getRect(key('a')), b = tester.getRect(key('b'));
    expect(b.left, lessThan(a.left));
    expect(way.left, closeTo(b.left, 14));
    expect(way.right, greaterThan(b.right + 20));
    await settle(tester);
    expect(hoverGround(key('b')), b);
  });
}

class _Count extends CustomPainter {
  _Count(this.on);
  final VoidCallback on;
  @override
  void paint(Canvas canvas, Size size) => on();
  @override
  bool shouldRepaint(_Count old) => true;
}
