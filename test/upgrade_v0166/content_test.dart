// Run against record_content_test.dart's v0.16.6 output. All writes are to private copies.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/files/files_model.dart';
import 'package:ghost_messaging/files/folder_sync.dart';
import 'package:ghost_messaging/files/kept_log.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/notes/notes_doc.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/voice/voice.dart' show VoiceChannel;
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart' show NetKeys, NetCrypto;

import '../support/circle_records.dart' show CircleByHand;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final archive = Directory('test/upgrade_v0166/recording/content');
  const sms = MethodChannel('ghost_messaging/sms');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory root;
  late Map<String, dynamic> expected;
  late String space, room;
  late int at;
  File file(String name) => File('${root.path}/$name');
  Map<String, dynamic> read(String name) => jsonDecode(file(name).readAsStringSync()) as Map<String, dynamic>;

  setUp(() {
    root = Directory('test/upgrade_v0166').createTempSync('content-run-');
    addTearDown(() {
      messenger.setMockMethodCallHandler(sms, null);
      root.deleteSync(recursive: true);
    });
    for (final src in archive.listSync(recursive: true, followLinks: false).whereType<File>()) {
      final dest = File('${root.path}${src.path.substring(archive.path.length)}');
      dest.parent.createSync(recursive: true);
      src.copySync(dest.path);
    }
    expected = read('expected.json');
    space = expected['space'] as String;
    room = expected['files'] as String;
    at = expected['at'] as int;
  });

  Future<AppState> open() async {
    final prefs = read('choices.json').cast<String, String>();
    messenger.setMockMethodCallHandler(sms, (call) async {
      if (call.method == 'prefs') return prefs;
      if (call.method == 'setPref') prefs[call.arguments['key'] as String] = call.arguments['value'] as String;
      return null;
    });
    final app = AppState();
    await app.load();
    expect(app.choice('notes_doc', ''), isNotEmpty);
    return app;
  }

  Future<void> checkCircles(AppState app) async {
    final keys = file('circle-keys.json');
    final before = read('circle-keys.json');
    // Treat the upgrade as immediate even when the recording is months old.
    final now = DateTime.fromMillisecondsSinceEpoch(at + 30000);
    final circles = Circles.forTest(
      seat: AppCore(now: () => now),
      signer: KeysSigner(NetKeys.fromScalar(List<int>.filled(32, 17))),
      app: app,
      name: 'Maya',
      keys: keys.readAsStringSync(),
    );
    try {
      await circles.settled;
      final circle = circles.bySeed(expected['circle'] as String)!;
      expect(circle.mine, isTrue);
      expect(circle.manifest.isSigned, isTrue);
      expect(circle.name, 'Maya workshop');
      expect(circle.spaces.map((s) => s.name), ['General', 'Lounge']);
      expect(circles.keys.known(circle.seed), 1);
      final message = circles.keys.open(circle.seed, circle.key, 'space', file('circle-message.bin').readAsBytesSync());
      expect(utf8.decode(message.clear!), 'Maya’s workshop');
      await circles.writeLate();
      await circles.settled;
      final after = jsonDecode(circles.keptKeys) as Map;
      for (final field in ['d', 'i', 'iq']) {
        if (before.containsKey(field)) expect(equals(before[field]).matches(after[field], {}), isTrue, reason: field);
      }
      keys.writeAsStringSync(circles.keptKeys, flush: true);
    } finally {
      await circles.clear();
    }
  }

  Future<void> checkSpaces(AppState app) async {
    final seat = AppCore();
    try {
      final running = seat.running;
      running.add(
        core.CorePart(
          kept: {for (final name in core.personalSpaceKeys()) name: app.choice(name, '')},
          keep: app.keep,
          begin: (c) => c.personalSpacesBegin().ignore(),
        ),
      );
      final list = await running.personalSpaces().first.timeout(const Duration(seconds: 10));
      expect(list.own.map((c) => c.name), unorderedEquals(['Field notes', 'Maya photos']));
      expect(VoiceChannel.of(list.own.singleWhere((c) => c.seed == expected['chat'])).chatRoom, space);
      expect(list.own.singleWhere((c) => c.seed == expected['photos']).name, 'Maya photos');
      expect(list.read.singleWhere((r) => r.seed == expected['chat']).at, at);
    } finally {
      await seat.end();
    }
  }

  Future<void> messages(AppState app, int before, int after, {bool damaged = false, bool repair = false}) async {
    final seat = AppCore();
    final db = file('rooms.sqlite').absolute.path;
    final whole = file('spaces/$space.json'), tail = file('spaces/$space.tail');
    try {
      final running = seat.running;
      await running.roomsBegin(db);
      Future<void> check(int n) async {
        final rows = await running.roomMessages(space, 50);
        expect(rows.map((m) => m.text), ['Rain at noon', 'Sunset 🌄'].take(n));
        for (var i = 0; i < rows.length; i++) {
          expect(rows[i].from, expected['owner']);
          expect(rows[i].name, 'Maya');
          expect(rows[i].at, at + i + 1);
        }
      }

      await check(before);
      await running.roomTakeOld(
        space: space,
        file: whole.readAsBytesSync(),
        tail: tail.existsSync() ? tail.readAsBytesSync() : null,
        choices: [for (final e in app.withPrefix('hangout_$space').entries) (name: e.key, value: e.value)],
      );
      await check(after);
      if (damaged) {
        // A damaged snapshot may contain messages absent from the database.
        final out = await running.roomGiveOld(space);
        expect(out.map((e) => e.name), isNot(contains('hangout_${space}_m')));
      } else if (repair) {
        final out = await running.roomGiveOld(space);
        final text = out.singleWhere((e) => e.name == 'hangout_${space}_m').value;
        expect((jsonDecode(text) as List).length, 2);
        whole.writeAsStringSync(text, flush: true);
        tail.deleteSync();
      }
    } finally {
      await seat.end();
    }
  }

  Future<void> checkPlugins(AppState app) async {
    final plugins = InstalledPlugins(
      root: Directory('${root.path}/plugins'),
      registry: PluginRegistry([]),
      reviewKeys: [expected['reviewer'] as String],
      storeAllowed: true,
      devAllowed: false,
    );
    try {
      await plugins.load(app, appVersion: '0.16.6', within: const Duration(seconds: 20));
      final pack = plugins.storeOf('bills')!;
      expect(pack.running, isTrue, reason: pack.problem);
      expect(pack.version, '1.0.0');
      expect(pack.sha256, expected['sha']);
      expect(pack.listing['listedAt'], 1763000000000);
      expect(app.choice('plugin_xbills', ''), 'on');
    } finally {
      plugins.dispose();
    }
  }

  void checkNotes(AppState app) {
    final notes = NotesDoc(AppNotesPort(app));
    try {
      expect(notes.text, 'Maya’s notes\n- visit Zürich');
      final saved = core.noteOpen(app.choice('notes_doc', '')).saved;
      expect(saved.outbox.waiting, hasLength(2));
      expect(saved.head, isNotNull);
      notes.keepNow();
    } finally {
      notes.dispose();
    }
  }

  core.FileChanges checkFiles() {
    final whole = file('space-files/spaces/$room.json');
    final view = KeptLog.read(whole, room, '', const OwnerRules(null))!.view;
    final log = view.entries.map(LoggedOp.fromCore).toList();
    expect(log, hasLength(6));
    expect(log.every((op) => op.trust == OpTrust.signed), isTrue);
    final files = FilesList.empty().changed(view, log).files;
    expect(files, hasLength(5));
    for (var i = 1; i <= 5; i++) {
      final photo = files['$i'.padLeft(32, '0')]!;
      expect(photo.name, i == 1 ? 'Zürich.jpg' : 'Photo $i.jpg');
      expect(photo.size, 32000 + i);
      expect(photo.thumb?.length, 13400);
      expect(photo.by, expected['owner']);
    }
    return view;
  }

  Future<void> checkBlobs(core.FileChanges view) async {
    final log = view.entries.map(LoggedOp.fromCore).toList();
    for (final photo in FilesList.empty().changed(view, log).files.values) {
      final bytes = file('space-files/${photo.id}.bin').readAsBytesSync();
      final plain = (await core.openChunks(
        file: (key: photo.key, prefix: photo.prefix, id: photo.id, size: photo.size, chunk: photo.chunk),
        first: 0,
        sealed: bytes,
      ))!;
      expect(plain, hasLength(photo.size));
      expect(NetCrypto.hex(NetCrypto.sha256(plain)), photo.sha);
    }
  }

  Map<String, dynamic> checkSync([int n = 3]) {
    final sync = SyncState(file('folder-sync/maya.json'));
    final entries =
        jsonDecode(core.folderEntries(sync.file.readAsStringSync(), sync.journal.existsSync() ? sync.journal.readAsBytesSync() : null)) as Map<String, dynamic>;
    expect(entries, hasLength(n));
    expect(entries['Trips/first.txt'], {'id': 'a' * 32, 'z': 91, 'm': at, 'h': '11' * 32, 'a': at});
    if (n > 1) expect(entries['retired.txt'], {'id': '', 'z': -1, 'm': -1, 'h': '', 'a': at + 1});
    if (n > 2) {
      expect(entries['Zürich.md'], {'id': 'b' * 32, 'k': 'c' * 32, 'z': 21, 'm': at, 'h': '22' * 32, 'a': at + 2});
    }
    return entries;
  }

  test('released content opens with the same state through a restart', () async {
    for (var launch = 0; launch < 2; launch++) {
      final app = await open();
      await checkCircles(app);
      await checkSpaces(app);
      await messages(app, launch == 0 ? 0 : 2, 2);
      checkNotes(app);
      await checkPlugins(app);
      await checkBlobs(checkFiles());
      checkSync();
      file('choices.json').writeAsStringSync(jsonEncode(app.withPrefix('')), flush: true);
    }
  });

  test('room import preserves a damaged snapshot and replays its journal after recovery', () async {
    final tail = file('spaces/$space.tail');
    final bytes = tail.readAsBytesSync();
    tail.writeAsBytesSync(bytes.sublist(0, bytes.length ~/ 2));
    await messages(await open(), 0, 1);
    tail.writeAsBytesSync(bytes);
    await messages(await open(), 1, 2);
    final whole = file('spaces/$space.json');
    final saved = whole.readAsBytesSync();
    whole.writeAsStringSync('[{');
    await messages(await open(), 2, 2, damaged: true);
    expect(whole.readAsStringSync(), '[{');
    expect(tail.readAsBytesSync(), bytes);
    whole.writeAsBytesSync(saved, flush: true);
    await messages(await open(), 2, 2, repair: true);
    await messages(await open(), 2, 2);
    checkFiles();
    checkSync();
  });

  test('a retry after an unavailable or damaged database retains the source rooms', () async {
    final db = file('rooms.sqlite');
    final blocked = Directory(db.path)..createSync();
    final app = await open();
    await expectLater(messages(app, 0, 2), throwsA(isA<core.CoreRefusal>()));
    blocked.deleteSync();
    await messages(await open(), 0, 2);
    final damaged = utf8.encode('broken page' * 100);
    db.writeAsBytesSync(damaged, flush: true);
    await messages(await open(), 0, 2);
    final held = root.listSync().whereType<File>().where((f) => f.path.startsWith('${db.path}.unreadable-'));
    expect(held.any((f) => equals(damaged).matches(f.readAsBytesSync(), {})), isTrue);
    await messages(await open(), 2, 2);
  });

  test('sync replays exactly the completed journal entries after every cut', () {
    final journal = file('folder-sync/maya.json.log');
    final bytes = journal.readAsBytesSync();
    var lines = 0;
    for (var end = 0; end <= bytes.length; end++) {
      if (end > 0 && bytes[end - 1] == 10) lines++;
      journal.writeAsBytesSync(bytes.sublist(0, end));
      checkSync(lines < 2 ? 1 : lines);
    }
    expect(lines, 3);
  });

  test('space file and sync snapshots stay readable across interrupted replacements', () async {
    final view = checkFiles();
    final whole = core.filesSnapshot(entries: view.entries, strict: view.strict, info: view.info)!;
    final kept = file('space-files/spaces/$room.json');
    final log = KeptLog()..add((mark: 17291, whole: core.filesRepair(whole, 17291)!, tail: ''));
    final write = log.take(() => whole, kept.path);
    expect(write['beside'], file('space-files/spaces/$room.tail').path);
    final sync = SyncState(file('folder-sync/maya.json'));
    checkSync();
    final seat = AppCore();
    late core.RecordWrite compact;
    try {
      final job = await seat.running.folderBegin(8, (
        name: 'Maya',
        root: 'Maya',
        record: sync.file.readAsStringSync(),
        journal: sync.journal.readAsBytesSync(),
        here: [(path: 'Trips/first.txt', stamp: (size: 91, modified: at)), (path: 'Zürich.md', stamp: (size: 21, modified: at))],
        there: [
          (path: 'Trips/first.txt', id: 'a' * 32, size: 91, sha: '11' * 32, at: at),
          (path: 'Zürich.md', id: 'b' * 32, size: 21, sha: '22' * 32, at: at + 2),
          // A remote copy older than the removal must stay removed.
          (path: 'retired.txt', id: 'd' * 32, size: 12, sha: '33' * 32, at: at),
        ],
        blocked: [],
        unreadable: false,
        capped: false,
        largest: null,
        free: null,
        allow: [],
        keep: [],
        most: 2000,
        hold: 20,
      ));
      expect(job.step, core.FolderStep.over);
      compact = job.writes.single;
      expect(compact.step, core.RecordStep.record);
      await seat.running.folderEnd(8);
    } finally {
      await seat.end();
    }
    void replaceFiles() => KeptLog.put(kept.path, write);
    void replaceSync() => sync.write(compact);
    for (final step in ['create', 'write', 'rename', 'delete']) {
      void interrupt(void Function() put) {
        void run() => IOOverrides.runWithIOOverrides(put, _StopAt(step));
        if (step == 'delete') {
          run(); // The committed record supersedes a leftover journal.
        } else {
          expect(run, throwsA(isA<FileSystemException>()));
        }
      }

      interrupt(replaceFiles);
      if (step != 'create') interrupt(replaceSync);
      checkFiles();
      checkSync();
    }
    replaceFiles();
    replaceSync();
    expect(file('space-files/spaces/$room.tail').existsSync(), isFalse);
    expect(sync.journal.existsSync(), isFalse);
    checkFiles();
    checkSync();
  });
}

final class _StopAt extends IOOverrides {
  _StopAt(this.step);
  final String step;
  @override
  File createFile(String name) {
    final f = super.createFile(name);
    return name.endsWith('.tmp') || name.endsWith('.tail') || name.endsWith('.log') ? _Interrupted(f, step) : f;
  }
}

class _Interrupted extends Fake implements File {
  _Interrupted(this.file, this.step);
  final File file;
  final String step;
  Never stop() => throw FileSystemException('Interrupted write', file.path, const OSError('No space left', 28));
  @override
  bool existsSync() => file.existsSync();
  @override
  void createSync({bool recursive = false, bool exclusive = false}) {
    if (step == 'create') stop();
    file.createSync(recursive: recursive, exclusive: exclusive);
  }

  @override
  void writeAsStringSync(String value, {FileMode mode = FileMode.write, Encoding encoding = utf8, bool flush = false}) {
    if (step == 'write') {
      file.writeAsStringSync(value.substring(0, value.length ~/ 2), flush: true);
      stop();
    }
    file.writeAsStringSync(value, mode: mode, encoding: encoding, flush: flush);
  }

  @override
  File renameSync(String newPath) {
    if (step == 'rename') stop();
    return file.renameSync(newPath);
  }

  @override
  void deleteSync({bool recursive = false}) {
    if (step == 'delete' && !file.path.endsWith('.tmp')) stop();
    file.deleteSync(recursive: recursive);
  }
}
