// Two desktop profiles on one computer share nothing (lib/desktop/profile.dart): GHOST_DESK_DIR moves the data, caches,
// helpers and folder sync together. Tests of the default profile are sent to a made-up folder, never the user's own.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/claude/assistant.dart';
import 'package:ghost_messaging/claude/claude_runner.dart';
import 'package:ghost_messaging/desktop/main.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/files/folder_sync.dart';
import 'package:ghost_messaging/inbox/helper_store.dart';
import 'package:uplink_crypto/file_seal.dart';
import 'package:ghost_messaging/net/kept_files.dart' show keptBase, keptDir;
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/unreadable.dart';
import 'package:ghost_messaging/standalone/welcome.dart';
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:ghost_messaging/voice/space_history.dart';
import 'package:ghost_messaging/voice/voice.dart' show SpaceKind, VoiceChannel;
import 'package:ghost_messaging/voice/voice_changer.dart';

import '../support/list_harness.dart';

SpaceFile _sampleFile(String id, String name) => SpaceFile(
      id: id,
      name: name,
      size: 12,
      mime: 'text/plain',
      sha: '0' * 64,
      key: Uint8List(32),
      prefix: Uint8List(8),
      by: 'tester',
      byName: 'Tester',
      at: 1700000000000,
    );

/// Redirects the default desktop Application Support directory to a synthetic folder
/// so startup-without-override tests never read or write the host user's profile.
final class _SyntheticDefaultProfile extends IOOverrides {
  _SyntheticDefaultProfile(this.defaultRoot);
  final Directory defaultRoot;

  @override
  Directory createDirectory(String path) {
    if (path.startsWith(defaultRoot.path)) return super.createDirectory(path);
    if (path.contains('/Library/Application Support/') || path.contains(r'\Ghost Messaging')) {
      return defaultRoot;
    }
    return super.createDirectory(path);
  }
}

void main() {
  tearDown(() {
    DeskProfile.reset();
    FolderSync.useProfile(null);
  });

  group('DeskProfile resolution', () {
    test('preserves platform default locations without GHOST_DESK_DIR', () {
      final linux = DeskProfile.fromEnvironment(
        env: {'HOME': '/home/alice'},
        isMacOS: false,
        isWindows: false,
        isIOS: false,
        localMac: false,
        review: false,
      );
      expect(linux.isolated, isFalse);
      expect(linux.dataDir.path, '/home/alice/Library/Application Support/Ghost Messaging');
      expect(linux.cacheDir.path, '/home/alice/Library/Application Support/Ghost Messaging/cache');
      expect(linux.stateDir.path, linux.dataDir.path);
      expect(linux.filesDataDir.path, '/home/alice/Library/Application Support/Ghost Messaging/space-files');
      expect(linux.filesCacheDir.path, '/home/alice/Library/Application Support/Ghost Messaging/cache/space-files');
      expect(linux.taskLogsDir('claude').path, '/home/alice/Library/Application Support/Ghost Messaging/claude-tasks');

      final mac = DeskProfile.fromEnvironment(
        env: {'HOME': '/Users/alice'},
        isMacOS: true,
        isWindows: false,
        isIOS: false,
        localMac: false,
        review: false,
      );
      expect(mac.isolated, isFalse);
      expect(mac.dataDir.path, '/Users/alice/Library/Application Support/Ghost Messaging');
      expect(mac.cacheDir.path, '/Users/alice/Library/Caches/Ghost Messaging');
      expect(mac.filesCacheDir.path, '/Users/alice/Library/Caches/Ghost Messaging/space-files');

      final macLocal = DeskProfile.fromEnvironment(
        env: {'HOME': '/Users/alice'},
        isMacOS: true,
        isWindows: false,
        isIOS: false,
        localMac: true,
        review: false,
      );
      expect(macLocal.dataDir.path, '/Users/alice/Library/Application Support/Ghost Messaging Local');
      expect(macLocal.cacheDir.path, '/Users/alice/Library/Caches/Ghost Messaging');

      final windows = DeskProfile.fromEnvironment(
        env: {'APPDATA': r'C:\Users\alice\AppData\Roaming'},
        isMacOS: false,
        isWindows: true,
        isIOS: false,
        localMac: false,
        review: false,
      );
      expect(windows.isolated, isFalse);
      expect(windows.dataDir.path, r'C:\Users\alice\AppData\Roaming\Ghost Messaging');
      expect(windows.cacheDir.path, r'C:\Users\alice\AppData\Roaming\Ghost Messaging/cache');
    });

    test('GHOST_DESK_DIR isolates data, cache (including macOS), task logs, and sync state', () {
      final macIsolated = DeskProfile.fromEnvironment(
        env: {'HOME': '/Users/alice', 'GHOST_DESK_DIR': '/tmp/profile-a'},
        isMacOS: true,
        isWindows: false,
        isIOS: false,
        localMac: false,
        review: false,
      );
      expect(macIsolated.isolated, isTrue);
      expect(macIsolated.dataDir.path, '/tmp/profile-a');
      expect(macIsolated.cacheDir.path, '/tmp/profile-a/cache');
      expect(macIsolated.filesDataDir.path, '/tmp/profile-a/space-files');
      expect(macIsolated.filesCacheDir.path, '/tmp/profile-a/cache/space-files');
      expect(macIsolated.folderSyncDir.path, '/tmp/profile-a${Platform.pathSeparator}folder-sync');
      expect(macIsolated.taskLogsDir('claude').path, '/tmp/profile-a/claude-tasks');
      expect(macIsolated.taskLogsDir('codex').path, '/tmp/profile-a/codex-tasks');
      expect(macIsolated.cacheDir.path, isNot(contains('Library/Caches/Ghost Messaging')));

      final protected = macIsolated.protectedFolders(
        env: {'HOME': '/Users/alice', 'GHOST_DESK_DIR': '/tmp/profile-a'},
        isMacOS: true,
        isWindows: false,
        isIOS: false,
        localMac: false,
        review: false,
      );
      expect(
        protected,
        containsAll([
          '/tmp/profile-a',
          '/tmp/profile-a/cache',
          '/tmp/profile-a${Platform.pathSeparator}folder-sync',
          '/Users/alice/Library/Application Support/Ghost Messaging',
          '/Users/alice/Library/Caches/Ghost Messaging',
        ]),
      );
    });
  });

  group('Two synthetic profiles isolation', () {
    test('isolates DeskStore, FilesStore, FolderSync (personal + per-space), ClaudeTaskFiles, and helpers across restart and wipe', () async {
      final sandbox = Directory.systemTemp.createTempSync('uplink-profiles-');
      final homeDir = Directory('${sandbox.path}/home')..createSync();
      final defaultDir = Directory('${homeDir.path}/Library/Application Support/Ghost Messaging')..createSync(recursive: true);
      final profileADir = Directory('${sandbox.path}/profile-a')..createSync();
      final profileBDir = Directory('${sandbox.path}/profile-b')..createSync();
      final syncTargetA = Directory('${sandbox.path}/sync-a')..createSync();
      final syncTargetB = Directory('${sandbox.path}/sync-b')..createSync();
      final spaceSyncTargetA = Directory('${sandbox.path}/space-sync-a')..createSync();
      final spaceSyncTargetB = Directory('${sandbox.path}/space-sync-b')..createSync();

      final previousFiles = FilesStore.instance;
      final previousAppFolder = AppAccountProfiles.appFolder;
      final previousStandalone = Sms.standalone;
      final previousRecorder = CallRecorder.folderForTest;
      addTearDown(() {
        FilesStore.instance = previousFiles;
        AppAccountProfiles.appFolder = previousAppFolder;
        Sms.standalone = previousStandalone;
        CallRecorder.folderForTest = previousRecorder;
        DeskProfile.reset();
        FolderSync.useProfile(null);
        if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
      });

      // Plant a sentinel in the default profile and distinct folder-sync fixtures in each profile.
      final defaultSentinel = File('${defaultDir.path}/sentinel.txt')..writeAsStringSync('default-intact');
      final defaultSyncChoice = File('${defaultDir.path}/folder-sync/choice.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({'root': '${sandbox.path}/fixture-default'}));
      File('${profileADir.path}/folder-sync/choice.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({'root': syncTargetA.path}));
      File('${profileBDir.path}/folder-sync/choice.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({'root': syncTargetB.path}));

      final channel = VoiceChannel(seed: 'ab' * 32, name: 'Team Files', kind: SpaceKind.files);
      final spaceRoom = FileSeal.filesRoom(channel.seed);
      File('${profileADir.path}/folder-sync/space-$spaceRoom.json')
          .writeAsStringSync(jsonEncode({'root': spaceSyncTargetA.path, 'name': 'Team Files'}));
      File('${profileBDir.path}/folder-sync/space-$spaceRoom.json')
          .writeAsStringSync(jsonEncode({'root': spaceSyncTargetB.path, 'name': 'Team Files'}));

      // Launch both profiles and write data, cache, task logs, and helper state concurrently.
      final storeA = await DeskStore.forLaunch(macOS: false, keychain: false, folder: profileADir.path);
      final profileA = storeA.profile;
      final storeB = await DeskStore.forLaunch(macOS: false, keychain: false, folder: profileBDir.path);
      final profileB = storeB.profile;

      expect(storeA.dir.path, profileADir.path);
      expect(storeB.dir.path, profileBDir.path);

      final filesA = FilesStore.forProfile(profileA);
      final filesB = FilesStore.forProfile(profileB);
      final sample = _sampleFile('0123456789abcdef0123456789abcdef', 'report.txt');
      final cachedA = filesA.cachedPath(sample);
      final cachedB = filesB.cachedPath(sample);
      expect(cachedA, startsWith('${profileADir.path}/cache/space-files/'));
      expect(cachedB, startsWith('${profileBDir.path}/cache/space-files/'));
      expect(cachedA, isNot(cachedB));

      final syncA = FolderSync(profile: profileA)..load();
      final syncB = FolderSync(profile: profileB)..load();
      expect(syncA.root, syncTargetA.path);
      expect(syncB.root, syncTargetB.path);

      final spaceSyncA = FolderSync.forSpace(channel, profile: profileA)..load();
      final spaceSyncB = FolderSync.forSpace(channel, profile: profileB)..load();
      expect(spaceSyncA.root, spaceSyncTargetA.path);
      expect(spaceSyncB.root, spaceSyncTargetB.path);

      final tasksA = ClaudeTaskFiles(null, Assistant.claude, profileA);
      final tasksB = ClaudeTaskFiles(null, Assistant.claude, profileB);
      expect(tasksA.dir.path, '${profileADir.path}/claude-tasks');
      expect(tasksB.dir.path, '${profileBDir.path}/claude-tasks');

      await Future.wait([
        storeA.savePrefs({'profile': 'A'}),
        storeB.savePrefs({'profile': 'B'}),
        tasksA.write('task-1', [
          {'role': 'user', 'content': 'from A'}
        ]),
        tasksB.write('task-1', [
          {'role': 'user', 'content': 'from B'}
        ]),
        File(cachedA).create(recursive: true).then((f) => f.writeAsString('bytes-a')),
        File(cachedB).create(recursive: true).then((f) => f.writeAsString('bytes-b')),
      ]);

      // Helper paths follow the active profile.
      DeskProfile.activate(profileA);
      CallRecorder.folderForTest = null;
      expect(CallRecorder.folder().path, '${profileADir.path}/recordings');
      expect(HelperStore().root.path, '${profileADir.path}${Platform.pathSeparator}helpers');
      final changer = VoiceChanger.forTest(folder: null, base: Uri.parse('https://example.invalid'));
      changer.setClean(false);
      expect(File('${profileADir.path}/voicechanger/elevenlabs.json').existsSync(), isTrue);
      Directory('${profileADir.path}/recordings').createSync(recursive: true);
      File('${profileADir.path}/recordings/rec-a.mp4').writeAsStringSync('rec-a');
      Directory('${profileBDir.path}/recordings').createSync(recursive: true);
      File('${profileBDir.path}/recordings/rec-b.mp4').writeAsStringSync('rec-b');

      // "Restart" both profiles with fresh instances and verify persistence & isolation.
      final restartedStoreA = await DeskStore.forLaunch(macOS: false, keychain: false, folder: profileADir.path);
      final restartedStoreB = await DeskStore.forLaunch(macOS: false, keychain: false, folder: profileBDir.path);
      expect((await restartedStoreA.prefs())['profile'], 'A');
      expect((await restartedStoreB.prefs())['profile'], 'B');
      expect(await ClaudeTaskFiles(null, Assistant.claude, restartedStoreA.profile).read('task-1'), [
        {'role': 'user', 'content': 'from A'}
      ]);
      expect(await ClaudeTaskFiles(null, Assistant.claude, restartedStoreB.profile).read('task-1'), [
        {'role': 'user', 'content': 'from B'}
      ]);
      expect(File(FilesStore.forProfile(restartedStoreA.profile).cachedPath(sample)).readAsStringSync(), 'bytes-a');
      expect(File(FilesStore.forProfile(restartedStoreB.profile).cachedPath(sample)).readAsStringSync(), 'bytes-b');

      // Wipe profile A via AppAccountProfiles and FilesStore.wipe; verify profile B and default stay intact.
      Sms.standalone = true;
      DeskProfile.activate(restartedStoreA.profile);
      AppAccountProfiles.appFolder = restartedStoreA.dir.path;
      FilesStore.instance = FilesStore.forProfile(restartedStoreA.profile);
      await AppAccountProfiles(files: FilesStore.instance, networks: const []).wipe();

      expect(File(cachedA).existsSync(), isFalse);
      expect(Directory('${profileADir.path}/recordings').existsSync(), isFalse);

      // Profile B data, cache, task logs, sync settings, and recordings are completely untouched.
      expect((await restartedStoreB.prefs())['profile'], 'B');
      expect(File(cachedB).readAsStringSync(), 'bytes-b');
      expect(File('${profileBDir.path}/recordings/rec-b.mp4').readAsStringSync(), 'rec-b');
      expect(await ClaudeTaskFiles(null, Assistant.claude, restartedStoreB.profile).read('task-1'), [
        {'role': 'user', 'content': 'from B'}
      ]);
      expect((FolderSync(profile: restartedStoreB.profile)..load()).root, syncTargetB.path);

      // Default profile sentinel and sync fixture are untouched.
      expect(defaultSentinel.readAsStringSync(), 'default-intact');
      expect(jsonDecode(defaultSyncChoice.readAsStringSync())['root'], '${sandbox.path}/fixture-default');

      syncA.dispose();
      syncB.dispose();
      spaceSyncA.dispose();
      spaceSyncB.dispose();
    });

    test('FolderSync refuses active profile dirs as well as existing default protected dirs', () {
      final sandbox = Directory.systemTemp.createTempSync('uplink-protected-');
      addTearDown(() => sandbox.deleteSync(recursive: true));

      final home = '${sandbox.path}/home';
      final defaultApp = '$home/Library/Application Support/Ghost Messaging';
      final defaultMacCache = '$home/Library/Caches/Ghost Messaging';
      final profileDir = '${sandbox.path}/profile-a';
      final profileCache = '$profileDir/cache';
      final profileSync = '$profileDir${Platform.pathSeparator}folder-sync';
      final allowed = '$home/Documents/Notes';

      for (final path in [defaultApp, defaultMacCache, profileDir, profileCache, profileSync, allowed]) {
        Directory(path).createSync(recursive: true);
      }

      final profile = DeskProfile.fromEnvironment(
        env: {'HOME': home, 'GHOST_DESK_DIR': profileDir},
        isMacOS: true,
        isWindows: false,
        isIOS: false,
        localMac: false,
        review: false,
      );
      final protected = profile.protectedFolders(
        env: {'HOME': home, 'GHOST_DESK_DIR': profileDir},
        isMacOS: true,
        isWindows: false,
        isIOS: false,
        localMac: false,
        review: false,
      );

      String? why(String p) => FolderSyncEngine.whyNot(FolderSyncEngine.resolve(p) ?? p, home: home, own: protected);
      expect(why(profileDir), contains('its own files'));
      expect(why(profileCache), contains('its own files'));
      expect(why(profileSync), contains('its own files'));
      expect(why(defaultApp), contains('its own files'));
      expect(why(defaultMacCache), contains('its own files'));
      expect(why(allowed), isNull);

      // Live FolderSync.choose also blocks its active profile folder.
      final liveSync = FolderSync(profile: profile, home: () => home);
      addTearDown(liveSync.dispose);
      expect(liveSync.choose(profileDir), contains('its own files'));
      expect(liveSync.choose(profileCache), contains('its own files'));
    });

    test('FolderSync.useProfile rebinds singleton and per-space factories', () {
      final sandbox = Directory.systemTemp.createTempSync('uplink-spaces-');
      addTearDown(() => sandbox.deleteSync(recursive: true));

      final profileA = DeskProfile.resolve(folder: '${sandbox.path}/a');
      final profileB = DeskProfile.resolve(folder: '${sandbox.path}/b');
      final channel = VoiceChannel(seed: 'cd' * 32, name: 'Design', kind: SpaceKind.files);
      final room = FileSeal.filesRoom(channel.seed);

      File('${profileA.folderSyncDir.path}${Platform.pathSeparator}space-$room.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({'root': '${sandbox.path}/design-a', 'name': 'Design'}));
      File('${profileB.folderSyncDir.path}${Platform.pathSeparator}space-$room.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({'root': '${sandbox.path}/design-b', 'name': 'Design'}));

      FolderSync.useProfile(profileA);
      final spaceA = FolderSync.forSpace(channel)..load();
      expect(spaceA.root, '${sandbox.path}/design-a');

      FolderSync.useProfile(profileB);
      final spaceB = FolderSync.forSpace(channel)..load();
      expect(spaceB.root, '${sandbox.path}/design-b');
      expect(identical(spaceA, spaceB), isFalse);
    });
  });

  group('Startup error handling and default launch', () {
    testWidgets('inaccessible explicit profile stops startup, explains error, and leaves default untouched', (tester) async {
      final sandbox = Directory.systemTemp.createTempSync('uplink-inaccessible-');
      final notADir = File('${sandbox.path}/not-a-dir')..writeAsStringSync('blocked');
      final previousActive = DeskProfile.active;
      final previousAppFolder = AppAccountProfiles.appFolder;
      final previousModelFolder = Qwen.folder;
      final previousHttp = HttpOverrides.current;
      final previousNode = Net.p2pNode;
      final previousKeptBase = keptBase;
      final previousFiles = FilesStore.instance;
      addTearDown(() {
        DeskProfile.activate(previousActive);
        AppAccountProfiles.appFolder = previousAppFolder;
        Qwen.folder = previousModelFolder;
        HttpOverrides.global = previousHttp;
        Net.p2pNode = previousNode;
        keptBase = previousKeptBase;
        FilesStore.instance = previousFiles;
        FolderSync.useProfile(null);
        sandbox.deleteSync(recursive: true);
      });

      await tester.runAsync(() async {
        await expectLater(
          DeskStore.forLaunch(macOS: false, keychain: false, folder: notADir.path),
          throwsA(isA<DeskProfileUnavailable>()),
        );
        await expectLater(
          DeskStore.forLaunch(macOS: false, keychain: false, folder: '   '),
          throwsA(isA<DeskProfileUnavailable>()),
        );
        expect(DeskProfile.active, same(previousActive));

        // Also verify read-only parent directory is rejected when not running as root.
        if (!Platform.isWindows) {
          final readOnly = Directory('${sandbox.path}/ro')..createSync();
          Process.runSync('chmod', ['500', readOnly.path]);
          addTearDown(() => Process.runSync('chmod', ['700', readOnly.path]));
          final uid = Process.runSync('id', ['-u']).stdout.toString().trim();
          if (uid != '0') {
            await expectLater(
              DeskStore.forLaunch(macOS: false, keychain: false, folder: '${readOnly.path}/child'),
              throwsA(isA<DeskProfileUnavailable>()),
            );
          }
        }
      });

      AppAccountProfiles.appFolder = null;
      var servicesStarted = false;
      await tester.runAsync(() => desktopMain(
            folder: notADir.path,
            peers: const [],
            bonjour: false,
            updates: false,
            startServices: (_) async {
              servicesStarted = true;
              return () {};
            },
          ));
      await settle(tester);

      expect(servicesStarted, isFalse);
      expect(AppAccountProfiles.appFolder, isNull);
      expect(find.byType(StoreUnreadableNotice), findsOneWidget);
      expect(find.textContaining('selected profile folder'), findsOneWidget);
      expect(find.textContaining(notADir.path), findsOneWidget);
      expect(find.textContaining('Nothing in the default profile was opened or changed'), findsOneWidget);
    });

    testWidgets('desktopMain without an override uses default profile and binds profile-scoped stores', (tester) async {
      final sandbox = Directory.systemTemp.createTempSync('uplink-default-launch-');
      final defaultRoot = Directory('${sandbox.path}/default-profile')..createSync();
      final previousFiles = IOOverrides.current;
      final previousAppFolder = AppAccountProfiles.appFolder;
      final previousModelFolder = Qwen.folder;
      final previousRecorder = CallRecorder.folderForTest;
      final previousNode = Net.p2pNode;
      final previousHttp = HttpOverrides.current;
      final previousCalls = Sms.calls;
      final previousStandalone = Sms.standalone;
      final previousTexts = Sms.phoneTexts;
      final previousFilesStore = FilesStore.instance;
      final previousKeptBase = keptBase;
      final starts = <DesktopLaunch>[];

      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('ghost_desktop/updates'),
        (_) async => null,
      );
      CallRecorder.folderForTest = Directory('${defaultRoot.path}/recordings');
      SpaceHistory.instance.dirForTest = null;
      addTearDown(() {
        for (final start in starts) {
          start.desktop.updates?.dispose();
          start.desktop.calls.dispose();
          start.desktop.link.dispose();
        }
        IOOverrides.global = previousFiles;
        Sms.calls = previousCalls;
        Sms.standalone = previousStandalone;
        Sms.phoneTexts = previousTexts;
        HttpOverrides.global = previousHttp;
        Net.p2pNode = previousNode;
        AppAccountProfiles.appFolder = previousAppFolder;
        CallRecorder.folderForTest = previousRecorder;
        Qwen.folder = previousModelFolder;
        FilesStore.instance = previousFilesStore;
        keptBase = previousKeptBase;
        DeskProfile.reset();
        FolderSync.useProfile(null);
        sandbox.deleteSync(recursive: true);
      });

      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        IOOverrides.global = _SyntheticDefaultProfile(defaultRoot);
        try {
          await desktopMain(
            folder: '',
            peers: const [],
            bonjour: false,
            updates: false,
            startServices: (launch) async {
              starts.add(launch);
              return () {};
            },
          );
        } finally {
          IOOverrides.global = previousFiles;
        }
      });

      expect(starts, hasLength(1));
      final launch = starts.single;
      expect(launch.desktop.store.profile.isolated, isFalse);
      expect(launch.desktop.store.dir.path, defaultRoot.path);
      expect(DeskProfile.active?.isolated, isFalse);
      expect(AppAccountProfiles.appFolder, defaultRoot.path);
      await settle(tester);
      expect(find.byType(DesktopApp), findsOneWidget);
      expect(find.byType(StandaloneWelcome), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });

    test('GHOST_DESK_DIR in process environment isolates production constructors directly', () async {
      final envDir = Platform.environment[DeskProfile.envKey];
      if (envDir == null || envDir.isEmpty) {
        // Without GHOST_DESK_DIR in the test host environment, verify active fallback resolution.
        final temp = Directory.systemTemp.createTempSync('uplink-env-sim-');
        addTearDown(() => temp.deleteSync(recursive: true));
        final profile = DeskProfile.fromEnvironment(env: {'HOME': temp.path, DeskProfile.envKey: '${temp.path}/p1'});
        expect(profile.isolated, isTrue);
        expect(profile.dataDir.path, '${temp.path}/p1');
        expect(profile.cacheDir.path, '${temp.path}/p1/cache');
        return;
      }

      // Live subprocess verification mode: when invoked with GHOST_DESK_DIR set, verify every
      // production constructor resolves strictly inside GHOST_DESK_DIR.
      DeskProfile.reset();
      FolderSync.useProfile(null);

      final store = await DeskStore.forLaunch(macOS: Platform.isMacOS, keychain: false, folder: envDir);
      final profile = store.profile;
      expect(profile.isolated, isTrue);
      expect(store.dir.path, envDir);

      final files = FilesStore.forProfile(profile);
      final sample = _sampleFile('fedcba9876543210fedcba9876543210', 'probe.bin');
      final liveCached = FilesStore.instance.cachedPath(sample);
      expect(liveCached, startsWith('$envDir/cache/space-files/'));
      expect(files.cachedPath(sample), liveCached);

      final tasks = ClaudeTaskFiles();
      expect(tasks.dir.path, '$envDir/claude-tasks');

      final sync = FolderSync()..load();
      addTearDown(sync.dispose);
      final expectedSyncRoot = Platform.environment['UPLINK_TEST_EXPECTED_SYNC_ROOT'];
      if (expectedSyncRoot != null && expectedSyncRoot.isNotEmpty) {
        expect(sync.root, expectedSyncRoot);
      }

      keptBase = profile.keptCacheDir.path;
      addTearDown(() => keptBase = null);
      final spacesKept = await keptDir('spaces');
      expect(spacesKept?.path, startsWith('$envDir/cache'));

      // Write profile-specific artifacts so an external concurrent-process harness can verify isolation.
      final tag = Platform.environment['UPLINK_TEST_PROFILE_TAG'] ?? 'live';
      await store.savePrefs({'profile_tag': tag});
      await tasks.write('concurrent-task', [
        {'role': 'user', 'content': 'written-by-$tag'}
      ]);
      final cachedFile = File(liveCached)..createSync(recursive: true);
      cachedFile.writeAsStringSync('cached-by-$tag');
    });
  });
}
