// Work done as the app starts: checking a downloaded helper's bytes and deriving the account's keys.
// The Mac has a native way for both, which must agree with the portable one. Off a Mac that comparison is not made.
import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_crypto/account_crypto.dart';
import 'package:ghost_messaging/account/apple_seed.dart';
import 'package:ghost_messaging/inbox/helper_store.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/platform_info.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const system = MethodChannel('ghost_desktop/system');
  const sms = MethodChannel('ghost_messaging/sms');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() {
    messenger.setMockMethodCallHandler(system, null);
    messenger.setMockMethodCallHandler(sms, null);
  });

  test('the Mac checks helper bytes on every start and retries an unavailable check portably', () async {
    if (!PlatformInfo.isMacOS) return;
    final folder = await Directory.systemTemp.createTemp('uplink-helper-verify-');
    addTearDown(() => folder.delete(recursive: true));
    final bytes = List.generate(270000, (i) => i % 251);
    final digest = sha256.convert(bytes).toString();
    final pin = HelperPin(file: 'test-helper', version: 'v1', sha256: digest, bytes: bytes.length);
    final file = File('${folder.path}/signal/$digest/test-helper');
    await file.create(recursive: true);
    await file.writeAsBytes(bytes);
    var checks = 0, downloads = 0;
    final store = HelperStore(
      root: folder,
      platform: 'mac-arm64',
      pins: {'mac-arm64/signal': pin},
      fetch: (url, path, {most, required got, required stop}) async {
        downloads++;
        throw const FileSystemException('offline');
      },
    );
    messenger.setMockMethodCallHandler(system, (call) async {
      if (call.method != 'helperSha256') return null;
      expect((call.arguments as Map)['path'], file.path);
      checks++;
      if (checks == 2) throw MissingPluginException();
      if (checks == 3) return 'malformed';
      return sha256.convert(await file.readAsBytes()).toString();
    });
    for (var i = 0; i < 3; i++) {
      expect(await store.ensure('signal'), file.path);
    }
    expect(downloads, 0);
    await file.writeAsBytes(bytes.reversed.toList());
    expect(await store.ensure('signal'), isNull);
    expect(checks, 4);
    expect(downloads, 1);
    expect(await file.exists(), isFalse);
  });

  test('Mac account setup matches the portable reader and returns a fresh buffer', () {
    for (final byte in [0, 1, 128, 255]) {
      final words = AccountCrypto.wordsOf(List.filled(16, byte));
      final first = macAccountSeed(words);
      if (!PlatformInfo.isMacOS) {
        expect(first, isNull);
        continue;
      }
      final expected = AccountCrypto.seedOf(words);
      expect(first, expected);
      first!.fillRange(0, first.length, 0);
      expect(macAccountSeed(words), expected);
    }
  });

  test('concurrent account startup preserves outputs and rechecks the current account', () async {
    final me = Me.forTest();
    var words = AccountCrypto.wordsOf(List.filled(16, 1));
    messenger.setMockMethodCallHandler(
      sms,
      (call) async =>
          call.method == 'secretRead' && (call.arguments as Map)['name'] == 'account_words' ? words.join(' ') : null,
    );
    final keys = await Future.wait([me.mineKey(), me.mineKey(), me.mineKey()]);
    expect(keys, everyElement(equals(Me.mineKeyOf(words))));
    expect(identical(keys[0], keys[1]), isFalse);
    words = AccountCrypto.wordsOf(List.filled(16, 2));
    expect(await me.mineKey(), Me.mineKeyOf(words));
    words = [];
    expect(await me.mineKey(), isNull);
  });

  test('forgetting the account cancels a pending startup read', () async {
    final me = Me.forTest();
    final secret = Completer<String>();
    messenger.setMockMethodCallHandler(sms, (call) async => secret.future);
    final result = me.mineKey();
    me.forgetCurlKey();
    secret.complete(AccountCrypto.wordsOf(List.filled(16, 3)).join(' '));
    expect(await result, isNull);
  });
}
