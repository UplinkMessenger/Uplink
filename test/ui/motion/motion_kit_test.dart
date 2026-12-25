import 'package:flutter/rendering.dart' show BoxHitTestResult, ContainerLayer, Layer, OpacityLayer;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/motion/motion.dart';
import 'package:ghost_messaging/ui/motion/trace.dart' show MessageTicks;
import 'package:glacier/glacier.dart' show GlacierTheme;

import '../../support/list_harness.dart';

/// Uplink's motion kit (lib/ui/motion, docs/app/motion.md): every verb moves when its state changes, ends within the time
/// a page is given to settle, ticks for nothing at rest, and stands still where stillness is asked for.
void main() {
  Future<void Function(VoidCallback)> stage(WidgetTester tester, Widget Function() child, {String motion = 'subtle', String theme = 'dark', AppState? state}) async {
    late StateSetter set;
    final app = state ?? AppState();
    app.set('interface_motion', motion);
    await pumpScreen(tester, await loadSheet(tester),
        Center(child: StatefulBuilder(builder: (_, s) {
          set = s;
          return child();
        })), app, theme: theme);
    await settle(tester);
    return (change) => set(change);
  }

  /// Nothing asks for another frame.
  void still() => expect(SchedulerBinding.instance.hasScheduledFrame, isFalse, reason: 'nothing ticks at rest');

  Widget row(int i, int chosen) => TravelMark(
        key: ValueKey('row-$i'),
        on: i == chosen,
        color: const Color(0xff303136),
        radius: 8,
        child: const SizedBox(width: 200, height: 40),
      );

  for (final motion in ['subtle', 'off']) {
    final moves = motion != 'off';

    testWidgets('Travel: the ground goes from one row to the next ($motion)', (tester) async {
      var chosen = 0;
      final set = await stage(tester, () => TravelScope(child: Column(mainAxisSize: MainAxisSize.min, children: [for (var i = 0; i < 4; i++) row(i, chosen)])), motion: motion);
      still();
      set(() => chosen = 3);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(SchedulerBinding.instance.hasScheduledFrame, moves);
      // Chosen again on its way: it turns round from where it is.
      set(() => chosen = 1);
      await tester.pump();
      await settle(tester);
      still();
      expect(tester.takeException(), isNull);
    });

    testWidgets('Travel: the chosen row moves whole into another list, and the one it left goes ($motion)', (tester) async {
      final kept = GlobalKey();
      var short = false, chosen = 0;
      final set = await stage(
        tester,
        () => TravelScope(
          key: ValueKey(short),
          child: Column(mainAxisSize: MainAxisSize.min, children: [KeyedSubtree(key: kept, child: row(0, chosen)), for (var i = 1; i < (short ? 2 : 4); i++) row(i, chosen)]),
        ),
        motion: motion,
      );
      set(() => short = true);
      await tester.pump();
      expect(tester.takeException(), isNull);
      await settle(tester);
      // The new list's own mark goes on from there.
      set(() => chosen = 1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(SchedulerBinding.instance.hasScheduledFrame, moves);
      await settle(tester);
      still();
      expect(tester.takeException(), isNull);
    });

    testWidgets('Unfold: opens room, holds what it showed while it leaves, then is gone ($motion)', (tester) async {
      Widget? bar;
      const box = SizedBox(key: ValueKey('bar'), width: 200, height: 60);
      final set = await stage(tester, () => Column(mainAxisSize: MainAxisSize.min, children: [Unfold(key: const ValueKey('unfold'), child: bar)]), motion: motion);
      double high() => tester.getSize(find.byKey(const ValueKey('unfold'))).height;
      expect(high(), 0);
      set(() => bar = box);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(high(), moves ? inExclusiveRange(0, 60) : 60);
      await settle(tester);
      expect(high(), 60);
      still();
      set(() => bar = null);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(find.byKey(const ValueKey('bar')), moves ? findsOneWidget : findsNothing);
      await settle(tester);
      expect(find.byKey(const ValueKey('bar')), findsNothing);
      expect(high(), 0);
      still();
    });

    testWidgets('Settle: rows are in their new places at once, and only their paint is on its way ($motion)', (tester) async {
      var order = [0, 1, 2, 3];
      final set = await stage(tester, () => GlideScope(
            order: order,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final i in order) GlideRow(key: ValueKey('glide-$i'), id: i, child: SizedBox(width: 200, height: 40, child: Text('$i', textDirection: TextDirection.ltr))),
            ]),
          ), motion: motion);
      final top = tester.getTopLeft(find.byKey(const ValueKey('glide-0'))).dy;
      set(() => order = [3, 0, 1, 2]);
      await tester.pump();
      expect(tester.getTopLeft(find.byKey(const ValueKey('glide-3'))).dy, top);
      await tester.pump(const Duration(milliseconds: 40));
      expect(SchedulerBinding.instance.hasScheduledFrame, moves);
      await settle(tester);
      still();
    });

    testWidgets('Trace: busy runs until it is done, done closes and lets go ($motion)', (tester) async {
      var state = Trace.none;
      final set = await stage(tester, () => TraceBorder(state: state, color: const Color(0xffffffff), child: const SizedBox(width: 120, height: 40)), motion: motion);
      still();
      set(() => state = Trace.busy);
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      expect(SchedulerBinding.instance.hasScheduledFrame, moves);
      set(() => state = Trace.done);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump(const Duration(milliseconds: 100));
      still();
      set(() => state = Trace.none);
      await settle(tester);
      still();
    });

    testWidgets('Roll: a figure turns and is read whole ($motion)', (tester) async {
      var n = 9;
      final set = await stage(tester, () => RollText('$n', style: const TextStyle(fontSize: 20)), motion: motion);
      set(() => n = 12);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(SchedulerBinding.instance.hasScheduledFrame, moves);
      await settle(tester);
      expect(find.text('12'), findsOneWidget);
      still();
    });

    testWidgets('Roll: a sum in parts turns only the figures that change ($motion)', (tester) async {
      num held = 9.5;
      const strong = TextStyle(fontSize: 20, color: Color(0xffffffff)), quiet = TextStyle(fontSize: 20, color: Color(0x99ffffff));
      List<(String, TextStyle)> parts(num v) {
        final said = v.toStringAsFixed(2), dot = said.indexOf('.');
        return [(said.substring(0, dot), strong), (said.substring(dot), quiet), (' MON', const TextStyle(fontSize: 11))];
      }

      final reel = find.byWidgetPredicate((w) => w is CustomPaint && w.foregroundPainter != null && w.child is Opacity);
      final set = await stage(tester, () => RollFigure(parts: parts(held), value: held), motion: motion);
      expect(reel, findsNothing);
      // More, by a figure longer; less; and less again before that one has landed.
      for (final next in [10.5, 7.25]) {
        set(() => held = next);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 90));
        expect(reel, moves ? findsOneWidget : findsNothing);
        expect(find.text('${next.toStringAsFixed(2)} MON', findRichText: true), findsOneWidget, reason: 'read whole from the first frame');
        set(() {});
        await tester.pump(const Duration(milliseconds: 20));
      }
      await settle(tester);
      expect(reel, findsNothing, reason: 'at rest it is its words and nothing more');
      still();
    });

    testWidgets('Trace: ticks are drawn as a message gets on, and never undrawn ($motion)', (tester) async {
      var state = 'sending';
      final set = await stage(tester, () => MessageTicks(state: state, size: 16, stroke: 1.5, ink: const Color(0xffa9b0b8), read: const Color(0xff86edc5)), motion: motion);
      for (final (next, draws) in [('sent', true), ('delivered', true), ('read', true), ('sent', false), ('read', true)]) {
        set(() => state = next);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(SchedulerBinding.instance.hasScheduledFrame, moves && draws, reason: next);
        set(() {});
        await tester.pump(const Duration(milliseconds: 30));
        await settle(tester);
        still();
      }
    });

    testWidgets('Light: another look washes over the page from where it was pressed ($motion)', (tester) async {
      var theme = 'dark';
      final sheet = await loadSheet(tester);
      final set = await stage(tester, () => GlacierTheme(
            sheet: sheet,
            attrs: {'theme': theme, 'platform': 'mobile'},
            // Not const: it is built again with the app round it, as it is there.
            // ignore: prefer_const_constructors
            child: ThemeWash(child: const ColoredBox(color: Color(0xff101214), child: SizedBox(width: 200, height: 120))),
          ), motion: motion);
      // Two looks close together are somebody dragging a colour about, and are shown as they go: wait that out.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 750)));
      await tester.tapAt(tester.getCenter(find.byType(ThemeWash)));
      set(() => theme = 'light');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(SchedulerBinding.instance.hasScheduledFrame, moves);
      set(() {});
      await tester.pump(const Duration(milliseconds: 80));
      expect(tester.takeException(), isNull);
      await settle(tester);
      still();
    });

    testWidgets('Light, a page and a drawn tick end by themselves ($motion)', (tester) async {
      var place = 0, value = 0;
      final set = await stage(tester, () => Passage(
            place: place,
            at: place,
            child: LightPass(
              value: value,
              child: SizedBox(width: 200, height: 60, child: Row(textDirection: TextDirection.ltr, children: [Text('page $place', textDirection: TextDirection.ltr), const DrawnTick(size: 16, color: Color(0xffffffff)), const DrawnSeal(size: 24, color: Color(0xffffffff))])),
            ),
          ), motion: motion);
      await tester.pump(const Duration(seconds: 1));
      still();
      set(() {
        place = 1;
        value = 1;
      });
      await tester.pump();
      expect(find.text('page 1'), findsOneWidget);
      expect(find.text('page 0'), findsNothing, reason: 'what leaves is a picture, never a second page');
      await tester.pump(const Duration(milliseconds: 60));
      expect(SchedulerBinding.instance.hasScheduledFrame, moves);
      await settle(tester);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 100));
      still();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Travel: the chosen row taken out of its list, alone or with another chosen, leaves nothing behind', (tester) async {
    var rows = [0, 1, 2, 3], chosen = 3;
    final set = await stage(tester, () => TravelScope(child: ListView(shrinkWrap: true, children: [for (final i in rows) Padding(key: ValueKey('p$i'), padding: const EdgeInsets.all(2), child: row(i, chosen))])));
    set(() => rows = [0, 1, 2]);
    await tester.pump();
    expect(tester.takeException(), isNull);
    await settle(tester);
    still();
    set(() {
      rows = [0, 1, 2, 3];
      chosen = 2;
    });
    await settle(tester);
    // Deleted, and the one before it opened in the same frame: the ground sets out from where it was.
    set(() {
      rows = [0, 1, 3];
      chosen = 0;
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(SchedulerBinding.instance.hasScheduledFrame, isTrue);
    // And gone altogether on its way.
    set(() => rows = [1, 3]);
    await tester.pump();
    expect(tester.takeException(), isNull);
    await settle(tester);
    still();
  });

  testWidgets('Unfold: at rest it is its child, and on its way nothing is built again', (tester) async {
    var there = true;
    var built = 0;
    final set = await stage(tester, () => SizedBox(
          width: 300,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Unfold(key: const ValueKey('unfold'), child: there ? Builder(key: const ValueKey('in'), builder: (_) {
              built++;
              return const SizedBox(height: 60);
            }) : null),
          ]),
        ));
    expect(tester.getSize(find.byKey(const ValueKey('in'))), const Size(300, 60), reason: 'as wide as its column makes it');
    expect(tester.layers.whereType<OpacityLayer>(), isEmpty);
    set(() => there = false);
    await tester.pump();
    final before = built;
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(built, before);
    expect(tester.layers.whereType<OpacityLayer>(), isNotEmpty);
    expect(tester.getSize(find.byKey(const ValueKey('unfold'))).height, inExclusiveRange(0, 60));
    // Pressed on its way out, it is not there.
    expect(find.byKey(const ValueKey('in')).hitTestable(), findsNothing);
    await settle(tester);
    expect(tester.getSize(find.byKey(const ValueKey('unfold'))).height, 0);
  });

  testWidgets('Travel: a mark carried to another list is that list\'s from then on', (tester) async {
    final key = GlobalKey();
    var right = false;
    Widget mark() => TravelMark(key: key, on: true, color: const Color(0xff303136), child: const SizedBox(width: 80, height: 40));
    final set = await stage(tester, () => Row(mainAxisSize: MainAxisSize.min, children: [
          TravelScope(child: SizedBox(width: 90, height: 50, child: right ? null : mark())),
          TravelScope(child: SizedBox(width: 90, height: 50, child: right ? mark() : null)),
        ]));
    set(() => right = true);
    await tester.pump();
    expect(tester.takeException(), isNull);
    await settle(tester);
    still();
  });

  testWidgets('Trace: an edge half drawn is drawn again as more of it is there', (tester) async {
    var drawn = .3;
    final set = await stage(tester, () => CustomPaint(
          key: const ValueKey('edge'),
          size: const Size(200, 100),
          painter: EdgeDrawn(drawn, line: const Color(0xffffffff), ground: const Color(0xff101214), radius: 12),
        ));
    final edge = tester.renderObject(find.byKey(const ValueKey('edge')));
    set(() {});
    await tester.pump();
    set(() => drawn = .8);
    await tester.pump(Duration.zero, EnginePhase.layout);
    expect(edge.debugNeedsPaint, isTrue);
    await tester.pump();
    still();
  });

  testWidgets('Fold: measured as its child, at rest and with only part of its room', (tester) async {
    final here = AnimationController(vsync: tester, value: 1), other = AnimationController(vsync: tester, value: 1);
    addTearDown(here.dispose);
    addTearDown(other.dispose);
    var clock = here;
    var whole = true, going = false, room = true;
    const words = Text('Hello', style: TextStyle(fontSize: 20));
    final set = await stage(tester, () => Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          const Text('Hello', key: ValueKey('plain'), style: TextStyle(fontSize: 20)),
          Fold(key: const ValueKey('fold'), clock: clock, going: going, room: room, child: whole ? words : null),
        ]));
    final fold = tester.renderObject<RenderFold>(find.byKey(const ValueKey('fold')));
    final plain = tester.renderObject<RenderBox>(find.byKey(const ValueKey('plain')));
    const loose = BoxConstraints();
    void same(double part) {
      expect(fold.size.height, moreOrLessEquals(plain.size.height * part, epsilon: .01));
      expect(fold.getDryLayout(loose).height, moreOrLessEquals(plain.size.height * part, epsilon: .01));
      expect(fold.getMinIntrinsicWidth(double.infinity), plain.getMinIntrinsicWidth(double.infinity));
      expect(fold.getMaxIntrinsicWidth(double.infinity), plain.getMaxIntrinsicWidth(double.infinity));
      expect(fold.getMinIntrinsicHeight(200), moreOrLessEquals(plain.getMinIntrinsicHeight(200) * part, epsilon: .01));
      expect(fold.getMaxIntrinsicHeight(200), moreOrLessEquals(plain.getMaxIntrinsicHeight(200) * part, epsilon: .01));
    }

    bool pressed() => fold.hitTest(BoxHitTestResult(), position: Offset(fold.size.width / 2, fold.size.height / 2));
    same(1);
    expect(pressed(), isTrue);
    expect(fold.getDryBaseline(loose, TextBaseline.alphabetic), plain.getDryBaseline(loose, TextBaseline.alphabetic));
    expect(tester.getTopLeft(find.byKey(const ValueKey('fold'))).dy, tester.getTopLeft(find.byKey(const ValueKey('plain'))).dy, reason: 'on the same line of writing');
    // It goes by the clock it is given now, and lets the old one be.
    set(() => clock = other);
    await tester.pump();
    here.value = .2;
    await tester.pump();
    same(1);
    other.value = .1;
    await tester.pump();
    expect(fold.shown, inExclusiveRange(0, 1));
    same(fold.shown);
    // Told to keep its room, it has all of it wherever its clock stands.
    set(() => room = false);
    await tester.pump();
    same(1);
    set(() => room = true);
    await tester.pump();
    same(fold.shown);
    // On its way out it can no longer be pressed.
    expect(pressed(), isTrue);
    set(() => going = true);
    await tester.pump();
    expect(pressed(), isFalse);
    set(() => whole = false);
    await tester.pump();
    expect(fold.size, Size.zero);
    expect(fold.hitTestChildren(BoxHitTestResult(), position: Offset.zero), isFalse);
    expect(fold.getDryBaseline(loose, TextBaseline.alphabetic), isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Fold: one that only moves is whole all the way, though its room is still opening', (tester) async {
    final clock = AnimationController(vsync: tester, value: .1);
    addTearDown(clock.dispose);
    var fade = false;
    final set = await stage(tester, () => Fold(key: const ValueKey('fold'), clock: clock, room: true, fade: fade, child: const SizedBox(width: 100, height: 50, child: ColoredBox(color: Color(0xffffffff)))));
    int faded() {
      var n = 0;
      void look(Layer? at) {
        for (var layer = at; layer != null; layer = layer.nextSibling) {
          if (layer is OpacityLayer && layer.alpha! < 255) n++;
          if (layer is ContainerLayer) look(layer.firstChild);
        }
      }

      look(tester.binding.renderViews.single.debugLayer);
      return n;
    }

    final fold = tester.renderObject<RenderFold>(find.byKey(const ValueKey('fold')));
    expect(fold.size.height, inExclusiveRange(0, 50));
    expect(find.byKey(const ValueKey('fold')), paints..clipRect(rect: Offset.zero & fold.size)..rect());
    expect(faded(), 0);
    set(() => fade = true);
    await tester.pump();
    expect(faded(), 1);
  });

  testWidgets('stillness asked for halfway is given at once', (tester) async {
    final app = AppState();
    Widget? bar;
    final set = await stage(tester, () => ListenableBuilder(listenable: app, builder: (_, _) => Unfold(key: const ValueKey('unfold'), child: bar)), state: app);
    set(() => bar = const SizedBox(width: 100, height: 50));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    app.set('interface_motion', 'off');
    await tester.pump();
    await tester.pump();
    expect(tester.getSize(find.byKey(const ValueKey('unfold'))).height, 50);
    still();
  });
}
