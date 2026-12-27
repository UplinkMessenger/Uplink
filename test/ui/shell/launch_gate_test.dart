import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/art/loading_logo.dart';
import 'package:ghost_messaging/ui/shell/launch_gate.dart';

import '../../support/drawn_ink.dart';

/// A phone's loading splash (lib/ui/shell/launch_gate.dart): the logo turning from the app's first frame, the app put under
/// it once what it starts with has been read (lib/main.dart), and the splash faded away over it as soon as the app
/// has drawn there. Pictures in build/themes/launch-splash (phone-light, phone-dark).
void main() {
  void phone(WidgetTester tester, {Size size = const Size(412, 892), bool dark = false}) {
    tester.view.physicalSize = size * 2.0;
    tester.view.devicePixelRatio = 2.0;
    tester.platformDispatcher.platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  }

  setUp(() => _App.made = _App.pressed = 0);

  final splash = find.byType(PhoneSplash);
  final app = find.byType(_App);
  double solid(WidgetTester tester) => tester.widget<FadeTransition>(find.ancestor(of: splash, matching: find.byType(FadeTransition)).first).opacity.value;
  bool whole(WidgetTester tester) => !tester.widget<IgnorePointer>(find.byKey(const ValueKey('launch-splash'))).ignoring;

  /// The gate up, and the logo on the page.
  Future<LaunchHandle> up(WidgetTester tester) async {
    final (gate, launch) = LaunchGate.forTest();
    await tester.pumpWidget(gate);
    await filmShown(tester, find.byType(RawImage));
    await tester.pump();
    return launch;
  }

  for (final dark in [false, true]) {
    testWidgets('the logo turning in the middle of the page, by the phone\'s own setting (${dark ? 'dark' : 'light'})', (tester) async {
      phone(tester, dark: dark);
      final (gate, _) = LaunchGate.forTest();
      await tester.pumpWidget(gate);
      expect(splash, findsOneWidget);
      // Black on white or white on black: what Android's own launch window is (LaunchTheme), so the two meet.
      final c = PhoneSplash.colours(dark);
      expect(c.page, dark ? const Color(0xFF000000) : const Color(0xFFFFFFFF));
      expect(c.ink, dark ? const Color(0xFFFFFFFF) : const Color(0xFF000000));
      expect(tester.widget<ColoredBox>(find.descendant(of: splash, matching: find.byType(ColoredBox))).color, c.page);
      final logo = tester.widget<LoadingLogo>(find.byKey(const ValueKey('launch-logo')));
      expect(logo.color, c.ink);
      final box = tester.getRect(find.byType(LoadingLogo));
      expect(box.width, closeTo(412 * 0.62, 0.01), reason: 'most of the way across a phone');
      expect(box.center.dx, closeTo(206, 0.01));
      expect(box.center.dy, closeTo(446, 0.01));
      // The clock and the bars' marks read on the page: dark on the light one, light on the dark.
      final bars = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(find.byType(AnnotatedRegion<SystemUiOverlayStyle>)).value;
      expect(bars.statusBarIconBrightness, dark ? Brightness.light : Brightness.dark);
      expect(bars.systemNavigationBarIconBrightness, dark ? Brightness.light : Brightness.dark);
      expect(bars.statusBarColor, const Color(0x00000000));
      expect(bars.systemNavigationBarColor, const Color(0x00000000));
      await filmShown(tester, find.byType(RawImage));
      final drawn = await Drawn.of(tester, tester.element(find.byType(LaunchGate)));
      drawn.keep('build/themes/launch-splash/phone-${dark ? 'dark' : 'light'}.png');
      final shares = drawn.shares(box, ink: c.ink, page: c.page);
      expect(shares.ink, inInclusiveRange(0.15, 0.4), reason: '$shares');
      expect(shares.page, inInclusiveRange(0.5, 0.85), reason: '$shares');
      expect(shares.other, 0, reason: '$shares');
      // The page and nothing else everywhere round the logo.
      expect(drawn.not(Rect.fromLTWH(0, 0, 412, box.top), c.page), 0);
      expect(drawn.not(Rect.fromLTWH(0, box.bottom, 412, 892 - box.bottom), c.page), 0);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('no smaller than reads as a logo on a narrow screen, no wider than one on an unfolded phone', (tester) async {
    phone(tester, size: const Size(240, 500));
    final (narrow, _) = LaunchGate.forTest();
    await tester.pumpWidget(narrow);
    expect(tester.widget<LoadingLogo>(find.byType(LoadingLogo)).width, 160);
    tester.view.physicalSize = const Size(900, 1000) * 2.0;
    await tester.pump();
    expect(tester.widget<LoadingLogo>(find.byType(LoadingLogo)).width, 340);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the app goes under it at once, and it comes off as soon as the app has drawn there', (tester) async {
    phone(tester);
    final launch = await up(tester);
    // Read in a moment: the app is under the splash from the next frame, the whole screen, and can't be pressed.
    launch.open(const _App());
    await tester.pump();
    expect(app, findsOneWidget);
    expect(splash, findsOneWidget);
    expect(tester.getSize(app), const Size(412, 892), reason: 'the whole screen, as it was when it stood there alone');
    expect(solid(tester), 1);
    expect(whole(tester), isTrue);
    expect(tester.widget<BlockSemantics>(find.byType(BlockSemantics)).blocking, isTrue, reason: 'nothing under it is read out');
    await tester.tapAt(const Offset(206, 446));
    expect(_App.pressed, 0, reason: 'a press on the splash is not a press on what is under it');
    expect(launch.took, isNotNull);
    // The app's first frames are drawn under it, not through a fade.
    await tester.pump(LaunchGate.settle - const Duration(milliseconds: 50));
    expect(launch.leaving, isFalse);
    expect(solid(tester), 1);
    // Then it fades away over the app, however little of the logo's film has played, and the app can be pressed from
    // the moment it starts to go.
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump();
    expect(launch.leaving, isTrue);
    expect(whole(tester), isFalse);
    expect(tester.widget<BlockSemantics>(find.byType(BlockSemantics)).blocking, isFalse);
    await tester.pump(LaunchGate.fade ~/ 2);
    expect(solid(tester), inInclusiveRange(0.3, 0.7), reason: 'half way gone');
    await tester.tapAt(const Offset(206, 446));
    expect(_App.pressed, 1);
    await tester.pump(LaunchGate.fade);
    await tester.pump();
    expect(launch.gone, isTrue);
    expect(splash, findsNothing);
    expect(find.byType(LoadingLogo), findsNothing);
    expect(launch.leftAt, isNotNull);
    // The app was made once and never again: the splash coming off it changed nothing of it.
    expect(_App.made, 1);
    expect(tester.getSize(app), const Size(412, 892));
    expect(tester.takeException(), isNull);
  });

  testWidgets('loading before the first frame still fades the splash and completes the launch', (tester) async {
    phone(tester);
    final (gate, launch) = LaunchGate.forTest();
    var finished = false;
    launch.left.then((_) => finished = true);
    launch.open(const _App());
    // A delayed first frame can arrive after both the settle and fade durations.
    await tester.pump(LaunchGate.settle + LaunchGate.fade);
    expect(launch.leaving, isFalse);
    await tester.pumpWidget(gate);
    expect(app, findsOneWidget);
    expect(solid(tester), 1);
    await tester.pump(LaunchGate.settle + const Duration(milliseconds: 10));
    expect(launch.leaving, isTrue);
    await tester.pump(LaunchGate.fade);
    await tester.pump(LaunchGate.fade);
    expect(splash, findsNothing);
    expect(finished, isTrue);
    expect(_App.made, 1);
  });

  testWidgets('it stays only while there is nothing under it to show', (tester) async {
    phone(tester);
    final launch = await up(tester);
    await tester.pump(const Duration(seconds: 10));
    expect(launch.leaving, isFalse, reason: 'nothing to leave for until the app is there');
    launch.open(const _App());
    await tester.pump();
    await tester.pump(LaunchGate.settle + const Duration(milliseconds: 10));
    expect(launch.leaving, isTrue);
    await tester.pump(LaunchGate.fade);
    await tester.pump(LaunchGate.fade);
    expect(splash, findsNothing);
    expect(_App.made, 1);
  });

  testWidgets('a build that can\'t read the logo goes just the same', (tester) async {
    phone(tester);
    final (gate, launch) = LaunchGate.forTest();
    await tester.pumpWidget(DefaultAssetBundle(bundle: _Nothing(), child: gate));
    launch.open(const _App());
    await tester.pump();
    await tester.pump(LaunchGate.settle + const Duration(milliseconds: 10));
    expect(launch.leaving, isTrue);
    await tester.pump(LaunchGate.fade);
    await tester.pump(LaunchGate.fade);
    expect(splash, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a phone asked to move less shows the logo still', (tester) async {
    phone(tester);
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final (gate, _) = LaunchGate.forTest();
    await tester.pumpWidget(gate);
    expect((tester.widget<Image>(find.byType(Image)).image as AssetImage).assetName, LoadingLogo.still);
  });

  // lib/main.dart, read as it is written: the splash goes up before anything is read, and every way out of the
  // start from there draws something. A way out that drew nothing would leave the logo turning for good.
  test('the phone\'s start puts the splash up first and something over it whichever way it goes', () {
    final source = File('lib/main.dart').readAsStringSync();
    final up = source.indexOf('final launch = LaunchGate.show();');
    final open = source.indexOf('launch.open(GhostMessagingApp(');
    expect(up, greaterThan(0));
    expect(open, greaterThan(up));
    final connected = source.indexOf('await Tunnel.instance.useForApp(');
    expect(connected, greaterThan(up));
    expect(source.indexOf('InstalledPlugins.instance.prepare('), inExclusiveRange(connected, source.indexOf('InstalledPlugins.instance.load(')),
        reason: 'the plugin folder scan can start a roster lookup and must wait for the app connection settings');
    for (final read in ['await openStandalonePhone(StandaloneCalls.defaultDir())', 'await overlaySetup()', 'state.load()', 'AccentSheets.load()', 'InstalledPlugins.instance.load(', 'AppLock.start(']) {
      expect(source.indexOf(read), inExclusiveRange(up, open), reason: '$read is waited for under the splash');
    }
    final between = source.substring(up, open).split('\n').map((line) => line.replaceFirst(RegExp(r'//.*$'), '')).join('\n');
    // app_inbox_launch_test exercises both failure notices and checks that the profile is preserved.
    // Only a failed standalone open may leave before the app replaces the splash.
    const blocked = 'if (!await openStandalonePhone(StandaloneCalls.defaultDir())) return;';
    expect(between, contains(blocked));
    expect(between.replaceFirst(blocked, ''), isNot(matches(RegExp(r'\breturn\b'))),
        reason: 'a way out of the start that draws nothing over the splash');
    expect(source.contains('runApp(GhostMessagingApp('), isFalse, reason: 'the app goes in under the splash');
    // A computer's start, and an iPhone paired as one, go off to their own splash before this one is put up.
    expect(source.lastIndexOf('return desktopMain();'), lessThan(up));
  });
}

/// What stands in for the app: it counts how often it was made and pressed.
class _App extends StatefulWidget {
  const _App();
  static int made = 0, pressed = 0;

  @override
  State<_App> createState() => _AppState();
}

class _AppState extends State<_App> {
  @override
  void initState() {
    super.initState();
    _App.made++;
  }

  @override
  Widget build(BuildContext context) => GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => _App.pressed++, child: const SizedBox.expand());
}

/// A build with none of the app's pictures in it.
class _Nothing extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => throw FlutterError('no $key in this build');
}
