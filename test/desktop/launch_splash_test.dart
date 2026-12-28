import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/loading_logo.dart';
import 'package:ghost_messaging/desktop/main.dart' show DesktopSplashApp;
import 'package:ghost_messaging/desktop/ui/launch_splash.dart';
import 'package:ghost_messaging/ui/common/common.dart' show GhostLogo;
import 'package:glacier/glacier.dart';

import '../support/drawn_ink.dart';
import '../support/list_harness.dart';

/// The launch splash (lib/desktop/ui/launch_splash.dart): the logo, what it is doing, and a bar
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

  testWidgets('a custom sync deadline dismisses the splash but leaves a late sync alone', (tester) async {
    ListPhone([]).install();
    final app = AppState()..set(Account.desktopSyncKey, 'history');
    final step = ValueNotifier<SplashStep>((words: '', progress: null));
    final cloud = Completer<void>();
    final run = waitForDesktopSync(app, step, local: Future.value(), account: cloud.future, limit: const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 119));
    expect(app.choice(Account.desktopSyncKey, ''), 'history');
    await tester.pump(const Duration(milliseconds: 1));
    await run;
    expect(app.choice(Account.desktopSyncKey, ''), isEmpty);
    expect(cloud.isCompleted, isFalse);
    step.dispose();
    cloud.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop startup passes progress updates through both window insets', (tester) async {
    final sheet = await loadSheet(tester);
    final step = ValueNotifier<SplashStep>((words: 'Starting Uplink', progress: null));
    addTearDown(step.dispose);
    final state = AppState();
    for (final inset in [0.0, 24.0]) {
      step.value = (words: 'Starting Uplink', progress: null);
      await tester.pumpWidget(DesktopSplashApp(sheet: sheet, state: state, step: step, inset: inset));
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

  const desktop = ColoredBox(key: ValueKey('desktop'), color: Color(0xff2e7d5b));
  final theApp = find.byKey(const ValueKey('desktop')), theScene = find.byType(LaunchSplash), sky = find.byKey(const ValueKey('launch-sky'));
  double shown(WidgetTester tester) => tester.widget<Opacity>(find.ancestor(of: theApp, matching: find.byType(Opacity)).first).opacity;

  for (final (name, still, reduced) in [('a signal', false, false), ('motion off in Uplink', true, false), ('less motion asked of the Mac', false, true)]) {
    testWidgets('on a Mac the small window stands until the app is laid out, then opens on it: $name', (tester) async {
      final ready = ValueNotifier(false);
      final step = ValueNotifier<SplashStep>((words: 'Starting Uplink', progress: null));
      addTearDown(ready.dispose);
      addTearDown(step.dispose);
      var told = 0;
      late Animation<double> signal;
      await pumpScreen(tester, await loadSheet(tester), ValueListenableBuilder<bool>(
        valueListenable: ready,
        builder: (context, up, _) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: LaunchHandoff(
            splash: (to) => LaunchSplash(step: step, inset: 30, signal: signal = to),
            app: up ? desktop : null,
            still: still,
            onRevealed: () async { told++; },
          ),
        ),
      ), AppState(), size: const Size(360, 340), platform: 'desktop');
      final first = tester.element(theScene);
      final config = createLocalImageConfiguration(first);
      final art = [
        for (final name in ['sky', 'cloudbank'])
          await AssetImage('assets/art/orbit/launch-$name.webp').obtainKey(config),
      ];
      expect(art.every(imageCache.containsKey), isTrue);
      // However long the loading takes, nothing goes before there is an app to show.
      await tester.pump(const Duration(seconds: 3));
      expect(tester.getRect(sky), const Rect.fromLTWH(30, 0, 300, 340));

      // The window is the app's size and clear, and the app is loaded.
      tester.view.physicalSize = const Size(2048, 1280);
      ready.value = true;
      await tester.pump();
      final app = tester.element(theApp);
      const small = Rect.fromLTWH(362, 150, 300, 340);
      var before = 0, after = 0, frames = 0;
      while (theScene.evaluate().isNotEmpty && frames++ < 300) {
        final t = signal.value;
        expect(tester.element(theScene), same(first));
        expect(tester.getRect(sky), small, reason: 'it neither grows nor moves');
        expect(tester.getSize(theApp), const Size(1024, 640), reason: 'and the app is its own size from the first');
        expect(shown(tester), t > LaunchHandoff.solid ? 1 : 0, reason: 'the app is behind a solid ground or not there: $t');
        if (t <= LaunchHandoff.solid) expect(told, 0, reason: 'the window has no shadow or buttons before that');
        t > 0 ? after++ : before++;
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(before * 10, closeTo(LaunchHandoff.settle.inMilliseconds, 20));
      expect(after * 10, still || reduced ? 0 : closeTo(LaunchHandoff.signal.inMilliseconds, 20));
      expect(shown(tester), 1);
      expect(art.any(imageCache.containsKey), isFalse);
      await tester.pump(const Duration(milliseconds: 10));
      await tester.pump(const Duration(milliseconds: 10));
      expect(told, 1);
      expect(tester.element(theApp), same(app));
      await tester.pumpAndSettle();
      expect(told, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('frames the app holds up never skip the signal', (tester) async {
    final step = ValueNotifier<SplashStep>((words: 'Starting Uplink', progress: null));
    final ready = ValueNotifier(false);
    addTearDown(step.dispose);
    addTearDown(ready.dispose);
    await pumpScreen(tester, await loadSheet(tester), ValueListenableBuilder<bool>(valueListenable: ready, builder: (_, up, _) =>
        LaunchHandoff(splash: (to) => LaunchSplash(step: step, inset: 30, signal: to), app: up ? desktop : null)),
        AppState(), size: const Size(1024, 640), platform: 'desktop');
    ready.value = true;
    var frames = 0;
    while (theScene.evaluate().isNotEmpty && frames < 100) {
      await tester.pump(const Duration(seconds: 1));
      frames++;
    }
    expect(frames, inInclusiveRange(LaunchHandoff.signal.inMilliseconds ~/ LaunchHandoff.longestStep.inMilliseconds, 40));
  });

  testWidgets('closed while the app is still behind the scene, it leaves nothing waiting', (tester) async {
    final step = ValueNotifier<SplashStep>((words: 'Starting Uplink', progress: null));
    addTearDown(step.dispose);
    await pumpScreen(tester, await loadSheet(tester), LaunchHandoff(splash: (to) => LaunchSplash(step: step, inset: 30, signal: to), app: desktop),
        AppState(), size: const Size(1024, 640), platform: 'desktop');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });

  for (final (theme, size) in [('dark', const Size(1024, 640)), ('light', const Size(1024, 640)), ('dark', const Size(1800, 1000))]) {
    testWidgets('the ground comes up whole, the app is lit from the logo outwards, and nothing is left over it ($theme, $size)', (tester) async {
      final step = ValueNotifier<SplashStep>((words: 'Starting Uplink', progress: null));
      final signal = AnimationController(vsync: tester);
      addTearDown(step.dispose);
      addTearDown(signal.dispose);
      final sheet = await loadSheet(tester);
      late Color ground;
      await pumpScreen(tester, sheet, Builder(builder: (context) {
        ground = context.tokens.color('glacier-bg');
        return Stack(fit: StackFit.expand, children: [desktop, LaunchSplash(step: step, inset: 30, signal: signal)]);
      }), AppState()..set('theme', theme), platform: 'desktop', size: size);
      await _artReady(tester);
      Future<Drawn> at(double t) async {
        signal.value = t;
        await tester.pump();
        final drawn = await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single);
        drawn.keep('build/themes/launch-splash/signal-$theme-${size.width.round()}-${(t * 100).round()}.png');
        return drawn;
      }

      double off(Color a, Color b) => (a.r - b.r).abs() + (a.g - b.g).abs() + (a.b - b.b).abs();
      final app = desktop.color;
      // How much of the app is seen there: none of it, 0, or all of it, 1.
      double lit(Drawn drawn, Offset where) => 1 - off(drawn.at(where), app) / off(ground, app);
      // Beside the scene, half way to the edge, and in the corner.
      final near = Offset(size.width / 2 + 200, size.height / 2), corner = Offset(size.width - 6, size.height - 6);
      final between = Offset.lerp(near, corner, .5)!;

      final solid = await at(LaunchHandoff.solid);
      for (final place in [near, between, corner]) {
        expect(lit(solid, place), closeTo(0, .02), reason: 'nothing of the app through the ground at $place');
      }
      final half = await at(.5);
      expect(lit(half, near), greaterThanOrEqualTo(lit(half, between)));
      expect(lit(half, between), greaterThan(lit(half, corner)));
      expect(lit(half, corner), lessThan(.05));
      // The line is there to be seen, on a light ground as on a dark one.
      final early = await at(.35);
      expect([for (var x = size.width / 2; x < size.width; x++) off(early.at(Offset(x, size.height / 2)), early.at(Offset(math.min(x + 6, size.width - 1), size.height / 2)))],
          contains(greaterThan(.12)));
      final end = await at(1);
      expect(end.not(Offset.zero & size, app), 0, reason: 'nothing is left to snap away');
      expect(tester.takeException(), isNull);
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
