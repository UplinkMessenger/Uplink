// A loaded machine takes its time over a few thousand small files.
@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/account_crypto.dart';
import 'package:ghost_messaging/files/drive.dart';
import 'package:ghost_messaging/files/files_http.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/files/folder_sync.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/voice/voice.dart';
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

  /// Every write ends half way, with no room for the rest.
  bool full = false;

  /// Told before each change is made, and of a write once more with only the first part of it there.
  void Function()? look;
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

  T change<T>(String what, T Function() make, {void Function()? part, void Function()? undo}) {
    if (gone) throw _Gone();
    look?.call();
    if (look != null && part != null) {
      part();
      look!();
      undo!();
    }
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
  void createSync({bool recursive = false, bool exclusive = false}) => disk.change(
        exclusive ? '$_what created exclusively' : '$_what created',
        () => at.createSync(recursive: recursive, exclusive: exclusive),
      );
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
    final had = disk.look != null && at.existsSync() ? at.readAsBytesSync() : null;
    disk.change('$_what written', () {
      final bytes = encoding.encode(contents);
      path.endsWith('.tmp') ? disk.wholes++ : disk.lines++;
      disk.written += bytes.length;
      at.writeAsBytesSync(disk.full ? bytes.sublist(0, bytes.length ~/ 2) : bytes, mode: mode, flush: flush && !disk.quick);
      if (disk.full) throw FileSystemException('No space left on device', path);
    }, part: () => at.writeAsStringSync(contents.substring(0, contents.length * 2 ~/ 3), mode: mode, encoding: encoding), undo: () => had == null ? at.deleteSync() : at.writeAsBytesSync(had));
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
      final kept = record.readAsStringSync(), when = record.lastModifiedSync();
      final disk = _Disk();
      final r = await disk.run(() => engine().run());
      expect(r.line, 'In step.');
      expect(r.moved, 0);
      perf('foldersync1', 'file calls on the drawing thread by a pass over 2,000 files with nothing changed', disk.calls, 'calls');
      perf('foldersync2', 'bytes of state read and decoded on the drawing thread by a pass over 2,000 files with nothing changed', disk.loaded, 'bytes');
      perf('foldersync2', 'whole records written by a pass over 2,000 files with nothing changed', disk.wholes, 'writes');
      perf('foldersync2', 'bytes of state written by a pass over 2,000 files with nothing changed', disk.written, 'bytes');
      // The folder itself is looked at first, and no more.
      expect(disk.calls, lessThan(5));
      expect((disk.loaded, disk.written, disk.steps.length), (0, 0, 0));
      expect((record.readAsStringSync(), record.lastModifiedSync()), (kept, when));
      perf('foldersync2', 'longest such a pass held the drawing thread in one go (the least of 15 passes)', await _held(15, engine().run), 'ms');
    });

    test('three files of a megabyte brought down, and then replaced by newer ones', () async {
      final disk = _Disk();
      for (var i = 0; i < 3; i++) {
        drive.put('film $i.bin', '$i' * (1 << 20));
      }
      var r = await disk.run(() => engine().run());
      expect(r.stopped, isNull);
      expect(r.down, 3);
      expect(disk.steps.where((step) => step == '.ghost-sync-n.part created exclusively'), hasLength(3));
      perf('foldersync1', 'bytes checked on the drawing thread for three files of 1 MB brought down', disk.read, 'bytes');
      expect(disk.read, 0);
      for (var i = 0; i < 3; i++) {
        drive.put('film $i.bin', '${i + 5}' * (1 << 20));
      }
      disk.read = 0;
      r = await disk.run(() => engine().run());
      expect(r.stopped, isNull);
      expect(r.down, 3);
      expect(disk.steps.where((step) => step == '.ghost-sync-n.part created exclusively'), hasLength(6));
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
      // The first save, with no record yet for a journal to go on from, and the end; a line for each of the others.
      expect((disk.wholes, disk.lines), (2, 499));
      expect(disk.written, lessThan(500 * 600));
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
      // Of a build before, as here, the record is written at the first save; of this one, at the end.
      expect((disk.wholes, disk.lines), (1, 0));
      write('Projects 8/a file of some length, number 401.txt', 'changed here, and longer');
      final again = _Disk();
      expect((await again.run(() => engine().run())).up, 1);
      expect((again.wholes, again.lines), (1, 1));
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
      expect(back..sort(), ['up 0.txt', 'up 1.txt', 'up 2.txt']);
      // ignore: invalid_use_of_protected_member
      expect(store.hasListeners, isFalse);
    });

    test('is heard whichever end it is: stopped on the way, or put off with no relay to be reached', () async {
      final sync = StoreDrive(store, channel, tick: const Duration(minutes: 5));
      // The core grants the drive a write turn before the upload appears.
      // Observe that enqueue instead of assuming it happened synchronously.
      final queued = Completer<Transfer>();
      void onQueue() {
        if (!queued.isCompleted && store.transfers.isNotEmpty) queued.complete(store.transfers.single);
      }
      store.addListener(onQueue);
      // Listened to before it is stopped, since it may end while the stopping goes on.
      final stopped = expectLater(
        sync.upload((File('$root/stopped.bin')..writeAsBytesSync(Uint8List(9000 * 1000))).path, null, 'stopped.bin').timeout(const Duration(seconds: 20)),
        throwsA(isA<SyncSkip>()),
      );
      final Transfer pending;
      try {
        pending = await queued.future.timeout(const Duration(seconds: 20));
      } finally {
        store.removeListener(onQueue);
      }
      expect(pending.name, 'stopped.bin');
      expect(pending.state, isNot(TransferState.done));
      await store.cancel(pending);
      await stopped;
      expect(store.transfers, isEmpty);
      expect(store.of(channel).files, isEmpty);
      final away = FilesStore.forTest(base: null, signer: KeysSigner(NetKeys.generate()), data: Directory('${tmp.path}/away'));
      final waiting = StoreDrive(away, channel, tick: const Duration(minutes: 5)).upload((File('$root/waiting.txt')..writeAsStringSync('waiting')).path, null, 'waiting.txt');
      await expectLater(waiting.timeout(const Duration(seconds: 20)), throwsA(isA<SyncStop>()));
      expect(away.transfers, isEmpty);
      // ignore: invalid_use_of_protected_member
      expect((store.hasListeners, away.hasListeners), (false, false));
      await away.clear();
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

  group('foldersync3: a long run of uploads', () {
    late Relay relay;
    late _Line line;
    late FilesStore store;
    final mine = Drive.channelOf(Me.mineKeyOf(AccountCrypto.newWords()));
    setUp(() async {
      relay = Relay(files: Files(dir: Directory('${tmp.path}/relay')));
      line = _Line(Duration.zero);
      store = FilesStore.forTest(base: Uri.parse('http://127.0.0.1:${await relay.start(port: 0)}/files'), signer: KeysSigner(NetKeys.generate()), data: Directory('${tmp.path}/store'), http: () => line);
      await store.start();
    });
    tearDown(() async {
      await store.clear();
      await relay.stop();
    });

    /// A store with no relay to be reached: what it is to send fails at once, and is counted all the same. So a run of
    /// it takes as long as its turns do, however slow the machine.
    FilesStore cutOff() => FilesStore.forTest(base: null, signer: KeysSigner(NetKeys.generate()), data: tmp.createTempSync('away'));

    /// Sends [n] files to each of [channels] from such a store, one after another, and to all of them at once.
    Future<void> sent(List<VoiceChannel> channels, int n) async {
      final away = cutOff(), file = File('${tmp.path}/sent.txt')..writeAsStringSync('sent');
      await Future.wait([
        for (final c in channels)
          () async {
            for (var i = 0; i < n; i++) {
              await expectLater(StoreDrive(away, c).upload(file.path, null, 'sent.txt'), throwsA(isA<SyncStop>()));
            }
          }(),
      ]);
      await away.clear();
    }

    for (final (what, channels) in [
      ('goes no quicker than the relay takes it', [mine]),
      ('of several spaces at once goes no quicker either, as this device signs for them all', [for (var s = 0; s < 6; s++) VoiceChannel(seed: '$s' * 64, name: '$s', kind: SpaceKind.files)]),
    ]) {
      test(what, () async {
        // Of the 600 writes in a minute that the relay takes under one key, a small file is three: a blob begun, its one
        // piece, and its line in the log.
        expect(const FilesConfig().writesPerMinute, 600);
        await StoreDrive(store, channels.first).upload((File('$root/small.txt')..writeAsStringSync('small')).path, null, 'small.txt');
        expect(line.asked.where((r) => RegExp(r'^(POST blobs|PUT blobs/\w+|POST log)$').hasMatch(r)), hasLength(3));
        final all = Stopwatch()..start();
        await sent(channels, 30 ~/ channels.length);
        // So 330 ms each, but for 4 seconds in all, and with those no more than 585 in a minute.
        expect(all.elapsedMilliseconds, greaterThanOrEqualTo(30 * 330 - 4000 - 1));
      });
    }

    test('is held up by none of the removals before it', () async {
      final away = cutOff(), sync = StoreDrive(away, mine);
      final owner = Drive.signerOf(mine)!.id;
      final files = [
        for (var i = 0; i < 300; i++)
          SpaceFile(id: '$i'.padLeft(32, '0'), name: '$i.txt', size: 1, mime: 'text/plain', sha: '', key: Uint8List(32), prefix: Uint8List(8), by: owner, byName: '', at: i),
      ];
      away.put(mine, files);
      expect(away.of(mine).files, hasLength(300));
      for (final file in files) {
        await expectLater(sync.delete(DriveFile(id: file.id, path: file.name, size: file.size, sha: file.sha, at: file.at)), throwsA(isA<SyncSkip>()));
      }
      await away.clear();
      final one = Stopwatch()..start();
      await sent([mine], 1);
      // Its own turn, less than half a second, and not theirs, half a minute.
      expect(one.elapsedMilliseconds, lessThan(10000));
    });

    /// Does [then] a moment after the one upload there is first says [state], and is over once that is done.
    Future<void> after(TransferState state, void Function(Transfer t) then) {
      final done = Completer<void>();
      void look() {
        final t = store.transfers.lastOrNull;
        if (t?.state != state) return;
        store.removeListener(look);
        Timer(const Duration(milliseconds: 50), () {
          then(t!);
          done.complete();
        });
      }

      store.addListener(look);
      return done.future;
    }

    test('stops where the relay can\'t be reached, though the store soon tries again', () async {
      // So many that the next has to wait for its turn, as below.
      await sent([mine], 20);
      line.cut = true;
      // As it does whenever Voice says something changed, which is many times a minute.
      final again = after(TransferState.waiting, (t) {
        line
          ..cut = false
          ..late = const Duration(seconds: 2);
        if (store.transfers.contains(t)) store.retry(t);
      });
      await expectLater(StoreDrive(store, mine).upload((File('$root/put off.txt')..writeAsStringSync('put off')).path, null, 'put off.txt'), throwsA(isA<SyncStop>()));
      await again;
      expect(store.transfers, isEmpty);
    });

    test('keeps no second copy of a file changed as soon as it is up', () async {
      final engine = FolderSyncEngine(root: root, drive: _Late(store, mine, () => sent([mine], 20)), state: SyncState(record), now: _soon);
      final notes = File('$root/notes.txt')..writeAsStringSync('one');
      final changed = after(TransferState.done, (_) => notes.writeAsStringSync('two, and longer'));
      expect((await engine.run()).up, 1);
      await changed;
      final r = await engine.run();
      expect((r.up, r.both, r.skipped.length), (1, 0, 0));
      expect([for (final f in Directory(root).listSync()) f.path], [notes.path]);
      expect([for (final f in store.of(mine).files.values) (f.name, f.size)], [('notes.txt', 15)]);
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
          expect(SyncState(s.record).journal.existsSync(), isFalse, reason: 'taken into the record by the pass after');
          dir.deleteSync(recursive: true);
          stops++;
        }
      }
      perf('stops', 'places a pass with every kind of change in it was stopped at, and gone on from', stops, 'stops');
    });

    test('leaves the state, the folder and the drive only as it could when each save wrote the whole record', () async {
      final stage = await _Stage.set(Directory('${tmp.path}/stage')..createSync());
      // By how many changes of the folder and the drive a pass had made: all that could be found if it stopped there.
      Future<Map<int, Set<String>>> left(SyncState Function(File) state) async {
        final dir = Directory('${tmp.path}/looked at')..createSync();
        final s = stage.copy(dir), disk = _Disk(quick: true), out = <int, Set<String>>{};
        void look() => (out[disk.steps.where((step) => !step.startsWith('state')).length] ??= {}).add('${s.known}\n${s.here}\n${s.there}');
        disk.look = look;
        expect((await s.pass(disk, state)).stopped, isNull);
        look();
        dir.deleteSync(recursive: true);
        return out;
      }

      final before = await left(_Whole.new);
      expect(before.length, greaterThan(20));
      expect(await left(SyncState.new), before);
      // And from a record of a build before, which no journal can go on from.
      final j = jsonDecode(stage.record.readAsStringSync()) as Map;
      expect(j.remove('n'), isNotNull);
      stage.record.writeAsStringSync(jsonEncode(j));
      expect(await left(SyncState.new), before);
      // And from a record with the journal of a pass that was stopped, the last of its lines cut short.
      final files = j['files'] as Map, changed = {'both.txt': files['both.txt'], 'gone both.txt': files['gone both.txt'], 'never.txt': null};
      stage.record.writeAsStringSync(jsonEncode({...j, 'n': 'mark', 'files': {...files, 'both.txt': files['same.txt'], 'never.txt': files['both.txt']}..remove('gone both.txt')}));
      SyncState(stage.record).journal.writeAsStringSync('mark\n${jsonEncode(changed)}\n{"touched.txt":nu');
      expect(await left(SyncState.new), before);
    });
  });

  group('the record, and the journal beside it', () {
    late _Journal state;
    late File journal;
    SyncEntry entry(int n) => SyncEntry(size: n, modified: n * 1000, id: 'f$n', sha: 'sha of $n', at: n);
    Map<String, Object?> of(Map<String, SyncEntry> entries) => {for (final e in entries.entries) e.key: e.value.toJson()};
    // What a pass that begins now would go by.
    Map<String, Object?> kept() => of(_Journal.read(record.path).entries);

    /// Each kind of change a pass makes to the entries.
    final changes = <String, void Function(Map<String, SyncEntry>)>{
      'a new one, with every kind of letter in its name': (e) => e['Trip/\u00e9 \u5c71 "1"\n{}.txt'] = entry(7),
      'another in its place': (e) => e['0.txt'] = entry(8),
      'its time learned': (e) => e['1.txt'] = e['1.txt']!..at = 90,
      'a second copy kept': (e) => e['1.txt'] = e['1.txt']!..kept = 'f9',
      'one removed': (e) => e.remove('2.txt'),
      'one removed and set again': (e) => e['3.txt'] = e.remove('3.txt')!..size = 5,
      'several forgotten at once': (e) => e.removeWhere((p, _) => p.startsWith('0') || p.startsWith('3')),
      'every one': (e) => e.clear(),
      'one after that': (e) => e['4.txt'] = entry(4),
    };

    setUp(() {
      state = _Journal(record)..load();
      journal = state.journal;
      state.entries.addAll({for (var i = 0; i < 4; i++) '$i.txt': entry(i)});
      state.end(root);
      expect((record.existsSync(), journal.existsSync()), (true, false));
      expect(kept().keys, ['0.txt', '1.txt', '2.txt', '3.txt']);
    });

    test('each change is on the disk once saved, as a line of the journal, and at the end in the record alone', () {
      final before = record.readAsStringSync();
      var lines = 1;
      changes.forEach((what, change) {
        change(state.entries);
        state.save(root);
        expect(kept(), of(state.entries), reason: what);
        expect(journal.readAsLinesSync(), hasLength(++lines), reason: what);
        // Nothing changed since: nothing written.
        state.save(root);
        expect(journal.readAsLinesSync(), hasLength(lines), reason: what);
      });
      expect(record.readAsStringSync(), before);
      state.end(root);
      expect(journal.existsSync(), isFalse);
      expect(kept(), of(state.entries));
      expect(kept().keys, ['4.txt']);
    });

    test('cut short at any byte, the journal says what its last whole line left', () {
      final after = [kept()];
      for (final change in changes.values) {
        change(state.entries);
        state.save(root);
        after.add(of(state.entries));
      }
      final bytes = journal.readAsBytesSync();
      for (var n = 0; n <= bytes.length; n++) {
        journal.writeAsBytesSync(bytes.sublist(0, n));
        // The first line is the record's mark.
        final lines = bytes.take(n).where((b) => b == 10).length;
        expect(kept(), after[math.max(0, lines - 1)], reason: '$n of ${bytes.length} bytes');
      }
      // A power cut can leave the end of the last line without the rest of it.
      journal.writeAsBytesSync([...bytes, 0, 0, 0, 10]);
      expect(kept(), after.last);
      // A bad one before the last is nothing a stop leaves: as of a record that can't be read, nothing is gone by.
      journal.writeAsBytesSync([...bytes, 0, 0, 0, 10, ...utf8.encode('{"0.txt":null}\n')]);
      expect(kept(), isEmpty);
    });

    test('beside a record it doesn\'t go on from, the journal says nothing, and the next pass takes it away', () {
      state
        ..entries.remove('0.txt')
        ..save(root);
      final left = journal.readAsBytesSync();
      state
        ..entries['0.txt'] = entry(5)
        ..end(root);
      final now = of(state.entries);
      expect(now, contains('0.txt'));
      // The record written after it, where it couldn't be deleted.
      journal.writeAsBytesSync(left);
      expect(kept(), now);
      // Written since by an older build, which knows of no journal and no mark.
      final j = jsonDecode(record.readAsStringSync()) as Map;
      record.writeAsStringSync(jsonEncode(j..remove('n')));
      expect(kept(), now);
      // Even where that pass has nothing to do.
      _Journal(record)
        ..load()
        ..end(root);
      expect(journal.existsSync(), isFalse);
      expect(kept(), now);
    });

    test('where there can be no journal, or half a line of it, each save writes the record', () {
      Directory(journal.path).createSync();
      changes.forEach((what, change) {
        change(state.entries);
        state.save(root);
        expect(kept(), of(state.entries), reason: what);
      });
      Directory(journal.path).deleteSync();
      state
        ..entries['5.txt'] = entry(5)
        ..save(root);
      expect(journal.existsSync(), isTrue);
      final before = kept();
      // The disk full half way through a line, and then for the record too: the save fails, as it always did, with what
      // was saved before it still there.
      final disk = _Disk()..full = true;
      state.entries['6.txt'] = entry(6);
      IOOverrides.runWithIOOverrides(() => expect(() => state.save(root), throwsA(isA<FileSystemException>())), disk);
      expect(disk.steps, ['state .log written', 'state .tmp written']);
      expect(kept(), before);
      // Room again.
      state.save(root);
      expect(kept(), of(state.entries));
      expect(kept(), contains('6.txt'));
    });

    test('Stop syncing while the folder is read: the pass ends there, and writes nothing', () async {
      // Nothing to move, so nothing else would ask; and four files forgotten, which the end of a pass writes.
      final before = record.readAsStringSync();
      final r = await FolderSyncEngine(root: root, drive: drive, state: SyncState(record), now: _soon, stopped: () => true).run();
      expect((r.stopped, r.moved), ('stopped.', 0));
      expect(record.readAsStringSync(), before);
      expect((await engine().run()).stopped, isNull);
      expect(kept(), isEmpty);
    });
  });
}

/// What one path was when the folder and the drive were last in step.
class SyncEntry {
  SyncEntry({this.size = -1, this.modified = -1, this.id = '', this.sha = '', this.kept, this.at = -1});

  /// The local file's size and modified time (ms), and the drive's file id and SHA-256 of that content.
  int size, modified;
  String id, sha;

  /// When the drive's file was added ([DriveFile.at]); -1 where not known. An entry with no [id] and a time is a path
  /// removed by the sync: a copy of it in the drive no newer is one left from before, never brought down.
  int at;

  /// A drive file already written beside this path as a second copy, so it is not written again.
  String? kept;

  Map<String, Object?> toJson() => {'z': size, 'm': modified, 'id': id, 'h': sha, 'k': ?kept, if (at >= 0) 'a': at};
  static SyncEntry? fromJson(Object? j) {
    if (j is! Map) return null;
    return SyncEntry(size: (j['z'] as num?)?.toInt() ?? -1, modified: (j['m'] as num?)?.toInt() ?? -1, id: '${j['id'] ?? ''}', sha: '${j['h'] ?? ''}', kept: j['k'] as String?, at: (j['a'] as num?)?.toInt() ?? -1);
  }
}

/// A state's entries, which keep the paths changed since the last save, since [_Journal.save] writes those alone: every
/// change is made through here, one to an entry in place by setting it again.
class _Entries extends MapBase<String, SyncEntry> {
  _Entries(this._all);
  final Map<String, SyncEntry> _all;
  final Set<String> changed = {};

  @override
  Iterable<String> get keys => _all.keys;
  @override
  SyncEntry? operator [](Object? path) => _all[path];
  @override
  void operator []=(String path, SyncEntry e) {
    _all[path] = e;
    changed.add(path);
  }

  @override
  SyncEntry? remove(Object? path) {
    final had = _all.remove(path);
    if (had != null) changed.add('$path');
    return had;
  }

  @override
  void clear() {
    changed.addAll(_all.keys);
    _all.clear();
  }
}

/// A fixture that asks for changes by hand, including changes no live pass makes.
class _Journal extends SyncState {
  _Journal(super.file);

  final _Entries entries = _Entries({});
  String? _mark;
  bool _begun = false, _due = true;

  static ({Map<String, SyncEntry> entries, String? mark, bool due}) read(String path) {
    final file = File(path), journal = File('$path.log');
    final text = file.existsSync() ? file.readAsStringSync() : null;
    final bytes = journal.existsSync() ? journal.readAsBytesSync() : null;
    final found = jsonDecode(core.folderEntries(text, bytes)) as Map;
    final mark = text == null || bytes != null ? null : jsonDecode(text)['n'] as String?;
    return (entries: {for (final e in found.entries) e.key as String: SyncEntry.fromJson(e.value)!}, mark: mark, due: bytes != null || text == null);
  }

  void load() {
    final kept = read(file.path);
    entries._all.addAll(kept.entries);
    _mark = kept.mark;
    _due = kept.due;
  }

  void save(String root) {
    if (entries.changed.isEmpty) return;
    if (_mark == null) return _write(root);
    final line = jsonEncode({for (final p in entries.changed) p: entries[p]?.toJson()});
    try {
      write((step: _begun ? core.RecordStep.more : core.RecordStep.journal, text: _begun ? '$line\n' : '$_mark\n$line\n'));
    } on FileSystemException {
      _mark = null;
      return _write(root);
    }
    _begun = _due = true;
    entries.changed.clear();
  }

  void end(String root) {
    if (_due || entries.changed.isNotEmpty) _write(root);
  }

  void _write(String root) {
    final mark = '${DateTime.now().microsecondsSinceEpoch}-${math.Random().nextInt(1 << 30)}';
    final text = jsonEncode({'v': 1, 'root': root, 'n': mark, 'files': {for (final e in entries.entries) e.key: e.value.toJson()}});
    write((step: core.RecordStep.record, text: text));
    _mark = mark;
    _begun = _due = false;
    entries.changed.clear();
  }
}

/// The reference writes the entire record in place of every journal line.
class _Whole extends SyncState {
  _Whole(super.file);

  @override
  void write(core.RecordWrite change) {
    final record = jsonDecode(change.step == core.RecordStep.record ? change.text : file.readAsStringSync()) as Map;
    final files = record['files'] as Map;
    if (change.step != core.RecordStep.record) {
      for (final line in const LineSplitter().convert(change.text).skip(change.step == core.RecordStep.journal ? 1 : 0)) {
        (jsonDecode(line) as Map).forEach((path, step) => step == null ? files.remove(path) : files[path] = step);
      }
    }
    super.write((step: core.RecordStep.record, text: jsonEncode(record..remove('n'))));
  }
}

/// A line to the relay on which each request takes [late] more, or that is [cut].
class _Line extends IoFilesHttp {
  _Line(this.late);
  Duration late;
  bool cut = false;

  /// What was asked over it, the space's own path left out: "POST blobs".
  final List<String> asked = [];
  @override
  Future<FilesAnswer> send(String method, Uri url, Map<String, String> headers, List<int>? body) async {
    asked.add('$method ${url.pathSegments.skip(2).join('/')}');
    if (cut) throw FilesError(0, 'Can\'t reach the files server.');
    await Future<void>.delayed(late);
    return super.send(method, url, headers, body);
  }
}

/// The app's own drive, with [first] before its first upload.
class _Late extends StoreDrive {
  _Late(super.store, super.channel, this.first);
  Future<void> Function()? first;
  @override
  Future<DriveFile?> upload(String local, String? folder, String name) async {
    final before = first;
    first = null;
    await before?.call();
    return super.upload(local, folder, name);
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

  Future<SyncReport> pass([_Disk? disk, SyncState Function(File) state = SyncState.new]) {
    drive.disk = disk;
    final engine = FolderSyncEngine(root: root, drive: drive, state: state(record), now: _soon, forget: disk == null ? const {} : const {keep});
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

  /// What the state on the disk says of each path, the time of a file as it is here (another in each run, where it came
  /// down) said so.
  Map<String, Object?> get known {
    final kept = _Journal.read(record.path).entries;
    return {
      for (final p in kept.keys.toList()..sort())
        p: {...kept[p]!.toJson(), if (_file(p).statSync().modified.millisecondsSinceEpoch == kept[p]!.modified) 'm': 'as here'},
    };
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
