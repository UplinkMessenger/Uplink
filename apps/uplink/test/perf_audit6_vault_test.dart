@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/desktop/platform.dart';
import 'package:ghost_messaging/desktop/private_files.dart';
import 'package:ghost_messaging/desktop/system_vault.dart';
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/net/forward_secrecy.dart' show FsStore;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/standalone/store_files.dart';

import 'private_files_test.dart' show FakeWindowsAcl;
import 'support/open_space_fakes.dart' show FakeHub, FakeRoute;

// The sixth performance audit, batch "vault": what a secret saved costs on Windows and Linux, and how often a device's
// circle keys are saved.
//
// - vault1 (a): there the computer's vault holds a secret and the folder's file a marker in its place (VaultFiles).
//   Every save wrote the marker again though it said the same: the file blanked, a temporary one beside it made,
//   closed to others, written and renamed over it, by five programs one after another on Windows and one on Linux,
//   the app standing still for each.
// - vault1 (b): all a device knows of its circles' keys is one secret, written whole at each change, one write after
//   another (CircleKeys._save): ten changes in one turn were ten writes, of which only the last one's words matter.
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
      await held?.future;
      final did = _run(exe, args);
      after?.call(args);
      return did;
    };
  }

  final PrivateAccessModel model;
  FakeWindowsAcl acl = FakeWindowsAcl();
  int waited = 0, beside = 0;

  /// While set, a program run beside the app takes until it is completed.
  Completer<void>? held;

  /// Told what a program run beside the app was asked, once it has done it.
  void Function(List<String> args)? after;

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

/// Where a device's secrets are kept, each write kept count of. While [held] is set a write takes until it is
/// completed; one that [refuse] says no to fails, as the app's own does where the vault doesn't take it.
class _Secrets implements FsStore {
  final Map<String, String> kept = {};
  final List<String> written = [];
  Completer<void>? held;
  bool Function(int write)? refuse;

  int get bytes => written.fold(0, (n, text) => n + text.length);
  Map<String, dynamic> get keys => jsonDecode(kept[CircleKeys.secretsName]!) as Map<String, dynamic>;

  @override
  Future<String?> read(String name) async => kept[name];

  @override
  Future<void> write(String name, String value) async {
    written.add(value);
    final n = written.length;
    await held?.future;
    if (refuse?.call(n) ?? false) throw const KeychainUnavailable();
    kept[name] = value;
  }
}

/// A device's secrets as the app keeps them on a computer of its own: in the vault, a marker in the folder.
class _InFiles implements FsStore {
  _InFiles(this.files);
  final StandaloneFiles files;
  @override
  Future<String?> read(String name) => files.readSecret(name);
  @override
  Future<void> write(String name, String value) => files.writeSecret(name, value);
}

/// Everything asked for so far done, and what that asked for in turn: what takes no time of its own.
Future<void> _turn() => Future<void>.delayed(Duration.zero);

Circle _copy(Circle c) => Circle.fromJson(jsonDecode(jsonEncode(c.toJson())))!;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  CircleKeys.offThread = false;
  late Directory dir;
  late Map<String, String> vault;
  var refuse = false;
  var vaultCalls = 0;

  setUp(() {
    PrivateFiles.resetOverrides();
    SystemVault.resetForTest();
    dir = Directory.systemTemp.createTempSync('uplink-perf-vault');
    vault = {};
    refuse = false;
    vaultCalls = 0;
    VaultFiles.markersForTest = true;
    MacPlatform.useSystemVaultForTest = true;
    SystemVault.usableForTest = () async => true;
    SystemVault.readForTest = (account) async {
      vaultCalls++;
      return vault[account];
    };
    SystemVault.writeForTest = (account, value) async {
      vaultCalls++;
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
        for (final n in names) {
          expect(await files.readSecret(n), 'words 1');
          expect(File('${dir.path}/secret-$n.key').readAsStringSync(), VaultFiles.marker);
        }
      });

      test('opened again while it is being closed, as a second save\'s program may leave it: closed all the same, and the secret kept', () async {
        await files.writeSecret(secret, 'words 0');
        openFolder(true);
        // `icacls` reads a folder's list, changes it and writes it: one that read it before another took someone off it
        // and writes after puts them back.
        var undone = false;
        programs.after = (args) {
          if (undone || !args.contains(programs.windows ? '/remove' : '700')) return;
          undone = true;
          openFolder(true);
        };
        await files.writeSecret(secret, 'words 1');
        expect(undone, isTrue);
        expectClosed();
        expectMarked();
        expect(await files.readSecret(secret), 'words 1');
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

  group('vault1 (b), a device\'s circle keys saved', () {
    const day = 24 * 3600 * 1000;
    var now = DateTime.utc(2026, 12, 1).millisecondsSinceEpoch;
    late FakeHub hub;
    late NetKeys alice, maya;
    late Circles mine;
    late _Secrets hers;
    late CircleKeys k;

    setUp(() async {
      now = DateTime.utc(2026, 12, 1).millisecondsSinceEpoch;
      hub = FakeHub();
      alice = NetKeys.generate();
      maya = NetKeys.generate();
      mine = Circles.forTest(signer: KeysSigner(alice), route: FakeRoute(hub, alice.id));
      hers = _Secrets();
      k = CircleKeys(secrets: hers)..clock = () => now;
      await k.load();
    });
    tearDown(() => mine.clear());

    Future<List<Circle>> circles(int n) async => [for (var i = 0; i < n; i++) (await mine.make(name: 'Circle $i'))!];

    /// Another start of the device whose secrets are [s], or of one that has a copy of them.
    Future<(CircleKeys, _Secrets)> started(_Secrets s) async {
      final secrets = _Secrets()..kept.addAll(s.kept);
      final again = CircleKeys(secrets: secrets)..clock = () => now;
      await again.load();
      return (again, secrets);
    }

    /// Everything [keys] holds, as it keeps it: read off a write of its own, after one more change to it.
    Future<Map<String, dynamic>> all(CircleKeys keys, _Secrets s) async {
      keys.keptInbox('the look at it');
      await keys.flushed();
      return s.keys;
    }

    /// What is kept is what the device holds: started again from it, it holds the same.
    Future<void> expectKept(CircleKeys keys, _Secrets s) async {
      await keys.flushed();
      final (again, copy) = await started(s);
      expect(await all(again, copy), await all(keys, s));
    }

    /// A key [mine] made for [c], as it is handed to [keys], Maya's.
    Future<Map<String, Object?>> made(Circle c, CircleKeys keys) async =>
        (await mine.keys!.rotate(c, KeysSigner(alice), [CircleKeys.inboxOf(c.seed, maya.id, await keys.inboxSaid(c.seed, KeysSigner(maya)))!]))!.single;

    test('what a burst of changes costs a device in twelve circles, each with a new key a week for half a year', () async {
      final many = await circles(12);
      const weeks = 26;
      for (var w = 0; w < weeks; w++) {
        for (final c in many) {
          await k.rotate(Circle(seed: c.seed, owner: '', manifest: CircleManifest(owner: NetCrypto.hex(maya.public), name: c.name)), KeysSigner(maya), const []);
        }
        now += 7 * day;
      }
      await k.flushed();

      /// Three things heard or done in each circle, all in one turn.
      void burst(int newest) {
        for (final c in many) {
          k.hint(c.seed, newest);
        }
        for (final c in many) {
          k.keptInbox(c.seed);
          k.noteSaid(c.seed);
        }
      }

      final n = many.length * 3;
      hers.written.clear();
      burst(weeks + 1);
      await k.flushed();
      _perf('$n changes to a device\'s circle keys in one turn: times all of them were written', hers.written.length, 'writes');
      _perf('the same $n changes: given to the vault', hers.bytes, 'bytes');
      expect(hers.written, hasLength(1), reason: '$n before');
      expect(hers.written.last.length, greaterThan(100000), reason: 'all it knows of its circles\' keys is written each time');
      for (final c in many) {
        expect(k.known(c.seed), weeks + 1);
        expect(k.current(c.seed)!.epoch, weeks);
      }
      await expectKept(k, hers);

      // The same, heard while a write is still on its way.
      now += 2 * day;
      hers
        ..written.clear()
        ..held = Completer();
      k.keptInbox(many.first.seed);
      await _turn();
      expect(hers.written, hasLength(1));
      burst(weeks + 2);
      await _turn();
      expect(hers.written, hasLength(1), reason: 'one at a time');
      hers.held!.complete();
      hers.held = null;
      await k.flushed();
      _perf('$n changes while a write is on its way: times all of them were written, with that one', hers.written.length, 'writes');
      expect(hers.written, hasLength(2), reason: '${n + 1} before');
      await expectKept(k, hers);

      // A key made in the middle of such a burst, which is said to the circle's members at once: when it is kept.
      now += 2 * day;
      hers
        ..written.clear()
        ..held = Completer();
      burst(weeks + 3);
      final c = many.first;
      final said = (await k.rotate(Circle(seed: c.seed, owner: '', manifest: CircleManifest(owner: NetCrypto.hex(maya.public), name: c.name)), KeysSigner(maya), const []))!;
      final key = CircleEpoch.fromJson(said.single['h'])!;
      burst(weeks + 4);
      hers.held!.complete();
      hers.held = null;
      await k.flushed();
      final until = hers.written.indexWhere((t) => t.contains(key.commit)) + 1;
      _perf('a key made in the middle of such a burst: writes until it is kept', until, 'writes');
      expect(until, inInclusiveRange(1, 2), reason: '37 before');
      await expectKept(k, hers);
    });

    test('what a device handed twelve circles at once writes, through the app\'s own Circles', () async {
      final many = await circles(12);
      for (final c in many) {
        expect(await mine.rotateKey(c), isTrue);
      }
      hers
        ..written.clear()
        ..held = Completer();
      final her = Circles.forTest(signer: KeysSigner(maya), route: FakeRoute(hub, maya.id), keys: k);
      addTearDown(her.clear);
      for (final c in many) {
        her.join(_copy(mine.bySeed(c.seed)!));
      }
      await _turn();
      // Each circle's newest key heard of from its manifest, and the device's inbox said in each one's room.
      for (final c in many) {
        expect(k.known(c.seed), 1);
        expect(k.keepInboxNow(c.seed), isFalse);
      }
      hers.held!.complete();
      hers.held = null;
      await k.flushed();
      _perf('a device handed ${many.length} circles: times its circle keys were written', hers.written.length, 'writes');
      expect(hers.written, hasLength(2), reason: '24 before');
      await expectKept(k, hers);
    });

    test('and with both halves, a burst of changes on Windows', () async {
      final many = await circles(12);
      final programs = _Programs(PrivateAccessModel.windowsAcl);
      programs.acl
        ..seed(dir.path, ['$owner:(OI)(CI)(F)'])
        ..seed('${dir.path}/secret-$secret.key', ['$owner:(F)']);
      final secrets = _InFiles(StandaloneFiles(dir));
      final keys = CircleKeys(secrets: secrets)..clock = () => now;
      await keys.load();
      programs.waited = programs.beside = vaultCalls = 0;
      for (final c in many) {
        keys
          ..hint(c.seed, 1)
          ..keptInbox(c.seed)
          ..noteSaid(c.seed);
      }
      await keys.flushed();
      final n = many.length * 3;
      _perf('Windows, $n changes to a device\'s circle keys in one turn: programs the app stood still for', programs.waited, 'programs');
      _perf('Windows, the same $n changes: programs run while the app went on', programs.beside, 'programs');
      _perf('Windows, the same $n changes: writes to the vault and readings back', vaultCalls, 'calls');
      expect((programs.waited, programs.beside, vaultCalls), (0, 1, 2), reason: '180, 0 and 72 before');
      expect(File('${dir.path}/secret-$secret.key').readAsStringSync(), VaultFiles.marker);
      final again = CircleKeys(secrets: _InFiles(StandaloneFiles(dir)))..clock = () => now;
      await again.load();
      for (final c in many) {
        expect(again.known(c.seed), 1);
        expect(again.keepInboxNow(c.seed), isFalse);
        expect(again.renewDue(c.seed, devices: 3), isTrue, reason: 'something was said there');
      }
      expect(again.inboxKey, keys.inboxKey);
    });

    test('changes of every kind in one turn leave what they leave one at a time', () async {
      final many = await circles(4);
      final said = [
        for (final c in many) ...[
          for (var e = 0; e < 2; e++) (c, await made(c, k)),
        ],
      ];
      final (one, oneKept) = await started(hers);
      final (all, allKept) = await started(hers);
      final changes = <void Function(CircleKeys)>[
        for (final (c, m) in said) (keys) => expect(keys.take(c, maya.id, m), isTrue),
        for (final c in many) (keys) => keys.hint(c.seed, 3),
        for (final c in many) (keys) => keys.keptInbox(c.seed),
        for (final c in many) (keys) => keys.noteSaid(c.seed),
        (keys) => unawaited(keys.forget(many.last.seed)),
        // Said again, and heard of again once forgotten.
        (keys) => keys.keptInbox(many.first.seed),
        (keys) => keys.hint(many.last.seed, 5),
      ];
      for (final change in changes) {
        change(one);
        await one.flushed();
      }
      for (final change in changes) {
        change(all);
      }
      await all.flushed();
      expect(allKept.kept, oneKept.kept, reason: 'the same words, to the letter');
      expect((oneKept.keys['c'] as Map).keys, unorderedEquals([for (final c in many.take(3)) c.seed]));
      // A key taken there opens what is sealed with it after the next start.
      final (again, _) = await started(allKept);
      final sealed = mine.keys!.seal(many.first.seed, many.first.key, 'space', [1, 2, 3])!;
      expect(again.open(many.first.seed, many.first.key, 'space', sealed).clear, [1, 2, 3]);
      expect(again.lacking(many.first.seed), isTrue, reason: 'a third key is heard of');
    });

    test('keys made, a new inbox and a sign-out are kept too', () async {
      final many = await circles(3);
      final inbox = NetCrypto.hex(k.inboxKey);
      now += CircleKeys.inboxRenewEvery.inMilliseconds;
      final his = Circle(seed: many.first.seed, owner: '', manifest: CircleManifest(owner: NetCrypto.hex(maya.public), name: 'Hers'));
      final making = [k.rotate(his, KeysSigner(maya), const []), k.rotate(his, KeysSigner(maya), const [])];
      expect(k.renewInbox(), isTrue);
      k.noteSaid(many.last.seed);
      await Future.wait(making);
      await expectKept(k, hers);
      final (again, _) = await started(hers);
      expect(again.inboxKey, k.inboxKey);
      expect(NetCrypto.hex(again.inboxKey), isNot(inbox));
      expect(again.oldInboxes, 1);
      expect(again.current(his.seed)!.toJson(), k.current(his.seed)!.toJson());
      final sealed = k.seal(his.seed, his.key, 'space', [7])!;
      expect(again.open(his.seed, his.key, 'space', sealed).clear, [7]);
      await k.wipe();
      await expectKept(k, hers);
      final (after, _) = await started(hers);
      expect(after.current(his.seed), isNull);
      expect(after.oldInboxes, 0);
      expect(after.inboxKey, k.inboxKey);
    });

    test('what is waited for is kept once it is said to be: a first start\'s inbox, a circle left, a sign-out', () async {
      expect(hers.keys['d'], k.device, reason: 'load');
      final (again, _) = await started(hers);
      expect(again.inboxKey, k.inboxKey);
      final [left, stays] = await circles(2);
      for (final c in [left, stays]) {
        expect(k.take(c, maya.id, await made(c, k)), isTrue);
      }
      await k.flushed();

      // Each while a write asked for before it is on its way, others asked for behind that one, and more after.
      for (final (what, ask, gone) in <(String, Future<void> Function(), List<Circle>)>[
        ('a circle left', () => k.forget(left.seed), [left]),
        ('a sign-out', k.wipe, [left, stays]),
      ]) {
        now += 2 * day;
        hers.held = Completer();
        final inbox = NetCrypto.hex(k.inboxKey);
        k.keptInbox(stays.seed);
        await _turn();
        k.noteSaid(stays.seed);
        k.hint(stays.seed, k.known(stays.seed) + 1);
        var done = false;
        final asked = ask().then((_) => done = true);
        await _turn();
        expect(done, isFalse, reason: '$what: not kept yet');
        hers.held!.complete();
        hers.held = null;
        await asked;
        for (final c in gone) {
          expect(hers.kept[CircleKeys.secretsName], isNot(contains(c.seed)), reason: what);
        }
        if (gone.length > 1) {
          expect(hers.keys['c'], isEmpty);
          expect(NetCrypto.hex(k.inboxKey), isNot(inbox));
        }
        // Nothing asked for before it comes after it: signing out deletes the secret next (Account._wipe).
        final writes = hers.written.length;
        hers.kept.clear();
        await _turn();
        await k.flushed();
        await _turn();
        expect(hers.written, hasLength(writes), reason: what);
        expect(hers.kept, isEmpty);
        hers.kept[CircleKeys.secretsName] = hers.written.last;
      }
    });

    test('a write that fails fails for everyone who waits for it, and the next goes on', () async {
      final many = await circles(4);
      for (final c in many) {
        k.hint(c.seed, 1);
      }
      await k.flushed();
      hers.refuse = (_) => true;
      await Future.wait([
        for (final c in many.take(3)) expectLater(k.forget(c.seed), throwsA(isA<KeychainUnavailable>())),
      ]);
      expect(hers.keys['kh'], hasLength(4), reason: 'none of it kept');
      hers.refuse = null;
      k.keptInbox(many.last.seed);
      await k.flushed();
      expect(hers.keys['kh'], {many.last.seed: 1}, reason: 'all of it kept with the next');
      await expectKept(k, hers);

      // One fails while another waits behind it: that one keeps the words of both.
      hers
        ..written.clear()
        ..refuse = ((n) => n == 1)
        ..held = Completer();
      final first = expectLater(k.forget(many.last.seed), throwsA(isA<KeychainUnavailable>()));
      await _turn();
      k.hint(many.first.seed, 7);
      hers.held!.complete();
      hers.held = null;
      await first;
      await k.flushed();
      expect(hers.written, hasLength(2));
      expect(hers.keys['kh'], {many.first.seed: 7});
      await expectKept(k, hers);
    });

    test('ten changes nobody waits for, whose writes all fail, are told of once, as before', () async {
      final told = <Object>[];
      final writes = <int>[];
      await runZonedGuarded(() async {
        final secrets = _Secrets();
        final keys = CircleKeys(secrets: secrets);
        await keys.load();
        secrets.written.clear();
        secrets.refuse = (_) => true;
        for (var i = 0; i < 10; i++) {
          keys.keptInbox('circle $i');
        }
        await _turn();
        await _turn();
        writes.add(secrets.written.length);
      }, (e, _) => told.add(e));
      expect(writes.single, greaterThan(0));
      expect(told, [isA<KeychainUnavailable>()]);
    });
  });
}
