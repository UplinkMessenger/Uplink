import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/art/stardust_icon.dart';
import 'package:ghost_messaging/ui/stardust_pass.dart';

import 'support/space_call_harness.dart';

void main() {
  const card = Center(
    child: SizedBox(width: 320, child: StardustPass(headline: 'Invite friends', compact: true)),
  );
  final pass = find.byType(StardustPass);
  final jewel = find.descendant(of: pass, matching: find.byType(StardustIcon)).last;
  final layers = find.descendant(of: jewel, matching: find.byType(Image));

  testWidgets('each part floats independently while the label stays still, and the card follows the pointer', (tester) async {
    final h = await SpaceHarness.load(tester);
    await h.shoot(tester, card, 'stardust-hover');
    expect(layers, findsNWidgets(3));
    final label = find.text('Invite friends');
    final rest = tester.getTopLeft(label);
    final before = [for (var i = 0; i < 3; i++) tester.getTopLeft(layers.at(i))];
    await tester.pump(const Duration(milliseconds: 950));
    final deltas = {for (var i = 0; i < 3; i++) tester.getTopLeft(layers.at(i)) - before[i]};
    expect(deltas, hasLength(3));
    expect(deltas, isNot(contains(Offset.zero)));
    expect(tester.getTopLeft(label), rest);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    final box = tester.getRect(pass);
    Future<Offset> move(Offset point) async {
      await mouse.moveTo(point);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      return tester.getTopLeft(label);
    }

    for (var i = 0; i < 10; i++) {
      await mouse.moveTo(box.topLeft + Offset(15.0 + i, 18));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(tester.getTopLeft(label).dx, lessThan(rest.dx), reason: 'tilt should already be visible during continuous motion');
    final left = await move(box.topLeft + const Offset(30, 18));
    final right = await move(box.bottomRight - const Offset(30, 18));
    expect(left.dx, lessThan(rest.dx));
    expect(right.dx, greaterThan(rest.dx));
    expect(await move(Offset.zero), rest);
    await mouse.removePointer();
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
