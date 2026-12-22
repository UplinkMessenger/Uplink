// A loaded machine takes its time over a few thousand small files.
@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account_crypto.dart';
import 'package:ghost_messaging/files/drive.dart';
import 'package:ghost_messaging/files/files_http.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/files/folder_sync.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_relay/files.dart';
import 'package:ghost_relay/relay.dart';

import 'folder_sync_test.dart' show FakeDrive;

/// The sixth performance audit, batch "foldersync" (lib/files/folder_sync.dart): what a pass over a synced folder costs
/// the thread that draws, what it writes of its own state, how it hears that an upload has ended, and that a stop
/// between any two of its steps loses, brings back or removes nothing of the person's. Each measurement prints
/// `PERF|<finding>|<what>|<number>|<unit>`.
void perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

/// The app gone: thrown at the change of the disk it ended at, and at every one asked for after it.
class _Gone extends Error {}

/// What a pass asks of the disk on this isolate, the one that draws (an override reaches no other), counted. With
/// [stopAt] the app is gone at that change of the disk or the drive, counted from 1: it and all after it are never
/// made, but for the first part of what was being written where [torn] says so.
base class _Disk extends IOOverrides {
  _Disk({this.stopAt = 0, this.torn = false, this.quick = false});
  final int stopAt;
  final bool torn;

  /// Nothing waits for the disk itself: for the many short runs that look at what is written and not at how surely.
  final bool quick;
  bool gone = false;

  /// Every change so far, in words. The state's own begin with "state".
  final List<String> steps = [];

  /// How many files' kinds were asked, how many looked at, how many folders listed, and how many bytes of files read.
  int types = 0, stats = 0, lists = 0, read = 0;
  int get calls => types + stats + lists;

  /// Writes of the whole record, writes of anything else beside it, the bytes of all of them, and the bytes read back.
  int wholes = 0, lines = 0, written = 0, loaded = 0;

  @override
  File createFile(String path) => _DiskFile(this, super.createFile(path));
  @override
  Directory createDirectory(String path) => _DiskFolder(this, super.createDirectory(path));
  @override
  FileSystemEntityType fseGetTypeSync(String path, bool followLinks) {
    types++;
    return super.fseGetTypeSync(path, followLinks);
  }

  @override
  FileStat statSync(String path) {
    stats++;
    return super.statSync(path);
  }

  T change<T>(String what, T Function() make, {void Function()? part}) {
    if (gone) throw _Gone();
    steps.add(what);
    if (steps.length == stopAt) {
      gone = true;
      if (torn) part?.call();
      throw _Gone();
    }
    return make();
  }

  Future<T> run<T>(Future<T> Function() body) => IOOverrides.runWithIOOverrides(body, this);
}

class _DiskFolder implements Directory {
  _DiskFolder(this.disk, this.at);
  final _Disk disk;
  final Directory at;
  @override
  String get path => at.path;
  @override
  Directory get parent => at.parent;
  @override
  bool existsSync() => at.existsSync();
  @override
  void createSync({bool recursive = false}) => disk.gone ? throw _Gone() : at.createSync(recursive: recursive);
  @override
  List<FileSystemEntity> listSync({bool recursive = false, bool followLinks = true}) {
    disk.lists++;
    return at.listSync(recursive: recursive, followLinks: followLinks);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DiskFile implements File {
  _DiskFile(this.disk, this.at);
  final _Disk disk;
  final File at;

  /// What this is in the words of [_Disk.steps]: the state's own by kind, any other by its name.
  String get _what => path.contains('state.json') ? 'state ${path.substring(path.lastIndexOf('state.json') + 10)}' : path.substring(path.lastIndexOf('/') + 1).replaceAll(RegExp(r'\d{10,}-\d+'), 'n');

  @override
  String get path => at.path;
  @override
  Directory get parent => at.parent;
  @override
  bool existsSync() => at.existsSync();
  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) => at.open(mode: mode);
  @override
  Future<int> length() => at.length();
  @override
  int lengthSync() => at.lengthSync();
  @override
  FileStat statSync() => at.statSync();
  @override
  String readAsStringSync({Encoding encoding = utf8}) {
    if (_what.startsWith('state')) disk.loaded += at.lengthSync();
    return at.readAsStringSync(encoding: encoding);
  }

  @override
  Uint8List readAsBytesSync() => at.readAsBytesSync();
  @override
  Stream<List<int>> openRead([int? start, int? end]) => at.openRead(start, end).map((piece) {
        disk.read += piece.length;
        return piece;
      });
  @override
  void writeAsBytesSync(List<int> bytes, {FileMode mode = FileMode.write, bool flush = false}) => at.writeAsBytesSync(bytes, mode: mode, flush: flush);
  @override
  void writeAsStringSync(String contents, {FileMode mode = FileMode.write, Encoding encoding = utf8, bool flush = false}) {
    disk.change('$_what written', () {
      final bytes = encoding.encode(contents);
      path.endsWith('.tmp') ? disk.wholes++ : disk.lines++;
      disk.written += bytes.length;
      at.writeAsBytesSync(bytes, mode: mode, flush: flush && !disk.quick);
    }, part: () => at.writeAsStringSync(contents.substring(0, contents.length * 2 ~/ 3), mode: mode, encoding: encoding));
  }

  @override
  Future<File> copy(String to) => disk.change('a copy written', () => at.copy(to));
  @override
  File renameSync(String to) => disk.change('$_what moved into place', () => at.renameSync(to));
  @override
  void deleteSync({bool recursive = false}) => disk.change('$_what deleted', () => at.deleteSync(recursive: recursive));
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The longest this isolate was held in one go while [during] ran, in ms: how long the window would have stood still.
/// The least of several, which is the one that waited least on whatever else this machine was doing.
Future<double> _held(int times, Future<void> Function() during) async {
  var least = double.infinity;
  for (var i = 0; i < times; i++) {
    least = math.min(least, await _heldOnce(during));
  }
  return least;
}

Future<double> _heldOnce(Future<void> Function() during) async {
  var going = true;
  var longest = 0;
  final clock = Stopwatch()..start();
  void look() {
    longest = math.max(longest, clock.elapsedMicroseconds);
    clock.reset();
    if (going) Timer.run(look);
  }

  Timer.run(look);
  await during();
  going = false;
  look();
  return longest / 1000;
}

/// The folder is read an hour from now, so nothing the test has just written is "still being written".
DateTime _soon() => DateTime.now().add(const Duration(hours: 1));

void main() {
  late Directory tmp;
  late String root;
  late FakeDrive drive;
  late File record;

  void write(String path, String words) => File('$root/$path')
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(words);
  FolderSyncEngine engine({int most = 2000, int walkMost = 20000}) => FolderSyncEngine(root: root, drive: drive, state: SyncState(File(record.path)), now: _soon, most: most, walkMost: walkMost);

  /// [n] files in [n] / 50 folders, on both sides and in step: the record is written here, as a pass leaves it, rather
  /// than by a first sync of them all.
  void inStep(int n) {
    final files = <String, Object?>{};
    for (var i = 0; i < n; i++) {
      final path = 'Projects ${i ~/ 50}/a file of some length, number $i.txt';
      write(path, 'words $i');
      final f = drive.put(path, 'words $i'), s = File('$root/$path').statSync();
      files[path] = {'z': s.size, 'm': s.modified.millisecondsSinceEpoch, 'id': f.id, 'h': f.sha, 'a': f.at};
    }
    record
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(jsonEncode({'v': 1, 'root': root, 'files': files}));
  }

  setUp(() {
    tmp = Directory(Directory.systemTemp.createTempSync('perf-audit6-foldersync').resolveSymbolicLinksSync());
    root = FolderSyncEngine.resolve((Directory('${tmp.path}/Synced')..createSync()).path)!;
    drive = FakeDrive(tmp);
    record = File('${tmp.path}/app/state.json');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  group('foldersync1, foldersync2: planning a pass', () {
    test('2,000 files here beside 2,000 others in the drive', () async {
      for (var i = 0; i < 2000; i++) {
        write('Here ${i ~/ 50}/file $i.txt', '$i');
        drive.put('There ${i ~/ 50}/file $i.txt', '$i');
      }
      FolderSyncEngine.debugNamesCompared = 0;
      // Walked and planned, with nothing moved.
      final r = await engine(most: 0).run();
      perf('foldersync1', 'names compared to plan one pass, 2,000 files only here and 2,000 only in the drive', FolderSyncEngine.debugNamesCompared, 'names');
      expect(r.stopped, isNull);
      expect(r.capped, isTrue);
      expect(r.moved, 0);
      // One look at a set for each file here; it was one at every name in the drive.
      expect(FolderSyncEngine.debugNamesCompared, 2000);
      perf('foldersync1', 'longest such a pass held the drawing thread in one go (the least of 9 passes)', await _held(9, engine(most: 0).run), 'ms');
    });

    test('a name that differs only by capitals from one in the drive goes nowhere, and any other goes up', () async {
      // Never the same folder on a disk that tells no capitals apart: the drive has the other.
      write('Notes/Plan.md', 'here');
      write('Notes/plan 2.md', 'here too');
      drive.put('notes/plan.md', 'there');
      drive.put('Notes/Other.md', 'there too');
      final r = await engine().run();
      expect(r.stopped, isNull);
      expect(drive.paths, ['Notes/Other.md', 'Notes/plan 2.md', 'notes/plan.md']);
      expect(File('$root/Notes/Plan.md').readAsStringSync(), 'here');
      expect(File('$root/Notes/Other.md').readAsStringSync(), 'there too');
      expect(r.skipped, {'with a name that differs only by capitals': 1});
    });
  });

  group('foldersync1, foldersync2: the walk', () {
    test('leaves out what can\'t go, says why in the order met, and takes nothing it left out for gone', () async {
      // In step once: any of these taken for gone would be removed from the drive.
      final once = ['a/in step.txt', 'gone.txt', 'now a folder.txt', 'now a link.txt', 'shut/in step.txt', 'written still.txt'];
      for (final p in once) {
        write(p, p);
      }
      expect((await engine().run()).up, once.length);
      for (final p in ['gone.txt', 'now a folder.txt', 'now a link.txt']) {
        File('$root/$p').deleteSync();
      }
      Directory('$root/now a folder.txt').createSync();
      Link('$root/now a link.txt').createSync('$root/a/in step.txt');
      File('$root/written still.txt').setLastModifiedSync(_soon().add(const Duration(hours: 1)));
      for (final p in ['.hidden/here.txt', 'what?.txt', 'what?/here.txt', '1/2/3/4/5/6/7/8/9/too deep.txt']) {
        write(p, p);
      }
      // The first is a folder's name here.
      for (final p in ['a', '.hidden/there.txt', '../there.txt', 'A/in step.txt', 'new/there.txt']) {
        drive.put(p, p);
      }
      final before = drive.paths;
      void shut(bool yes) => Process.runSync('chmod', [yes ? '000' : '755', '$root/shut']);
      shut(true);
      addTearDown(() => shut(false));
      try {
        Directory('$root/shut').listSync();
        return markTestSkipped('No folder is shut to root');
      } on FileSystemException {
        // Shut.
      }
      var r = await engine().run();
      expect(r.line, 'In step, but for 9 left out (1 too deep in folders, 1 a link, 1 can\'t be read, 2 with a name My files can\'t hold, 1 still being written, 2 with a name this computer can\'t hold, 1 with a name that differs only by capitals).');
      expect((r.moved, r.down), (1, 1));
      expect(File('$root/new/there.txt').readAsStringSync(), 'new/there.txt');
      expect(drive.paths, before, reason: 'a folder couldn\'t be read, so nothing is taken for gone');
      shut(false);
      r = await engine().run();
      expect((r.moved, r.deletedThere), (1, 1));
      expect(drive.paths, before..remove('gone.txt'));
      expect(Directory('$root/a').existsSync(), isTrue);
    }, skip: Platform.isWindows ? 'No folder is shut by chmod there' : null);

    test('no further than its most, and what lies past that isn\'t taken for gone', () async {
      for (var i = 0; i < 5; i++) {
        write('$i.txt', '$i');
      }
      expect((await engine().run()).up, 5);
      final r = await engine(walkMost: 3).run();
      expect((r.capped, r.moved, r.heldHere.length), (true, 0, 0));
      expect(drive.paths, hasLength(5));
    });
  });

  group('foldersync1, foldersync2: what a pass asks of the disk on the thread that draws', () {
    test('a folder of 2,000 files with nothing changed', () async {
      inStep(2000);
      final disk = _Disk();
      final r = await disk.run(() => engine().run());
      expect(r.line, 'In step.');
      expect(r.moved, 0);
      perf('foldersync1', 'file calls on the drawing thread by a pass over 2,000 files with nothing changed', disk.calls, 'calls');
      perf('foldersync2', 'bytes of state read and decoded on the drawing thread by a pass over 2,000 files with nothing changed', disk.loaded, 'bytes');
      perf('foldersync2', 'whole records written by a pass over 2,000 files with nothing changed', disk.wholes, 'writes');
      perf('foldersync2', 'bytes of state written by a pass over 2,000 files with nothing changed', disk.written, 'bytes');
      perf('foldersync2', 'longest such a pass held the drawing thread in one go (the least of 15 passes)', await _held(15, engine().run), 'ms');
    });

    test('three files of a megabyte brought down, and then replaced by newer ones', () async {
      final disk = _Disk();
      for (var i = 0; i < 3; i++) {
        drive.put('film $i.bin', '$i' * (1 << 20));
      }
      var r = await disk.run(() => engine().run());
      expect(r.down, 3);
      perf('foldersync1', 'bytes checked on the drawing thread for three files of 1 MB brought down', disk.read, 'bytes');
      expect(disk.read, 0);
      for (var i = 0; i < 3; i++) {
        drive.put('film $i.bin', '${i + 5}' * (1 << 20));
      }
      disk.read = 0;
      r = await disk.run(() => engine().run());
      expect(r.down, 3);
      expect(r.both, 0);
      perf('foldersync1', 'bytes checked on the drawing thread for three files of 1 MB replaced by newer ones', disk.read, 'bytes');
      expect(disk.read, 0);
      for (var i = 0; i < 3; i++) {
        expect(File('$root/film $i.bin').readAsStringSync(), '${i + 5}' * (1 << 20));
      }
    });
  });

  group('foldersync2, foldersync3: what a pass writes of its state', () {
    test('a first sync of 500 files', () async {
      for (var i = 0; i < 500; i++) {
        write('Projects ${i ~/ 50}/a file of some length, number $i.txt', 'words $i');
      }
      final disk = _Disk();
      final r = await disk.run(() => engine().run());
      expect(r.up, 500);
      expect(r.line, 'In step.');
      perf('foldersync3', 'whole records written by a first sync of 500 files', disk.wholes, 'writes');
      perf('foldersync3', 'bytes of state written by a first sync of 500 files', disk.written, 'bytes');
      expect((jsonDecode(record.readAsStringSync()) as Map)['files'], hasLength(500));
      expect((await engine().run()).moved, 0);
    });

    test('one file changed in a folder of 2,000', () async {
      inStep(2000);
      write('Projects 7/a file of some length, number 361.txt', 'changed here, and longer');
      final disk = _Disk();
      final r = await disk.run(() => engine().run());
      expect(r.up, 1);
      expect(drive.deletes, 1, reason: 'the older one replaced');
      perf('foldersync3', 'whole records written for one file changed in a folder of 2,000', disk.wholes, 'writes');
      perf('foldersync3', 'bytes of state written for one file changed in a folder of 2,000', disk.written, 'bytes');
    });
  });

  group('foldersync3: the end of an upload', () {
    late Relay relay;
    late Uri base;
    late FilesStore store;
    final channel = Drive.channelOf(Me.mineKeyOf(AccountCrypto.newWords()));
    setUp(() async {
      relay = Relay(files: Files(dir: Directory('${tmp.path}/relay')));
      base = Uri.parse('http://127.0.0.1:${await relay.start(port: 0)}/files');
      store = FilesStore.forTest(base: base, signer: KeysSigner(NetKeys.generate()), data: Directory('${tmp.path}/store'), piece: 2);
      await store.start();
    });
    tearDown(() async {
      await store.clear();
      await relay.stop();
    });

    test('three uploads with the look every so often put off for five minutes', () async {
      final sync = StoreDrive(store, channel, tick: const Duration(minutes: 5));
      final back = <String>[];
      final sent = [
        for (var i = 0; i < 3; i++)
          sync.upload((File('$root/up $i.txt')..writeAsStringSync('words $i')).path, null, 'up $i.txt').then((f) => back.add('${f?.path}')),
      ];
      final up = Stopwatch()..start();
      while (store.of(channel).files.length < 3 && up.elapsed < const Duration(seconds: 60)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(store.of(channel).files, hasLength(3));
      await Future.any([Future.wait(sent), Future<void>.delayed(const Duration(seconds: 10))]);
      perf('foldersync3', 'uploads of three that came back without waiting for the next look', back.length, 'uploads');
    });

    test('how long a pass waits on after a file is up, on a line of 70 ms to the relay', () async {
      final far = FilesStore.forTest(base: base, signer: KeysSigner(NetKeys.generate()), data: Directory('${tmp.path}/far'), http: () => _Line(const Duration(milliseconds: 70)));
      await far.start();
      // The app's own way of looking.
      final sync = StoreDrive(far, channel);
      final all = Stopwatch()..start(), after = Stopwatch();
      void done() {
        if (far.transfers.lastOrNull?.state == TransferState.done) after.start();
      }

      far.addListener(done);
      for (var i = 0; i < 12; i++) {
        await sync.upload((File('$root/one after another $i.txt')..writeAsStringSync('words $i')).path, null, 'one after another $i.txt');
        after.stop();
      }
      far.removeListener(done);
      expect(far.of(channel).files, hasLength(12));
      perf('foldersync3', 'what a pass waited on after each of 12 small files was up, together, on a line of 70 ms to the relay', after.elapsedMilliseconds, 'ms');
      perf('foldersync3', 'what those 12 files took in all', all.elapsedMilliseconds, 'ms');
      await far.clear();
    });
  });

  group('a stop between any two steps of a pass', () {
    test('loses, brings back and removes nothing of the person\'s', () async {
      final stage = await _Stage.set(Directory('${tmp.path}/stage')..createSync());
      final all = _Disk(quick: true);
      final whole = stage.copy(Directory('${tmp.path}/whole')..createSync());
      final r = await whole.pass(all);
      expect(r.stopped, isNull);
      // Every kind of thing a pass does was in it.
      expect([r.up, r.down, r.both, r.deletedThere, r.removedHere], everyElement(greaterThan(1)));
      expect(all.steps.length, greaterThan(40));
      // The state on the disk says that the newer is up before the older is removed, and that the other's copy is beside
      // the file here before that goes up.
      for (final (before, after) in [('changed here.txt sent up', 'changed here.txt removed from the drive'), ('.ghost-sync-n.part moved into place', 'both.txt sent up')]) {
        final to = all.steps.indexOf(after), from = all.steps.lastIndexOf(before, to);
        expect(from, inInclusiveRange(0, to), reason: '$before, then $after');
        expect(all.steps.sublist(from, to).where((s) => s.startsWith('state') && s.endsWith('written')), isNotEmpty, reason: '$before, then $after');
      }
      await whole.settle();
      _expectKept(whole, 'never stopped');

      var stops = 0;
      for (var at = 1; at <= all.steps.length; at++) {
        for (final torn in [false, if (all.steps[at - 1].endsWith('written')) true]) {
          final dir = Directory('${tmp.path}/stopped')..createSync();
          final s = stage.copy(dir);
          final disk = _Disk(stopAt: at, torn: torn, quick: true);
          expect((await s.pass(disk)).stopped, isNotNull);
          expect(disk.steps, all.steps.take(at));
          await s.settle();
          _expectKept(s, 'stopped ${torn ? 'half way through' : 'before'} step $at, ${all.steps[at - 1]}');
          dir.deleteSync(recursive: true);
          stops++;
        }
      }
      perf('stops', 'places a pass with every kind of change in it was stopped at, and gone on from', stops, 'stops');
    });
  });
}

/// A line to the relay on which each request takes [late] more.
class _Line extends IoFilesHttp {
  _Line(this.late);
  final Duration late;
  @override
  Future<FilesAnswer> send(String method, Uri url, Map<String, String> headers, List<int>? body) async {
    await Future<void>.delayed(late);
    return super.send(method, url, headers, body);
  }
}

/// A drive whose changes are steps too ([_Disk.change]).
class _StepDrive extends FakeDrive {
  _StepDrive(super.dir);
  _Disk? disk;

  @override
  Future<DriveFile?> upload(String local, String? folder, String name) => disk == null ? super.upload(local, folder, name) : disk!.change('$name sent up', () => super.upload(local, folder, name));
  @override
  Future<bool> delete(DriveFile f) => disk == null ? super.delete(f) : disk!.change('${f.path} removed from the drive', () => super.delete(f));
}

/// A folder and a drive with something of every kind for one pass to do, as an earlier pass and the person since have
/// left them. [set] makes the first, and [copy] another just like it.
class _Stage {
  _Stage(this.dir) : drive = _StepDrive(dir);
  final Directory dir;
  final _StepDrive drive;
  String get root => '${dir.path}/Synced';
  File get record => File('${dir.path}/app/state.json');

  /// Kept, as the person said, for the one pass after.
  static const keep = 'keep.txt';
  static final _when = DateTime.utc(2026, 1, 1);
  var _at = 0;

  File _file(String path) => File('$root/$path');
  void _write(String path, String words) => _file(path)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(words)
    ..setLastModifiedSync(_when.add(Duration(seconds: ++_at)));

  Future<SyncReport> pass([_Disk? disk]) {
    drive.disk = disk;
    final engine = FolderSyncEngine(root: root, drive: drive, state: SyncState(record), now: _soon, forget: disk == null ? const {} : const {keep});
    return disk == null ? engine.run() : disk.run(engine.run);
  }

  /// The app opened again, and passes until one has nothing to do.
  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      final r = await pass();
      expect(r.stopped, isNull);
      if (r.moved + r.both == 0) return;
    }
    fail('the passes never came to rest');
  }

  static const _older = ['gone here, an older left.txt', 'gone there, an older left.txt'];

  static Future<_Stage> set(Directory dir) async {
    final s = _Stage(dir);
    Directory(s.root).createSync();
    for (final p in [..._older, 'both.txt', 'changed here.txt', 'changed there.txt', 'changed unseen.txt', 'gone both.txt', 'Gone/here.txt', 'Gone/there.txt', keep, 'learns.txt', 'not ours.txt', 'touched.txt', 'unchanged.txt']) {
      s._write(p, '$p: one');
    }
    await s.pass();
    // The older of these isn't this device's to remove, and stays in the drive under the newer.
    for (final p in _older) {
      s.drive.refuse.add(s.drive.of(p).single.id);
      s._write(p, '$p: two');
    }
    await s.pass();
    DriveFile newest(String p) => s.drive.of(p).reduce((a, b) => a.at > b.at ? a : b);

    // What the person has done since, here and on another device.
    s._write('changed here.txt', 'changed here.txt: two');
    s.drive.put('changed there.txt', 'changed there.txt: two');
    s._write('both.txt', 'both.txt: mine');
    s.drive.put('both.txt', 'both.txt: theirs');
    for (final p in ['Gone/here.txt', _older[0], 'gone both.txt', keep, 'not ours.txt']) {
      s._file(p).deleteSync();
    }
    s.drive.refuse.add(s.drive.of('not ours.txt').single.id);
    for (final p in ['Gone/there.txt', 'gone both.txt']) {
      s.drive.remove(p);
    }
    s.drive.files.remove(newest(_older[1]).id);
    s._file('touched.txt').setLastModifiedSync(_when.add(const Duration(days: 1)));
    final unseen = s._file('changed unseen.txt'), when = unseen.lastModifiedSync();
    unseen
      ..writeAsStringSync('changed unseen.txt: TWO')
      ..setLastModifiedSync(when);
    s.drive.remove('changed unseen.txt');
    s._write('new here.txt', 'new here.txt: one');
    s.drive.put('New/there.txt', 'New/there.txt: one');
    s._write('same.txt', 'same.txt: one');
    s.drive.put('same.txt', 'same.txt: one');
    s._write('differs.txt', 'differs.txt: mine');
    s.drive.put('differs.txt', 'differs.txt: theirs');
    // As a build from before the drive's time was kept left it.
    final kept = jsonDecode(s.record.readAsStringSync()) as Map;
    ((kept['files'] as Map)['learns.txt'] as Map).remove('a');
    s.record.writeAsStringSync(jsonEncode(kept));
    return s;
  }

  _Stage copy(Directory to) {
    final s = _Stage(to);
    for (final e in dir.listSync(recursive: true).whereType<File>()) {
      File('${to.path}${e.path.substring(dir.path.length)}')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(e.readAsBytesSync())
        ..setLastModifiedSync(e.lastModifiedSync());
    }
    // The drive's files under the names they have, and its next name the one it would have been.
    for (var n = drive.files.values.fold(0, (n, f) => math.max(n, f.$1.at)); n > 0; n--) {
      s.drive.put('', '');
    }
    s.drive.files
      ..clear()
      ..addAll(drive.files);
    s.drive.refuse.addAll(drive.refuse);
    return s;
  }

  /// The words of every file in the folder, by path; those of a pass's own temporary files are nobody's.
  Map<String, String> get here => {
        for (final e in Directory(root).listSync(recursive: true, followLinks: false).whereType<File>().toList()..sort((a, b) => a.path.compareTo(b.path)))
          if (!e.path.contains(FolderSyncEngine.partStart)) e.path.substring(root.length + 1): e.readAsStringSync(),
      };

  /// The words of every file in the drive, by path, the newest first.
  Map<String, List<String>> get there => {
        for (final p in drive.paths) p: [for (final f in drive.of(p)..sort((a, b) => b.at - a.at)) utf8.decode(drive.files[f.id]!.$2)],
      };
}

/// That what the person had and did stands, wherever the pass was stopped ([why]).
void _expectKept(_Stage s, String why) {
  final here = s.here, there = s.there;
  // Each file nobody removed is on both sides, as whoever last changed it left it.
  for (final (p, words) in [
    ('changed here.txt', 'two'),
    ('changed there.txt', 'two'),
    ('changed unseen.txt', 'TWO'),
    ('learns.txt', 'one'),
    ('new here.txt', 'one'),
    ('New/there.txt', 'one'),
    ('not ours.txt', 'one'),
    ('same.txt', 'one'),
    ('touched.txt', 'one'),
    ('unchanged.txt', 'one'),
    // Changed on both: mine under its name, theirs beside it.
    ('both.txt', 'mine'),
    ('differs.txt', 'mine'),
  ]) {
    expect(here[p], '$p: $words', reason: why);
    expect(there[p]?.first, '$p: $words', reason: why);
  }
  for (final p in ['both', 'differs']) {
    expect(here['$p (from My files).txt'], '$p.txt: theirs', reason: why);
    expect(there['$p (from My files).txt']?.first, '$p.txt: theirs', reason: why);
  }
  // What was removed on one side is gone from both and stays gone; from here, into the hidden folder.
  for (final p in ['Gone/here.txt', 'Gone/there.txt', 'gone both.txt', ..._Stage._older]) {
    expect(here[p], isNull, reason: '$why: $p');
  }
  for (final p in ['Gone/here.txt', 'Gone/there.txt', 'gone both.txt']) {
    expect(there[p], isNull, reason: '$why: $p');
  }
  for (final p in _Stage._older) {
    expect(there[p], ['$p: one'], reason: '$why: the older of $p isn\'t ours to remove');
  }
  expect(here['${FolderSyncEngine.binName}/Gone/there.txt'], 'Gone/there.txt: one', reason: why);
  expect(here['${FolderSyncEngine.binName}/${_Stage._older[1]}'], '${_Stage._older[1]}: two', reason: why);
  expect(here.keys.where((p) => p.startsWith(FolderSyncEngine.binName)), hasLength(2), reason: '$why: nothing else was taken for removed');
}
