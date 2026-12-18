import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/loading_logo.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_fonts);

  testWidgets('Mac splash keeps the panel centered with rocks and islands crossing its edges', (tester) async {
    final step = ValueNotifier<SplashStep>((words: 'Downloading 0.14.7', progress: .64));
    await pumpScreen(tester, await loadSheet(tester), LaunchSplash(step: step, inset: 30),
        AppState(), platform: 'desktop', size: const Size(360, 340));
    for (final image in find.byType(Image).evaluate()) {
      await filmShown(tester, find.descendant(of: find.byWidget(image.widget),
          matching: find.byWidgetPredicate((w) => w is RawImage && w.image != null)));
    }
    final sky = find.byWidgetPredicate((w) => w is Image && w.fit == BoxFit.cover);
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

  for (final dark in [false, true]) {
    testWidgets('it says what it is doing, with a bar for a download (${dark ? 'dark' : 'light'})', (tester) async {
      final sheet = await loadSheet(tester);
      final step = ValueNotifier<SplashStep>((words: 'Checking for updates', progress: null));
      await pumpScreen(tester, sheet, LaunchSplash(step: step), AppState()..set('theme', dark ? 'dark' : 'light'), size: const Size(300, 340));
      await filmShown(tester, find.descendant(of: find.byType(LoadingLogo), matching: find.byType(RawImage)));
      for (final image in find.byType(Image).evaluate()) {
        await filmShown(tester, find.descendant(of: find.byWidget(image.widget),
          matching: find.byWidgetPredicate((w) => w is RawImage && w.image != null)));
      }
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
      final sky = find.image(ResizeImage(const AssetImage('assets/art/orbit/sky-still.webp'),
        height: (340 * tester.view.devicePixelRatio).ceil()));
      expect(tester.getRect(sky), const Rect.fromLTWH(0, 0, 300, 340));
      expect(tester.widget<Image>(sky).fit, BoxFit.cover);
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
