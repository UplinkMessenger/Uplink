import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/look/logo_signal.dart';
import 'package:ghost_messaging/ui/motion/motion.dart';
import 'package:ghost_messaging/ui/shell/nav_bar.dart';
import 'package:ghost_messaging/ui/people/special_badges.dart' show uplinkLogoIcon;

import '../../support/hover.dart';
import '../../support/list_harness.dart';

/// Home's logo under a pointer and a press ([LogoSignal]): a line up both its sides, and the line sent out.
void main() {
  final logo = find.byKey(const ValueKey('nav-logo'));
  var pressed = 0, open = true;

  Future<StateSetter> stage(WidgetTester tester, {String motion = 'subtle', String theme = 'dark', bool pill = false, bool shown = true}) async {
    late StateSetter set;
    pressed = 0;
    open = shown;
    const home = NavItem(id: 'home', icon: uplinkLogoIcon, label: 'Home', logo: true);
    await pumpScreen(tester, await loadSheet(tester), ColoredBox(color: Color(theme == 'dark' ? 0xFF090909 : 0xFFEAEAEA), child: Center(child: StatefulBuilder(builder: (_, s) {
      set = s;
      void press() => s(() {
        pressed++;
        open = true;
      });
      return pill
          ? SizedBox(width: 300, child: NavPill(items: const [home], active: open ? 'home' : '', onSelect: (_) => press()))
          : NavRing(item: home, shown: open, onPressed: press);
    }))), AppState()..set('interface_motion', motion)..setTheme(theme), platform: 'desktop', theme: theme, size: const Size(800, 600));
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

  /// How far each side of the logo something is drawn outside it that is not there at rest, in points; and how much.
  /// Its name comes up beside it, further off than [to].
  late ({int width, List<int> dots}) rest;
  Future<({int width, List<int> dots})> picture(WidgetTester tester) async => (await tester.runAsync(() async {
    final image = await captureImage(find.byType(WidgetsApp).evaluate().single);
    final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    final got = (width: image.width, dots: [for (var i = 0; i < image.width * image.height; i++) data.getUint8(i * 4 + 1)]);
    image.dispose();
    return got;
  }))!;
  Future<({double left, double top, double right, double bottom, int much})> round(WidgetTester tester, [double to = 5.5]) async {
    final now = await picture(tester), scale = now.width / 800, box = tester.getRect(logo), near = box.inflate(to);
    var left = 0.0, top = 0.0, right = 0.0, bottom = 0.0, much = 0;
    for (var i = 0; i < now.dots.length; i++) {
      if ((now.dots[i] - rest.dots[i]).abs() < 12) continue;
      final x = i % now.width / scale, y = i ~/ now.width / scale;
      if (!near.contains(Offset(x, y))) continue;
      much++;
      left = math.max(left, box.left - x);
      right = math.max(right, x - box.right);
      top = math.max(top, box.top - y);
      bottom = math.max(bottom, y - box.bottom);
    }
    return (left: left, top: top, right: right, bottom: bottom, much: much);
  }

  for (final theme in ['dark', 'light']) {
    testWidgets('pointed at, a line goes up from its tail round it, and back when it is left; no box ($theme)', (tester) async {
      await stage(tester, theme: theme);
      rest = await picture(tester);
      final mouse = await hand(tester), box = tester.getRect(logo);
      await mouse.moveTo(box.center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      final early = await round(tester);
      expect(early.much, greaterThan(0));
      expect(early.top, 0, reason: 'it begins at the foot');
      await settle(tester);
      final whole = await round(tester);
      expect(whole.much, greaterThan(early.much * 2));
      for (final out in [whole.left, whole.right]) {
        expect(out, inInclusiveRange(1, 6));
      }
      expect(hoverGrounds(), isEmpty, reason: 'the ground everything else has is a box here');
      expect(SchedulerBinding.instance.hasScheduledFrame, isFalse, reason: 'held, nothing runs');
      await mouse.moveTo(const Offset(700, 560));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect((await round(tester)).much, inExclusiveRange(0, whole.much));
      await settle(tester);
      expect((await round(tester)).much, 0);
    });
  }

  testWidgets('pressed, the line goes out from it and is gone in time, and is not back before the pointer has been away', (tester) async {
    await stage(tester);
    rest = await picture(tester);
    final mouse = await hand(tester), box = tester.getRect(logo);
    await mouse.moveTo(box.center);
    await settle(tester);
    final line = await round(tester);
    await mouse.down(box.center);
    await mouse.up();
    expect(pressed, 1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    final out = await round(tester, 14);
    expect(out.right, greaterThan(line.right + 2));
    expect(out.right, lessThan(12), reason: 'the rail has no more room beside it');
    // Another press on the way presses, and leaves the one going out alone.
    await mouse.down(box.center);
    await mouse.up();
    expect(pressed, 2);
    var frames = 0;
    while (SchedulerBinding.instance.hasScheduledFrame && frames < 100) {
      await tester.pump(const Duration(milliseconds: 16));
      frames++;
    }
    expect(180 + frames * 16, lessThan(700));
    expect((await round(tester)).much, 0, reason: 'sent, and still pointed at');
    await mouse.moveTo(const Offset(700, 560));
    await settle(tester);
    await mouse.moveTo(box.center);
    await settle(tester);
    expect((await round(tester)).much, line.much);
  });

  testWidgets('a press before the line is whole, and one by touch, send it all the same', (tester) async {
    await stage(tester, shown: false);
    rest = await picture(tester);
    await tester.tap(logo);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    final begun = await round(tester);
    await tester.pump(const Duration(milliseconds: 160));
    expect((await round(tester)).much, greaterThan(begun.much));
    await settle(tester);
    // The page it opens has it in the whole ink, so only what is round it is asked for.
    final after = await round(tester);
    expect([after.left, after.right, after.top], everyElement(lessThan(1)));
    expect(pressed, 1);
  });

  testWidgets('the page changing under a held line gives the line the new ink', (tester) async {
    final set = await stage(tester);
    rest = await picture(tester);
    final mouse = await hand(tester), box = tester.getRect(logo);
    await mouse.moveTo(box.center);
    await settle(tester);
    final white = await picture(tester);
    set(() => open = false);
    await tester.pump();
    final grey = await picture(tester), scale = white.width / 800;
    int light(({int width, List<int> dots}) p) {
      var most = 0;
      for (var y = box.top; y < box.bottom; y += 1 / scale) {
        for (var x = box.left - 4; x < box.left; x += 1 / scale) {
          most = math.max(most, p.dots[(y * scale).round() * p.width + (x * scale).round()]);
        }
      }
      return most;
    }

    expect(light(white), greaterThan(200));
    expect(light(grey), inExclusiveRange(60, light(white)));
    await settle(tester);
  });

  testWidgets('in the pill it stays inside the pill', (tester) async {
    await stage(tester, pill: true);
    rest = await picture(tester);
    await tester.tap(logo);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final out = await round(tester, 20);
    expect(out.much, greaterThan(0));
    expect(math.max(out.top, out.bottom), lessThan(9));
    await settle(tester);
  });

  testWidgets('where stillness is asked for the line is simply there, and a press sends nothing', (tester) async {
    await stage(tester, motion: 'off');
    rest = await picture(tester);
    final mouse = await hand(tester), box = tester.getRect(logo);
    await mouse.moveTo(box.center);
    await tester.pump();
    await tester.pump();
    final line = await round(tester);
    expect(line.much, greaterThan(0));
    await mouse.down(box.center);
    await mouse.up();
    await tester.pump();
    expect((await round(tester)).much, line.much);
    expect(pressed, 1);
    await mouse.moveTo(const Offset(700, 560));
    await tester.pump();
    await tester.pump();
    expect((await round(tester)).much, 0);
  });

  testWidgets('the mark is neither built nor painted for it, and nothing is left of it at rest', (tester) async {
    var builds = 0, sent = 0, pointed = false;
    final paints = ValueNotifier(0);
    late StateSetter set;
    await pumpScreen(tester, await loadSheet(tester), Center(child: StatefulBuilder(builder: (_, s) {
      set = s;
      return SizedBox.square(dimension: 38, child: LogoSignal(pointed: pointed, sent: sent, color: const Color(0xFFFFFFFF), child: _Mark(() => builds++, paints)));
    })), AppState()..set('interface_motion', 'subtle'));
    await settle(tester);
    bool apart() => (tester.renderObject(find.byType(ApartPaint).first) as Layered).lifted;
    for (final go in [() => pointed = true, () => sent++, () => pointed = false]) {
      set(go);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final before = (builds, paints.value);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect((builds, paints.value), before);
      await settle(tester);
      expect(apart(), isFalse);
      expect(SchedulerBinding.instance.hasScheduledFrame, isFalse);
    }
  });
}

class _Mark extends StatelessWidget {
  const _Mark(this.built, this.paints);
  final VoidCallback built;
  final ValueNotifier<int> paints;

  @override
  Widget build(BuildContext context) {
    built();
    return CustomPaint(painter: _Counting(paints));
  }
}

class _Counting extends CustomPainter {
  _Counting(this.paints);
  final ValueNotifier<int> paints;
  @override
  void paint(Canvas canvas, Size size) => paints.value++;
  @override
  bool shouldRepaint(_Counting old) => false;
}
