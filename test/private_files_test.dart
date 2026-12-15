import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_lock/app_lock.dart';
import 'package:ghost_messaging/desktop/private_files.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/standalone/store_files.dart';

/// Stateful fake Windows `whoami` + `icacls` runner for testing NTFS ACL enforcement and verification on non-Windows
/// hosts without shelling out to real Windows tools.
class _FakeWindowsAcl {
  _FakeWindowsAcl({
    this.failWhoami = false,
    this.failGrant = false,
    this.leaveExtraPrincipal,
    this.leaveInherited = false,
  });

  static const String account = r'DESKTOP-TEST\alice';
  static const String sid = 'S-1-5-21-1000000000-2000000000-3000000000-1001';
  final bool failWhoami;
  final bool failGrant;
  final String? leaveExtraPrincipal;
  final bool leaveInherited;

  final List<(String, List<String>)> calls = [];
  final Map<String, List<String>> acls = {};
  final Map<String, int> fileSizesAtGrant = {};

  void seed(String path, List<String> entries) {
    acls[path] = List<String>.from(entries);
  }

  ProcessResult run(String exe, List<String> args) {
    calls.add((exe, List<String>.from(args)));
    if (exe == 'whoami') {
      if (failWhoami) return ProcessResult(0, 1, '', 'whoami failed');
      return ProcessResult(0, 0, '"$account","$sid"\r\n', '');
    }
    if (exe != 'icacls') {
      return ProcessResult(0, 1, '', 'unexpected executable $exe');
    }
    final path = args.first;
    if (args.length == 1) {
      final entries = acls[path] ?? [if (Directory(path).existsSync()) r'BUILTIN\Users:(I)(OI)(CI)(RX)' else r'BUILTIN\Users:(I)(R)'];
      final buf = StringBuffer('$path ${entries.first}\r\n');
      for (final extra in entries.skip(1)) {
        buf.write('    $extra\r\n');
      }
      buf.write('\r\nSuccessfully processed 1 files; Failed processing 0 files\r\n');
      return ProcessResult(0, 0, buf.toString(), '');
    }
    if (args.contains('/grant:r')) {
      if (FileSystemEntity.typeSync(path, followLinks: false) == FileSystemEntityType.file) {
        fileSizesAtGrant[path] = File(path).lengthSync();
      }
      if (failGrant) return ProcessResult(0, 5, '', 'Access is denied.');
      final grantSpec = args[args.indexOf('/grant:r') + 1];
      final rights = grantSpec.substring(grantSpec.indexOf(':') + 1);
      final existingExplicitNonOwner = (acls[path] ?? const <String>[])
          .where((e) => !e.contains('(I)') && !e.toLowerCase().startsWith('${account.toLowerCase()}:'))
          .toList();
      final ownerEntry = leaveInherited ? '$account:(I)$rights' : '$account:$rights';
      acls[path] = [
        ownerEntry,
        ...existingExplicitNonOwner,
        ?leaveExtraPrincipal,
      ];
      return ProcessResult(0, 0, 'processed file: $path\r\n', '');
    }
    if (args.contains('/remove')) {
      final toRemove = <String>{};
      for (var i = 1; i < args.length - 1; i++) {
        if (args[i] == '/remove') toRemove.add(args[i + 1].toLowerCase());
      }
      final current = acls[path] ?? <String>[];
      acls[path] = [
        for (final entry in current)
          if (!toRemove.contains(entry.split(':').first.trim().toLowerCase()) ||
              (leaveExtraPrincipal != null && entry == leaveExtraPrincipal))
            entry,
      ];
      return ProcessResult(0, 0, 'processed file: $path\r\n', '');
    }
    return ProcessResult(0, 1, '', 'unsupported icacls args: $args');
  }
}

/// Secrets on a computer whose Keychain doesn't hold them (Linux, Windows, a build signed for one Mac alone): written so
/// that only this account can read them, in a folder closed to every other (lib/desktop/private_files.dart; the Stage 1
/// security baseline, 2026-12-01).
void main() {
  late Directory dir;
  setUp(() {
    PrivateFiles.resetOverrides();
    dir = Directory.systemTemp.createTempSync('ghost-private');
  });
  tearDown(() {
    PrivateFiles.resetOverrides();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  int mode(String path) => FileStat.statSync(path).mode & 0x1ff;

  Iterable<FileSystemEntity> leftoverTemps(Directory folder) =>
      folder.listSync(followLinks: false).where((e) => e.path.endsWith('.tmp') || e.path.endsWith('.new'));

  test('a secret is written 0600, over one that was open, with nothing left beside it', () {
    final f = File('${dir.path}/identity.key')..writeAsStringSync('old');
    Process.runSync('/bin/chmod', ['644', f.path]);
    expect(mode(f.path), 0x1a4);
    PrivateFiles.writeSync(f, 'ab' * 32);
    expect(f.readAsStringSync(), 'ab' * 32);
    expect(mode(f.path), 0x180, reason: 'rw------- for this account alone');
    expect(File('${f.path}.new').existsSync(), isFalse);
    expect(leftoverTemps(dir), isEmpty);
    PrivateFiles.writeSync(File('${dir.path}/fresh.key'), 'x');
    expect(mode('${dir.path}/fresh.key'), 0x180);
  });

  test('the app\'s folder is closed as the app opens, a first run\'s made for it', () async {
    final folder = Directory('${dir.path}/Library/Application Support/Ghost Messaging');
    await DeskStore(folder, keychain: false).closeFolder();
    expect(folder.existsSync(), isTrue);
    expect(mode(folder.path), 0x1c0, reason: 'rwx------');
  });

  test('a computer of its own keeps its identity, its secrets and its lock that way', () async {
    final files = StandaloneFiles(Directory('${dir.path}/standalone'), keychain: false);
    await files.open();
    await files.writeIdentity('cd' * 32);
    await files.writeIdentity('ef' * 32, imported: true);
    await files.writeSecret('account_words', 'one two three');
    expect(await files.readIdentity(), 'ef' * 32);
    expect(await files.readSecret('account_words'), 'one two three');
    expect(mode('${dir.path}/standalone/identity.key'), 0x180);
    expect(mode('${dir.path}/standalone/secret-account_words.key'), 0x180);
    // A write cut short is the person's too: wiped with the rest.
    File('${dir.path}/standalone/identity.key.new').writeAsStringSync('ab' * 32);
    await files.wipe();
    expect(Directory('${dir.path}/standalone').listSync(), isEmpty);

    final lock = FolderLockStore(dir, keychain: false);
    await lock.write('{"pin":"…"}');
    expect(await lock.read(), '{"pin":"…"}');
    expect(mode('${dir.path}/app-lock.json'), 0x180);
  });

  test('temp file is empty when chmod 600 runs and secret is never written if chmod fails', () async {
    if (Platform.isWindows) return;
    PrivateFiles.closeDirSync(dir);
    final target = File('${dir.path}/secret.key')..writeAsStringSync('last-valid');
    int? sizeAtChmod;
    PrivateFiles.chmodSyncOverride = (exe, args) {
      sizeAtChmod = File(args[1]).lengthSync();
      return ProcessResult(0, 1, '', 'Operation not permitted');
    };

    expect(() => PrivateFiles.writeSync(target, 'top-secret'), throwsA(isA<PrivateFileException>()));
    expect(sizeAtChmod, 0, reason: 'secret bytes must not be written before 0600 is enforced');
    expect(target.readAsStringSync(), 'last-valid', reason: 'last valid copy preserved');
    expect(leftoverTemps(dir), isEmpty, reason: 'temp file cleaned up');

    sizeAtChmod = null;
    PrivateFiles.chmodAsyncOverride = (exe, args) async {
      sizeAtChmod = await File(args[1]).length();
      return ProcessResult(0, 1, '', 'Operation not permitted');
    };
    await expectLater(PrivateFiles.write(target, 'top-secret-async'), throwsA(isA<PrivateFileException>()));
    expect(sizeAtChmod, 0);
    expect(target.readAsStringSync(), 'last-valid');
    expect(leftoverTemps(dir), isEmpty);
  });

  test('chmod throwing or leaving permissive mode aborts and preserves existing file', () async {
    if (Platform.isWindows) return;
    PrivateFiles.closeDirSync(dir);
    final target = File('${dir.path}/secret.key')..writeAsStringSync('valid-copy');

    PrivateFiles.chmodSyncOverride = (_, _) => throw const ProcessException('/bin/chmod', ['600'], 'missing');
    expect(() => PrivateFiles.writeSync(target, 'new-secret'), throwsA(isA<PrivateFileException>()));
    expect(target.readAsStringSync(), 'valid-copy');
    expect(leftoverTemps(dir), isEmpty);

    // Simulate a filesystem where chmod exits 0 without actually restricting permissions.
    PrivateFiles.resetOverrides();
    PrivateFiles.chmodSyncOverride = (_, args) {
      Process.runSync('/bin/chmod', ['644', args[1]]);
      return ProcessResult(0, 0, '', '');
    };
    expect(() => PrivateFiles.writeSync(target, 'new-secret'), throwsA(isA<PrivateFileException>()));
    expect(target.readAsStringSync(), 'valid-copy');
    expect(leftoverTemps(dir), isEmpty);

    // Async equivalent.
    PrivateFiles.resetOverrides();
    PrivateFiles.chmodAsyncOverride = (_, args) async {
      await Process.run('/bin/chmod', ['644', args[1]]);
      return ProcessResult(0, 0, '', '');
    };
    await expectLater(PrivateFiles.write(target, 'new-secret'), throwsA(isA<PrivateFileException>()));
    expect(target.readAsStringSync(), 'valid-copy');
    expect(leftoverTemps(dir), isEmpty);
  });

  test('post-write permission regression before rename aborts and preserves existing file', () async {
    if (Platform.isWindows) return;
    PrivateFiles.closeDirSync(dir);
    final target = File('${dir.path}/secret.key')..writeAsStringSync('last-good');
    final broad = File('${dir.path}/broad.ref')..writeAsStringSync('');
    Process.runSync('/bin/chmod', ['644', broad.path]);
    final broadStat = broad.statSync();

    var tempStatCalls = 0;
    PrivateFiles.statSyncOverride = (path) {
      if (path.endsWith('.tmp')) {
        tempStatCalls++;
        if (tempStatCalls >= 2) return broadStat;
      }
      return FileStat.statSync(path);
    };
    expect(() => PrivateFiles.writeSync(target, 'should-not-commit'), throwsA(isA<PrivateFileException>()));
    expect(tempStatCalls, 2);
    expect(target.readAsStringSync(), 'last-good');
    expect(leftoverTemps(dir), isEmpty);

    PrivateFiles.resetOverrides();
    tempStatCalls = 0;
    PrivateFiles.statAsyncOverride = (path) async {
      if (path.endsWith('.tmp')) {
        tempStatCalls++;
        if (tempStatCalls >= 2) return broadStat;
      }
      return FileStat.stat(path);
    };
    await expectLater(PrivateFiles.write(target, 'should-not-commit-async'), throwsA(isA<PrivateFileException>()));
    expect(tempStatCalls, 2);
    expect(target.readAsStringSync(), 'last-good');
    expect(leftoverTemps(dir), isEmpty);
  });

  test('never truncates or deletes a pre-existing tempPath not created by this operation', () async {
    final target = File('${dir.path}/secret.key')..writeAsStringSync('keep-target');
    final preExisting = File('${dir.path}/existing.tmp')..writeAsStringSync('do-not-delete-or-truncate');

    expect(
      () => PrivateFiles.writeSync(target, 'new-value', tempPath: preExisting.path),
      throwsA(isA<PrivateFileException>()),
    );
    expect(preExisting.existsSync(), isTrue);
    expect(preExisting.readAsStringSync(), 'do-not-delete-or-truncate');
    expect(target.readAsStringSync(), 'keep-target');

    await expectLater(
      PrivateFiles.write(target, 'new-value-async', tempPath: preExisting.path),
      throwsA(isA<PrivateFileException>()),
    );
    expect(preExisting.existsSync(), isTrue);
    expect(preExisting.readAsStringSync(), 'do-not-delete-or-truncate');
    expect(target.readAsStringSync(), 'keep-target');
  });

  test('rejects symlinks for target file, tempPath, and secured directory without modifying link targets', () async {
    if (Platform.isWindows) return;
    final victim = File('${dir.path}/victim.txt')..writeAsStringSync('untouched');
    final targetLink = Link('${dir.path}/secret.key')..createSync(victim.path);

    expect(() => PrivateFiles.writeSync(File(targetLink.path), 'overwrite'), throwsA(isA<PrivateFileException>()));
    expect(FileSystemEntity.typeSync(targetLink.path, followLinks: false), FileSystemEntityType.link);
    expect(victim.readAsStringSync(), 'untouched');
    expect(leftoverTemps(dir), isEmpty);

    await expectLater(PrivateFiles.write(File(targetLink.path), 'overwrite'), throwsA(isA<PrivateFileException>()));
    expect(FileSystemEntity.typeSync(targetLink.path, followLinks: false), FileSystemEntityType.link);
    expect(victim.readAsStringSync(), 'untouched');
    expect(leftoverTemps(dir), isEmpty);

    // Dangling symlink at tempPath must never be deleted or followed.
    final danglingTemp = Link('${dir.path}/dangling.tmp')..createSync('${dir.path}/nowhere');
    final realTarget = File('${dir.path}/real.key')..writeAsStringSync('keep');
    expect(
      () => PrivateFiles.writeSync(realTarget, 'nope', tempPath: danglingTemp.path),
      throwsA(isA<PrivateFileException>()),
    );
    expect(FileSystemEntity.typeSync(danglingTemp.path, followLinks: false), FileSystemEntityType.link);
    expect(realTarget.readAsStringSync(), 'keep');

    // Symlinked directory (with and without trailing separator) must be rejected by closeDir and write.
    final realDir = Directory('${dir.path}/real-dir')..createSync();
    PrivateFiles.closeDirSync(realDir);
    final dirLink = Link('${dir.path}/linked-dir')..createSync(realDir.path);
    expect(() => PrivateFiles.closeDirSync(Directory(dirLink.path)), throwsA(isA<PrivateFileException>()));
    expect(() => PrivateFiles.closeDirSync(Directory('${dirLink.path}/')), throwsA(isA<PrivateFileException>()));
    await expectLater(PrivateFiles.closeDir(Directory(dirLink.path)), throwsA(isA<PrivateFileException>()));
    expect(
      () => PrivateFiles.writeSync(File('${dirLink.path}/secret.key'), 'nope', closeParent: false),
      throwsA(isA<PrivateFileException>()),
    );
    await expectLater(
      PrivateFiles.write(File('${dirLink.path}/secret.key'), 'nope', closeParent: false),
      throwsA(isA<PrivateFileException>()),
    );
  });

  test('closeDir verifies 0700 and fails when directory permissions cannot be tightened', () async {
    if (Platform.isWindows) return;
    final openDir = Directory('${dir.path}/open-folder')..createSync();
    Process.runSync('/bin/chmod', ['755', openDir.path]);
    expect(mode(openDir.path), 0x1ed);

    // chmod returns 0 but leaves 0755 -> verification must fail.
    PrivateFiles.chmodAsyncOverride = (_, _) async => ProcessResult(0, 0, '', '');
    await expectLater(PrivateFiles.closeDir(openDir), throwsA(isA<PrivateFileException>()));
    // The app's own call is best effort (PR #2003's review): logged, never a launch that stops.
    await expectLater(DeskStore(openDir, keychain: false).closeFolder(), completes);

    PrivateFiles.resetOverrides();
    await DeskStore(openDir, keychain: false).closeFolder();
    expect(mode(openDir.path), 0x1c0);
  });

  test('Windows ACL enforces and verifies owner-only NTFS ACLs on configurable dirs without calling chmod', () async {
    PrivateFiles.accessModelOverride = PrivateAccessModel.windowsAcl;
    var chmodCalled = false;
    PrivateFiles.chmodSyncOverride = (_, _) {
      chmodCalled = true;
      return ProcessResult(0, 1, '', 'chmod must not run on Windows');
    };
    PrivateFiles.chmodAsyncOverride = (_, _) async {
      chmodCalled = true;
      return ProcessResult(0, 1, '', 'chmod must not run on Windows');
    };

    final customDir = Directory('${dir.path}/Custom Configurable Dir')..createSync();
    final fakeWin = _FakeWindowsAcl()
      ..seed(customDir.path, [
        r'DESKTOP-TEST\alice:(OI)(CI)(F)',
        r'BUILTIN\Users:(OI)(CI)(RX)',
      ]);
    PrivateFiles.processSyncOverride = fakeWin.run;
    PrivateFiles.processAsyncOverride = (exe, args) async => fakeWin.run(exe, args);

    final target = File('${customDir.path}/win-secret.key')..writeAsStringSync('old');
    // After temp is renamed onto target, Windows preserves temp's ACL on target.
    fakeWin.seed(target.path, [r'DESKTOP-TEST\alice:(F)']);

    PrivateFiles.writeSync(target, 'sync-new');
    expect(target.readAsStringSync(), 'sync-new');
    expect(leftoverTemps(customDir), isEmpty);
    expect(chmodCalled, isFalse);
    expect(fakeWin.calls.any((c) => c.$1 == 'whoami'), isTrue);
    expect(fakeWin.calls.any((c) => c.$1 == 'icacls' && c.$2.contains('/remove') && c.$2.contains(r'BUILTIN\Users')), isTrue);
    expect(fakeWin.fileSizesAtGrant.values, everyElement(0), reason: 'temp file must be empty when Windows ACL is applied');

    await PrivateFiles.write(target, 'async-new');
    expect(target.readAsStringSync(), 'async-new');
    expect(leftoverTemps(customDir), isEmpty);
    expect(chmodCalled, isFalse);
  });

  test('Windows ACL fails closed when icacls fails or leaves non-owner or inherited ACEs', () async {
    PrivateFiles.accessModelOverride = PrivateAccessModel.windowsAcl;
    final target = File('${dir.path}/win-fail.key')..writeAsStringSync('keep-win-secret');

    // Case 1: whoami fails -> refuses write, preserves target.
    final noWhoami = _FakeWindowsAcl(failWhoami: true);
    PrivateFiles.processSyncOverride = noWhoami.run;
    PrivateFiles.processAsyncOverride = (exe, args) async => noWhoami.run(exe, args);
    expect(() => PrivateFiles.writeSync(target, 'NEVER'), throwsA(isA<PrivateFileException>()));
    await expectLater(PrivateFiles.write(target, 'NEVER'), throwsA(isA<PrivateFileException>()));
    expect(target.readAsStringSync(), 'keep-win-secret');
    expect(leftoverTemps(dir), isEmpty);

    // Case 2: icacls /grant:r fails on empty temp file -> secret is never written, target preserved.
    final denyGrant = _FakeWindowsAcl(failGrant: true)
      ..seed(dir.path, [r'DESKTOP-TEST\alice:(OI)(CI)(F)']);
    PrivateFiles.processSyncOverride = denyGrant.run;
    PrivateFiles.processAsyncOverride = (exe, args) async => denyGrant.run(exe, args);
    expect(() => PrivateFiles.writeSync(target, 'NEVER-DENY'), throwsA(isA<PrivateFileException>()));
    await expectLater(PrivateFiles.write(target, 'NEVER-DENY-ASYNC'), throwsA(isA<PrivateFileException>()));
    expect(denyGrant.fileSizesAtGrant.values, everyElement(0));
    expect(target.readAsStringSync(), 'keep-win-secret');
    expect(leftoverTemps(dir), isEmpty);

    // Case 3: icacls leaves Everyone:(F) (e.g. FAT32/exFAT or unwritable DACL) -> refuses write, preserves target.
    final leaky = _FakeWindowsAcl(leaveExtraPrincipal: 'Everyone:(F)');
    PrivateFiles.processSyncOverride = leaky.run;
    PrivateFiles.processAsyncOverride = (exe, args) async => leaky.run(exe, args);
    expect(() => PrivateFiles.writeSync(target, 'NEVER-LEAK'), throwsA(isA<PrivateFileException>()));
    await expectLater(PrivateFiles.write(target, 'NEVER-LEAK'), throwsA(isA<PrivateFileException>()));
    expect(target.readAsStringSync(), 'keep-win-secret');
    expect(leftoverTemps(dir), isEmpty);

    // Case 4: icacls leaves inherited (I) ACE -> refuses write, preserves target.
    final inherited = _FakeWindowsAcl(leaveInherited: true);
    PrivateFiles.processSyncOverride = inherited.run;
    PrivateFiles.processAsyncOverride = (exe, args) async => inherited.run(exe, args);
    expect(() => PrivateFiles.writeSync(target, 'NEVER-INHERITED'), throwsA(isA<PrivateFileException>()));
    await expectLater(PrivateFiles.write(target, 'NEVER-INHERITED'), throwsA(isA<PrivateFileException>()));
    expect(target.readAsStringSync(), 'keep-win-secret');
    expect(leftoverTemps(dir), isEmpty);
  });

  test('iOS sandbox model skips chmod and icacls while preserving atomic writes, exclusive temp, and symlink checks', () async {
    PrivateFiles.accessModelOverride = PrivateAccessModel.iosSandbox;
    var processCalled = false;
    PrivateFiles.processSyncOverride = (_, _) {
      processCalled = true;
      return ProcessResult(0, 1, '', 'should not run on iOS sandbox');
    };
    PrivateFiles.processAsyncOverride = (_, _) async {
      processCalled = true;
      return ProcessResult(0, 1, '', 'should not run on iOS sandbox');
    };

    final target = File('${dir.path}/ios-secret.key')..writeAsStringSync('old');
    PrivateFiles.writeSync(target, 'ios-sync');
    expect(target.readAsStringSync(), 'ios-sync');
    await PrivateFiles.write(target, 'ios-async');
    expect(target.readAsStringSync(), 'ios-async');
    expect(leftoverTemps(dir), isEmpty);
    expect(processCalled, isFalse);

    final preExisting = File('${dir.path}/occupied.tmp')..writeAsStringSync('keep-me');
    expect(
      () => PrivateFiles.writeSync(target, 'no', tempPath: preExisting.path),
      throwsA(isA<PrivateFileException>()),
    );
    expect(preExisting.readAsStringSync(), 'keep-me');

    if (!Platform.isWindows) {
      final linkTarget = Link('${dir.path}/ios-link.key')..createSync(target.path);
      expect(() => PrivateFiles.writeSync(File(linkTarget.path), 'no'), throwsA(isA<PrivateFileException>()));
      expect(target.readAsStringSync(), 'ios-async');
    }
    expect(processCalled, isFalse);
  });
}
