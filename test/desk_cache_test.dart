// The sealed copies of a phone's conversations that a paired computer keeps (lib/desktop/cache.dart): the format on
// disk stays the same, and a late write never brings back what was cleared.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/cache.dart';
import 'package:ghost_messaging/desktop/link/crypto.dart';
import 'package:ghost_messaging/desktop/remote.dart';

void main() {
  late Directory dir;
  late Uint8List? key;
  late DeskCache cache;

  List<Map<String, Object?>> makeMessages(int count, {String prefix = 'msg', int startId = 1}) => [
        for (var i = 0; i < count; i++)
          {
            'id': startId + i,
            'kind': 'sms',
            'thread': 7,
            'body': '$prefix-$i ${'a' * 160}',
            'date': 1760000000000 + (count - i) * 1000,
            'sender': '+15550100',
            'read': true,
          },
      ];

  setUp(() {
    dir = Directory.systemTemp.createTempSync('desk-cache-');
    key = Uint8List.fromList(List.generate(32, (i) => i + 1));
    cache = DeskCache(dir, () => key);
  });

  tearDown(() async {
    cache.dispose();
    await cache.settled();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('clearing a pairing leaves the independent file and media caches alone', () async {
    final other = File('${dir.path}/space-files/a/download');
    await other.create(recursive: true);
    await cache.saveConversations([]);
    await cache.saveMessages(7, makeMessages(1), 20);
    await cache.clear();
    expect(other.existsSync(), isTrue);
    expect(await cache.messages(7), isNull);
    expect(await cache.conversations(), isNull);
  });

  test('only committed payloads can be released from memory', () async {
    final saved = <int>[];
    Future<void> save(int id) => cache.saveMessages(7, makeMessages(id), 20, onSaved: () => saved.add(id));
    await Future.wait([save(1), save(2)]);
    expect(saved, [2]);
    await cache.clear();
    File(dir.path).writeAsStringSync('unwritable directory');
    try {
      await save(3);
      key = null;
      await save(4);
      expect(saved, [2]);
    } finally {
      File(dir.path).deleteSync();
      dir.createSync();
    }
  });

  test('preserves sealed on-disk format and round-trips edits and deletions identically', () async {
    final initial = makeMessages(25, prefix: 'v1');
    await cache.saveConversations([
      {'id': 7, 'title': 'Maya', 'date': 1760000025000, 'unread': false},
    ]);
    await cache.saveMessages(7, initial, 120, ended: false);

    // On-disk format must remain DeskCrypto.sealAtRest over JSON {'v': 1, ...}.
    final file = File('${dir.path}/t7.bin');
    expect(file.existsSync(), isTrue);
    final raw = DeskCrypto.openAtRest(key!, file.readAsBytesSync());
    expect(raw, isNotNull);
    final decoded = jsonDecode(utf8.decode(raw!)) as Map<String, dynamic>;
    expect(decoded['v'], 1);
    expect(decoded['limit'], 120);
    expect(decoded['ended'], false);
    expect((decoded['items'] as List).length, 25);
    expect(DeskCrypto.openAtRest(Uint8List(32), file.readAsBytesSync()), isNull);

    // Edit one message, delete two, and mark ended = true.
    final updated = [
      for (final m in initial.skip(2)) Map<String, Object?>.of(m),
    ];
    updated[3]['body'] = 'edited text';
    await cache.saveMessages(7, updated, 120, ended: true);

    final back = await cache.messages(7);
    expect(back, isNotNull);
    expect(back!.limit, 120);
    expect(back.ended, isTrue);
    expect(LinkCalls.sameValue(back.items, updated), isTrue);
    expect((await cache.conversations())?.single['title'], 'Maya');
  });

  test('coalesces consecutive writes for the same thread before serialization/encryption', () async {
    // Synchronous burst: only the newest payload is dispatched.
    final f1 = cache.saveMessages(7, makeMessages(10, prefix: 'burst1'), 40);
    final f2 = cache.saveMessages(7, makeMessages(10, prefix: 'burst2'), 40);
    final f3 = cache.saveMessages(7, makeMessages(10, prefix: 'burst3'), 40, ended: true);
    await Future.wait([f1, f2, f3]);

    expect(cache.dispatchedWrites, 1);
    final afterBurst = await cache.messages(7);
    expect(afterBurst, isNotNull);
    expect(afterBurst!.ended, isTrue);
    expect((afterBurst.items.first as Map)['body'], startsWith('burst3-0'));

    // Burst while a large write is already in flight on the background isolate.
    final before = cache.dispatchedWrites;
    final big = cache.saveMessages(7, makeMessages(1000, prefix: 'inflight'), 1000);
    // Let the microtask dispatch `big` to the worker isolate.
    await Future<void>.delayed(Duration.zero);
    final q1 = cache.saveMessages(7, makeMessages(10, prefix: 'mid1'), 40);
    final q2 = cache.saveMessages(7, makeMessages(10, prefix: 'mid2'), 40);
    final q3 = cache.saveMessages(7, makeMessages(10, prefix: 'final'), 40);
    await Future.wait([big, q1, q2, q3]);

    expect(cache.dispatchedWrites - before, 2, reason: 'only in-flight write + single coalesced final write');
    final latest = await cache.messages(7);
    expect(latest!.items.length, 10);
    expect((latest.items.first as Map)['body'], startsWith('final-0'));
  });

  test('preserves strict ordering across save, forget, and clear with zero stale writes after clear', () async {
    // save -> forget removes the thread.
    final s1 = cache.saveMessages(7, makeMessages(20, prefix: 'gone'), 40);
    final fg = cache.forget(7);
    await Future.wait([s1, fg]);
    expect(await cache.messages(7), isNull);
    expect(File('${dir.path}/t7.bin').existsSync(), isFalse);

    // forget -> save keeps the newer save.
    final fg2 = cache.forget(7);
    final s2 = cache.saveMessages(7, makeMessages(5, prefix: 'kept'), 40);
    await Future.wait([fg2, s2]);
    expect((await cache.messages(7))?.items.length, 5);

    // Repeated in-flight large saves followed immediately by clear must never resurrect cache files.
    final payload = makeMessages(500, prefix: 'stale');
    for (var i = 0; i < 10; i++) {
      final writing = cache.saveMessages(7, payload, 500);
      if (i.isOdd) await Future<void>.delayed(Duration.zero);
      await cache.clear();
      await writing;
      expect(dir.existsSync(), isFalse, reason: 'iteration $i left cache directory after clear');
      expect(await cache.messages(7), isNull);
    }

    // Re-pairing (new write after clear) persists cleanly.
    final stale = cache.saveMessages(7, payload, 500);
    await Future<void>.delayed(Duration.zero);
    final clearing = cache.clear();
    final fresh = cache.saveMessages(7, makeMessages(3, prefix: 'fresh'), 40);
    await Future.wait([stale, clearing, fresh]);
    final loaded = await cache.messages(7);
    expect(loaded, isNotNull);
    expect(loaded!.items.length, 3);
    expect((loaded.items.first as Map)['body'], startsWith('fresh-0'));
  });

  test('saveMessages returns off-main-isolate without blocking caller on 1,000 messages', () async {
    final items = makeMessages(1000, prefix: 'perf');
    // Warm up the persistent worker isolate once, then remove the file to verify non-blocking return deterministically.
    await cache.saveMessages(7, items, 1000);
    await cache.forget(7);
    expect(File('${dir.path}/t7.bin').existsSync(), isFalse);

    final pending = cache.saveMessages(7, items, 1000);
    expect(File('${dir.path}/t7.bin').existsSync(), isFalse, reason: 'serialization, crypto, and disk I/O run asynchronously off the caller');
    await pending;
    expect(File('${dir.path}/t7.bin').existsSync(), isTrue);

    final samplesUs = <int>[];
    for (var i = 0; i < 15; i++) {
      final sw = Stopwatch()..start();
      final p = cache.saveMessages(7, items, 1000);
      samplesUs.add(sw.elapsedMicroseconds);
      await p;
    }
    samplesUs.sort();
    expect(samplesUs[7], lessThan(4000), reason: 'median caller-isolate sync time should stay well under 4 ms');
    expect((await cache.messages(7))?.items.length, 1000);
  });

  test('LinkCalls.sameValue handles structural equality, nulls, edits, deletions, and merged tails', () {
    expect(LinkCalls.sameValue(null, null), isTrue);
    expect(LinkCalls.sameValue({'a': null}, {'b': null}), isFalse);
    expect(LinkCalls.sameValue({'a': null}, {'a': null}), isTrue);
    expect(LinkCalls.sameValue({'a': 1, 'b': 2}, {'b': 2, 'a': 1}), isTrue);

    final had = makeMessages(200, prefix: 'hist');
    final recentUnchanged = [for (final m in had.take(40)) Map<String, Object?>.of(m)];
    final mergedSame = LinkCalls.merged(had, recentUnchanged);
    expect(mergedSame, isNotNull);
    expect(LinkCalls.sameValue(had, mergedSame), isTrue);

    // Edit one field inside the window.
    final recentEdited = [for (final m in had.take(40)) Map<String, Object?>.of(m)];
    recentEdited[5]['body'] = 'changed!';
    final mergedEdited = LinkCalls.merged(had, recentEdited);
    expect(LinkCalls.sameValue(had, mergedEdited), isFalse);

    // Delete one message inside the window.
    final recentDeleted = [for (final m in had.take(40)) Map<String, Object?>.of(m)]..removeAt(2);
    final mergedDeleted = LinkCalls.merged(had, recentDeleted);
    expect(LinkCalls.sameValue(had, mergedDeleted), isFalse);
  });
}
