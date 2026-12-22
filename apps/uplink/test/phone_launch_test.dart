import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/analytics/analytics.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/backgrounds.dart';
import 'package:ghost_messaging/main.dart' show GhostMessagingApp, phoneMain;
import 'package:ghost_messaging/packs/resource_pack.dart';
import 'package:ghost_messaging/pictures_away.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/overlay.dart';
import 'package:ghost_messaging/ui/launch_gate.dart';
import 'package:ghost_messaging/ui/shell.dart';
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:ghost_messaging/voice/space_history.dart';
import 'package:ghost_messaging/vpn/vpn.dart';

void main() {
  testWidgets('phone boot loads a local profile, draws the app and records concise diagnostic traces', (tester) async {
    final dir = Directory.systemTemp.createTempSync('uplink-phone-');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.view.physicalSize = const Size(960, 1800);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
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
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/events'), (_) async => null);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      calls.add(call.method);
      final args = call.arguments;
      switch (call.method) {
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
        '#1 UI (package:ghost_messaging/ui/shell.dart:12)\n'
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
    expect(developerLog.first, contains('UI (package:ghost_messaging/ui/shell.dart:12) < Home (package:ghost_messaging/main.dart:13)'));
    expect(developerLog.first, isNot(contains('second line')));
    expect(developerLog.first, isNot(contains('Extra')));
    expect(developerLog.last, contains('Test failure at native < bridge'));
    expect(PhonePalette.current?['accent1_100'], const Color(0xff002244));
    expect(calls, contains('perfOn'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(starts, hasLength(1));
    expect(find.byType(GhostMessagingApp), findsOneWidget);
    expect(find.byType(AppShell), findsOneWidget);
    expect(find.byType(PhoneSplash), findsNothing);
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
