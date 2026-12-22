import 'package:flutter/rendering.dart' show OpacityLayer;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/motion/motion.dart';

import 'support/list_harness.dart';

/// Uplink's motion kit (lib/ui/motion, docs/motion.md): every verb moves when its state changes, ends within the time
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
