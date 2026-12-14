import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/private_files.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/standalone/store_files.dart';

/// Secrets on Windows and Linux go to the computer's own vault (lib/desktop/system_vault.dart), and the plain files a
/// build before it left are moved in (the audit of 2026-12-14, Matt's finding: the recovery words were a plain file
/// there). A test on a Mac can't be Windows: the vault is the Keychain's channel answered here, and
/// [VaultFiles.markersForTest] says "Windows or Linux".
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Map<String, String> vault;
  var refuse = false;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('ghost-vault');
    vault = {};
    refuse = false;
    VaultFiles.markersForTest = true;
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
          vault.remove(account);
          return true;
      }
      return null;
    });
  });

  tearDown(() {
    VaultFiles.markersForTest = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_desktop/system'), null);
    dir.deleteSync(recursive: true);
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

  test('a vault that refuses: the file as before, and no older copy left in the vault to be read first', () async {
    final files = StandaloneFiles(dir, keychain: true);
    await files.writeSecret('account_words', 'old words');
    refuse = true;
    await files.writeSecret('account_words', words);
    expect(vault.containsKey('standalone-secret-account_words'), isFalse);
    expect(File('${dir.path}/secret-account_words.key').readAsStringSync(), words);
    expect(await files.readSecret('account_words'), words);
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
}
