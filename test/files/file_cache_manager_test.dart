// When the file cache is swept, and by which limits (lib/files/file_cache_manager.dart): one sweep at a time, and only
// in the profile it belongs to. test/files/disk_cache_test.dart has what a sweep deletes.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/files/file_cache_manager.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/voice/voice.dart';

void main() {
  late Directory root;
  late Directory cache;
  late FilesStore store;
  final signer = KeysSigner(NetKeys.generate());
  final file = SpaceFile(
    id: 'a' * 32,
    name: 'movie.mp4',
    size: 12,
    mime: 'video/mp4',
    sha: '',
    key: Uint8List(32),
    prefix: Uint8List(8),
    by: 'a',
    byName: 'a',
    at: 1,
  );
  final channel = VoiceChannel(seed: 'b' * 64, name: 'Media', kind: SpaceKind.files, owner: signer.id);
  FilesStore open({bool browser = false}) => FilesStore.forTest(base: null, signer: signer, data: root, cache: cache, browser: browser);

  File copy(String path, {int days = 0}) => File(path)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync('abcdefghijkl')
    ..setLastModifiedSync(DateTime.now().subtract(Duration(days: days)));

  setUp(() {
    root = Directory.systemTemp.createTempSync('cache-policy-');
    cache = Directory('${root.path}/cache/space-files');
    store = open();
  });

  tearDown(() async {
    await store.clear();
    await root.delete(recursive: true);
  });

  test('an upgrade preserves offline downloads until configured, then expires on restart', () async {
    final path = store.cachedPath(file);
    final old = copy(path, days: 100);
    final chat = copy('${cache.parent.path}/t73', days: 100);
    await store.start();
    expect(store.cachedSeen(file), path);
    final result = await store.diskCache.configure(const CacheLimits(days: 30, limitMiB: 1024));
    expect(result.removed, 12);
    expect(store.cachedSeen(file), isNull);
    expect(chat.existsSync(), isTrue);
    copy(path, days: 31);
    await store.clear();
    store = open();
    await store.start();
    expect(old.existsSync(), isFalse);
    expect((await store.diskCache.limits()).limitMiB, 1024);
    await store.diskCache.configure(const CacheLimits());
    copy(path, days: 100);
    await store.clear();
    store = open();
    await store.start();
    expect(old.existsSync(), isTrue);
  });

  test('daily and post-transfer sweeps run serially and stop with the store', () async {
    // Capture only the two scheduling callbacks. Filesystem I/O and worker
    // isolates keep their normal asynchronous behavior.
    late Timer daily;
    late void Function() tick;
    late Timer pending;
    late void Function() finish;
    await runZoned(
      () async {
        await store.start();
        await store.diskCache.configure(const CacheLimits(days: 7));
        final path = store.cachedPath(file);
        copy(path, days: 10);
        tick();
        expect((await store.diskCache.inspect()).total, 0);

        copy(path, days: 10);
        store.diskCache.added();
        final first = pending;
        store.diskCache.added();
        expect(first.isActive, isFalse);
        pending.cancel();
        finish();
        expect((await store.diskCache.inspect()).total, 0);

        store.diskCache.added();
        await store.clear();
        expect(pending.isActive, isFalse);
        expect(daily.isActive, isFalse);
      },
      zoneSpecification: ZoneSpecification(
        createTimer: (_, parent, zone, delay, callback) {
          final timer = parent.createTimer(zone, delay, callback);
          if (delay == const Duration(minutes: 1)) {
            pending = timer;
            finish = callback;
          }
          return timer;
        },
        createPeriodicTimer: (_, parent, zone, delay, callback) {
          final timer = parent.createPeriodicTimer(zone, delay, callback);
          if (delay == const Duration(days: 1)) {
            daily = timer;
            tick = () => callback(timer);
          }
          return timer;
        },
      ),
    );
  });

  test('relaxing a limit does not remove another file during the edit', () async {
    await store.start();
    await store.diskCache.configure(const CacheLimits(days: 7));
    final video = copy(store.cachedPath(file), days: 100);
    final usage = await store.diskCache.configure(const CacheLimits(days: 30));
    expect(usage.removed, 0);
    expect(video.existsSync(), isTrue);
    await store.clear();
    store = open();
    await store.start();
    expect(video.existsSync(), isFalse);
  });

  test('manual actions serialize and respect a player until the stream closes', () async {
    await store.start();
    final video = copy(store.cachedPath(file));
    final stream = copy('${cache.path}/${file.id}.stream', days: 20);
    copy('${cache.path}/${file.id}.chunks', days: 20);
    final other = copy('${cache.path}/${"b" * 32}.stream', days: 20);
    final player = store.stream(channel, file);
    await store.diskCache.trimStreams();
    expect(other.existsSync(), isFalse);
    expect((await store.diskCache.clear(DiskGroup.downloads)).removed, 0);
    expect((await store.diskCache.clear(DiskGroup.streams)).removed, 0);
    expect(stream.existsSync(), isTrue);
    expect(video.existsSync(), isTrue);
    player.close();
    final results = await Future.wait([
      store.diskCache.clear(DiskGroup.streams),
      store.diskCache.inspect(),
      store.diskCache.clear(DiskGroup.downloads),
    ]);
    expect(results.map((r) => r.total), [12, 12, 0]);
    expect(video.existsSync(), isFalse);
    expect(stream.existsSync(), isFalse);
  });

  test('invalid policy cannot purge older files or poison a later correction', () async {
    final video = copy(store.cachedPath(file), days: 100);
    File('${root.path}/cache-limits.json').writeAsStringSync('{"version":1,"days":-1}');
    await store.start();
    expect(video.existsSync(), isTrue);
    await expectLater(store.diskCache.limits(), throwsFormatException);
    await expectLater(store.diskCache.configure(const CacheLimits(days: -1)), throwsArgumentError);
    expect((await store.diskCache.inspect()).total, 12);
    await store.diskCache.configure(const CacheLimits());
    expect(video.existsSync(), isTrue);
  });

  test('a paused transfer and its queued source are excluded from maintenance', () async {
    await store.start();
    final video = copy(store.cachedPath(file), days: 100);
    final upload = Transfer.shown(space: channel, name: file.name, size: 12, state: TransferState.waiting)..blob = file.id;
    store.putTransfer(upload);
    expect((await store.diskCache.configure(const CacheLimits(days: 7))).removed, 0);
    expect((await store.diskCache.clear(DiskGroup.downloads)).removed, 0);
    expect(video.existsSync(), isTrue);
    upload.state = TransferState.done;
    expect((await store.diskCache.clear(DiskGroup.downloads)).removed, 12);
  });

  test('a second profile and a browser cannot purge this profile', () async {
    final video = copy(store.cachedPath(file), days: 100);
    final other = FilesStore.forTest(base: null, signer: signer, data: Directory('${root.path}/other'));
    await other.diskCache.configure(const CacheLimits(days: 7));
    expect((await other.diskCache.inspect()).total, 0);
    expect((await store.diskCache.limits()).enabled, isFalse);
    final tab = open(browser: true);
    expect((await tab.diskCache.inspect()).total, 0);
    await tab.diskCache.clear(DiskGroup.downloads);
    await tab.diskCache.configure(const CacheLimits(days: 7));
    expect(video.existsSync(), isTrue);
    expect(File('${root.path}/cache-limits.json').existsSync(), isFalse);
  });
}
