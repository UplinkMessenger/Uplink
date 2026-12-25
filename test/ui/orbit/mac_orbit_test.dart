// The Mac's welcome window (lib/ui/orbit/orbit_scene.dart), whose artwork reaches past the window's edges: the buttons
// stay inside, and the scene stops moving while the app is hidden.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app/app_seen.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/desktop/window_size.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/standalone/welcome.dart';
import 'package:ghost_messaging/ui/orbit/orbit_scene.dart';

import '../../support/list_harness.dart';

void main() {
  testWidgets('Mac edge artwork keeps both islands whole and both forms inside the visible window', (tester) async {
    final ready = Me.instance.ready;
    final old = DeskWindow.extended;
    final seen = AppSeen.now.value;
    addTearDown(() {
      Me.instance.ready = ready;
      DeskWindow.extended = old;
      AppSeen.set(seen);
    });
    Me.instance.ready = true;
    DeskWindow.extended = true;
    const scale = DeskWindow.orbitWidth / 684;
    const width = (684 + DeskWindow.orbitMargin * 2) * scale;
    const frame = Size(width, 760 * scale);
    const left = DeskWindow.orbitMargin * scale;
    const right = width - left;
    await pumpScreen(
      tester,
      await loadSheet(tester),
      StandaloneWelcome(onDone: () {}),
      AppState(),
      size: frame,
      theme: 'dark',
      platform: 'desktop',
    );
    final scene = tester.state(find.byType(OrbitScene));
    Rect sprite(String name) => tester.getRect(find.image(AssetImage('assets/art/orbit/$name.webp')));
    expect(sprite('island').left, inInclusiveRange(0, left - 1));
    expect(sprite('east').right, inInclusiveRange(right + 1, width));
    expect(find.image(const AssetImage('assets/art/orbit/cirrus.webp')), findsOneWidget);
    final asteroids = find.image(const ResizeImage(AssetImage('assets/art/orbit/debris.webp'), width: 480));
    expect(asteroids, findsNWidgets(3));
    final rock = tester.element(asteroids.first);
    void expectInside(String action) {
      final rect = tester.getRect(find.text(action).last.hitTestable());
      expect(rect.left, greaterThan(left));
      expect(rect.right, lessThan(right));
      expect(rect.bottom, lessThan(frame.height));
    }

    expectInside('Create account');
    // The banks extend over both ends of the button without taking input.
    await tester.tap(find.byKey(const ValueKey('welcome-add-referral')));
    await settle(tester);
    expectInside('Create account');
    final primary = find.byKey(const ValueKey('welcome-continue'));
    for (final x in [-.94, 0.0, .94]) {
      expect(primary.hitTestable(at: Alignment(x, 0)), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('welcome-sign-in')));
    await settle(tester);
    expectInside('Sign in');
    expect(find.text('Play flight'), findsNothing);
    expect(find.byKey(const ValueKey('orbit-play')), findsOneWidget);
    expect(tester.state(find.byType(OrbitScene)), same(scene));
    expect(tester.element(asteroids.first), same(rock));
    AppSeen.set(false);
    await tester.pump();
    final frozen = sprite('island');
    await tester.pump(const Duration(seconds: 2));
    expect(sprite('island'), frozen);
    AppSeen.set(true);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(sprite('island'), isNot(frozen));
  });
}
