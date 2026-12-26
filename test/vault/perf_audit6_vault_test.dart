@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/platform.dart';
import 'package:ghost_messaging/desktop/private_files.dart';
import 'package:ghost_messaging/desktop/system_vault.dart';
import 'package:ghost_messaging/standalone/store_files.dart';

import '../desktop/private_files_test.dart' show FakeWindowsAcl;

// The sixth performance audit, batch "vault": what a secret saved costs on Windows and Linux.
//
// There the computer's vault holds a secret and the folder's file a marker in its place (VaultFiles).
// Every save wrote the marker again though it said the same: the file blanked, a temporary one beside it made,
// closed to others, written and renamed over it, by five programs one after another on Windows and one on Linux,
// the app standing still for each.
//
// Each measurement prints `PERF|<finding>|<what>|<number>|<unit>`. All are exact counts.

void _perf(String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|vault1|$what|$number|$unit');
}

/// The programs the writer of private files runs, answered as Windows answers them (or by the real chmod, whose work
/// is read back), and counted: those the app stands still for, and those run while it goes on. `whoami` isn't counted:
/// the app asks it once a run, and a test's own runner is asked each time.
class _Programs {
  _Programs(this.model) {
    PrivateFiles.accessModelOverride = model;
    PrivateFiles.processSyncOverride = (exe, args) {
      if (exe != 'whoami') waited++;
      return _run(exe, args);
    };
    PrivateFiles.processAsyncOverride = (exe, args) async {
      if (exe != 'whoami') beside++;
      if (exe != 'whoami' && (!windows || args.length > 1)) changedBeside++;
      await held?.future;
      return _run(exe, args);
    };
  }

  final PrivateAccessModel model;
  FakeWindowsAcl acl = FakeWindowsAcl();
  int waited = 0, beside = 0;

  /// Those run while the app goes on that change who may get in, rather than ask.
  int changedBeside = 0;

  /// While set, a program run beside the app takes until it is completed.
  Completer<void>? held;

  /// Whether the computer refuses to close anything to others.
  bool refuse = false;

  bool get windows => model == PrivateAccessModel.windowsAcl;

  ProcessResult _run(String exe, List<String> args) => refuse && exe != 'whoami'
      ? ProcessResult(0, 5, '', 'Access is denied.')
      : windows
          ? acl.run(exe, args)
          : Process.runSync('/bin/$exe', args);
}

/// The file system as it is, counting what is written to one file: the one at [path] and those made beside it for it.
final class _Disk extends IOOverrides {
  _Disk(this.path);
  final String path;
  int flushes = 0, renames = 0, bytes = 0;

  @override
  File createFile(String path) => path.startsWith(this.path) ? _DiskFile(super.createFile(path), this) : super.createFile(path);

  (int, int, int) get counts => (flushes, renames, bytes);
}

class _DiskFile implements File {
  _DiskFile(this._file, this._disk);
  final File _file;
  final _Disk _disk;
  @override
  String get path => _file.path;
  @override
  Directory get parent => _file.parent;
  @override
  bool existsSync() => _file.existsSync();
  @override
  FileStat statSync() => _file.statSync();
  @override
  int lengthSync() => _file.lengthSync();
  @override
  String readAsStringSync({Encoding encoding = utf8}) => _file.readAsStringSync(encoding: encoding);
  @override
  Uint8List readAsBytesSync() => _file.readAsBytesSync();
  @override
  void createSync({bool recursive = false, bool exclusive = false}) => _file.createSync(recursive: recursive, exclusive: exclusive);
  @override
  void deleteSync({bool recursive = false}) => _file.deleteSync(recursive: recursive);
  @override
  RandomAccessFile openSync({FileMode mode = FileMode.read}) => _DiskAccess(_file.openSync(mode: mode), _disk);
  @override
  void writeAsBytesSync(List<int> bytes, {FileMode mode = FileMode.write, bool flush = false}) {
    _file.writeAsBytesSync(bytes, mode: mode, flush: flush);
    _disk.bytes += bytes.length;
    if (flush) _disk.flushes++;
  }

  @override
  File renameSync(String newPath) {
    _disk.renames++;
    return _file.renameSync(newPath);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DiskAccess implements RandomAccessFile {
  _DiskAccess(this._file, this._disk);
  final RandomAccessFile _file;
  final _Disk _disk;
  @override
  int lengthSync() => _file.lengthSync();
  @override
  void writeFromSync(List<int> buffer, [int start = 0, int? end]) {
    _file.writeFromSync(buffer, start, end);
    _disk.bytes += (end ?? buffer.length) - start;
  }

  @override
  void flushSync() {
    _file.flushSync();
    _disk.flushes++;
  }

  @override
  void closeSync() => _file.closeSync();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Map<String, String> vault;
  var refuse = false;

  setUp(() {
    PrivateFiles.resetOverrides();
    SystemVault.resetForTest();
    dir = Directory.systemTemp.createTempSync('uplink-perf-vault');
    vault = {};
    refuse = false;
    VaultFiles.markersForTest = true;
    MacPlatform.useSystemVaultForTest = true;
    SystemVault.usableForTest = () async => true;
    SystemVault.readForTest = (account) async {
      return vault[account];
    };
    SystemVault.writeForTest = (account, value) async {
      if (refuse) return false;
      vault[account] = value;
      return true;
    };
    SystemVault.deleteForTest = (account) async {
      vault.remove(account);
      return true;
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null);
  });

  tearDown(() {
    PrivateFiles.resetOverrides();
    VaultFiles.markersForTest = null;
    MacPlatform.useSystemVaultForTest = null;
    SystemVault.resetForTest();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  const owner = FakeWindowsAcl.account, others = r'BUILTIN\Users';
  const secret = 'circle_keys';

  for (final (name, model) in const [('Windows', PrivateAccessModel.windowsAcl), ('Linux', PrivateAccessModel.posix)]) {
    group('vault1 (a), a secret saved on $name', () {
      late _Programs programs;
      late StandaloneFiles files;
      late File file;

      int mode(String path) => FileStat.statSync(path).mode & 0x1ff;
      Iterable<String> besideIt() => [for (final e in dir.listSync()) e.uri.pathSegments.last].where((n) => n.endsWith('.tmp') || n.endsWith('.new'));

      /// The folder as another program may leave it while the app runs, or as the app itself does.
      void openFolder(bool open) {
        if (programs.windows) {
          programs.acl.seed(dir.path, ['$owner:(OI)(CI)(F)', if (open) '$others:(OI)(CI)(RX)']);
        } else {
          Process.runSync('/bin/chmod', [open ? '755' : '700', dir.path]);
        }
      }

      void expectClosed() => programs.windows ? expect(programs.acl.acls[dir.path], ['$owner:(OI)(CI)(F)']) : expect(mode(dir.path), PrivateFiles.dirMode);

      void expectMarked() {
        expect(FileSystemEntity.typeSync(file.path, followLinks: false), FileSystemEntityType.file);
        expect(file.readAsBytesSync(), utf8.encode(VaultFiles.marker));
        if (!programs.windows) expect(mode(file.path), PrivateFiles.fileMode);
        expect(besideIt(), isEmpty);
      }

      setUp(() {
        programs = _Programs(model);
        file = File('${dir.path}/secret-$secret.key');
        openFolder(false);
        // Once the temporary file is renamed over it, Windows keeps that one's list on it.
        programs.acl.seed(file.path, ['$owner:(F)']);
        files = StandaloneFiles(dir);
      });

      /// [work] done, and what it wrote to the marker's file and ran.
      Future<({(int, int, int) disk, int waited, int beside})> cost(Future<void> Function() work) async {
        final disk = _Disk(file.path);
        final waited = programs.waited, beside = programs.beside;
        await IOOverrides.runWithIOOverrides(work, disk);
        return (disk: disk.counts, waited: programs.waited - waited, beside: programs.beside - beside);
      }

      test('what twenty saves of a secret kept before cost', () async {
        const saves = 20;
        await files.writeSecret(secret, 'words 0');
        expectMarked();
        final did = await cost(() async {
          for (var i = 1; i <= saves; i++) {
            await files.writeSecret(secret, 'words $i');
          }
        });
        final (flushes, renames, bytes) = did.disk;
        _perf('$name, $saves saves of a secret kept before: programs the app stood still for', did.waited, 'programs');
        _perf('$name, the same $saves saves: programs run while the app went on', did.beside, 'programs');
        _perf('$name, the same $saves saves: flushes of the marker\'s file', flushes, 'flushes');
        _perf('$name, the same $saves saves: files renamed over the marker\'s', renames, 'renames');
        _perf('$name, the same $saves saves: written to the marker\'s file', bytes, 'bytes');
        // Before: 100 programs on Windows and 20 on Linux, 40 flushes, 20 renames and 600 bytes.
        expect(did.waited, 0);
        expect(did.beside, programs.windows ? saves : 0, reason: 'the folder looked at, at each');
        expect(did.disk, (0, 0, 0));

        // Each is kept as before: the last words in the vault, nothing of them in the folder, and found again.
        expect(vault, {'standalone-secret-$secret': 'words $saves'});
        expectMarked();
        expectClosed();
        expect(await StandaloneFiles(dir).readSecret(secret), 'words $saves');
      });

      // Whatever else is in the marker's place is written over as ever: blanked where there is something, then the
      // marker, once each. (flushes, files renamed over it, bytes)
      const n = VaultFiles.marker.length;
      for (final (what, leave, wrote) in <(String, void Function(File f), (int, int, int))>[
        ('no file', (f) => f.deleteSync(), (1, 1, n)),
        ('an old secret', (f) => f.writeAsStringSync('abandon ability able about'), (2, 1, 26 + n)),
        ('zeros, from a stop between the blanking and the write', (f) => f.writeAsBytesSync(List.filled(n, 0)), (2, 1, 2 * n)),
        ('nothing in it', (f) => f.writeAsBytesSync(const []), (1, 1, n)),
        ('the marker with a line\'s end after it', (f) => f.writeAsStringSync('${VaultFiles.marker}\n'), (2, 1, 2 * n + 1)),
        ('the marker with a secret after it', (f) => f.writeAsStringSync('${VaultFiles.marker}abandon'), (2, 1, 2 * n + 7)),
        ('a part of the marker', (f) => f.writeAsStringSync(VaultFiles.marker.substring(0, 9)), (2, 1, 9 + n)),
        ('as many letters as the marker has', (f) => f.writeAsStringSync('Uplink-vault-v1'), (2, 1, 2 * n)),
        ('as many bytes that are no text', (f) => f.writeAsBytesSync(List.filled(n, 0xff)), (2, 1, 2 * n)),
        ('the marker behind a byte order mark', (f) => f.writeAsBytesSync([0xef, 0xbb, 0xbf, ...utf8.encode(VaultFiles.marker)]), (2, 1, 2 * n + 3)),
      ]) {
        test('in the marker\'s place, $what: the marker is written', () async {
          await files.writeSecret(secret, 'words 0');
          leave(file);
          final did = await cost(() => files.writeSecret(secret, 'words 1'));
          expect(did.disk, wrote);
          expect(did.waited, programs.windows ? 5 : 1, reason: 'the temporary file closed to others before a word goes in, and looked at after');
          expectMarked();
          expectClosed();
          expect(await files.readSecret(secret), 'words 1');
          // And a vault that can't be read later is told from a secret never kept.
          vault.clear();
          await expectLater(StandaloneFiles(dir).readSecret(secret), throwsA(isA<VaultUnreadable>()));
          expectMarked();
        });
      }

      test('a link or a folder in the marker\'s place is refused, whatever it leads to', () async {
        await files.writeSecret(secret, 'words 0');
        for (final text in ['someone else\'s', VaultFiles.marker]) {
          final other = File('${dir.path}/other')..writeAsStringSync(text);
          file.deleteSync();
          final link = Link(file.path)..createSync(other.path);
          await expectLater(files.writeSecret(secret, 'words 1'), throwsA(isA<PrivateFileException>()));
          expect(link.targetSync(), other.path);
          expect(other.readAsStringSync(), text);
          link.deleteSync();
          file.writeAsStringSync(VaultFiles.marker);
        }
        file.deleteSync();
        Directory(file.path).createSync();
        await expectLater(files.writeSecret(secret, 'words 1'), throwsA(isA<PrivateFileException>()));
        expect(besideIt(), isEmpty);
      });

      if (model == PrivateAccessModel.posix) {
        test('a marker\'s file others could read, or nobody can, is closed again', () async {
          await files.writeSecret(secret, 'words 0');
          for (final open in ['644', '660', '000', '700']) {
            Process.runSync('/bin/chmod', [open, file.path]);
            await files.writeSecret(secret, 'words 1');
            expectMarked();
          }
        });
      }

      test('the folder is seen to be closed at every save: opened up between two, it is closed again', () async {
        for (var i = 0; i < 3; i++) {
          openFolder(true);
          await files.writeSecret(secret, 'words $i');
          expectClosed();
          expectMarked();
        }
      });

      test('several secrets saved at once find it open: it is closed, and each of them kept', () async {
        final names = ['one', 'two', 'three'];
        for (final n in names) {
          programs.acl.seed('${dir.path}/secret-$n.key', ['$owner:(F)']);
          await files.writeSecret(n, 'words 0');
        }
        openFolder(true);
        await Future.wait([for (final n in names) files.writeSecret(n, 'words 1')]);
        expectClosed();
        // `icacls` reads a folder's list, changes it and writes it back: of two at work at once, one that read it before
        // the other took someone off it would open the folder to them again. So the app waits for whatever changes it.
        expect(programs.changedBeside, 0);
        for (final n in names) {
          expect(await files.readSecret(n), 'words 1');
          expect(File('${dir.path}/secret-$n.key').readAsStringSync(), VaultFiles.marker);
        }
      });

      test('a folder that can\'t be closed, or is a link, fails the save as it did', () async {
        await files.writeSecret(secret, 'words 0');
        openFolder(true);
        programs.refuse = true;
        await expectLater(files.writeSecret(secret, 'words 1'), throwsA(isA<PrivateFileException>()));
        expectMarked();
        programs.refuse = false;
        await files.writeSecret(secret, 'words 2');
        expectClosed();
        final link = Link('${dir.path}-link')..createSync(dir.path);
        addTearDown(link.deleteSync);
        await expectLater(StandaloneFiles(Directory(link.path)).writeSecret(secret, 'words 3'), throwsA(isA<PrivateFileException>()));
      });

      test('a vault that doesn\'t take it fails the save, the marker left as it was', () async {
        await files.writeSecret(secret, 'words 0');
        refuse = true;
        final did = await cost(() => expectLater(files.writeSecret(secret, 'words 1'), throwsA(isA<KeychainUnavailable>())));
        expect(did, (disk: (0, 0, 0), waited: 0, beside: 0));
        expect(vault.values, ['words 0']);
        expectMarked();
      });

      test('deleted while a save looks at the folder: neither the secret nor its marker is left', () async {
        await files.writeSecret(secret, 'words 0');
        programs.held = Completer();
        var saved = false;
        final saving = files.writeSecret(secret, 'words 1').then((_) => saved = true);
        for (var i = 0; i < 200 && !saved && programs.beside == 0; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        await files.deleteSecret(secret);
        programs.held!.complete();
        await saving;
        expect(vault, isEmpty);
        expect(file.existsSync(), isFalse);
        expect(await StandaloneFiles(dir).readSecret(secret), isNull, reason: 'never kept, not one that can\'t be read');
      });
    });
  }
}
