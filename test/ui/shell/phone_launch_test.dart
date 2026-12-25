// A whole Android start with a local profile and no network, up to the first drawn screen. Only one start fits in a
// process, so test/desktop/screenless_phone_launch_test.dart runs the start without a screen from here.
import 'dart:io';
import 'dart:ui' show FrameTiming, PlatformDispatcher;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/analytics/analytics.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/backgrounds.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/main.dart' show GhostMessagingApp, phoneMain;
import 'package:ghost_messaging/packs/resource_pack.dart';
import 'package:ghost_messaging/perf/pictures_away.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/app/native_client.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/overlay.dart';
import 'package:ghost_messaging/stardust/pay_to_dm.dart';
import 'package:ghost_messaging/store_build.dart';
import 'package:ghost_messaging/ui/shell/launch_gate.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:ghost_messaging/voice/space_history.dart';
import 'package:ghost_messaging/vpn/vpn.dart';

class _PaidAnswers extends PayToDm {
  _PaidAnswers() : super(api: () => throw StateError('No wallet in this offline phone'));
  final settled = <(String, Buddy)>[];

  @override
  Future<void> answered(Buddy b) async => settled.add(('refund', b));

  @override
  Future<void> kept(Buddy b) async => settled.add(('keep', b));
}

void main() => phoneBoot(screenless: false);

/// Run each boot in a fresh process so the app's global startup listeners
/// and first-frame gate are initialized only once.
void phoneBoot({required bool screenless}) {
  testWidgets('phone boot loads a local profile, draws the app and records concise diagnostic traces (screenless: $screenless)', (tester) async {
    final host = NativeClient.overrideForTest;
    final previousScreen = Sms.noScreen;
    NativeClient.overrideForTest = NativeClient.android;
    addTearDown(() {
      NativeClient.overrideForTest = host;
      Sms.noScreen = previousScreen;
    });
    final dir = Directory.systemTemp.createTempSync('uplink-phone-');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.view.physicalSize = const Size(960, 1800);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final original = PayToDm.instance;
    final previous = Buddies.onPaidAnswer;
    final payments = _PaidAnswers();
    PayToDm.instance = payments;
    Buddies.onPaidAnswer = null;
    addTearDown(() {
      PayToDm.instance = original;
      Buddies.onPaidAnswer = previous;
      payments.dispose();
    });
    final starts = <AppState>[];
    final prefs = <String, String>{
      'theme': 'light',
      'look': 'ghost',
      'onboarded': 'on',
      'api_local': 'off',
      'api_remote': 'off',
      Analytics.shareKey: 'off',
      ResourcePacks.pref: '',
    };
    final calls = <String>[];
    final developerLog = <String>[];
    final frames = <String>[];
    final previousPrint = debugPrint;
    if (const bool.fromEnvironment('GHOST_FRAME_LOG')) {
      addTearDown(() => debugPrint = previousPrint);
      debugPrint = (message, {wrapWidth}) {
        if (message != null && (message.startsWith('GFRAME ') || message.startsWith('GLAUNCH '))) {
          frames.add(message);
        } else {
          previousPrint(message, wrapWidth: wrapWidth);
        }
      };
    }
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/events'), (_) async => null);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      calls.add(call.method);
      final args = call.arguments;
      switch (call.method) {
        case 'screen':
          return !screenless;
        case 'prefs':
          return prefs;
        case 'setPref':
          prefs[args['key'] as String] = args['value'] as String;
          return null;
        case 'status':
          return {'isDefault': true, 'contacts': true, 'notifications': true, 'phone': true};
        case 'systemPalette':
          return {'accent1_100': 0x002244};
        case 'perfOn':
          return false;
        case 'devLog':
          if (args['tag'] == 'dart') developerLog.add(args['line'] as String);
          return null;
        default:
          return null;
      }
    });
    // All paths that otherwise point at a device's data are local to this fixture.
    InstalledPlugins.instance = InstalledPlugins(root: Directory('${dir.path}/plugins'), storeAllowed: false, devAllowed: false);
    ResourcePacks.instance = ResourcePacks(root: Directory('${dir.path}/packs'));
    CallRecorder.folderForTest = Directory('${dir.path}/recordings');
    SpaceHistory.instance.dirForTest = null;
    Vpn.instance = Vpn(offered: false);

    final framework = FlutterError.onError;
    final engine = PlatformDispatcher.instance.onError;
    final reported = <FlutterErrorDetails>[];
    final details = FlutterErrorDetails(
      exception: StateError('Test diagnostic\nsecond line'),
      stack: StackTrace.fromString(
        '#0 Wrapper (package:flutter/widget.dart:1)\n'
        '#1 UI (package:ghost_messaging/ui/shell/shell.dart:12)\n'
        '#2 Home (package:ghost_messaging/main.dart:13)\n'
        '#3 Extra (package:ghost_messaging/main.dart:14)',
      ),
    );
    await tester.pumpWidget(const SizedBox());
    try {
      FlutterError.onError = reported.add;
      await tester.runAsync(() async {
        await overlaySetup(file: File('${dir.path}/username_chats.json'));
        await phoneMain(startServices: starts.add);
        expect(calls.where((name) => name == 'screen'), hasLength(1));
        expect(Sms.noScreen, screenless);
      });
      expect(PicturesAway.started, isTrue);
      PicturesAway.stop();
      FlutterError.onError!(details);
      expect(PlatformDispatcher.instance.onError!(Exception('Test failure'), StackTrace.fromString('#0 native\n#1 bridge')), isFalse);
    } finally {
      FlutterError.onError = framework;
      PlatformDispatcher.instance.onError = engine;
    }
    await tester.pump();
    expect(reported, [details]);
    expect(developerLog, hasLength(2));
    expect(developerLog.first, contains('UI (package:ghost_messaging/ui/shell/shell.dart:12) < Home (package:ghost_messaging/main.dart:13)'));
    expect(developerLog.first, isNot(contains('second line')));
    expect(developerLog.first, isNot(contains('Extra')));
    expect(developerLog.last, contains('Test failure at native < bridge'));
    expect(PhonePalette.current?['accent1_100'], const Color(0xff002244));
    expect(calls, contains('perfOn'));
    if (screenless) {
      // The screenless warm-up frame starts the splash's settle timer in
      // the startup zone, before the widget clock takes over.
      await tester.runAsync(() => Future<void>.delayed(LaunchGate.settle));
    }
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(starts, hasLength(1));
    if (StoreBuild.on) {
      expect(Buddies.onPaidAnswer, isNull);
    } else {
      const invite = Buddy(username: 'maya', id: 'a', key: 'key', state: 'invited', pay: 'token');
      Buddies.onPaidAnswer!(invite, false);
      Buddies.onPaidAnswer!(invite, true);
      expect(payments.settled, [('refund', invite), ('keep', invite)]);
    }
    expect(find.byType(GhostMessagingApp), findsOneWidget);
    expect(find.byType(AppShell), findsOneWidget);
    expect(find.byType(PhoneSplash), findsNothing);
    if (screenless) {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(Sms.noScreen, isFalse);
      expect(starts, hasLength(1), reason: 'the existing app receives the screen');
    }
    if (const bool.fromEnvironment('GHOST_FRAME_LOG')) {
      tester.binding.platformDispatcher.onReportTimings!([
        FrameTiming(vsyncStart: 0, buildStart: 1000, buildFinish: 3000, rasterStart: 3000, rasterFinish: 7800, rasterFinishWallTime: 7800),
      ]);
      expect(frames, contains('GFRAME build=2000 raster=4800 total=7800 at=7'));
      // LaunchGate's completer is created in the real startup zone.
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      debugPrint = previousPrint;
      expect(frames.where((line) => line.startsWith('GLAUNCH ')), hasLength(1));
    }
    expect(starts.single.choice('theme', ''), 'light');
    expect(calls.where((name) => name == 'openRequest'), hasLength(1));
    prefs['theme'] = 'dark';
    await tester.runAsync(() async {
      Sms.instance.prefsChanged.add(null);
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pump();
    await tester.pump();
    expect(starts.single.choice('theme', ''), 'dark');
    expect(starts, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
