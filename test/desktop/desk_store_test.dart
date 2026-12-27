import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_lock/app_lock.dart';
import 'package:ghost_messaging/desktop/link/link.dart';
import 'package:ghost_messaging/desktop/platform.dart';
import 'package:ghost_messaging/desktop/private_files.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/desktop/system_vault.dart';
import 'package:ghost_messaging/standalone/standalone.dart';
import 'package:ghost_messaging/standalone/store_files.dart';

/// Where a computer keeps its pairing with the phone and its choices between runs (lib/desktop/store.dart): the
/// pairing's keys in the Keychain where it takes them, and in the file only for explicit development profiles; the file and the folder
/// the person's alone; what was written read back the same; the choices written once for a run of changes, the newest
/// kept. Losing a pairing here means pairing the phone again, and a key left readable is a pairing anyone could copy.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const system = MethodChannel('ghost_desktop/system');
  late Directory dir;
  late Map<String, String> keychain;
  late bool keychainTakes;
  bool? signingTeam;
  Future<void> Function(String method, Map<String, Object?> args)? keychainHook;

  setUp(() {
    PrivateFiles.resetOverrides();
    SystemVault.resetForTest();
    MacPlatform.useSystemVaultForTest = false;
    VaultFiles.markersForTest = false;
    dir = Directory.systemTemp.createTempSync('desk-store-');
    keychain = {};
    keychainTakes = true;
    signingTeam = null;
    keychainHook = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(system, (call) async {
      final a = (call.arguments as Map?)?.cast<String, Object?>() ?? const {};
      if (keychainHook != null) await keychainHook!(call.method, a);
      switch (call.method) {
        case 'hasSigningTeam':
          return signingTeam;
        case 'keyRead':
          return keychain[a['account']];
        case 'keyWrite':
          if (!keychainTakes) return false;
          keychain['${a['account']}'] = '${a['value']}';
          return true;
        case 'keyDelete':
          return keychain.remove(a['account']) != null;
      }
      return null;
    });
  });

  tearDown(() {
    PrivateFiles.resetOverrides();
    MacPlatform.useSystemVaultForTest = null;
    VaultFiles.markersForTest = null;
    SystemVault.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(system, null);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  final key = Uint8List.fromList(List.generate(32, (i) => i));
  final link = Uint8List.fromList(List.generate(32, (i) => 255 - i));
  PairedPhone phone({Uint8List? withLink}) => PairedPhone(
    id: 'pair-1',
    name: 'Pixel 9',
    key: key,
    mode: 'both',
    relay: 'wss://relay.example/ws',
    since: DateTime.fromMillisecondsSinceEpoch(1765400000000),
    host: '192.168.1.20',
    port: 8765,
    link: withLink,
  );

  Map<String, Object?> file() => jsonDecode(File('${dir.path}/pairing.json').readAsStringSync()) as Map<String, Object?>;

  test('Mac room joins share a checkpoint and normal Quit drains the latest snapshot', () async {
    if (!Platform.isMacOS) return;
    final store = DeskStore(dir);
    final file = File('${dir.path}/prefs.json');
    final values = {'theme': 'dark', 'cold': 'q' * 200000};
    await store.savePrefs(values);
    final original = await file.readAsString();
    Future<void> change(String key, String value) {
      values[key] = value;
      return store.savePrefs(values, changedKey: key);
    }
    final first = change('hub_room_at|a|one', '10');
    await Future<void>.delayed(const Duration(milliseconds: 260));
    expect(change('analytics_queue', '[]'), same(first));
    expect(change('relay_host_activity', '[]'), same(first));
    expect(change('hub_room_at|a|one', '11'), same(first));
    expect(change('hub_room_at|b|two', '20'), same(first));
    expect(await file.readAsString(), original);
    expect(await store.prefs(), values);
    final expected = Map.of(values);
    values['theme'] = 'not saved';
    await store.flushPrefs();
    await first;
    expect(await DeskStore(dir).prefs(), expected);
    expect(jsonDecode(await file.readAsString()), expected);
  });

  test('ordinary edits take priority over buffered Mac bookkeeping', () async {
    if (!Platform.isMacOS) return;
    final store = DeskStore(dir);
    const cursor = 'hub_room_at|relay|one';
    final batch = store.savePrefs({cursor: '3'}, changedKey: cursor);
    final next = {cursor: '4', 'friends_out': '[]'};
    expect(store.savePrefs(next, changedKey: 'friends_out'), same(batch));
    await batch.timeout(const Duration(seconds: 1));
    expect(await DeskStore(dir).prefs(), next);
    final last = {...next, cursor: '5'};
    await store.savePrefs(last, changedKey: cursor);
    expect(await DeskStore(dir).prefs(), last);
  });

  test('frequent updates persist separately, restart and fold into the next ordinary save', () async {
    final store = DeskStore(dir);
    final prefs = File('${dir.path}/prefs.json');
    final activity = File('${dir.path}/prefs.activity.json');
    final first = {'theme': 'dark', 'cold': 'a' * 2000000, 'fs_seen': 'a'};
    await store.savePrefs(first);
    final size = prefs.lengthSync();
    final stamp = prefs.lastModifiedSync();
    final second = {...first, 'fs_seen': 'b', 'summary_42': 'cached'};
    await store.savePrefs(second);
    expect(activity.lengthSync(), lessThan(200));
    expect(prefs.lastModifiedSync(), stamp);
    expect(prefs.lengthSync(), size);
    final stale = activity.readAsStringSync();
    final restarted = DeskStore(dir);
    expect(await restarted.prefs(), second);
    final original = activity.lastModifiedSync();
    await restarted.savePrefs(second);
    expect(activity.lastModifiedSync(), original);
    await restarted.savePrefs({...second, 'fs_seen': 'a'});
    expect(await DeskStore(dir).prefs(), {...second, 'fs_seen': 'a'});
    final third = {...second, 'theme': 'light', 'fs_seen': 'c'}..remove('summary_42');
    await restarted.savePrefs(third);
    expect(activity.existsSync(), isFalse);
    activity.writeAsStringSync(stale);
    expect(await DeskStore(dir).prefs(), third, reason: 'a crash during cleanup cannot replay an older overlay');
  });

  test('large values survive adjacent edits, replacement and removal in the original JSON format', () async {
    final store = DeskStore(dir);
    final file = File('${dir.path}/prefs.json');
    const key = 'emoji🌊"\\\n';
    final large = 'quoted "漢字"\n\\🌍' * 600;
    final current = {key: large, 'next': large, 'cursor': '1'};
    Future<void> check() async {
      await store.savePrefs(current);
      expect(await file.readAsBytes(), utf8.encode(jsonEncode(current)));
      expect(await DeskStore(dir).prefs(), current);
    }
    await check();
    current['cursor'] = '2';
    await check();
    current.remove('next');
    current[key] = '$large!';
    await check();
    current[key] = 'small';
    await check();
    current[key] = large;
    await check();
    current.clear();
    await check();
  });

  test('a legacy snapshot upgrades on the first write and rejects invalid activity keys', () async {
    final prefs = File('${dir.path}/prefs.json')..writeAsStringSync('{"theme":"dark"}');
    final store = DeskStore(dir);
    final base = await store.prefs();
    await store.savePrefs({...base, 'fs_seen': 'a'});
    await store.savePrefs({...base, 'fs_seen': 'b'});
    final update = File('${dir.path}/prefs.activity.json');
    final patch = jsonDecode(update.readAsStringSync()) as Map;
    patch['changes']['theme'] = 'light';
    update.writeAsStringSync(jsonEncode(patch));
    final snapshot = prefs.readAsBytesSync();
    expect(await DeskStore(dir).prefs(), {'theme': 'dark', 'fs_seen': 'a'});
    expect(prefs.readAsBytesSync(), snapshot);
    expect(update.existsSync(), isFalse);
    final saved = dir.listSync().whereType<File>().singleWhere((f) => f.path.startsWith('${update.path}.unreadable-'));
    expect(jsonDecode(saved.readAsStringSync()), patch);
  });

  test('a Mac release needs a signing team to share the installed profile and Keychain', () async {
    signingTeam = true;
    final installed = await DeskStore.forLaunch(macOS: true, keychain: true);
    expect(installed.keychain, isTrue);
    expect(installed.dir.path, endsWith('Ghost Messaging'));

    final methods = <String>[];
    keychainHook = (method, _) async => methods.add(method);
    for (final team in [false, null]) {
      signingTeam = team;
      final local = await DeskStore.forLaunch(macOS: true, keychain: true);
      expect(local.keychain, isFalse);
      expect(local.dir.path, isNot(installed.dir.path));
      expect(DeskStore.defaultDir().path, local.dir.path);
    }

    final preview = await DeskStore.forLaunch(macOS: true, keychain: true, folder: dir.path);
    expect(preview.dir.path, dir.path);
    await preview.save(phone(withLink: link));
    expect((await preview.load())!.key, key);
    await preview.clear();
    expect(methods, ['hasSigningTeam', 'hasSigningTeam', 'hasSigningTeam']);
    expect((await DeskStore.forLaunch(macOS: false, keychain: true)).keychain, isTrue);
    expect(DeskStore.defaultDir().path, installed.dir.path);
    expect(methods, hasLength(3));
  });

  test('a refused Keychain read stops startup without retrying or replacing the identity', () async {
    final methods = <String>[];
    keychainHook = (method, _) async {
      methods.add(method);
      throw PlatformException(code: 'keychain_unavailable');
    };
    final calls = StandaloneCalls(dir);
    await expectLater(calls.loadAgain(apart: Duration.zero), throwsA(isA<KeychainUnavailable>()));
    expect(methods, ['keyRead']);
    expect(File('${dir.path}/identity.key').existsSync(), isFalse);
  });

  test('a denied pairing or lock read is not a missing pairing or disabled lock', () async {
    final store = DeskStore(dir);
    await store.save(phone());
    final lockStore = FolderLockStore(dir);
    await lockStore.write('lock record');
    keychainHook = (_, _) async => throw PlatformException(code: 'keychain_unavailable');
    await expectLater(store.load(), throwsA(isA<KeychainUnavailable>()));
    final lock = AppLock(store: lockStore);
    await expectLater(lock.load(), throwsA(isA<KeychainUnavailable>()));
    expect(lock.loaded, isFalse);
    expect(File('${dir.path}/app-lock.json').readAsStringSync(), 'keychain');
  });

  test('denied writes and deletes never fall back to a file or scrub an existing copy', () async {
    final files = StandaloneFiles(dir);
    keychainHook = (_, _) async => throw PlatformException(code: 'keychain_unavailable');
    await expectLater(files.writeIdentity('ab' * 32), throwsA(isA<KeychainUnavailable>()));
    expect(File('${dir.path}/identity.key').existsSync(), isFalse);
    final old = File('${dir.path}/secret-example.key')..writeAsStringSync('old');
    await expectLater(files.deleteSecret('example'), throwsA(isA<KeychainUnavailable>()));
    expect(old.readAsStringSync(), 'old');
  });

  test('kept in the Keychain, the keys are nowhere in the file, and the pairing reads back whole', () async {
    final s = DeskStore(dir);
    await s.save(phone(withLink: link));
    expect(file().containsKey('key'), isFalse);
    expect(file().containsKey('link'), isFalse);
    expect(file()['linked'], isTrue);
    expect(keychain, {'pairing-key': base64.encode(key), 'pairing-link': base64.encode(link)});
    final back = (await DeskStore(dir).load())!;
    expect(
      [back.id, back.name, back.mode, back.relay, back.since.millisecondsSinceEpoch, back.host, back.port],
      ['pair-1', 'Pixel 9', 'both', 'wss://relay.example/ws', 1765400000000, '192.168.1.20', 8765],
    );
    expect(back.key, key);
    expect(back.link, link);
  });

  test('a refused pairing never creates a plaintext file', () async {
    keychainTakes = false;
    await expectLater(DeskStore(dir).save(phone(withLink: link)), throwsA(isA<KeychainUnavailable>()));
    expect(File('${dir.path}/pairing.json').existsSync(), isFalse);
  });

  test('replacement link refusal leaves the old pair intact after restart', () async {
    final store = DeskStore(dir);
    await store.save(phone(withLink: link));
    final before = Map.of(keychain);
    keychainHook = (method, args) async {
      if (method == 'keyWrite' && args['account'] == 'pairing-link-next') keychainTakes = false;
    };
    await expectLater(store.save(phone(withLink: key)..name = 'Replacement'), throwsA(isA<KeychainUnavailable>()));
    expect(keychain, before);
    final original = (await DeskStore(dir).load())!;
    expect(original.name, 'Pixel 9');
    expect(original.link, link);
    keychainHook = null;
    keychainTakes = true;
    await store.save(phone(withLink: key)..name = 'Replacement');
    expect((await DeskStore(dir).load())!.link, key);
    expect(keychain.containsKey('pairing-key'), isFalse);
    await store.clear();
    expect(keychain, isEmpty);
  });

  test('a development profile explicitly configured without the vault uses a private file', () async {
    final s = DeskStore(dir, keychain: false);
    await s.save(phone(withLink: link));
    expect(file()['key'], base64.encode(key));
    expect(file()['link'], base64.encode(link));
    expect(file().containsKey('linked'), isFalse);
    if (!Platform.isWindows) {
      expect(File('${dir.path}/pairing.json').statSync().mode & 0x1ff, 0x180, reason: 'rw------- (600)');
      expect(dir.statSync().mode & 0x1ff, 0x1c0, reason: 'rwx------ (700)');
    }
    final back = (await s.load())!;
    expect(back.key, key);
    expect(back.link, link);
    // A build with no Keychain at all reads its own file the same.
    expect((await DeskStore(dir, keychain: false).load())!.key, key);
  });

  test('a pairing with no link key yet has none read back; a missing protected key is reported', () async {
    final s = DeskStore(dir);
    await s.save(phone());
    expect(file().containsKey('linked'), isFalse);
    expect((await s.load())!.link, isNull);
    keychain.clear();
    await expectLater(s.load(), throwsA(isA<KeychainUnavailable>()));
  });

  test('an explicitly empty upgraded key is unavailable, never migrated to an unlinked pair', () async {
    final store = DeskStore(dir);
    final record = File('${dir.path}/pairing.json');
    final text = jsonEncode({'id': 'pair-1', 'key': base64.encode(key), 'linked': true, 'link': ''});
    record.writeAsStringSync(text);
    await expectLater(store.load(), throwsA(isA<KeychainUnavailable>()));
    expect(record.readAsStringSync(), text);
    expect(keychain, isEmpty);
  });

  test('nothing kept, or a file that isn\'t a pairing, is no pairing', () async {
    expect(await DeskStore(dir).load(), isNull);
    File('${dir.path}/pairing.json').writeAsStringSync('{not json');
    expect(await DeskStore(dir).load(), isNull);
  });

  test('forgetting the phone takes the keys out of the Keychain and deletes the file', () async {
    final s = DeskStore(dir);
    await s.save(phone(withLink: link));
    await s.clear();
    expect(keychain, isEmpty);
    expect(File('${dir.path}/pairing.json').existsSync(), isFalse);
    expect(await s.load(), isNull);
    await s.clear();
  });

  test('two saves at once are written one after the other: the later is what is kept, and no part file is left', () async {
    final s = DeskStore(dir, keychain: false);
    final a = phone()..name = 'First';
    final b = phone()..name = 'Second';
    await Future.wait([s.save(a), s.save(b)]);
    expect((await s.load())!.name, 'Second');
    expect(dir.listSync().map((e) => e.path.split('/').last).where((n) => n.endsWith('.tmp')), isEmpty);
  });

  test('choices changed together are one write of the newest, read as they will be before it is written', () async {
    final s = DeskStore(dir);
    expect(await s.prefs(), isEmpty);
    final first = s.savePrefs({'theme': 'dark'});
    final second = s.savePrefs({'theme': 'light', 'relay': 'wss://r'});
    expect(identical(first, second), isTrue, reason: 'one write for both');
    expect(await s.prefs(), {'theme': 'light', 'relay': 'wss://r'});
    expect(File('${dir.path}/prefs.json').existsSync(), isFalse, reason: 'not written yet');
    await second;
    expect(jsonDecode(File('${dir.path}/prefs.json').readAsStringSync()), {'theme': 'light', 'relay': 'wss://r'});
    expect(await DeskStore(dir).prefs(), {'theme': 'light', 'relay': 'wss://r'});
    File('${dir.path}/prefs.json').writeAsStringSync('[]');
    expect(await DeskStore(dir).prefs(), isEmpty, reason: 'a file that isn\'t choices is none');
  });

  test('the folder is closed to other accounts before anything is written in it', () async {
    if (Platform.isWindows) return;
    final fresh = Directory('${dir.path}/fresh');
    await DeskStore(fresh).closeFolder();
    expect(fresh.existsSync(), isTrue);
    expect(fresh.statSync().mode & 0x1ff, 0x1c0);
  });

  test('in-flight save overlapping clear never resurrects pairing across restarts (keychain disabled)', () async {
    final s = DeskStore(dir, keychain: false);
    await s.closeFolder();
    await s.save(phone());
    var present = 0;
    for (var i = 0; i < 20; i++) {
      final writing = s.save(phone(withLink: link));
      await s.clear();
      await writing;
      if (await DeskStore(dir, keychain: false).load() != null) present++;
    }
    expect(present, 0);
  });

  test('slow Keychain save overlapping clear leaves both Keychain and disk empty', () async {
    final s = DeskStore(dir, keychain: true);
    await s.save(phone());

    final writeStarted = Completer<void>();
    final releaseWrite = Completer<void>();
    keychainHook = (method, args) async {
      if (method == 'keyWrite' && args['account'] == 'pairing-key-next' && !writeStarted.isCompleted) {
        writeStarted.complete();
        await releaseWrite.future;
      }
    };

    final slowSave = s.save(phone(withLink: link));
    await writeStarted.future;
    final clearing = s.clear();
    releaseWrite.complete();
    await Future.wait([slowSave, clearing]);

    expect(keychain, isEmpty);
    expect(File('${dir.path}/pairing.json').existsSync(), isFalse);
    expect(await DeskStore(dir, keychain: true).load(), isNull);
  });

  test('new pairing saved after clear wins over earlier slow save', () async {
    final s = DeskStore(dir, keychain: true);
    final writeStarted = Completer<void>();
    final releaseWrite = Completer<void>();
    var first = true;
    keychainHook = (method, args) async {
      if (method == 'keyWrite' && first) {
        first = false;
        writeStarted.complete();
        await releaseWrite.future;
      }
    };

    final oldPhone = phone(withLink: link)..name = 'Old Phone';
    final newKey = Uint8List.fromList(List.generate(32, (i) => 100 + i));
    final newPhone = PairedPhone(id: 'pair-2', name: 'New Phone', key: newKey, mode: 'local', relay: '', since: DateTime.fromMillisecondsSinceEpoch(1765500000000));

    final slowOld = s.save(oldPhone);
    await writeStarted.future;
    final clearing = s.clear();
    final savingNew = s.save(newPhone);
    releaseWrite.complete();
    await Future.wait([slowOld, clearing, savingNew]);

    final loaded = await DeskStore(dir, keychain: true).load();
    expect(loaded, isNotNull);
    expect(loaded!.id, 'pair-2');
    expect(loaded.name, 'New Phone');
    expect(loaded.key, newKey);
    expect(loaded.link, isNull);
  });

  test('unavailable Keychain (MissingPluginException) refuses a new pairing', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(system, null);
    final s = DeskStore(dir, keychain: true);
    await expectLater(s.save(phone(withLink: link)), throwsA(isA<KeychainUnavailable>()));
    expect(File('${dir.path}/pairing.json').existsSync(), isFalse);
    await s.clear();
    expect(File('${dir.path}/pairing.json').existsSync(), isFalse);
    expect(await DeskStore(dir, keychain: true).load(), isNull);
  });

  test('clear surfaces Keychain deletion errors while still deleting local pairing file', () async {
    final s = DeskStore(dir, keychain: true);
    await s.save(phone(withLink: link));

    // Case 1: PlatformException from Keychain delete.
    keychainHook = (method, _) async {
      if (method == 'keyDelete') throw PlatformException(code: 'locked', message: 'Keychain locked');
    };
    await expectLater(s.clear(), throwsA(isA<DeskStoreException>()));
    expect(File('${dir.path}/pairing.json').existsSync(), isFalse, reason: 'local file still removed');

    // Case 2: keyDelete returns false while keyRead still exposes a single key.
    keychainHook = null;
    keychain.clear();
    await s.save(phone());
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(system, (call) async {
      final a = (call.arguments as Map?)?.cast<String, Object?>() ?? const {};
      return switch (call.method) {
        'keyRead' => keychain[a['account']],
        'keyDelete' => false,
        _ => null,
      };
    });
    await expectLater(s.clear(), throwsA(isA<PlatformException>()));
    expect(File('${dir.path}/pairing.json').existsSync(), isFalse);
  });

  test('clear surfaces file deletion errors instead of swallowing them', () async {
    if (Platform.isWindows) return;
    final s = DeskStore(dir, keychain: false);
    await s.save(phone());
    // Make the directory read-only so unlinking pairing.json fails on POSIX.
    Process.runSync('/bin/chmod', ['500', dir.path]);
    try {
      await expectLater(s.clear(), throwsA(isA<FileSystemException>()));
    } finally {
      Process.runSync('/bin/chmod', ['700', dir.path]);
    }
    await s.clear();
    expect(await s.load(), isNull);
  });

  test('save preserves last valid pairing if permission enforcement fails', () async {
    if (Platform.isWindows) return;
    final s = DeskStore(dir, keychain: false);
    await s.save(phone()..name = 'Valid');

    PrivateFiles.chmodAsyncOverride = (_, _) async => ProcessResult(0, 1, '', 'denied');
    await expectLater(s.save(phone()..name = 'Broken'), throwsA(isA<PrivateFileException>()));

    PrivateFiles.resetOverrides();
    expect((await DeskStore(dir, keychain: false).load())?.name, 'Valid');
    expect(dir.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
  });

  test('PhoneLink serializes slow save with unpair and surfaces clear failures', () async {
    final slow = _SlowLinkStore();
    final pLink = PhoneLink(store: slow, name: 'Test Mac');
    pLink.phone = phone();

    final saveStarted = Completer<void>();
    final releaseSave = Completer<void>();
    slow.onSave = () async {
      if (!saveStarted.isCompleted) saveStarted.complete();
      await releaseSave.future;
    };

    final setting = pLink.setMode('local');
    await saveStarted.future;
    final unpairing = pLink.unpair();
    releaseSave.complete();
    await Future.wait([setting, unpairing]);

    expect(pLink.phone, isNull);
    expect(await slow.load(), isNull, reason: 'clear ran after slow save finished');
    expect(slow.events, ['save:start', 'save:end', 'clear']);

    // Clear error is surfaced by unpair() and recorded in lastStoreError.
    pLink.phone = phone();
    slow.failClear = true;
    await expectLater(pLink.unpair(), throwsA(isA<StateError>()));
    expect(pLink.lastStoreError, isA<StateError>());
    pLink.dispose();
  });

  group('system vault (Linux/Windows)', () {
    late Map<String, String> vault;
    late bool vaultUsable;
    late bool vaultAccepts;
    late bool vaultDeleteFails;
    Future<void> Function(String op, String account)? vaultHook;

    setUp(() {
      vault = {};
      vaultUsable = true;
      vaultAccepts = true;
      vaultDeleteFails = false;
      vaultHook = null;
      MacPlatform.useSystemVaultForTest = true;
      VaultFiles.markersForTest = true;
      SystemVault.usableForTest = () async => vaultUsable;
      SystemVault.readForTest = (account) async {
        if (vaultHook != null) await vaultHook!('read', account);
        return vault[account];
      };
      SystemVault.writeForTest = (account, value) async {
        if (vaultHook != null) await vaultHook!('write', account);
        if (!vaultAccepts) return false;
        vault[account] = value;
        return true;
      };
      SystemVault.deleteForTest = (account) async {
        if (vaultHook != null) await vaultHook!('delete', account);
        if (vaultDeleteFails) return false;
        vault.remove(account);
        return true;
      };
    });

    test('saves, loads, and clears pairing keys through SystemVault without leaving keys on disk', () async {
      final s = DeskStore(dir, keychain: true);
      await s.save(phone(withLink: link));
      expect(file().containsKey('key'), isFalse);
      expect(file().containsKey('link'), isFalse);
      expect(file()['linked'], isTrue);
      expect(vault, {'pairing-key': base64.encode(key), 'pairing-link': base64.encode(link)});

      final loaded = (await DeskStore(dir, keychain: true).load())!;
      expect(loaded.key, key);
      expect(loaded.link, link);

      await s.clear();
      expect(vault, isEmpty);
      expect(File('${dir.path}/pairing.json').existsSync(), isFalse);
      expect(await s.load(), isNull);
      // Clearing again when already absent succeeds quietly.
      await s.clear();
    });

    test('slow SystemVault save overlapping clear leaves both vault and disk empty', () async {
      final s = DeskStore(dir, keychain: true);
      await s.save(phone());

      final writeStarted = Completer<void>();
      final releaseWrite = Completer<void>();
      vaultHook = (op, account) async {
        if (op == 'write' && account == 'pairing-key-next' && !writeStarted.isCompleted) {
          writeStarted.complete();
          await releaseWrite.future;
        }
      };

      final slowSave = s.save(phone(withLink: link));
      await writeStarted.future;
      final clearing = s.clear();
      releaseWrite.complete();
      await Future.wait([slowSave, clearing]);

      expect(vault, isEmpty);
      expect(File('${dir.path}/pairing.json').existsSync(), isFalse);
      expect(await DeskStore(dir, keychain: true).load(), isNull);
    });

    test('clear surfaces SystemVault deletion failures while still removing pairing.json', () async {
      final s = DeskStore(dir, keychain: true);
      await s.save(phone(withLink: link));

      // Case 1: SystemVault.delete returns false for both accounts.
      vaultDeleteFails = true;
      await expectLater(s.clear(), throwsA(isA<DeskStoreException>()));
      expect(File('${dir.path}/pairing.json').existsSync(), isFalse);

      // Case 2: SystemVault.delete fails on a single account -> surfaces PlatformException.
      vaultDeleteFails = false;
      vault.clear();
      await s.save(phone());
      SystemVault.deleteForTest = (account) async {
        if (account == 'pairing-key') return false;
        vault.remove(account);
        return true;
      };
      await expectLater(s.clear(), throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'keychain_delete_failed')));
      expect(File('${dir.path}/pairing.json').existsSync(), isFalse);
    });

    test('unavailable SystemVault refuses a new pairing', () async {
      vaultUsable = false;
      final s = DeskStore(dir, keychain: true);
      await expectLater(s.save(phone(withLink: link)), throwsA(isA<KeychainUnavailable>()));
      expect(File('${dir.path}/pairing.json').existsSync(), isFalse);
      await s.clear();
      expect(File('${dir.path}/pairing.json').existsSync(), isFalse);
      expect(await DeskStore(dir, keychain: true).load(), isNull);
    });
  });
}

class _SlowLinkStore implements LinkStore {
  PairedPhone? _kept;
  final List<String> events = [];
  Future<void> Function()? onSave;
  bool failClear = false;

  @override
  Future<PairedPhone?> load() async => _kept;

  @override
  Future<void> save(PairedPhone phone) async {
    events.add('save:start');
    if (onSave != null) await onSave!();
    _kept = phone;
    events.add('save:end');
  }

  @override
  Future<void> clear() async {
    events.add('clear');
    if (failClear) throw StateError('clear failed');
    _kept = null;
  }
}
