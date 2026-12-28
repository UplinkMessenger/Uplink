import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/files/files_http.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/torrents/files.dart';
import 'package:ghost_messaging/torrents/transfers.dart';
import 'package:ghost_messaging/torrents/worker.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/voice.dart';
import 'package:uplink_crypto/crypto.dart';

import 'fixture.dart';

const limits = (upload: 1048576, download: 0, seedSeconds: 0);

Matcher fails(String code) => throwsA(isA<TorrentFailure>().having((failure) => failure.code, 'code', code));

/// Echo only signed folder log entries, leaving uploads on the real queue.
class _Folders implements FilesHttp {
  _Folders(this.author);
  final String author;
  final entries = <Map<String, Object>>[];

  @override
  Future<FilesAnswer> send(String method, Uri url, Map<String, String> headers, List<int>? body) async {
    final log = url.path.endsWith('/log');
    final after = int.tryParse(url.queryParameters['after'] ?? '') ?? 0;
    if (log && method == 'POST') {
      expect(after, entries.length);
      entries.add({'s': after + 1, 'by': author, 'at': 100, 'o': base64Encode(body!), 'c': 1});
    }
    final info = FilesInfo(seq: entries.length, quota: 1 << 30, cas: true).toJson();
    final result = log ? {'seq': entries.length, 'ops': entries.skip(after).toList(), 'info': info} : info;
    return (status: 200, body: Stream<List<int>>.value(utf8.encode(jsonEncode(result))));
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FixtureWorker worker;
  late TorrentTransfers transfers;
  late ValueNotifier<bool> access;

  setUp(() {
    worker = FixtureWorker();
    access = ValueNotifier(true);
    transfers = TorrentTransfers(worker, allowed: () => access.value, watch: [access]);
  });

  tearDown(() {
    transfers.dispose();
    access.dispose();
  });

  test('paths from paired accounts never choose a parent directory', () {
    expect(torrentAccountFolder('../Users/other'), matches(r'^account-[0-9a-f]+$'));
    expect(torrentAccountFolder('Alice'), isNot(torrentAccountFolder('alice')));
    expect(() => torrentAccountFolder(''), fails('account'));
  });

  test('offline review and rejected consent never send a network operation', () async {
    await expectLater(transfers.lookup(testMagnet, consent: false), fails('consent'));
    final preview = await transfers.inspect('/sample.torrent');
    expect(preview.magnet, isNull, reason: 'the worker returns a magnet for imports too, but no snapshot is held');
    expect(worker.calls.single.args, {'path': '/sample.torrent'});
    final selected = [11];
    final plan = await transfers.preflight(preview, selected, directory: '/chosen', saveAs: 'day.txt');
    selected.add(7);
    await expectLater(transfers.start(plan, limits, consent: false), fails('consent'));
    await expectLater(transfers.seed(preview, limits, consent: true), fails('consent'));
    expect(worker.calls.map((r) => r.op), ['inspect', 'preflight']);
    final job = await transfers.start(plan, limits, consent: true);
    expect(worker.calls.last.args, {
      'token': 'local-review', 'selected': [11], 'directory': '/chosen', 'saveAs': 'day.txt',
      'consent': true, 'seedSeconds': 0, 'uploadLimit': 1048576, 'downloadLimit': 0,
    });
    expect(job.state, TorrentState.downloading);
    await transfers.control(job.id, TorrentAction.pause);
    expect(transfers.jobs.single.state, TorrentState.paused);
    await transfers.control(job.id, TorrentAction.resume);
    worker.jobs = [testJob(state: 'failed')];
    await transfers.refresh();
    expect(transfers.jobs.single.state, TorrentState.failed);
    await transfers.control(job.id, TorrentAction.retry);
    expect(transfers.jobs.single.state, TorrentState.downloading);
    await transfers.control(job.id, TorrentAction.remove);
    expect(transfers.jobs, isEmpty);
    expect(worker.calls.where((r) => r.op == 'remove').single.args, {'job': 'one'});
  });

  test('a collision or inadequate free space blocks Start', () async {
    final preview = await transfers.lookup(testMagnet, consent: true);
    worker.conflicts = ['handout.txt'];
    final existing = await transfers.preflight(preview, [7], directory: '/dest');
    await expectLater(transfers.start(existing, limits, consent: true), fails('conflict'));
    worker.conflicts = [];
    worker.free = 11;
    final small = await transfers.preflight(preview, [7]);
    expect(worker.calls.last.args, {'token': 'local-review', 'selected': [7], 'directory': null});
    await expectLater(transfers.start(small, limits, consent: true), fails('noSpace'));
    expect(worker.calls.where((r) => r.op == 'start'), isEmpty);
  });

  test('a logical folder preserves nested names and seeding uses the reviewed snapshot', () async {
    final preview = await transfers.snapshot(name: 'Workshop', sourceFiles: [
      (path: '/cache/sha', components: ['part-2', 'notes.txt']),
    ]);
    final command = worker.calls.single.args;
    expect(command['sources'], [{'path': '/cache/sha', 'components': ['part-2', 'notes.txt']}]);
    expect(command.containsKey('source'), isFalse);
    expect(command['consent'], isFalse);
    await transfers.save(preview, '/dest/Workshop.torrent');
    expect(worker.calls.last.args['path'], '/dest/Workshop.torrent');
    expect(worker.calls.last.args['consent'], isFalse);
    expect(transfers.jobs, isEmpty);
    final job = await transfers.seed(preview, (upload: 262144, download: 0, seedSeconds: 3600), consent: true);
    expect(job.state, TorrentState.seeding);
    expect(worker.calls.last.args, {'token': 'local-review', 'uploadLimit': 262144, 'downloadLimit': 0, 'consent': true, 'seedSeconds': 3600});
  });

  test('one outstanding poll, and revoking access drops a late answer', () async {
    worker.held = Completer();
    final pending = transfers.refresh();
    expect(transfers.refresh(), same(pending));
    expect(worker.calls, hasLength(1));
    access.value = false;
    expect(worker.closed, isTrue);
    worker.held!.complete({'jobs': [testJob()]});
    await pending;
    expect(transfers.jobs, isEmpty);
    access.value = true;
    await expectLater(transfers.inspect('/unwanted'), fails('disabled'));
    expect(worker.calls, hasLength(1));
  });

  test('a stale jobs reply cannot erase a newly started download', () async {
    final preview = await transfers.inspect('/sample.torrent');
    final plan = await transfers.preflight(preview, [7], directory: '/chosen');
    final poll = worker.held = Completer();
    final pending = transfers.refresh();
    worker.held = null;
    await transfers.start(plan, limits, consent: true);
    poll.complete({'jobs': []});
    await pending;
    expect(transfers.jobs.single.id, 'one');
  });

  test('the Files queue gets independent copies, and only after approval while permission is still held', () async {
    final root = Directory.systemTemp.createTempSync('torrent-files-');
    final payload = Directory('${root.path}/jobs/one/payload')..createSync(recursive: true);
    final original = File('${payload.path}/handout.txt')..writeAsStringSync('hello files!');
    final previous = FilesStore.instance;
    final store = FilesStore.instance = FilesStore.forTest(base: null, signer: KeysSigner(NetKeys.generate()), data: root);
    final space = VoiceChannel.make('Workshop', kind: SpaceKind.files);
    final own = Voice.instance.own;
    Voice.instance.own = [space];
    try {
      store.put(space, [], folders: {'Notes'});
      final target = TorrentDestination(space, 'Notes');
      expect(target.allowed, isTrue);
      worker.jobs = [testJob(state: 'complete', paths: [original.path], done: 12)];
      await transfers.refresh();
      await transfers.refresh();
      final job = transfers.jobs.single;
      expect(store.transfers, isEmpty);
      Voice.instance.own = [];
      await expectLater(target.upload(transfers, job, root), fails('permission'));
      expect(store.transfers, isEmpty);
      Voice.instance.own = [space];
      await target.upload(transfers, job, root);
      final upload = store.transfers.single;
      expect(upload.folder, 'Notes');
      expect(upload.owned, isTrue);
      expect(upload.path, isNot(original.path));
      original.deleteSync();
      expect(File(upload.path!).readAsStringSync(), 'hello files!');
      expect(target.conflicts(['one/A.txt', 'two/a.txt']), isEmpty);
      expect(target.conflicts(['one/A.txt', 'one/a.txt']), ['one/a.txt']);
      expect(() => target.conflicts(['one/../../other.txt']), fails('folder'));
      expect(() => target.conflicts(['a/b/c/d/e/f/g/h/other.txt']), fails('folder'));
    } finally {
      Voice.instance.own = own;
      FilesStore.instance = previous;
      await store.clear();
      root.deleteSync(recursive: true);
    }
  });

  test('a paused seed with verified staged files needs no peer connection before upload', () {
    expect(TorrentJob.from(testJob(paths: ['/stage/file.txt'], done: 12)).canPublish, isTrue);
    expect(TorrentJob.from(testJob(paths: ['/stage/file.txt'], done: 6)).canPublish, isFalse);
    expect(TorrentJob.from(testJob(done: 12)).canPublish, isFalse);
  });

  test('the first approved upload creates missing folders in parent order through Files', () async {
    final root = Directory.systemTemp.createTempSync('torrent-target-');
    final source = File('${root.path}/jobs/one/payload/content/a/b/week.txt')
      ..createSync(recursive: true)
      ..writeAsStringSync('hello files!');
    final previous = FilesStore.instance;
    final signer = KeysSigner(NetKeys.generate());
    final log = _Folders(signer.id);
    final store = FilesStore.instance = FilesStore.forTest(
      base: Uri.parse('https://files.test/files'), signer: signer, data: root, http: () => log,
    );
    final space = VoiceChannel.make('Workshop', kind: SpaceKind.files);
    final own = Voice.instance.own;
    Voice.instance.own = [space];
    try {
      store.put(space, []);
      final target = TorrentDestination(space, null);
      worker.jobs = [testJob(state: 'complete', paths: [source.path], relativePaths: ['a/b/week.txt'], done: 12)];
      await transfers.refresh();
      expect(log.entries, isEmpty);
      expect(store.transfers, isEmpty);
      await target.upload(transfers, transfers.jobs.single, root);
      expect(log.entries, hasLength(2));
      expect(store.of(space).folders, {'a', 'a/b'});
      expect(store.transfers.single.folder, 'a/b');
    } finally {
      Voice.instance.own = own;
      FilesStore.instance = previous;
      await store.clear();
      root.deleteSync(recursive: true);
    }
  });

  test('restored Files suggestions contain no secret and nested uploads preserve duplicate basenames', () async {
    final root = Directory.systemTemp.createTempSync('torrent-folders-');
    final payload = Directory('${root.path}/jobs/one/payload/content')..createSync(recursive: true);
    const paths = ['drafts/map.txt', 'final/map.txt'];
    final originals = [
      for (final (index, rel) in paths.indexed)
        (File('${payload.path}/$rel')..createSync(recursive: true)..writeAsStringSync('file-$index')),
    ];
    final previous = FilesStore.instance;
    final store = FilesStore.instance = FilesStore.forTest(base: null, signer: KeysSigner(NetKeys.generate()), data: root);
    final space = VoiceChannel.make('Workshop', kind: SpaceKind.files);
    final own = Voice.instance.own;
    Voice.instance.own = [space];
    try {
      store.put(space, [], folders: {'Maps', 'Maps/drafts', 'Maps/final'});
      final target = TorrentDestination(space, 'Maps');
      await TorrentTargets(root).save('one', target);
      final remembered = File('${root.path}/jobs/one/files-target.json').readAsStringSync();
      expect(remembered, isNot(contains(space.seed)));
      expect(remembered, isNot(contains(space.chatToken)));
      final saved = await TorrentTargets(root).restore('one');
      expect(saved?.label, 'Workshop › Maps');
      expect(store.transfers, isEmpty);
      worker.jobs = [testJob(state: 'complete', done: 12, paths: [for (final file in originals) file.path], relativePaths: paths)];
      await transfers.refresh();
      final job = transfers.jobs.single;
      await saved!.upload(transfers, job, root);
      expect(store.transfers.map((t) => t.folder), ['Maps/drafts', 'Maps/final']);
      expect(store.transfers.map((t) => t.name), ['map.txt', 'map.txt']);
      expect(store.transfers.map((t) => File(t.path!).readAsStringSync()), ['file-0', 'file-1']);
      await expectLater(saved.upload(transfers, job, root), fails('conflict'));
      expect(store.transfers, hasLength(2));
      Voice.instance.own = [];
      expect(await TorrentTargets(root).restore('one'), isNull);
      expect(await TorrentTargets(root).restore('../one'), isNull);
    } finally {
      Voice.instance.own = own;
      FilesStore.instance = previous;
      await store.clear();
      root.deleteSync(recursive: true);
    }
  });

  test('private staging rejects links, unrelated files and revoked copies', () async {
    final root = Directory.systemTemp.createTempSync('torrent-path-');
    addTearDown(() => root.deleteSync(recursive: true));
    final payload = Directory('${root.path}/jobs/one/payload')..createSync(recursive: true);
    final unrelated = File('${root.path}/private')..writeAsStringSync('not a transfer');
    Future<void> copy(String path, bool permit) async {
      final job = TorrentJob.from(testJob(state: 'complete', paths: [path], done: 12));
      await copyTorrentFiles(root, job, () => permit);
    }
    await expectLater(copy(unrelated.path, true), fails('unsafePath'));
    final changed = File('${payload.path}/changed.txt')..writeAsStringSync('short');
    await expectLater(copy(changed.path, true), fails('changed'));
    if (!kIsWeb && !Platform.isWindows) {
      final link = Link('${payload.path}/file')..createSync(unrelated.path);
      await expectLater(copy(link.path, true), fails('unsafePath'));
    }
    await expectLater(copy(unrelated.path, false), fails('permission'));
    expect(root.listSync().where((e) => e.path.contains('upload-')), isEmpty);
  });
}
