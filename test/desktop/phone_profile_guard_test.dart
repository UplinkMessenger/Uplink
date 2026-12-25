import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/desktop/platform.dart';
import 'package:ghost_messaging/desktop/private_files.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/main.dart' as client;
import 'package:ghost_messaging/app/native_client.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/standalone.dart';
import 'package:ghost_messaging/standalone/unreadable.dart';
import 'package:ghost_messaging/voice/recorder.dart';

/// Both the optional companion-pairing check and the standalone profile
/// root live in this fixture. Never read an installed client's profile.
final class _ApplicationSupport extends IOOverrides {
  _ApplicationSupport(this.profile);

  final Directory profile;
  final requested = <String>[];

  @override
  Directory createDirectory(String path) {
    if (path.contains('/Library/Application Support/') || path.contains(r'\Ghost Messaging')) {
      requested.add(path);
      return profile;
    }
    return super.createDirectory(path);
  }
}

void main() {
  testWidgets('the iPhone entry point stops on unreadable message history before starting services', (tester) async {
    final root = Directory.systemTemp.createTempSync('iphone-launch-');
    final support = _ApplicationSupport(root);
    const kept = '{"history":1,"prefs":{"me_username":"local"}}';
    final store = File('${root.path}/standalone.json')..writeAsStringSync(kept);
    final originalPlatform = NativeClient.overrideForTest;
    final previousFiles = IOOverrides.current;
    final previousHttp = HttpOverrides.current;
    final previousVault = MacPlatform.useSystemVaultForTest;
    final previousMarkers = VaultFiles.markersForTest;
    final previousFolder = AppAccountProfiles.appFolder;
    final previousRecordings = CallRecorder.folderForTest;
    final calls = Sms.calls;
    MacPlatform.useSystemVaultForTest = false;
    VaultFiles.markersForTest = false;
    NativeClient.overrideForTest = NativeClient.iphone;
    CallRecorder.folderForTest = Directory('${root.path}/recordings');
    IOOverrides.global = support;
    addTearDown(() {
      IOOverrides.global = previousFiles;
      HttpOverrides.global = previousHttp;
      NativeClient.overrideForTest = originalPlatform;
      MacPlatform.useSystemVaultForTest = previousVault;
      VaultFiles.markersForTest = previousMarkers;
      AppAccountProfiles.appFolder = previousFolder;
      CallRecorder.folderForTest = previousRecordings;
      root.deleteSync(recursive: true);
    });
    expect(StandaloneCalls.defaultDir().path, root.path);
    expect(DeskStore.defaultDir().path, root.path);
    support.requested.clear();
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(client.main);
    await tester.pump();
    expect(support.requested, isNotEmpty);
    expect(AppAccountProfiles.appFolder, root.path);
    expect(tester.widget<StoreUnreadableNotice>(find.byType(StoreUnreadableNotice)).device, 'iPhone');
    expect(find.byType(client.GhostMessagingApp), findsNothing);
    expect(Sms.calls, same(calls));
    expect(store.readAsStringSync(), kept);
    expect(File('${root.path}/identity.key').existsSync(), isFalse);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
