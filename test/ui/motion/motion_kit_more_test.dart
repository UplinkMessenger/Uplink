import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/kit/settings_kit.dart';
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/inbox/discord_cloner_screen.dart' show DiscordClonerRow;
import 'package:ghost_messaging/ui/motion/motion.dart';

import '../../support/list_harness.dart';

/// The second half of Uplink's motion kit (lib/ui/motion, docs/app/motion.md): columns whose rows come and go, seats at a
/// call's table, a Copy that answers, a tick that is drawn.
void main() {
  Future<void Function(VoidCallback)> stage(WidgetTester tester, Widget Function() child, {String motion = 'subtle'}) async {
    late StateSetter set;
    await pumpScreen(tester, await loadSheet(tester),
        Center(child: StatefulBuilder(builder: (_, s) {
          set = s;
          return child();
        })), AppState()..set('interface_motion', motion));
    await settle(tester);
    return (change) => set(change);
  }

  void still() => expect(SchedulerBinding.instance.hasScheduledFrame, isFalse, reason: 'nothing ticks at rest');
  Finder key(String k) => find.byKey(ValueKey(k));
  Future<void> start(WidgetTester tester, [int ms = 60]) async {
    await tester.pump();
    await tester.pump(Duration(milliseconds: ms));
  }

  Widget bar(String id, {double high = 40}) => SizedBox(key: ValueKey(id), width: 200, height: high);

  testWidgets('a row that copies turns to a tick; one whose two sheets stand for something else does not', (tester) async {
    await stage(tester, () => Column(mainAxisSize: MainAxisSize.min, children: [
      SettingRow(icon: const AppIcon(Lucide.copy, size: 18), label: 'Copy the link', onPress: () {}),
      const DiscordClonerRow(),
      SettingRow(icon: const AppIcon(Lucide.copy, size: 18), copies: false, label: 'Clone it', onPress: () {}),
    ]));
    expect(find.byType(CopyMark), findsOneWidget);
    await tester.tap(find.text('Clone it'));
    await start(tester);
    expect(find.byType(DrawnTick), findsNothing);
    await tester.tap(find.text('Copy the link'));
    await start(tester);
    expect(find.byType(DrawnTick), findsOneWidget);
    await tester.pump(CopyAnswer.moment);
    await settle(tester);
    expect(find.byType(DrawnTick), findsNothing);
    still();
  });

  for (final motion in ['subtle', 'off']) {
    final moves = motion != 'off';

    testWidgets('Comings: one that comes opens, one that goes closes up ($motion)', (tester) async {
      var rows = ['a', 'b', 'c'];
      final set = await stage(tester, () => Comings(key: const ValueKey('all'), children: [for (final r in rows) bar(r)]), motion: motion);
      double high() => tester.getSize(key('all')).height;
      expect(high(), 120, reason: 'what is there at first is simply there');
      still();
      set(() => rows = ['a', 'x', 'b', 'c']);
      await start(tester);
      expect(high(), moves ? inExclusiveRange(120, 160) : 160);
      await settle(tester);
      expect(high(), 160);
      expect(tester.getTopLeft(key('x')).dy, tester.getTopLeft(key('a')).dy + 40);
      set(() => rows = ['a', 'x', 'c']);
      await start(tester);
      expect(key('b'), moves ? findsOneWidget : findsNothing);
      // Another goes while it is still on its way out, and the first comes back: it turns round, once.
      set(() => rows = ['a', 'c']);
      await start(tester, 40);
      set(() => rows = ['a', 'x', 'b', 'c']);
      await start(tester, 40);
      expect(key('b'), findsOneWidget);
      expect(key('x'), findsOneWidget);
      await settle(tester);
      expect(high(), 160);
      set(() => rows = ['x', 'b', 'c']);
      await settle(tester);
      set(() => rows = ['b', 'c']);
      await settle(tester);
      expect(high(), 80);
      expect(key('a'), findsNothing);
      still();
      expect(tester.takeException(), isNull);
    });

    testWidgets('Comings: one taken away before any of it was seen is gone at once, and its place with it ($motion)', (tester) async {
      var rows = ['a', 'b'];
      final set = await stage(tester, () => Comings(key: const ValueKey('all'), children: [for (final r in rows) bar(r)]), motion: motion);
      // Both within one moment, so its clock has not moved when it is told to go: it says so while the column is being
      // built, which may not be built again just then.
      set(() => rows = ['a', 'x', 'b']);
      await tester.pump();
      set(() => rows = ['a', 'b']);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(key('x'), findsNothing);
      await tester.pump();
      expect(find.byType(Unfold), findsNWidgets(2), reason: 'its place is let go once the build is over');
      expect(tester.getSize(key('all')).height, 80);
      still();
    });

    testWidgets('Seats: people move up to their new places and sizes ($motion)', (tester) async {
      var people = ['a', 'b'];
      Widget table() {
        final wide = people.length < 3 ? 160.0 : 100.0;
        return SizedBox(
          width: 400,
          height: 200,
          child: SeatScope(
            plan: people.join(' '),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (final p in people)
                SizedBox(key: ValueKey('place $p'), width: wide, height: wide, child: Seat(id: p, child: ColoredBox(key: ValueKey(p), color: const Color(0xff303136), child: const SizedBox.expand()))),
            ]),
          ),
        );
      }

      final set = await stage(tester, table, motion: motion);
      expect(tester.getSize(key('a')), const Size(160, 160));
      still();
      set(() => people = ['a', 'b', 'c']);
      await start(tester);
      expect(tester.getSize(key('a')).width, moves ? inExclusiveRange(100, 160) : 100, reason: 'laid out at the size it has on the way');
      expect(tester.getSize(key('place a')), const Size(100, 100), reason: 'the table itself is laid out once');
      // Someone leaves before they have all sat down.
      set(() => people = ['c', 'a']);
      await start(tester);
      await settle(tester);
      expect(tester.getSize(key('a')), const Size(160, 160));
      still();
      // Everyone changes: nobody was here before, and they are simply seated.
      set(() => people = ['y', 'z']);
      await settle(tester);
      expect(tester.getSize(key('z')), const Size(160, 160));
      still();
      expect(tester.takeException(), isNull);
    });

    testWidgets('A Copy answers with a tick, and is a Copy again after ($motion)', (tester) async {
      var copied = 0;
      await stage(tester, () => IconTap(icon: Lucide.copy, label: 'Copy', onPressed: () => copied++), motion: motion);
      expect(find.byType(DrawnTick), findsNothing);
      await tester.tap(find.byType(IconTap).first);
      await start(tester);
      expect(copied, 1);
      expect(find.byType(DrawnTick), moves ? findsOneWidget : findsNothing);
      await settle(tester);
      // Pressed again while it still says so: it says so for as long again.
      await tester.tap(find.byType(IconTap).first);
      await tester.pump(CopyAnswer.moment);
      await settle(tester);
      expect(copied, 2);
      expect(find.byType(DrawnTick), findsNothing);
      still();
    });

    testWidgets('A tick is drawn on what is picked, and is the look\'s own at rest ($motion)', (tester) async {
      var on = false;
      Widget mark(double? corner) => PickMark(
            on: on, side: 24, ground: const Color(0xffffffff), edge: const Color(0xff808080), line: 2, corner: corner,
            tick: PickTick(on: on, size: 14, color: const Color(0xff000000), child: const SizedBox(key: ValueKey('own'), width: 14, height: 14)),
          );
      final set = await stage(tester, () => Row(mainAxisSize: MainAxisSize.min, children: [mark(null), mark(4)]), motion: motion);
      expect(key('own'), findsNothing);
      set(() => on = true);
      await start(tester);
      expect(key('own'), moves ? findsNothing : findsNWidgets(2));
      await settle(tester);
      expect(key('own'), findsNWidgets(2));
      set(() => on = false);
      await start(tester);
      await settle(tester);
      expect(key('own'), findsNothing);
      still();
    });

    testWidgets('Toned: the ink comes to its new colour ($motion)', (tester) async {
      const a = Color(0xff000000), b = Color(0xffffffff);
      var ink = a;
      Color? drawn;
      final set = await stage(tester, () => Toned(ink, builder: (_, c) {
        drawn = c;
        return const SizedBox(width: 10, height: 10);
      }), motion: motion);
      expect(drawn, a);
      set(() => ink = b);
      await start(tester);
      expect(drawn, moves ? isNot(b) : b);
      await settle(tester);
      expect(drawn, b);
      still();
    });
  }

  testWidgets('Comings: another list is not something that came', (tester) async {
    var rows = [for (var i = 0; i < 3; i++) 'a$i'];
    Object? group;
    final set = await stage(tester, () => Comings(key: const ValueKey('all'), group: group, children: [for (final r in rows) bar(r, high: 10)]));
    double high() => tester.getSize(key('all')).height;
    // Nothing in common; far more at once than anyone could follow; and another group, said outright.
    for (final (next, g) in [([for (var i = 0; i < 5; i++) 'b$i'], null), ([for (var i = 0; i < 20; i++) 'b$i'], null), (['b0', 'c'], 'other')]) {
      set(() {
        rows = next;
        group = g;
      });
      await start(tester);
      expect(high(), next.length * 10.0);
      still();
    }
  });

  testWidgets('Comings: a row of another kind takes the place of one that went, where it stood', (tester) async {
    var rows = ['one', 'two'];
    final set = await stage(tester, () => Comings(key: const ValueKey('all'), axis: Axis.horizontal, cross: CrossAxisAlignment.start,
        same: (a, b) => (a as Text).data == (b as Text).data, children: [for (final r in rows) Text(r)]));
    set(() => rows = ['one', 'changed', 'more']);
    await start(tester);
    // The second says something else and is still the second; only the third opens.
    expect(find.byType(Unfold), findsNWidgets(3));
    expect(find.text('two'), findsNothing);
    expect(find.text('changed'), findsOneWidget);
    await settle(tester);
    still();
  });

  testWidgets('Seats: past the most it lays out on the way they only move, and a wider window is not a new plan', (tester) async {
    var side = 40.0, plan = 0, shut = false;
    final set = await stage(tester, () => shut ? const SizedBox() : SizedBox(width: 400, height: 100, child: SeatScope(plan: plan, most: 1, child: Row(children: [
      for (final id in ['a', 'b']) SizedBox(width: side, height: side, child: Seat(id: '$id$plan'.substring(0, 1), child: SizedBox.expand(key: ValueKey(id)))),
      const Seat(id: 'loose', child: SizedBox(key: ValueKey('loose'), width: 20, height: 20)),
    ]))));
    set(() => side = 60);
    await tester.pump();
    still();
    set(() {
      side = 80;
      plan = 1;
    });
    await start(tester);
    expect(tester.getSize(key('b')), const Size(80, 80));
    expect(SchedulerBinding.instance.hasScheduledFrame, isTrue);
    set(() => shut = true);
    await settle(tester);
    // Outside a table a seat is only what is in it.
    await stage(tester, () => const Seat(id: 'x', child: SizedBox(key: ValueKey('x'), width: 30, height: 30)));
    expect(tester.getSize(key('x')), const Size(30, 30));
    expect(tester.takeException(), isNull);
  });
}
