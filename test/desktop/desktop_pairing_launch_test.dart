// A computer already paired with a phone starts up, as each kind of profile it can have, one with a locked keychain
// among them (desktopMain in lib/desktop/main.dart). The phone is never dialled.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/desktop/desk_texts.dart';
import 'package:ghost_messaging/desktop/link/link.dart';
import 'package:ghost_messaging/desktop/main.dart';
import 'package:ghost_messaging/desktop/own_calls.dart';
import 'package:ghost_messaging/desktop/platform.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/standalone.dart';
import 'package:ghost_messaging/standalone/unreadable.dart';
import 'package:ghost_messaging/voice/recorder.dart';

import '../support/list_harness.dart';

enum _Profile { companion, adopted, named, locked }

void main() {
  for (final profile in _Profile.values) {
    testWidgets('a paired desktop starts with the ${profile.name} profile without dialing the phone', (tester) async {
      final root = Directory.systemTemp.createTempSync('desktop-paired-');
      var expansions = 0;
      final appFolder = AppAccountProfiles.appFolder;
      final modelFolder = Qwen.folder;
      final recorder = CallRecorder.folderForTest;
      final savedCalls = Sms.calls;
      final standalone = Sms.standalone, texts = Sms.phoneTexts;
      final node = Net.p2pNode;
      final http = HttpOverrides.current;
      final boots = <DesktopLaunch>[];
      final store = DeskStore(root, keychain: false);
      final pairing = PairedPhone(
        id: 'pair-local',
        name: 'Fixture phone',
        key: Uint8List.fromList(List.generate(32, (i) => i)),
        mode: 'both',
        relay: 'wss://relay.invalid/ws',
        since: DateTime.utc(2026, 1, 1),
      );
      Sms.standalone = false;
      Sms.phoneTexts = false;
      CallRecorder.folderForTest = Directory('${root.path}/recordings');
      addTearDown(() {
        for (final boot in boots) {
          boot.desktop.calls.dispose();
          boot.desktop.link.dispose();
        }
        if (Sms.calls case final DeskTexts combined) combined.own.close();
        AppAccountProfiles.appFolder = appFolder;
        Qwen.folder = modelFolder;
        CallRecorder.folderForTest = recorder;
        Net.p2pNode = node;
        Sms.calls = savedCalls;
        Sms.standalone = standalone;
        Sms.phoneTexts = texts;
        HttpOverrides.global = http;
        if (root.existsSync()) root.deleteSync(recursive: true);
      });
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        await store.save(pairing);
        if (profile == _Profile.adopted) {
          final own = Directory('${root.path}/own');
          await DeskOwnCalls.adopt(own, {'scalar': NetCrypto.hex(NetKeys.generate().scalar)}, keychain: false);
        }
        if (profile == _Profile.named) {
          final mine = StandaloneCalls(Directory('${root.path}/standalone'), keychain: false);
          await mine.load();
          await mine.invokeMethod('setPref', {'key': 'me_username', 'value': 'robin'});
          await mine.flushed();
          await mine.chats.close();
        }
        await desktopMain(
          folder: root.path,
          updates: false,
          splashWindow: (
            inset: () async => profile == _Profile.companion ? 24.0 : 0.0,
            expand: () async {
              expansions++;
              return false; // A window without expansion support must still show the app.
            },
          ),
          startServices: (launch) async {
            boots.add(launch);
            if (profile == _Profile.locked) throw const KeychainUnavailable();
            // Match the local half of PhoneLink.start. A missing pairing here
            // signals an unpair and would schedule a desktop restart.
            launch.desktop.link.phone = await launch.desktop.store.load();
            return () {};
          },
        );
      });
      final boot = boots.single;
      expect(expansions, profile == _Profile.companion ? 1 : 0);
      expect(boot.desktop.link.online, isFalse);
      if (profile != _Profile.locked) expect(boot.desktop.link.phone?.name, pairing.name);
      expect(boot.desktop.store.dir.path, root.path);
      expect(boot.alone, profile == _Profile.named);
      expect(Sms.standalone, profile == _Profile.named);
      expect(Sms.phoneTexts, profile == _Profile.named);
      if (profile == _Profile.adopted) {
        expect(boot.own, isA<DeskOwnCalls>());
        expect(Sms.calls, same(boot.own));
        expect(DeskOwnCalls.adoptedIn(boot.ownDir), isTrue);
      } else if (profile == _Profile.named) {
        expect(boot.desktop.state.choice('me_username', ''), 'robin');
        expect((Sms.calls as DeskTexts).link, same(boot.desktop.calls));
      } else {
        expect(boot.own, isNull);
        expect(Sms.calls, same(boot.desktop.calls));
      }
      await settle(tester);
      if (profile == _Profile.companion) {
        expect(find.byKey(const ValueKey('tldr-edit')), findsOneWidget);
        expect(find.byKey(const ValueKey('tldr-switch')), findsNothing);
        final edit = tester.getRect(find.byKey(const ValueKey('tldr-edit')));
        final more = tester.getRect(find.byKey(const ValueKey('tldr-more')));
        expect(edit.right, lessThanOrEqualTo(more.left));
        expect(more.right, lessThanOrEqualTo(800));
      }
      if (profile == _Profile.locked) {
        expect(tester.widget<StoreUnreadableNotice>(find.byType(StoreUnreadableNotice)).keychain, isTrue);
        expect(find.byType(DesktopApp), findsNothing);
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
      await tester.runAsync(() async {
        await Sms.instance.prefsWritten();
        await boot.desktop.store.flushPrefs();
        if (Sms.calls case final DeskTexts combined) await combined.own.flushed();
        expect((await store.load())?.name, pairing.name);
      });
    });
  }
}
