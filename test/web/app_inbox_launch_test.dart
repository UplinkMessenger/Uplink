// Two steps of the launch in lib/main.dart. A phone's own store that cannot be read stops with a notice and is left as
// it was, and the chat networks start one after another, never one turned off meanwhile.
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/desktop/platform.dart';
import 'package:ghost_messaging/desktop/private_files.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/main.dart' show openStandalonePhone, startAppInbox;
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/standalone.dart';
import 'package:ghost_messaging/standalone/unreadable.dart';
import 'package:ghost_messaging/ui/assistant/claude_settings.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/voice/space_groups.dart';

import '../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../support/unreadable_store.dart';

class _OfflineNetwork extends FakeNetwork {
  _OfflineNetwork(String id, this.events) : super(id, id, [], {});
  final List<String> events;

  @override
  InboxState get state => InboxState.unavailable;
  @override
  Future<void> start(AppState app) async {
    events.add(id);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late File profile;
  final folder = AppAccountProfiles.appFolder;
  final calls = Sms.calls;
  final standalone = Sms.standalone;
  final systemVault = MacPlatform.useSystemVaultForTest;
  final markers = VaultFiles.markersForTest;
  const data = '{"prefs":{"me_username":"local"}}';
  setUp(() {
    dir = Directory.systemTemp.createTempSync('uplink-standalone-start-');
    profile = File('${dir.path}/standalone.json')..writeAsStringSync(data);
  });
  tearDown(() {
    final current = Sms.calls;
    if (current is StandaloneCalls && !identical(current, calls)) current.close();
    Sms.calls = calls;
    Sms.standalone = standalone;
    AppAccountProfiles.appFolder = folder;
    MacPlatform.useSystemVaultForTest = systemVault;
    VaultFiles.markersForTest = markers;
    dir.deleteSync(recursive: true);
  });

  testWidgets('a readable phone store supplies the same profile to services and account management', (tester) async {
    await tester.runAsync(() async {
      expect(await openStandalonePhone(dir, keychain: false), isTrue);
      expect(Sms.standalone, isTrue);
      expect(AppAccountProfiles.appFolder, dir.path);
      final prefs = await (Sms.calls as StandaloneCalls).invokeMethod<Map>('prefs');
      expect(prefs?['me_username'], 'local');
    });
    expect(find.byType(StoreUnreadableNotice), findsNothing);
  });

  for (final refused in [false, true]) {
    testWidgets('phone launch stops on ${refused ? "keychain refusal" : "conversations it cannot open"} without replacing the profile', (
      tester,
    ) async {
      final methods = <String>[];
      MacPlatform.useSystemVaultForTest = false;
      VaultFiles.markersForTest = false;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_desktop/system'), (call) async {
        methods.add(call.method);
        if (call.method == 'keyWrite') return false;
        return null;
      });
      final unreadable = refused ? null : UnreadableStore(dir);
      final opened = await tester.runAsync(() => openStandalonePhone(dir, keychain: refused));
      await tester.pump();
      expect(opened, isFalse);
      expect(Sms.calls, same(calls));
      final notice = tester.widget<StoreUnreadableNotice>(find.byType(StoreUnreadableNotice));
      expect(notice.device, 'iPhone');
      expect(notice.keychain, refused);
      if (unreadable != null) return unreadable.expectUntouched();
      expect(profile.readAsStringSync(), data);
      expect(File('${dir.path}/identity.key').existsSync(), isFalse);
      expect(methods.where((m) => m == 'keyWrite'), hasLength(1));
    });
  }

  testWidgets('desktop inbox registers controls first and honors switches changed during a staggered launch', (tester) async {
    final previous = FilesStore.instance;
    final events = <String>[];
    final first = _OfflineNetwork('first', events);
    final second = _OfflineNetwork('second', events);
    final last = _OfflineNetwork('last', events);
    Inbox.instance = Inbox.of([first, second, last]);
    FilesStore.instance = FilesStore.forTest(data: dir, base: null, signer: KeysSigner(NetKeys.generate()));
    addTearDown(() {
      SettingsSources.remove(inboxSettingsSections);
      SettingsSources.remove(claudeSettingsSections);
      SpaceGroups.instance.reset();
      Inbox.instance = null;
      FilesStore.instance = previous;
    });
    final app = AppState()
      ..set('space_groups', '{"groups":[{"id":"1","n":"Team"}],"of":{"seed":"1"}}')
      ..set('inbox_on_first', 'on')
      ..set('inbox_on_second', 'on')
      ..set('inbox_on_last', 'on');
    final started = startAppInbox(app, launchDelay: const Duration(milliseconds: 150), launchSpacing: const Duration(milliseconds: 300));
    await tester.pump();
    expect(events, isEmpty);
    expect(SpaceGroups.instance.groupOf('seed'), '1');
    expect(SettingsSources.watched, containsAll([first, second, last]));
    expect(SettingsSources.around([]).map((s) => s.id), containsAll(['connections', 'inbox-first', 'inbox-second']));
    await tester.pump(const Duration(milliseconds: 150));
    expect(events, ['first']);
    app.set('inbox_on_second', 'off');
    await tester.pump(const Duration(milliseconds: 600));
    await started;
    expect(events, ['first', 'last']);
    expect(app.choice('inbox_on_second', ''), 'off');
  });
}
