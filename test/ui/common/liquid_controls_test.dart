// The segmented picker, switch and slider while they move (lib/ui/common/slider_track.dart has the slider): the thumb
// stretches, turns back when tapped again, and stands still with reduced motion.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/common/slider_track.dart';
import 'package:glacier/glacier.dart';

import '../../support/list_harness.dart';

const segments = Center(
  child: SizedBox(
    width: 300,
    child: GlacierSegmentedControl(
      fullWidth: true,
      options: [
        GlacierSegmentedOption(value: 'a', label: Text('A')),
        GlacierSegmentedOption(value: 'b', label: Text('B'), disabled: true),
        GlacierSegmentedOption(value: 'c', label: Text('C')),
      ],
    ),
  ),
);

void main() {
  for (final direction in TextDirection.values) {
    testWidgets('selection stretches, reverses smoothly and skips disabled options in ${direction.name}', (tester) async {
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, segments, AppState(), direction: direction);
      Rect thumb() => tester.getRect(find.descendant(of: find.byType(LiquidSelection), matching: find.byType(DecoratedBox)).first);
      final start = thumb();
      await tester.tap(find.text('B'));
      await tester.pumpAndSettle();
      expect(thumb(), start);
      await tester.tap(find.text('C'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 142));
      final mid = thumb();
      expect(mid.width, greaterThan(start.width * 1.25));
      expect(mid.center.dx, closeTo(tester.getCenter(find.text('B')).dx, 6));
      await tester.tap(find.text('A'));
      await tester.pump();
      expect(thumb().left, closeTo(mid.left, .01));
      expect(thumb().right, closeTo(mid.right, .01));
      await tester.pumpAndSettle();
      expect(thumb(), start);

      final press = find.ancestor(of: find.text('A'), matching: find.byType(GlacierPressable));
      tester.widget<GlacierPressable>(press).focusNode!.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(direction == TextDirection.ltr ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(thumb().center.dx, closeTo(tester.getCenter(find.text('C')).dx, 1));
      expect(thumb().width, closeTo(start.width, .01));
    });
  }

  testWidgets('taps and keyboard activation stay free of painted overlays', (tester) async {
    ListPhone([]).install();
    final focus = FocusNode();
    addTearDown(focus.dispose);
    var taps = 0;
    await pumpScreen(
      tester,
      await loadSheet(tester),
      Center(
        child: GlacierPressable(focusNode: focus, onPressed: () => taps++, builder: (_, _) => const SizedBox(width: 180, height: 48)),
      ),
      AppState()..setMotion('playful'),
    );
    final control = find.byType(GlacierPressable);
    final overlay = find.descendant(of: control, matching: find.byWidgetPredicate((w) => w is CustomPaint && w.foregroundPainter != null));
    final finger = await tester.startGesture(tester.getCenter(control));
    await tester.pump(const Duration(milliseconds: 125));
    expect(overlay, findsNothing);
    await finger.up();
    await tester.pump(const Duration(milliseconds: 45));
    expect(overlay, findsNothing);
    focus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(overlay, findsNothing);
    expect(taps, 2);
  });

  testWidgets('Off keeps segment selection immediate without disabling the actions', (tester) async {
    ListPhone([]).install();
    final state = AppState()..setMotion('off');
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, segments, state);
    await tester.tap(find.text('C'));
    await tester.pump();
    expect(find.byType(LiquidSelection), findsNothing);
    final press = find.ancestor(of: find.text('C'), matching: find.byType(GlacierPressable));
    expect(tester.widget<GlacierPressable>(press).focusNode!.canRequestFocus, isTrue);
  });

  testWidgets('slider tracks the pointer directly and releases its enlarged thumb in RTL', (tester) async {
    final sheet = await loadSheet(tester);
    double fraction = .5;
    int step = 0;
    await pumpScreen(
      tester,
      sheet,
      Center(
        child: SizedBox(
          width: 200,
          child: StatefulBuilder(
            builder: (_, update) => SliderTrack(
              fraction: fraction,
              onChanged: (value) => update(() => fraction = value),
              onStep: (value) => step = value,
              color: const Color(0xFF2288BB),
            ),
          ),
        ),
      ),
      AppState(),
      direction: TextDirection.rtl,
    );
    final track = find.byType(SliderTrack);
    final zoom = find.descendant(of: track, matching: find.byType(AnimatedScale));
    final pointer = await tester.startGesture(tester.getTopLeft(track) + const Offset(50, 16));
    await tester.pump(const Duration(milliseconds: 140));
    expect(fraction, .75);
    expect(tester.widget<AnimatedScale>(zoom).scale, greaterThan(1));
    await pointer.up();
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedScale>(zoom).scale, 1);
    Focus.of(tester.element(zoom)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(step, 1);
    await tester.pumpAndSettle();
  });

  testWidgets('system reduced motion stops selection stretch, including on Playful', (tester) async {
    final sheet = await loadSheet(tester);
    ListPhone([]).install();
    final app = AppState()..setMotion('playful');
    final reduced = ValueNotifier(false);
    addTearDown(reduced.dispose);
    await pumpScreen(
      tester,
      sheet,
      ValueListenableBuilder<bool>(
        valueListenable: reduced,
        builder: (context, off, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: off),
          child: child!,
        ),
        child: segments,
      ),
      app,
    );
    await tester.tap(find.text('C'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 45));
    expect(find.byType(LiquidSelection), findsOneWidget);
    reduced.value = true;
    await tester.pump();
    expect(find.byType(LiquidSelection), findsNothing);
    await tester.pumpAndSettle();
  });

  testWidgets('the switch thumb moves and settles on the latest tap without a fill layer', (tester) async {
    final calls = <bool>[];
    await pumpScreen(tester, await loadSheet(tester), Center(child: GlacierSwitch(onCheckedChange: calls.add)), AppState());
    final toggle = find.byType(GlacierSwitch);
    expect(find.descendant(of: toggle, matching: find.byType(FractionallySizedBox)), findsNothing);
    double thumbX() =>
        tester.widgetList<Transform>(find.descendant(of: toggle, matching: find.byType(Transform))).map((w) => w.transform.storage[12]).reduce((a, b) => a + b);
    final start = thumbX();
    await tester.tap(toggle);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 45));
    expect(thumbX(), greaterThan(start));
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(calls, [true, false]);
    expect(thumbX(), closeTo(start, .01));
  });

  testWidgets('typing preserves field focus and selection', (tester) async {
    final focus = FocusNode(), controller = TextEditingController();
    addTearDown(focus.dispose);
    addTearDown(controller.dispose);
    await pumpScreen(
      tester,
      await loadSheet(tester),
      Center(
        child: GlacierInput(focusNode: focus, controller: controller),
      ),
      AppState(),
    );
    focus.requestFocus();
    await settle(tester);
    expect(focus.hasFocus, isTrue);
    await tester.enterText(find.byType(EditableText), 'Orbit');
    await tester.pump();
    expect(controller.selection, const TextSelection.collapsed(offset: 5));
    expect(focus.hasFocus, isTrue);
    focus.unfocus();
    await settle(tester);
    expect(focus.hasFocus, isFalse);
  });
}
