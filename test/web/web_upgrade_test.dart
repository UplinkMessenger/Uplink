import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/standalone/standalone.dart';
import 'package:ghost_messaging/web/app.dart';
import 'package:ghost_messaging/web/browser.dart';
import 'package:ghost_messaging/web/store.dart';

import '../support/chat_words.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a second tab takes over a 0.16.6 profile with its history and draft intact', () async {
    for (final name in ['ghost_desktop/system', 'ghost_messaging/sms']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
    const path = 'test/upgrade_v0166/recording/messages';
    final expected = jsonDecode(File('$path/observed.json').readAsStringSync()) as Map;
    final profile = MemoryBrowserProfile();
    await profile.store.writeSealed('identity', File('$path/maya/identity.key').readAsStringSync());
    await profile.store.writeSealed('state', File('$path/maya/standalone.json').readAsStringSync());
    final first = MemoryBrowser(profile: profile), second = MemoryBrowser(profile: profile);
    final before = Sms.calls;
    addTearDown(() => Sms.calls = before);

    Future<StandaloneCalls> open(MemoryBrowser tab) async {
      final calls = StandaloneCalls.on(WebStandaloneStore(await tab.openStore()));
      await calls.load();
      Sms.calls = calls;
      addTearDown(() async {
        await calls.chats.close();
        calls.close();
        if (identical(UsernameChats.app, calls.chats)) UsernameChats.app = null;
        await pumpEventQueue(times: 3);
        await calls.chats.seat.end();
      });
      expect(await calls.invokeMethod<Map>('netIdentity'), expected['identity']);
      expect(calls.chats.withAddress('@jo')!.draft, 'Hello Jo');
      for (final thread in expected['threads'] as List) {
        expect(await calls.chats.messages(thread['id'] as int, 0), thread['messages']);
      }
      return calls;
    }

    expect(await first.holdTab(onAsked: letGo), isNotNull);
    final old = await open(first);
    expect(await second.holdTab(onAsked: letGo), isNull);
    await old.chats.textIn('@sam', 'before the switch', 1700000000000);
    await second.takeTab(onAsked: letGo);
    expect(old.closed, isTrue);
    expect(profile.store.closed, isTrue);
    // A new connection to the same records, as if opening IndexedDB again.
    profile.store = MemoryBrowserStore()..sealed.addAll(profile.store.sealed);
    final current = await open(second);
    final sam = current.chats.withAddress('@sam')!;
    expect(sam.last!.body, 'before the switch');
  });
}
