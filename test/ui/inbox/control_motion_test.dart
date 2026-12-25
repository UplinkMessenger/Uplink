// The highlight that slides between tabs (lib/ui/inbox/inbox_selector.dart) and the short effects of controls
// (lib/ui/look/interaction_motion.dart), still under reduced motion. test/ui/inbox/inbox_keyboard_controls_test.dart borrows from it.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/plugins/ui.dart';
import 'package:ghost_messaging/ui/inbox/inbox_selector.dart';
import 'package:ghost_messaging/ui/look/interaction_motion.dart';
import 'package:ghost_messaging/ui/motion/motion.dart' show Pose, Posed, RenderPosed;
import 'package:glacier/glacier.dart';

import '../../support/hover.dart';
import '../../support/list_harness.dart';

Widget selector(ValueNotifier<String?> current, {double width = 310}) => Center(
  child: SizedBox(
    width: width,
    child: ValueListenableBuilder<String?>(
      valueListenable: current,
      builder: (_, chosen, _) => SplitInboxSelector(
        tabs: SectionTabs(
          chosen: chosen,
          onPick: (id) => current.value = id,
          sections: const [],
          counts: const {},
          unread: const {},
          extra: const [
            (id: 'codes', label: 'Codes', icon: Lucide.lock, count: 0),
            (id: 'one', label: 'One', icon: Lucide.hash, count: 2),
            (id: 'two', label: 'Two', icon: Lucide.hash, count: 0),
            (id: 'three', label: 'Three', icon: Lucide.hash, count: 0),
          ],
          marks: const {
            'one': SizedBox.square(key: ValueKey('one-glyph'), dimension: 16),
            'two': SizedBox.square(dimension: 16),
            'three': SizedBox.square(dimension: 16),
          },
        ),
      ),
    ),
  ),
);

Finder tab(String name) => find.byKey(ValueKey('selector-split-$name'));
final thumb = find.byKey(const ValueKey('inbox-selection'));

void main() {
  for (final direction in TextDirection.values) {
    testWidgets('one highlight crosses the group gap and reverses without moving icons in $direction', (tester) async {
      final current = ValueNotifier<String?>('codes');
      addTearDown(current.dispose);
      await pumpScreen(tester, await loadSheet(tester), selector(current), AppState(), direction: direction);
      final start = tester.getCenter(tab('Codes'));
      final finish = tester.getCenter(tab('One'));
      final glyph = find.byKey(const ValueKey('one-glyph'));
      final original = tester.getRect(glyph);
      final held = tester.element(glyph).tokens.colorOf('var(--app-row-hover, #252528)');
      expect(fills(tab('One')), isNot(contains(held)));
      expect(await heldFills(tester, tab('One')), contains(held));
      expect(current.value, 'codes', reason: 'let go of without a press');
      expect(tester.getCenter(thumb).dx, closeTo(start.dx, .01));
      await tester.tap(tab('One'));
      await tester.pump();
      expect(current.value, 'one');
      expect(tester.getCenter(thumb).dx, closeTo(start.dx, .01));
      await tester.pump(const Duration(milliseconds: 65));
      final mid = tester.getCenter(thumb);
      expect((mid.dx - start.dx) / (finish.dx - start.dx), inExclusiveRange(0, 1));
      expect(tester.getRect(glyph), original);
      await tester.tap(tab('Codes'));
      await tester.pump();
      expect(tester.getCenter(thumb).dx, closeTo(mid.dx, .01));
      await tester.pumpAndSettle();
      expect(tester.getCenter(thumb).dx, closeTo(start.dx, .01));
      tester.widget<GlacierPressable>(tab('Codes')).focusNode!.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(direction == TextDirection.ltr ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(current.value, 'one');
      expect(tester.getCenter(thumb).dx, closeTo(finish.dx, .01));
      expect(tester.getRect(glyph), original);
      final press = await tester.startGesture(tester.getCenter(tab('Two')));
      await tester.pump(const Duration(milliseconds: 50));
      await press.cancel();
      await tester.pump();
    });
  }

  testWidgets('the thumb tracks a scrolling inbox and snaps when motion is off', (tester) async {
    final current = ValueNotifier<String?>(null);
    addTearDown(current.dispose);
    final state = AppState()..setMotion('off');
    await pumpScreen(tester, await loadSheet(tester), selector(current, width: 117), state);
    await tester.drag(find.byType(SplitInboxSelector), const Offset(-80, 0));
    await tester.pumpAndSettle();
    await tester.tap(tab('Three'));
    await tester.pump();
    expect(current.value, 'three');
    expect(tester.getCenter(thumb).dx, closeTo(tester.getCenter(tab('Three')).dx, .01));
  });

  testWidgets('app controls run the chosen effect on change and settle without a Studio ancestor', (tester) async {
    final chosen = ValueNotifier<bool>(false);
    addTearDown(chosen.dispose);
    const icon = SizedBox.square(dimension: 24);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: ValueListenableBuilder<bool>(
            valueListenable: chosen,
            builder: (context, selected, _) => icon.controlMotion(context, ControlEffect.circle, value: selected, active: selected),
          ),
        ),
      ),
    );
    final posed = tester.renderObject<RenderPosed>(find.descendant(of: find.byType(MotionCue), matching: find.byType(Posed)));
    expect(tester.hasRunningAnimations, isFalse);
    chosen.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(posed.pose, isNot(same(Pose.still)));
    expect(posed.lifted, isTrue);
    await tester.pumpAndSettle();
    expect(posed.pose, same(Pose.still));
    expect(posed.lifted, isFalse);
    chosen.value = false;
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('entry effects respect system reduced motion, including mid-animation', (tester) async {
    Widget page(bool reduced) => MediaQuery(
      data: MediaQueryData(disableAnimations: reduced),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Builder(
          builder: (context) =>
              Center(child: const SizedBox.square(dimension: 32).controlMotion(context, ControlEffect.suggestions, order: 2)),
        ),
      ),
    );
    double light() => tester.renderObject<RenderPosed>(find.byType(Posed)).pose.light ?? 1;
    await tester.pumpWidget(page(false));
    await tester.pump(const Duration(milliseconds: 100));
    expect(light(), 0);
    await tester.pumpWidget(page(true));
    expect(light(), 1);
    expect(tester.hasRunningAnimations, isFalse);
    await tester.pumpWidget(page(false));
    expect(tester.hasRunningAnimations, isFalse);
  });
}
