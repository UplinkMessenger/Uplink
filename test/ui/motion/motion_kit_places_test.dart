import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/ui/account/account_screens.dart' show RecoveryWordsGrid;
import 'package:ghost_messaging/ui/common/common.dart' show NewMessagesDivider;
import 'package:ghost_messaging/ui/motion/motion.dart';

import '../../support/list_harness.dart';

/// The third part of Uplink's motion kit (lib/ui/motion, docs/app/motion.md): icons that change, pictures that come in, a
/// share and a count drawn, and the few places that move in a way of their own.
void main() {
  const white = Color(0xFFFFFFFF), black = Color(0xFF000000), red = Color(0xFFFF0000);

  Future<void Function(VoidCallback)> stage(WidgetTester tester, Widget Function() child, {String motion = 'subtle', TextDirection reads = TextDirection.ltr}) async {
    late StateSetter set;
    await pumpScreen(tester, await loadSheet(tester),
        Directionality(textDirection: reads, child: Center(child: StatefulBuilder(builder: (_, s) {
          set = s;
          return child();
        }))), AppState()..set('interface_motion', motion));
    await settle(tester);
    return (change) => set(change);
  }

  void still() => expect(SchedulerBinding.instance.hasScheduledFrame, isFalse, reason: 'nothing ticks at rest');
  Finder key(String k) => find.byKey(ValueKey(k));
  Future<void> start(WidgetTester tester, [int ms = 60]) async {
    await tester.pump();
    await tester.pump(Duration(milliseconds: ms));
  }

  /// How much light there is in each part of [of], from nothing to all of it: [across] by [down].
  Future<List<List<double>>> light(WidgetTester tester, String of, int across, int down) async {
    final box = tester.renderObject<RenderRepaintBoundary>(key(of));
    final (bytes, wide, high) = (await tester.runAsync(() async {
      final image = await box.toImage();
      final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      final got = (data.buffer.asUint8List(), image.width, image.height);
      image.dispose();
      return got;
    }))!;
    return [
      for (var y = 0; y < down; y++)
        [
          for (var x = 0; x < across; x++)
            () {
              var sum = 0.0, n = 0;
              for (var py = high * y ~/ down; py < high * (y + 1) ~/ down; py++) {
                for (var px = wide * x ~/ across; px < wide * (x + 1) ~/ across; px++) {
                  sum += bytes[(py * wide + px) * 4 + 3] / 255;
                  n++;
                }
              }
              return n == 0 ? 0.0 : sum / n;
            }(),
        ],
    ];
  }

  Widget shot(String id, Widget child) => RepaintBoundary(key: ValueKey(id), child: child);
  double sum(List<List<double>> of) => of.expand((r) => r).fold(0, (a, b) => a + b);

  testWidgets('a custom stroked icon can start by removing its strike', (tester) async {
    const sound = LucideIcon('sound', ['M4 10 L12 4 L12 20 L4 14 Z'], []);
    const muted = LucideIcon('sound-off', ['M4 10 L12 4 L12 20 L4 14 Z', 'M2 2 L22 22'], []);
    var icon = muted;
    final set = await stage(tester, () => IconChange(icon, size: 24, color: white));
    set(() => icon = sound);
    await start(tester);
    expect(find.byType(AppIcon), findsNothing);
    await settle(tester);
    expect(tester.widget<AppIcon>(find.byType(AppIcon)).icon, sound);
    still();
  });

  for (final motion in ['subtle', 'off']) {
    final moves = motion != 'off';

    testWidgets('IconChange: one icon turns into the other, and back from where it had got to ($motion)', (tester) async {
      var icon = Lucide.mic;
      final set = await stage(tester, () => IconChange(icon, size: 24, color: white), motion: motion);
      expect(find.byType(AppIcon), findsOneWidget, reason: 'at rest it is the icon');
      set(() => icon = LucideMore.micOff);
      await start(tester);
      expect(find.byType(AppIcon), moves ? findsNothing : findsOneWidget);
      set(() => icon = Lucide.mic);
      await start(tester, 40);
      set(() => icon = Lucide.square);
      await start(tester, 40);
      await settle(tester);
      expect(tester.widget<AppIcon>(find.byType(AppIcon)).icon, Lucide.square);
      still();
      expect(tester.takeException(), isNull);
    });

    testWidgets('IconChange: it comes in as another and changes ($motion)', (tester) async {
      var there = false;
      final set = await stage(tester, () => there ? const IconChange(Lucide.checkCheck, from: Lucide.check, size: 24, color: white) : const SizedBox.square(dimension: 24), motion: motion);
      set(() => there = true);
      await start(tester);
      expect(find.byType(AppIcon), moves ? findsNothing : findsOneWidget);
      await settle(tester);
      expect(tester.widget<AppIcon>(find.byType(AppIcon)).icon, Lucide.checkCheck);
      still();
    });

    testWidgets('PictureIn: one that was waited for comes in; one that was there is simply there ($motion)', (tester) async {
      var here = false;
      const box = SizedBox.square(dimension: 40);
      Widget picture({required bool sync}) => PictureIn(here: here, sync: sync, under: black, radius: 8, waiting: const SizedBox(key: ValueKey('waiting'), width: 40, height: 40), child: const ColoredBox(color: white, child: box));
      final set = await stage(tester, () => Column(mainAxisSize: MainAxisSize.min, children: [shot('late', picture(sync: false)), shot('kept', picture(sync: true))]), motion: motion);
      expect(key('waiting'), findsNWidgets(2));
      set(() => here = true);
      await start(tester);
      expect(key('waiting'), findsNothing);
      expect(tester.binding.transientCallbackCount > 0, moves);
      await settle(tester);
      expect(sum(await light(tester, 'late', 1, 1)), 1);
      still();
    });

    testWidgets('ShareRing and CountBars go on from where they stood ($motion)', (tester) async {
      var on = 1;
      final set = await stage(tester, () => Column(mainAxisSize: MainAxisSize.min, children: [
        shot('ring', ShareRing(share: on / 4, size: 60, color: white, width: 4, child: const SizedBox())),
        shot('bars', SizedBox(width: 203, child: CountBars(count: on, of: 4, color: white, ground: const Color(0x00000000)))),
      ]), motion: motion);
      still();
      final first = (sum(await light(tester, 'ring', 1, 1)), (await light(tester, 'bars', 4, 1)).first);
      expect(first.$2[0], greaterThan(.7), reason: 'what it says at first is simply there');
      expect(first.$2[1], lessThan(.1));
      set(() => on = 2);
      await start(tester, 80);
      final half = (await light(tester, 'bars', 4, 1)).first;
      expect(half[1], moves ? inExclusiveRange(.05, .95) : greaterThan(.7));
      await settle(tester);
      expect((await light(tester, 'bars', 4, 1)).first[1], greaterThan(.7));
      expect(sum(await light(tester, 'ring', 1, 1)), greaterThan(first.$1));
      set(() => on = 0);
      await settle(tester);
      await settle(tester);
      expect((await light(tester, 'bars', 4, 1)).first[0], lessThan(.1));
      still();
    });

    testWidgets('Seat: a screen opens out of the tile it is shared from ($motion)', (tester) async {
      var shared = false;
      final set = await stage(tester, () => shot('table', SizedBox(
        width: 400,
        height: 300,
        child: SeatScope(plan: shared, child: Stack(children: [
          const Positioned(left: 0, top: 240, width: 60, height: 60, child: Seat(id: 'maya', child: ColoredBox(key: ValueKey('maya'), color: red))),
          if (shared) const Positioned(left: 0, top: 0, width: 400, height: 220, child: Seat(id: 'screen', outOf: 'maya', child: ColoredBox(key: ValueKey('screen'), color: white))),
        ])),
      )), motion: motion);
      set(() => shared = true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      // It stands in its place at once; only its picture is on its way, from below, where the tile is.
      expect(tester.getSize(key('screen')), const Size(400, 220));
      Future<double> far() async => (await light(tester, 'table', 4, 3))[0][3];
      expect(await far(), moves ? lessThan(.5) : greaterThan(.9));
      await settle(tester);
      expect(await far(), greaterThan(.9));
      still();
      expect(tester.takeException(), isNull);
    });

    testWidgets('Settle: in a sort every row goes the whole way ($motion)', (tester) async {
      var rows = [for (var i = 0; i < 6; i++) 'r$i'];
      final set = await stage(tester, () => shot('rows', SizedBox(width: 200, child: GlideScope(whole: true, order: rows, child: Column(mainAxisSize: MainAxisSize.min, children: [
        for (final r in rows) GlideRow(key: ValueKey('at-$r'), id: r, child: SizedBox(height: 30, width: 200, child: r == 'r5' ? const ColoredBox(color: white) : null)),
      ])))), motion: motion);
      Future<List<double>> where() async => [for (final row in await light(tester, 'rows', 1, 6)) row.single];
      expect((await where()).last, greaterThan(.9));
      set(() => rows = rows.reversed.toList());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      final way = await where();
      expect(way.first, moves ? lessThan(.1) : greaterThan(.9), reason: 'five rows up');
      expect(sum([way]), closeTo(1, .1), reason: 'all of it seen on the way');
      await settle(tester);
      expect((await where()).first, greaterThan(.9));
      still();
    });

    testWidgets('Recovery words come in, in their order; one written later comes in alone ($motion)', (tester) async {
      var words = [for (var i = 1; i <= 12; i++) i < 12 ? 'word$i' : ''];
      final set = await stage(tester, () => SizedBox(width: 600, child: RecoveryWordsGrid(words: words)), motion: motion);
      still();
      expect(find.text('word11'), findsOneWidget);
      expect(find.text('12'), findsOneWidget, reason: 'an empty place is still numbered');
      set(() => words = [...words.take(11), 'word12']);
      await start(tester, 40);
      expect(find.text('word12'), findsOneWidget);
      expect(tester.binding.transientCallbackCount > 0, moves);
      await settle(tester);
      still();
      set(() => words = List.filled(12, ''));
      await settle(tester);
      expect(find.text('word1'), findsNothing);
      still();
    });

    testWidgets('The New line is drawn once for a place, and is there after ($motion)', (tester) async {
      NewMessagesDivider.forget();
      var shown = false;
      String? mark = 'chat-1:7';
      final set = await stage(tester, () => shown ? SizedBox(width: 300, child: NewMessagesDivider(mark: mark)) : const SizedBox(), motion: motion);
      set(() => shown = true);
      await start(tester);
      expect(find.bySemanticsLabel('New messages'), findsOneWidget);
      expect(tester.binding.transientCallbackCount > 0, moves);
      await settle(tester);
      still();
      for (final again in ['chat-1:7', null]) {
        set(() => shown = false);
        await settle(tester);
        set(() {
          shown = true;
          mark = again;
        });
        await tester.pump();
        expect(tester.binding.transientCallbackCount, 0, reason: 'seen before, or no place at all');
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final reads in TextDirection.values) {
    testWidgets('Travel: what leaves closes up toward what took it, and bars fill the way one reads (${reads.name})', (tester) async {
      var page = 'a';
      final set = await stage(tester, () => Column(mainAxisSize: MainAxisSize.min, children: [
        shot('page', SizedBox(width: 200, height: 40, child: Passage(place: page, dissolve: true, reach: 0, toward: page == 'a' ? 0 : 1, child: page == 'a' ? const ColoredBox(color: white, child: SizedBox.expand()) : const SizedBox.expand()))),
        shot('bars', SizedBox(width: 203, child: CountBars(count: page == 'a' ? 1 : 2, of: 4, color: white, ground: const Color(0x00000000)))),
      ]), reads: reads);
      final flip = reads == TextDirection.rtl;
      List<double> way(List<double> l) => flip ? l.reversed.toList() : l;
      expect(way((await light(tester, 'bars', 4, 1)).first)[0], greaterThan(.7));
      set(() => page = 'b');
      await start(tester, 80);
      final left = way((await light(tester, 'page', 4, 1)).first);
      expect(left[3], greaterThan(left[0]), reason: 'the last of it is at its end, by Send');
      await settle(tester);
      expect(sum(await light(tester, 'page', 1, 1)), 0);
      still();
    });
  }

  testWidgets('IconChange: icons of a button drawn again as another button are simply swapped', (tester) async {
    var icon = Lucide.mic;
    final set = await stage(tester, () => IconChange(icon, size: 24, color: white, any: false));
    set(() => icon = Lucide.square);
    await tester.pump();
    expect(find.byType(AppIcon), findsOneWidget);
    set(() => icon = Lucide.mic);
    await tester.pump();
    set(() => icon = LucideMore.micOff);
    await start(tester);
    expect(find.byType(AppIcon), findsNothing, reason: 'on and off are one button');
    await settle(tester);
    still();
  });
}
