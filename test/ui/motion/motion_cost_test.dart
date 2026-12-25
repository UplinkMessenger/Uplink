import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/look/interaction_motion.dart';
import 'package:ghost_messaging/ui/motion/motion.dart';

import '../../support/list_harness.dart';

/// What a movement costs (docs/app/motion.md): a thing on its way is a finished picture that is carried along. It is painted
/// as it sets out and as it lands and never between, what is round it no more than that, and at rest nothing of it is
/// left. And it does move: a picture put down in its new place would cost less still.
void main() {
  Future<void Function(VoidCallback)> stage(WidgetTester tester, Widget Function() child) async {
    late StateSetter set;
    final app = AppState()..set('interface_motion', 'subtle');
    await pumpScreen(tester, await loadSheet(tester), Center(child: StatefulBuilder(builder: (_, s) {
      set = s;
      return child();
    })), app);
    await settle(tester);
    return (change) => set(change);
  }

  /// How far each thing carried is from its place now, down and across, by its key.
  Offset carried(WidgetTester tester, String key) {
    final box = tester.renderObject(find.byKey(ValueKey(key)));
    if (box is! Layered || !box.lifted) return Offset.zero;
    final at = (box.debugLayer! as TransformLayer).transform!.getTranslation();
    return Offset(at.x, at.y);
  }

  /// Frames until nothing asks for another: how many, and that it ends.
  Future<int> run(WidgetTester tester, [void Function(int frame)? look]) async {
    var n = 0;
    while (SchedulerBinding.instance.hasScheduledFrame) {
      await tester.pump(const Duration(milliseconds: 16));
      n++;
      look?.call(n);
      expect(n, lessThan(60), reason: 'it ends');
    }
    return n;
  }

  /// Nothing has a layer left over from a movement.
  void bare(WidgetTester tester) {
    void look(RenderObject at) {
      if (at is Layered) expect(at.lifted, isFalse, reason: '$at is at rest');
      at.visitChildren(look);
    }

    look(tester.renderObject(find.byType(Center).first));
  }

  testWidgets('Settle: a row sets out from where it stood, and no row is painted on the way', (tester) async {
    var order = [0, 1, 2, 3];
    final paints = [for (var i = 0; i < 4; i++) _Paints()];
    final set = await stage(tester, () => GlideScope(
          order: order,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final i in order) GlideRow(key: ValueKey('row-$i'), id: i, child: _Counted(paints[i], const Size(200, 40))),
          ]),
        ));
    // Twice: the clock it runs on is a used one the second time.
    for (final next in [[1, 0, 2, 3], [0, 1, 2, 3]]) {
      set(() => order = next);
      await tester.pump();
      expect(carried(tester, 'row-${next[0]}'), const Offset(0, 40), reason: 'moved up, drawn where it was');
      expect(carried(tester, 'row-${next[1]}'), const Offset(0, -40), reason: 'moved down, drawn where it was');
      final out = [for (final p in paints) p.n];
      var last = 40.0;
      final frames = await run(tester, (_) {
        final now = carried(tester, 'row-${next[0]}').dy;
        expect(now, inInclusiveRange(0, last));
        last = now;
      });
      expect(frames, greaterThan(8));
      expect(frames * 16, lessThan(Pace.large), reason: 'it has landed before the end of its curve');
      for (var i = 0; i < 4; i++) {
        expect(paints[i].n - out[i], lessThanOrEqualTo(1), reason: 'row $i: once more as it lands');
      }
      bare(tester);
    }
  });

  testWidgets('Seats: a face sets out from where it stood, and is not painted on the way', (tester) async {
    var far = false;
    final paints = _Paints();
    final set = await stage(tester, () => SizedBox(width: 300, height: 100, child: SeatScope(
          plan: far,
          child: Stack(children: [
            PositionedDirectional(start: far ? 200 : 0, top: 0, child: Seat(key: const ValueKey('seat'), id: 'a', grows: false, child: _Counted(paints, const Size(40, 40)))),
          ]),
        )));
    for (final to in [true, false]) {
      set(() => far = to);
      await tester.pump();
      expect(carried(tester, 'seat').dx, closeTo(to ? -200 : 200, .5));
      final out = paints.n;
      expect(await run(tester), greaterThan(8));
      expect(paints.n - out, lessThanOrEqualTo(1));
      bare(tester);
    }
  });

  testWidgets('Travel: the rows are not painted for the mark that goes between them', (tester) async {
    var chosen = 0;
    final paints = _Paints();
    final set = await stage(tester, () => TravelScope(child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < 4; i++) TravelMark(on: i == chosen, color: const Color(0xff303136), radius: 8, child: _Counted(paints, const Size(200, 40))),
        ])));
    set(() => chosen = 3);
    await tester.pump();
    final out = paints.n;
    expect(await run(tester), greaterThan(8));
    expect(paints.n - out, lessThanOrEqualTo(4), reason: 'four rows, once more as it lands');
    bare(tester);
  });

  testWidgets('Passage: a page comes in from its side, and is painted once for it', (tester) async {
    var at = 0;
    final paints = _Paints();
    final set = await stage(tester, () => SizedBox(width: 300, height: 200, child: Passage(place: at, at: at, child: _Counted(paints, const Size(300, 200)))));
    set(() => at = 1);
    await tester.pump();
    final page = tester.renderObject<RenderPosed>(find.byType(Posed));
    expect(page.pose.by, isNot(Offset.zero));
    expect(page.pose.light, 0);
    final out = paints.n;
    expect(await run(tester, (n) => n == 2 ? expect(page.pose.light, greaterThan(0)) : null), greaterThan(6));
    expect(paints.n - out, lessThanOrEqualTo(1));
    expect(page.pose, same(Pose.still));
    bare(tester);
  });

  for (final cue in [...Cue.values, ...ControlEffect.values.where((e) => e != ControlEffect.network)]) {
    testWidgets('A cue ($cue) moves its control, and paints nothing beside it and builds nothing on the way', (tester) async {
      var n = 0, built = 0;
      final beside = _Paints(), own = _Paints();
      // In a box that measures itself: one built again below it would have all of it laid out and painted.
      final set = await stage(tester, () => LayoutBuilder(builder: (context, _) => Row(mainAxisSize: MainAxisSize.min, children: [
            _Counted(beside, const Size(40, 40)),
            cue is Cue
                ? MotionCue(cue: cue, value: n, child: _Counted(own, const Size(20, 20)))
                : MotionCue(effect: cue as ControlEffect, ms: cue.ms, value: n, child: _Counted(own, const Size(20, 20))),
          ])));
      set(() => n++);
      await tester.pump();
      final (out, shown) = (beside.n, own.n);
      debugOnRebuildDirtyWidget = (_, _) => built++;
      final frames = await run(tester);
      debugOnRebuildDirtyWidget = null;
      expect(frames, greaterThan(8));
      expect(built, 0);
      expect(beside.n - out, lessThanOrEqualTo(1), reason: 'once more as it lands');
      // What is drawn on the control as it goes (a sweep, a pulse, a ring) is in one picture with it.
      if (cue is Cue && cue != Cue.halo) expect(own.n - shown, lessThanOrEqualTo(1));
      bare(tester);
    });
  }

  testWidgets('Toned: what is beside an easing ink is not painted for it', (tester) async {
    var ink = const Color(0xffffffff);
    final beside = _Paints();
    final set = await stage(tester, () => Row(mainAxisSize: MainAxisSize.min, children: [
          _Counted(beside, const Size(40, 40)),
          Toned(ink, builder: (_, now) => ColoredBox(color: now, child: const SizedBox.square(dimension: 20))),
        ]));
    set(() => ink = const Color(0xff000000));
    await tester.pump();
    final out = beside.n;
    expect(await run(tester), greaterThan(4));
    expect(beside.n - out, lessThanOrEqualTo(2));
    bare(tester);
  });

  testWidgets('A clock lands once there is nothing left to see, from where it is told to set out', (tester) async {
    final clock = AnimationController(vsync: tester);
    addTearDown(clock.dispose);
    final seen = <double>[];
    clock.addListener(() => seen.add(clock.value));
    for (final _ in [1, 2]) {
      seen.clear();
      clock.land(const Duration(milliseconds: 400), from: 0);
      expect(clock.value, 0);
      expect(clock.isAnimating, isTrue);
      expect(seen, isEmpty, reason: 'told of it stopped, whoever carries something would put it down');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(clock.value, closeTo(.5, .001));
      expect(clock.velocity, closeTo(2.5, .001), reason: 'the whole of it in 400 ms');
      await tester.pump(const Duration(milliseconds: 121));
      expect(clock.value, 1);
      expect(clock.isCompleted, isTrue);
    }
    expect(1 - Pace.arrive.transform(Pace.landed), lessThan(.002));
  });

  testWidgets('Posed: touched where it is seen, or where it belongs', (tester) async {
    var pressed = 0;
    for (final touch in [true, false]) {
      pressed = 0;
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Center(child: Posed(clock: const AlwaysStoppedAnimation(.5), touch: touch, way: (_) => const Pose(by: Offset(100, 0)), child: GestureDetector(onTap: () => pressed++, child: const ColoredBox(color: Color(0xff000000), child: SizedBox.square(dimension: 40))))),
      ));
      final middle = tester.view.physicalSize.center(Offset.zero) / tester.view.devicePixelRatio;
      await tester.tapAt(middle + const Offset(100, 0));
      expect(pressed, touch ? 1 : 0);
      await tester.tapAt(middle);
      expect(pressed, 1);
    }
  });
}

class _Paints {
  int n = 0;
}

class _Counted extends LeafRenderObjectWidget {
  const _Counted(this.paints, this.size);
  final _Paints paints;
  final Size size;
  @override
  RenderObject createRenderObject(BuildContext context) => _RenderCounted(paints, size);
}

class _RenderCounted extends RenderBox {
  _RenderCounted(this.paints, this.wants);
  final _Paints paints;
  final Size wants;
  @override
  void performLayout() => size = constraints.constrain(wants);
  @override
  void paint(PaintingContext context, Offset offset) {
    paints.n++;
    context.canvas.drawRect(offset & size, Paint()..color = const Color(0xff808080));
  }
}
