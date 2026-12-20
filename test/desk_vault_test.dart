import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/platform.dart';
import 'package:ghost_messaging/desktop/private_files.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/desktop/system_vault.dart';
import 'package:ghost_messaging/standalone/store_files.dart';

/// Secrets on Windows and Linux go to the computer's own vault (lib/desktop/system_vault.dart), and the plain files a
/// build before it left are moved in (the audit of 2026-12-14, Matt's finding: the recovery words were a plain file
/// there). Tests mock both [SystemVault] (for Windows/Linux) and the `ghost_desktop/system` channel (for macOS) so
/// Linux test runs never touch the host's real keyring.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Map<String, String> vault;
  var usable = true;
  var refuse = false;
  var failDelete = false;
  Future<void> Function(String op, String account)? vaultHook;

  setUp(() {
    PrivateFiles.resetOverrides();
    SystemVault.resetForTest();
    dir = Directory.systemTemp.createTempSync('ghost-vault');
    vault = {};
    usable = true;
    refuse = false;
    failDelete = false;
    vaultHook = null;
    VaultFiles.markersForTest = true;
    MacPlatform.useSystemVaultForTest = true;
    SystemVault.usableForTest = () async => usable;
    SystemVault.readForTest = (account) async {
      if (vaultHook != null) await vaultHook!('read', account);
      return vault[account];
    };
    SystemVault.writeForTest = (account, value) async {
      if (vaultHook != null) await vaultHook!('write', account);
      if (refuse) return false;
      vault[account] = value;
      return true;
    };
    SystemVault.deleteForTest = (account) async {
      if (vaultHook != null) await vaultHook!('delete', account);
      if (failDelete) return false;
      vault.remove(account);
      return true;
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_desktop/system'), (call) async {
      final a = Map<String, Object?>.from(call.arguments as Map);
      final account = a['account'] as String;
      switch (call.method) {
        case 'keyWrite':
          if (refuse) return false;
          vault[account] = a['value'] as String;
          return true;
        case 'keyRead':
          return vault[account];
        case 'keyDelete':
          if (failDelete) return false;
          vault.remove(account);
          return true;
      }
      return null;
    });
  });

  tearDown(() {
    PrivateFiles.resetOverrides();
    VaultFiles.markersForTest = null;
    MacPlatform.useSystemVaultForTest = null;
    SystemVault.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_desktop/system'), null);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  const words = 'abandon ability able about above absent absorb abstract absurd abuse access accident';

  test('the recovery words go to the vault; the folder holds only a marker', () async {
    final files = StandaloneFiles(dir, keychain: true);
    await files.writeSecret('account_words', words);
    expect(vault['standalone-secret-account_words'], words);
    final f = File('${dir.path}/secret-account_words.key');
    expect(f.readAsStringSync(), VaultFiles.marker);
    expect(await files.readSecret('account_words'), words);
    await files.deleteSecret('account_words');
    expect(vault, isEmpty);
    expect(f.existsSync(), isFalse);
  });

  test('words a build before left in the folder are moved in on the first read', () async {
    final f = File('${dir.path}/secret-account_words.key')..writeAsStringSync(words);
    File('${dir.path}/identity.key').writeAsStringSync('ab' * 32);
    final files = StandaloneFiles(dir, keychain: true);
    expect(await files.readSecret('account_words'), words);
    expect(vault['standalone-secret-account_words'], words);
    expect(f.readAsStringSync(), VaultFiles.marker, reason: 'nothing of the words left in the file');
    expect(await files.readIdentity(), 'ab' * 32);
    expect(File('${dir.path}/identity.key').readAsStringSync(), VaultFiles.marker);
    expect(vault.values, contains('ab' * 32));
    // And read again, from the vault.
    expect(await StandaloneFiles(dir, keychain: true).readSecret('account_words'), words);
  });

  test('a refused vault write preserves the previous protected value through restart', () async {
    final files = StandaloneFiles(dir);
    await files.writeSecret('account_words', 'old words');
    refuse = true;
    await expectLater(files.writeSecret('account_words', words), throwsA(isA<KeychainUnavailable>()));
    await expectLater(files.writeIdentity('ab' * 32), throwsA(isA<KeychainUnavailable>()));
    expect(File('${dir.path}/identity.key').existsSync(), isFalse);
    expect(File('${dir.path}/secret-account_words.key').readAsStringSync(), VaultFiles.marker);
    expect(await StandaloneFiles(dir).readSecret('account_words'), 'old words');
    refuse = false;
    await files.writeSecret('account_words', words);
    expect(await StandaloneFiles(dir).readSecret('account_words'), words);
  });

  test('a migration needs verified readback before removing the only legacy copy', () async {
    final f = File('${dir.path}/secret-account_words.key')..writeAsStringSync(words);
    SystemVault.writeForTest = (_, _) async => true;
    await expectLater(StandaloneFiles(dir).readSecret('account_words'), throwsA(isA<KeychainUnavailable>()));
    expect(f.readAsStringSync(), words);
  });

  test('Apple Keychain refusal cannot replace an old secret or create a file', () async {
    MacPlatform.useSystemVaultForTest = false;
    VaultFiles.markersForTest = false;
    final files = StandaloneFiles(dir);
    await files.writeSecret('account_words', 'old');
    refuse = true;
    await expectLater(files.writeSecret('account_words', words), throwsA(isA<KeychainUnavailable>()));
    expect(await StandaloneFiles(dir).readSecret('account_words'), 'old');
    expect(File('${dir.path}/secret-account_words.key').existsSync(), isFalse);
  });

  test('iOS updates in place and uses only this device for new and replaced items', () {
    final native = File('ios/Runner/DeskChannels.swift').readAsStringSync().split('private static func keychain(write').last.split('private static func keychain(delete').first;
    expect(native, contains('SecItemUpdate'));
    expect(native, contains('kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly'));
    expect(native, contains('errSecItemNotFound'));
    expect(native, isNot(contains('SecItemDelete')));
  });

  test('a marker with nothing in the vault (a keyring locked) is said, not taken for no identity', () async {
    final files = StandaloneFiles(dir, keychain: true);
    await files.writeIdentity('cd' * 32);
    vault.clear();
    await expectLater(files.readIdentity(), throwsA(isA<VaultUnreadable>()));
    expect(File('${dir.path}/identity.key').readAsStringSync(), VaultFiles.marker, reason: 'nothing written over it');
  });

  test('without the vault (a build of one\'s own) nothing changes: the closed file', () async {
    final files = StandaloneFiles(dir, keychain: false);
    await files.writeSecret('account_words', words);
    expect(vault, isEmpty);
    expect(File('${dir.path}/secret-account_words.key').readAsStringSync(), words);
  });

  test('a Mac (no markers): the Keychain takes it and the folder\'s copy goes', () async {
    MacPlatform.useSystemVaultForTest = false;
    VaultFiles.markersForTest = false;
    final f = File('${dir.path}/secret-account_words.key')..writeAsStringSync('older');
    final files = StandaloneFiles(dir, keychain: true);
    await files.writeSecret('account_words', words);
    expect(vault['standalone-secret-account_words'], words);
    expect(f.existsSync(), isFalse);
  });

  test('a paired phone\'s key kept in the file before is moved to the vault', () async {
    final key = base64.encode(List.filled(32, 9));
    File('${dir.path}/pairing.json').writeAsStringSync(jsonEncode({'id': 'p', 'name': 'Phone', 'mode': 'both', 'relay': '', 'since': 0, 'key': key}));
    final store = DeskStore(dir, keychain: true);
    final p = await store.load();
    expect(p, isNotNull);
    expect(base64.encode(p!.key), key);
    final kept = jsonDecode(File('${dir.path}/pairing.json').readAsStringSync()) as Map;
    expect(kept.containsKey('key'), isFalse, reason: 'the key out of the file');
    expect(vault.values, contains(key));
    expect(base64.encode((await DeskStore(dir, keychain: true).load())!.key), key);
  });

  test('plaintext pairing with both key and link migrates into the system vault and clears from vault', () async {
    final key = base64.encode(List.generate(32, (i) => i + 1));
    final link = base64.encode(List.generate(32, (i) => 200 - i));
    File('${dir.path}/pairing.json').writeAsStringSync(jsonEncode({'id': 'p2', 'name': 'Pixel', 'mode': 'both', 'relay': 'wss://r', 'since': 42, 'key': key, 'link': link}));
    final store = DeskStore(dir, keychain: true);
    final loaded = await store.load();
    expect(loaded, isNotNull);
    expect(base64.encode(loaded!.key), key);
    expect(base64.encode(loaded.link!), link);

    final kept = jsonDecode(File('${dir.path}/pairing.json').readAsStringSync()) as Map;
    expect(kept.containsKey('key'), isFalse);
    expect(kept.containsKey('link'), isFalse);
    expect(kept['linked'], isTrue);
    expect(vault, {'pairing-key': key, 'pairing-link': link});

    await store.clear();
    expect(vault, isEmpty);
    expect(File('${dir.path}/pairing.json').existsSync(), isFalse);
    expect(await DeskStore(dir, keychain: true).load(), isNull);
  });

  test('clear overlapping a slow load migration does not deadlock or resurrect the pairing', () async {
    final key = base64.encode(List.filled(32, 7));
    File('${dir.path}/pairing.json').writeAsStringSync(jsonEncode({'id': 'p3', 'name': 'Phone', 'mode': 'both', 'relay': '', 'since': 0, 'key': key}));

    final writeStarted = Completer<void>();
    final releaseWrite = Completer<void>();
    vaultHook = (op, account) async {
      if (op == 'write' && account == 'pairing-key' && !writeStarted.isCompleted) {
        writeStarted.complete();
        await releaseWrite.future;
      }
    };

    final store = DeskStore(dir, keychain: true);
    final loading = store.load();
    await writeStarted.future;
    final clearing = store.clear();
    releaseWrite.complete();
    await Future.wait([loading, clearing]);

    expect(vault, isEmpty);
    expect(File('${dir.path}/pairing.json').existsSync(), isFalse);
    expect(await DeskStore(dir, keychain: true).load(), isNull);
  });

  test('DeskStore.clear surfaces system vault deletion failures while still removing pairing.json', () async {
    final key = base64.encode(List.filled(32, 5));
    File('${dir.path}/pairing.json').writeAsStringSync(jsonEncode({'id': 'p4', 'name': 'Phone', 'mode': 'both', 'relay': '', 'since': 0, 'key': key}));
    final store = DeskStore(dir, keychain: true);
    await store.load();
    expect(vault['pairing-key'], key);

    failDelete = true;
    await expectLater(store.clear(), throwsA(isA<DeskStoreException>()));
    expect(File('${dir.path}/pairing.json').existsSync(), isFalse);
  });

  test('unavailable system vault preserves legacy plaintext pairing and clears quietly', () async {
    usable = false;
    final key = base64.encode(List.filled(32, 11));
    File('${dir.path}/pairing.json').writeAsStringSync(jsonEncode({'id': 'p5', 'name': 'Phone', 'mode': 'both', 'relay': '', 'since': 0, 'key': key}));
    final store = DeskStore(dir, keychain: true);
    await expectLater(store.load(), throwsA(isA<KeychainUnavailable>()));
    final kept = jsonDecode(File('${dir.path}/pairing.json').readAsStringSync()) as Map;
    expect(kept['key'], key);
    expect(vault, isEmpty);

    await store.clear();
    expect(File('${dir.path}/pairing.json').existsSync(), isFalse);
    expect(await store.load(), isNull);
  });
}
