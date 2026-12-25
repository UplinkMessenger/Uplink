// A loaded machine takes its time over a whole window.
@Timeout(Duration(minutes: 10))
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/desktop/ui/launch_splash.dart';
import 'package:ghost_messaging/kit/gradient_fill.dart' show GradientShapes;
import 'package:ghost_messaging/market/market_state.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/tldr/tldr_layout.dart';
import 'package:ghost_messaging/ui/chat/conversations.dart' show ConversationsScreen;
import 'package:ghost_messaging/ui/spaces/open_space_view.dart';
import 'package:ghost_messaging/ui/shell/shell.dart' show AppShell;
import 'package:ghost_messaging/ui/shop/shop_page.dart';
import 'package:ghost_messaging/ui/tldr/tldr_dashboard.dart';
import 'package:ghost_messaging/voice/open_space.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../../support/gradient_shapes.dart';
import '../../support/list_harness.dart';
import '../../support/market_fakes.dart';
import '../../support/open_space_fakes.dart';

/// The sixth performance audit, batch "glow": the shapes on the screen that are filled with a gradient. On a Mac,
/// Windows and Linux each goes through three textures of its own size in every frame the window draws, whatever the
/// frame is for, and they are held for four frames more (lib/kit/gradient_fill.dart). Each measurement prints
/// `PERF|<finding>|<what>|<number>|<unit>`; the megabytes are those three textures at two pixels a point, four bytes
/// each, for all of the shapes on the screen.
void perf(String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|glow1|$what|$number|$unit');
}

double _megabytes(List<GradientShape> shapes) => shapes.fold(0.0, (sum, s) => sum + 3 * s.size.width * 2 * s.size.height * 2 * 4) / 1e6;

/// What the screen as it stands has Flutter draw the long way.
void _say(String screen, List<GradientShape> shapes) {
  perf('$screen: shapes drawn through textures of their own in every frame', shapes.length, 'shapes');
  perf('$screen: more passes over the graphics card for them, a frame', shapes.length * 3, 'passes');
  perf('$screen: textures made for them, a frame', double.parse(_megabytes(shapes).toStringAsFixed(2)), 'MB');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('uplink-glow-'));
  tearDown(() => dir.deleteSync(recursive: true));
  // As on a Mac and on Windows, whatever this runs on: on Linux they are drawn as they were.
  setUp(() => GradientShapes.hereForTest = true);
  tearDown(() => GradientShapes.hereForTest = null);

  void phone() => ListPhone([
        for (final (i, name) in ['Maya', 'Ana', 'Kevin', 'Priya', 'Sam'].indexed) ListPhone.conversation(i + 1, '+1555123000$i', 'Are the photos ready?', name: name, unread: i < 3),
      ]).install();

  testWidgets('the app opens: its night sky and the shade over the lake, as large as the window', (tester) async {
    final step = ValueNotifier<SplashStep>((words: 'Starting Uplink', progress: null));
    addTearDown(step.dispose);
    await pumpScreen(tester, await loadSheet(tester), LaunchSplash(step: step), AppState(), platform: 'desktop', size: const Size(1440, 900));
    await tester.pump(const Duration(milliseconds: 50));
    final shapes = gradientShapes();
    _say('the opening of the app in a window of 1440 by 900', shapes);
    expect(shapes, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  for (final theme in ['dark', 'light']) {
    testWidgets('the window at Home, $theme', (tester) async {
      phone();
      await pumpScreen(tester, await loadSheet(tester), const AppShell(), AppState()..setTheme(theme), size: const Size(1440, 900), platform: 'desktop', theme: theme);
      await settle(tester);
      await settle(tester);
      final shapes = gradientShapes();
      _say('Home in a window of 1440 by 900, $theme look', shapes);
      expect(shapes, isEmpty);
    });

    testWidgets('the TL;DR page with its brief, $theme', (tester) async {
      phone();
      final state = AppState()
        ..setTheme(theme)
        ..set(TldrLayout.preference, TldrLayout.daily.encode())
        ..setFlag('summaries', false);
      await pumpScreen(tester, await loadSheet(tester), const TldrDashboard(), state, size: const Size(1260, 870), platform: 'desktop', theme: theme);
      await settle(tester);
      await settle(tester);
      expect(find.byKey(const ValueKey('tldr-brief-face')), findsOneWidget);
      final shapes = gradientShapes();
      _say('the TL;DR page in a window of 1260 by 870, $theme look', shapes);
      expect(shapes, isEmpty);
    });
  }

  testWidgets('a list still being read: its grey shapes as the light passes over them', (tester) async {
    ListPhone([ListPhone.conversation(9, '+15551230009', 'hi', name: 'Maya')])
      ..held.add('conversationsPage')
      ..install();
    await pumpScreen(tester, await loadSheet(tester), const ConversationsScreen(), AppState(), size: const Size(380, 900), platform: 'desktop');
    var most = <GradientShape>[], lit = 0;
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final now = gradientShapes();
      if (now.isNotEmpty) lit++;
      if (now.length > most.length) most = now;
    }
    perf('a chat list being read: frames, of 120, with such shapes in them', lit, 'frames');
    _say('a chat list being read, in the frame with the most of them', most);
    expect(most, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the Plugins page: its tiles, and the rings behind the spotlight', (tester) async {
    phone();
    final oldInstalled = InstalledPlugins.instance, oldMarket = MarketState.instance, oldRegistry = PluginRegistry.instance;
    addTearDown(() {
      InstalledPlugins.instance = oldInstalled;
      MarketState.instance = oldMarket;
      PluginRegistry.instance = oldRegistry;
    });
    PluginRegistry.instance = PluginRegistry(shippedPlugins);
    MarketState.instance = marketOver(FakeRelay(), Directory('${dir.path}/market'));
    final state = AppState()..setTheme('dark');
    InstalledPlugins.instance = await installedFor(state, Directory('${dir.path}/plugins'));
    await pumpScreen(tester, await loadSheet(tester), const AppShell(), state, size: const Size(1280, 860), platform: 'desktop', theme: 'dark');
    await tester.tap(find.byKey(const ValueKey('rail-more')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('rail-plugins')));
    for (var i = 0; i < 4; i++) {
      await settle(tester);
    }
    expect(find.byKey(const ValueKey('plugins-card-humancheck')), findsOneWidget);
    final shapes = gradientShapes();
    _say('the Plugins page in a window of 1280 by 860', shapes);
    expect(shapes, isEmpty);
  });

  testWidgets('the Shop: its banner, its cards and the fitting room', (tester) async {
    phone();
    addTearDown(() {
      Me.instance.asking = null;
      Me.instance.forgetOwned();
      Me.instance.seedSouls(0);
    });
    Me.instance
      ..seedSouls(7200)
      ..asking = (_) async => {'ok': false};
    await pumpScreen(tester, await loadSheet(tester), const ShopPage(), AppState(), size: const Size(1440, 900), platform: 'desktop');
    await settle(tester);
    expect(find.byKey(const ValueKey('shop-fitting-room')), findsOneWidget);
    final shapes = gradientShapes();
    _say('the Shop in a window of 1440 by 900', shapes);
    expect(shapes, isEmpty);
  });

  testWidgets('an open space: its walls', (tester) async {
    for (final name in ['ghost_messaging/sms', 'ghost/sound']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
    final call = VoiceSession(channel: VoiceChannel.make('Plaza', kind: SpaceKind.open), route: FakeRoute(FakeHub(), 'a'), media: FakeMedia(), name: 'Matt');
    await tester.runAsync(call.join);
    final floor = OpenSpace(call, store: FakeStore(), random: math.Random(3), now: () => tester.binding.clock.now());
    await pumpScreen(tester, await loadSheet(tester), OpenSpaceView(session: call, floor: floor), AppState(), size: const Size(1000, 720), platform: 'desktop');
    await settle(tester);
    final shapes = gradientShapes();
    _say('an open space in a window of 1000 by 720', shapes);
    expect(shapes, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    floor.dispose();
    await tester.runAsync(call.leave);
    await tester.pump(const Duration(milliseconds: 50));
  });
}
