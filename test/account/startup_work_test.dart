// Work done as the app starts: checking a downloaded helper's bytes and deriving the account's keys.
import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_crypto/account_crypto.dart';
import 'package:ghost_messaging/inbox/helper_store.dart';
import 'package:ghost_messaging/me/me.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const sms = MethodChannel('ghost_messaging/sms');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() {
    messenger.setMockMethodCallHandler(sms, null);
  });

  test('a helper\'s bytes are checked on every start', () async {
    final folder = await Directory.systemTemp.createTemp('uplink-helper-verify-');
    addTearDown(() => folder.delete(recursive: true));
    final bytes = List.generate(270000, (i) => i % 251);
    final digest = sha256.convert(bytes).toString();
    final pin = HelperPin(file: 'test-helper', version: 'v1', sha256: digest, bytes: bytes.length);
    final file = File('${folder.path}/signal/$digest/test-helper');
    await file.create(recursive: true);
    await file.writeAsBytes(bytes);
    var downloads = 0;
    final store = HelperStore(
      root: folder,
      platform: 'mac-arm64',
      pins: {'mac-arm64/signal': pin},
      fetch: (url, path, {most, required got, required stop}) async {
        downloads++;
        throw const FileSystemException('offline');
      },
    );
    for (var i = 0; i < 3; i++) {
      expect(await store.ensure('signal'), file.path);
    }
    expect(downloads, 0);
    await file.writeAsBytes(bytes.reversed.toList());
    expect(await store.ensure('signal'), isNull);
    expect(downloads, 1);
    expect(await file.exists(), isFalse);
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
