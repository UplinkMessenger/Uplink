import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/loading_logo.dart';
import 'package:ghost_messaging/desktop/main.dart' show DesktopSplashApp;
import 'package:ghost_messaging/desktop/ui/launch_splash.dart';
import 'package:ghost_messaging/ui/common.dart' show GhostLogo;
import 'package:glacier/glacier.dart';

import 'support/drawn_ink.dart';
import 'support/list_harness.dart';

/// The launch splash (lib/desktop/ui/launch_splash.dart; Matt, 2026-11-20): the logo, what it is doing, and a bar
/// while an update comes down, in a window 300 by 340. Pictures in build/themes/launch-splash.
///
/// The app's own letters, so the pictures say what the splash says.
Future<void> _fonts() async {
  final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
  await loader.load();
}

// Animated splash layers can remount during an image decode. Read the
// current tree as a whole on each frame instead of retaining Elements.
Future<void> _artReady(WidgetTester tester) async {
  final images = find.byType(Image);
  final decoded = find.descendant(of: images, matching: find.byWidgetPredicate((w) => w is RawImage && w.image != null));
  for (var i = 0; i < 300; i++) {
    final total = images.evaluate().length;
    if (total > 0 && decoded.evaluate().length == total) return;
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(images, findsWidgets);
  expect(decoded, findsNWidgets(images.evaluate().length), reason: 'Every splash image must show its first frame');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_fonts);

  testWidgets('desktop startup passes progress updates through both window insets', (tester) async {
    final sheet = await loadSheet(tester);
    final step = ValueNotifier<SplashStep>((words: 'Starting Uplink', progress: null));
    addTearDown(step.dispose);
    final state = AppState();
    for (final inset in [0.0, 24.0]) {
      step.value = (words: 'Starting Uplink', progress: null);
      await tester.pumpWidget(DesktopSplashApp(sheet: sheet, state: state, step: step, inset: inset, exit: const AlwaysStoppedAnimation(0.0)));
      expect(find.text('Starting Uplink'), findsOneWidget);
      expect(tester.widget<LaunchSplash>(find.byType(LaunchSplash)).inset, inset);
      step.value = (words: 'Updating Uplink', progress: .6);
      await tester.pump();
      expect(find.text('Updating Uplink'), findsOneWidget);
      expect(find.byType(GlacierProgressBar), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox());
  });

  for (final size in [const Size(818, 1072), const Size(1280, 720), const Size(260, 600)]) {
    testWidgets('launch art fills a tiled window during download ($size)', (tester) async {
      final step = ValueNotifier<SplashStep>((words: 'Downloading 0.15.1', progress: 0));
      addTearDown(step.dispose);
      await pumpScreen(tester, await loadSheet(tester), LaunchSplash(step: step),
          AppState(), platform: 'desktop', size: size);
      final sky = tester.getRect(find.byKey(const ValueKey('launch-sky')));
      expect(sky.width, closeTo(size.width, .01));
      expect(sky.height, closeTo(size.height, .01));
      final logo = tester.getRect(find.byType(LoadingLogo));
      final bar = tester.getRect(find.byType(GlacierProgressBar));
      expect(logo.center.dx, closeTo(size.width / 2, .01));
      expect(logo.bottom, lessThan(tester.getRect(find.text(step.value.words)).top));
      expect(bar.bottom, lessThan(size.height));
      if (size.width == 818) {
        await _artReady(tester);
        final drawn = await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single);
        drawn.keep('build/themes/launch-splash/tiled.png');
      }
    });
  }

  testWidgets('Mac splash keeps the panel centered with rocks and islands crossing its edges', (tester) async {
    final step = ValueNotifier<SplashStep>((words: 'Downloading 0.14.7', progress: .64));
    await pumpScreen(tester, await loadSheet(tester), LaunchSplash(step: step, inset: 30),
        AppState(), platform: 'desktop', size: const Size(360, 340));
    await _artReady(tester);
    final sky = find.byKey(const ValueKey('launch-sky'));
    expect(tester.getRect(sky), const Rect.fromLTWH(30, 0, 300, 340));
    expect(tester.getCenter(find.byType(LoadingLogo)).dx, 180);
    expect(tester.getCenter(find.byType(GlacierProgressBar)).dx, 180);
    final drawn = await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single);
    drawn.keep('build/themes/launch-splash/mac.png');
    expect(find.image(const ResizeImage(AssetImage('assets/art/orbit/debris.webp'), width: 240)), findsNWidgets(2));
    expect(drawn.at(const Offset(22, 84)).a, greaterThan(.5));
    expect(drawn.at(const Offset(342, 84)).a, 0);
    expect(drawn.at(const Offset(2, 84)).a, 0);
    // The cyan beam passes below the logo and above the cloud bank.
    expect([for (var y = 190; y <= 205; y++) drawn.at(Offset(180, y.toDouble())).g], contains(greaterThan(.75)));
    for (final x in [18.0, 342.0]) {
      expect(drawn.at(Offset(x, 50)).a, 0);
      expect(drawn.at(Offset(x, 300)).a, 0);
      expect([for (var y = 175; y <= 232; y++) drawn.at(Offset(x, y.toDouble())).a], contains(greaterThan(.9)));
    }
  });

  for (final reduced in [false, true]) {
    testWidgets('Orbit splash movement respects Reduce Motion ($reduced)', (tester) async {
      final step = ValueNotifier<SplashStep>((words: 'Starting Uplink', progress: null));
      await pumpScreen(tester, await loadSheet(tester), Builder(builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
        child: LaunchSplash(step: step, inset: 30),
      )), AppState(), platform: 'desktop', size: const Size(360, 340));
      final sprites = find.descendant(of: find.byType(Flow), matching: find.byType(Image));
      expect(sprites, findsNWidgets(4));
      List<Offset> centers() => [for (var i = 0; i < 4; i++) tester.getCenter(sprites.at(i))];
      final before = centers();
      for (var frame = 0; frame < 24; frame++) {
        await tester.pump(const Duration(seconds: 1));
        for (var i = 0; i < 4; i++) {
          final rect = tester.getRect(sprites.at(i));
          expect(rect.center.dx, inInclusiveRange(0, 360));
          if (i >= 2) {
            expect(rect.left, greaterThanOrEqualTo(0));
            expect(rect.right, lessThanOrEqualTo(360));
            expect(rect.bottom, lessThan(272));
          }
        }
      }
      await tester.pump(const Duration(seconds: 2));
      final after = centers();
      for (var i = 0; i < 4; i++) {
        expect(after[i], reduced ? equals(before[i]) : isNot(equals(before[i])));
      }
    });
  }

  testWidgets('Mac handoff is seen for a moment and plays in full, whatever the app holds up', (tester) async {
    final step = ValueNotifier<SplashStep>((words: 'Starting Uplink', progress: null));
    final up = ValueNotifier(false);
    var completed = 0;
    await pumpScreen(tester, await loadSheet(tester), ValueListenableBuilder<bool>(
      valueListenable: up,
      builder: (context, show, _) => !show ? const SizedBox() : LaunchHandoff(
        splash: (exit) => LaunchSplash(step: step, inset: 30, exit: exit),
        app: const ColoredBox(key: ValueKey('desktop'), color: Color(0xff292c34)),
        onRevealed: () async { completed++; },
      ),
    ), AppState(), size: const Size(1024, 640), platform: 'desktop');
    double sky() => tester.getRect(find.byKey(const ValueKey('launch-sky')).first).width;
    double shown() => tester.widget<FadeTransition>(find.ancestor(of: find.byKey(const ValueKey('desktop')), matching: find.byType(FadeTransition)).first).opacity.value;
    // The desktop is laid out but does not paint underneath the compact panel.
    up.value = true;
    await tester.pump();
    final small = sky();
    for (var at = 0; at < LaunchHandoff.hold.inMilliseconds - 50; at += 50) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(sky(), small);
    expect(tester.getSize(find.byKey(const ValueKey('desktop'))), const Size(1024, 640));
    expect(shown(), 0);
    // Frames the app's own work holds up for a second each move the scene on by one step and no more, so it is drawn
    // all the way through.
    var frames = 0;
    while (find.byType(LaunchSplash).evaluate().isNotEmpty && frames < 200) {
      await tester.pump(const Duration(seconds: 1));
      frames++;
    }
    expect(frames, greaterThanOrEqualTo(LaunchHandoff.reveal.inMilliseconds ~/ LaunchHandoff.longestStep.inMilliseconds));
    expect(frames, lessThan(60));
    expect(completed, 1);
    expect(shown(), 1);
  });

  for (final reduced in [false, true]) {
    testWidgets('Mac handoff fills the desktop before revealing it (reduced: $reduced)', (tester) async {
      final ready = ValueNotifier(false);
      final step = ValueNotifier<SplashStep>((words: 'Starting Uplink', progress: null));
      var completed = 0;
      const desktop = ColoredBox(key: ValueKey('desktop'), color: Color(0xff292c34));
      await pumpScreen(tester, await loadSheet(tester), ValueListenableBuilder<bool>(
        valueListenable: ready,
        builder: (context, show, _) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: LaunchHandoff(
            splash: (exit) => LaunchSplash(step: step, inset: 30, exit: exit),
            app: show ? desktop : null,
            onRevealed: () async { completed++; },
          ),
        ),
      ), AppState(), size: const Size(360, 340), platform: 'desktop');
      final splash = find.byType(LaunchSplash);
      final original = tester.element(splash);
      final config = createLocalImageConfiguration(original);
      final launchKeys = [
        for (final name in ['sky', 'islands', 'cloudbank'])
          await AssetImage('assets/art/orbit/launch-$name.webp').obtainKey(config),
      ];
      expect(launchKeys.every(imageCache.containsKey), isTrue);
      Rect sky() => tester.getRect(find.byKey(const ValueKey('launch-sky')).first);
      expect(sky().width, 300);
      tester.view.physicalSize = const Size(2048, 1280);
      ready.value = true;
      await tester.pump();
      await tester.pump();
      final app = tester.element(find.byKey(const ValueKey('desktop')));
      Future<void> play(int ms) async {
        for (var at = 0; at < ms; at += 10) {
          await tester.pump(const Duration(milliseconds: 10));
        }
      }

      if (!reduced) {
        expect(tester.element(splash), same(original));
        // Through what is left of the scene's moment.
        for (var at = 0; sky().width == 300 && at < 2000; at += 10) {
          await play(10);
        }
        double opacity() => tester.widget<FadeTransition>(find.ancestor(
          of: find.byKey(const ValueKey('desktop')), matching: find.byType(FadeTransition)).first).opacity.value;
        await play(200);
        expect(opacity(), 0);
        expect(sky().width, inExclusiveRange(300, 1024));
        await play(420);
        expect(opacity(), 1);
        expect(sky(), const Rect.fromLTWH(0, 0, 1024, 640));
        Finder tiles(String name) => find.byWidgetPredicate((widget) =>
            widget is CustomPaint && widget.key is ValueKey<(String, int)> &&
            (widget.key as ValueKey<(String, int)>).value.$1 == name);
        final islands = tiles('islands');
        expect(islands, findsNWidgets(4));
        final skyParts = tiles('sky');
        final bank = find.image(const AssetImage('assets/art/orbit/launch-cloudbank.webp'));
        final originalBank = tester.element(bank);
        final left = tester.getCenter(skyParts.at(3));
        final right = tester.getCenter(skyParts.at(4));
        var top = tester.getTopLeft(bank).dy;
        expect(top, greaterThan(sky().center.dy));
        for (var frame = 0; frame < 19; frame++) {
          await play(40);
          // The same four clouds, moon and planet stay mounted. No new
          // cloud row enters above them while the app becomes visible.
          expect(skyParts, findsNWidgets(6));
          expect(tester.element(bank), same(originalBank));
          final next = tester.getTopLeft(bank).dy;
          expect(next, greaterThanOrEqualTo(top));
          top = next;
        }
        expect(top, greaterThan(sky().bottom));
        expect(tester.getCenter(skyParts.at(3)).dx, lessThan(left.dx));
        expect(tester.getCenter(skyParts.at(4)).dx, greaterThan(right.dx));
        expect(tester.getCenter(skyParts.at(3)).dy, greaterThan(left.dy));
        expect(tester.getCenter(skyParts.at(4)).dy, greaterThan(right.dy));
        await play(80);
      }
      expect(splash, findsNothing);
      expect(launchKeys.any(imageCache.containsKey), isFalse);
      expect(completed, 1);
      expect(tester.element(find.byKey(const ValueKey('desktop'))), same(app));
    });
  }

  for (final dark in [false, true]) {
    testWidgets('it says what it is doing, with a bar for a download (${dark ? 'dark' : 'light'})', (tester) async {
      final sheet = await loadSheet(tester);
      final step = ValueNotifier<SplashStep>((words: 'Checking for updates', progress: null));
      await pumpScreen(tester, sheet, LaunchSplash(step: step), AppState()..set('theme', dark ? 'dark' : 'light'), size: const Size(300, 340));
      await filmShown(tester, find.descendant(of: find.byType(LoadingLogo), matching: find.byType(RawImage)));
      await _artReady(tester);
      expect(find.text('Checking for updates'), findsOneWidget);
      expect(find.byType(GhostLogo), findsNothing, reason: 'no tile behind the logo');
      expect(tester.widget<LoadingLogo>(find.byType(LoadingLogo)).color, const Color(0xffffffff));
      final box = tester.getRect(find.byType(LoadingLogo));
      expect(box.center.dx, 150);
      expect(box.size, Size(149, 149 / LoadingLogo.shape));
      expect(find.byType(GlacierProgressBar), findsNothing);
      final words = tester.getRect(find.byKey(const ValueKey('splash-words')));
      expect(box.left, greaterThanOrEqualTo(24));
      expect(box.top, greaterThanOrEqualTo(24));
      expect(words.top, greaterThan(box.bottom));
      expect(words.bottom, lessThanOrEqualTo(340 - 40), reason: 'the bar goes under the words');
      var drawn = await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single);
      drawn.keep('build/themes/launch-splash/checking-${dark ? 'dark' : 'light'}.png');
      expect(tester.getRect(find.byKey(const ValueKey('launch-sky'))), const Rect.fromLTWH(0, 0, 300, 340));
      for (final (name, width) in [('island', 105), ('east', 117)]) {
        expect(find.image(ResizeImage(AssetImage('assets/art/orbit/$name.webp'),
          width: (width * tester.view.devicePixelRatio).ceil())), findsOneWidget);
      }
      step.value = (words: 'Downloading 0.9.38', progress: 0.42);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Downloading 0.9.38'), findsOneWidget);
      expect(find.text('42%'), findsOneWidget);
      expect(tester.getRect(find.byKey(const ValueKey('splash-words'))).center.dy, words.center.dy);
      final bar = tester.getRect(find.byType(GlacierProgressBar));
      expect(bar.top, greaterThan(words.bottom));
      expect(bar.bottom, lessThanOrEqualTo(340 - 24));
      drawn = await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single);
      drawn.keep('build/themes/launch-splash/downloading-${dark ? 'dark' : 'light'}.png');
      step.value = (words: 'Starting Uplink', progress: null);
      await tester.pump();
      expect(find.text('Starting Uplink'), findsOneWidget);
      expect(find.text('42%'), findsNothing);
      expect(find.byType(GlacierProgressBar), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
