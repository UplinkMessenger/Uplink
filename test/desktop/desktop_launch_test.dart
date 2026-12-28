import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/analytics/analytics.dart';
import 'package:ghost_messaging/app/app_seen.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/desktop/main.dart';
import 'package:ghost_messaging/desktop/ui/launch_splash.dart';
import 'package:ghost_messaging/desktop/updates.dart';
import 'package:ghost_messaging/main.dart' as uplink;
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/net/tunnel/tunnel.dart' show TunnelHttpOverrides;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/standalone.dart';
import 'package:ghost_messaging/standalone/unreadable.dart';
import 'package:ghost_messaging/standalone/welcome.dart';
import 'package:ghost_messaging/ui/people/username_prompt.dart' show usernamePromptLive;
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:uplink_voice/rtc.dart' show CallSeen;

import '../support/list_harness.dart';
import '../support/unreadable_store.dart';

// The root entry point accepts no launch arguments. Keep the app directory
// and any subfolders in the fixture even when the host sets GHOST_DESK_DIR.
final class _TestProfile extends IOOverrides {
  _TestProfile(this.folder);
  final Directory folder;

  @override
  Directory createDirectory(String path) {
    if (path.startsWith('${folder.path}${Platform.pathSeparator}')) return super.createDirectory(path);
    return folder;
  }

  @override
  Directory getSystemTempDirectory() => folder;
}

class _InProgress extends MacUpdates {
  _InProgress()
    : super.standing(
        phase: MacUpdatePhase.downloading,
        installed: const InstalledMac(version: '1.0.0', build: 1, dir: 'unused'),
      );
  final finish = Completer<void>();
  bool get watching => hasListeners;
  @override
  Future<void> startChecking() {
    notifyListeners();
    return finish.future;
  }
}

void main() {
  for (final damaged in ['activity snapshot', 'conversation store', 'preferences folder']) {
    final activity = damaged == 'activity snapshot';
    testWidgets(
      'desktop preserves a damaged $damaged and explains the failed launch',
      (tester) async {
        final dir = Directory.systemTemp.createTempSync('uplink-launch-');
        final appFolder = AppAccountProfiles.appFolder;
        final modelFolder = Qwen.folder;
        final recorder = CallRecorder.folderForTest;
        final node = Net.p2pNode;
        final http = HttpOverrides.current;
        CallRecorder.folderForTest = Directory('${dir.path}/recordings');
        addTearDown(() {
          HttpOverrides.global = http;
          Net.p2pNode = node;
          AppAccountProfiles.appFolder = appFolder;
          CallRecorder.folderForTest = recorder;
          Qwen.folder = modelFolder;
          dir.deleteSync(recursive: true);
        });

        final standalone = Directory('${dir.path}/standalone');
        final preferences = Directory('${dir.path}/prefs.json');
        final blocked = damaged == 'preferences folder';
        if (blocked) preferences.createSync();
        // A preference read failure must stop launch before it opens chats.
        // Otherwise an unreadable conversation store prevents service startup.
        final existing = blocked ? null : UnreadableStore(standalone);
        final snapshot = File('${dir.path}/prefs.activity.json');
        if (activity) {
          File('${dir.path}/prefs.json').writeAsStringSync('{"__uplink_activity_base_v1":"v1"}');
          snapshot.writeAsStringSync('{"base":false}');
          final files = IOOverrides.current;
          final seen = CallSeen.now;
          final follow = CallSeen.follow;
          final previousLaunch = Analytics.launchedAt;
          final prompt = usernamePromptLive;
          addTearDown(() {
            CallSeen.now = seen;
            CallSeen.follow = follow;
            Analytics.launchedAt = previousLaunch;
            usernamePromptLive = prompt;
          });
          Analytics.launchedAt = null;
          usernamePromptLive = false;
          IOOverrides.global = _TestProfile(dir);
          try {
            expect(Directory('profile').path, dir.path);
            await tester.runAsync(uplink.main);
            expect(Analytics.launchedAt, isNotNull);
            expect(usernamePromptLive, isTrue);
            expect(CallSeen.now, same(AppSeen.now));
            expect(CallSeen.follow, AppSeen.follow);
            expect(HttpOverrides.current, isA<TunnelHttpOverrides>());
            expect(AppAccountProfiles.appFolder, dir.path);
          } finally {
            IOOverrides.global = files;
          }
        } else {
          await tester.runAsync(() => desktopMain(
            folder: dir.path,
            peers: const [],
            bonjour: false,
            updates: false,
            startServices: (_) async => fail('An unreadable profile must not start services'),
          ));
        }
        await settle(tester);
        expect(find.byType(StoreUnreadableNotice), findsOneWidget);
        expect(find.textContaining('Nothing was changed'), findsOneWidget);
        if (blocked) {
          expect(preferences.existsSync(), isTrue);
          expect(standalone.existsSync(), isFalse);
        } else {
          existing!.expectUntouched();
        }
        if (activity) {
          expect(snapshot.existsSync(), isFalse);
          final saved = dir.listSync().whereType<File>().singleWhere((f) => f.path.startsWith('${snapshot.path}.unreadable-'));
          expect(saved.readAsStringSync(), '{"base":false}');
          expect(File('${dir.path}/prefs.json').readAsStringSync(), '{"__uplink_activity_base_v1":"v1"}');
        }
      },
    );
  }

  testWidgets('desktop reads the standalone profile before the splash hands off to the welcome screen', (tester) async {
    final dir = Directory.systemTemp.createTempSync('uplink-offline-desktop-');
    final appFolder = AppAccountProfiles.appFolder;
    final modelFolder = Qwen.folder;
    final recorder = CallRecorder.folderForTest;
    final node = Net.p2pNode;
    final http = HttpOverrides.current;
    final previous = Sms.calls;
    final standalone = Sms.standalone;
    final texts = Sms.phoneTexts;
    final starts = <DesktopLaunch>[];
    // Only a numbered Windows or Linux installation may contact a feed.
    // The Apple host reports no installation over a local method channel.
    const checkHost = windowsBuild == 0;
    final checks = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_desktop/updates'), (call) async {
      checks.add(call.method);
      return null;
    });
    var frames = 0;
    CallRecorder.folderForTest = Directory('${dir.path}/recordings');
    addTearDown(() {
      for (final start in starts) {
        start.desktop.updates?.dispose();
        start.desktop.calls.dispose();
        start.desktop.link.dispose();
      }
      Sms.calls = previous;
      Sms.standalone = standalone;
      Sms.phoneTexts = texts;
      HttpOverrides.global = http;
      Net.p2pNode = node;
      AppAccountProfiles.appFolder = appFolder;
      CallRecorder.folderForTest = recorder;
      Qwen.folder = modelFolder;
      dir.deleteSync(recursive: true);
    });
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      final local = StandaloneCalls(Directory('${dir.path}/standalone'), keychain: false);
      await local.load();
      await local.invokeMethod('setPref', {'key': 'theme', 'value': 'light'});
      await local.flushed();
      await local.chats.close();
      final previousFiles = IOOverrides.current;
      if (const bool.fromEnvironment('UPLINK_REVIEW') && Platform.isMacOS) {
        // Resume a review monitor without creating a review reset request.
        File('${dir.path}/.review-monitor').createSync();
        IOOverrides.global = _TestProfile(dir);
      }
      try {
        await desktopMain(
          folder: dir.path,
          updates: checkHost,
          peers: const [],
          bonjour: false,
          startServices: (launch) async {
            starts.add(launch);
            return () => frames++;
          },
        );
      } finally {
        IOOverrides.global = previousFiles;
      }
    });
    expect(starts, hasLength(1));
    final launch = starts.single;
    expect(launch.alone, isTrue);
    expect(launch.own, isNull);
    if (const bool.fromEnvironment('UPLINK_REVIEW') && Platform.isMacOS) {
      expect(launch.desktop.review?.watching, isTrue);
    } else {
      expect(launch.desktop.review, isNull);
    }
    expect(launch.step.value.words, 'Starting Uplink');
    expect(launch.desktop.state.choice('theme', ''), 'light');
    expect(launch.desktop.store.dir.path, dir.path);
    final enabled = checkHost &&
        const String.fromEnvironment('GHOST_DESK_UPDATES') != 'off' &&
        Platform.environment['GHOST_DESK_UPDATES']?.trim() != 'off';
    expect(launch.desktop.updates, enabled ? isNotNull : isNull);
    expect(launch.desktop.updates?.installed, isNull);
    expect(launch.desktop.updates?.checked, isNull);
    expect(checks, enabled && Platform.isMacOS ? ['installed'] : isEmpty);
    expect(launch.desktop.link.phone, isNull);
    expect(Sms.standalone, isTrue);
    await settle(tester);
    expect(frames, 1);
    expect(find.byType(DesktopApp), findsOneWidget);
    expect(find.byType(StandaloneWelcome), findsOneWidget);
    expect(find.byType(LaunchSplash), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('a download outlives the quick update check and closes its splash when finished', (tester) async {
    final step = ValueNotifier<SplashStep>((words: 'Starting Uplink', progress: null));
    final update = _InProgress();
    var done = false;
    final check = checkAtLaunch(
      update,
      step,
      lookFor: const Duration(milliseconds: 50),
      downloadFor: const Duration(seconds: 20),
    ).then((_) => done = true);
    await tester.pump(const Duration(milliseconds: 60));
    expect(step.value.words, 'Downloading the update');
    expect(done, isFalse);
    expect(update.watching, isTrue);
    update.finish.complete();
    await tester.pump();
    await check;
    expect(done, isTrue);
    expect(update.watching, isFalse);
    await leaveSplashWindow(compact: true);
  });

  testWidgets('the desktop startup scene follows progress with and without the native title inset', (tester) async {
    final sheet = await loadSheet(tester);
    final app = AppState();
    final step = ValueNotifier<SplashStep>((words: 'Starting Uplink', progress: null));
    for (final inset in [0.0, 28.0]) {
      step.value = (words: 'Starting Uplink', progress: null);
      await tester.pumpWidget(DesktopSplashApp(sheet: sheet, state: app, step: step, inset: inset));
      await settle(tester);
      expect(find.text('Starting Uplink'), findsOneWidget);
      step.value = (words: 'Downloading 2.1', progress: 0.4);
      await settle(tester);
      expect(find.text('Downloading 2.1'), findsOneWidget);
      expect(tester.widget<LaunchSplash>(find.byType(LaunchSplash)).inset, inset);
    }
    await tester.pumpWidget(const SizedBox());
  });
}
