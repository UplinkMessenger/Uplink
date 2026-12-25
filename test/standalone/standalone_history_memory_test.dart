import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/friends/friends.dart' show Friends;
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/standalone/history_codec.dart';
import 'package:ghost_messaging/standalone/standalone.dart';
import 'package:ghost_messaging/standalone/store.dart';
import 'package:ghost_messaging/standalone/store_files.dart';

// Simulate a file becoming unavailable between selection and the worker
// opening it, including on Windows and when tests run with elevated privileges.
class _UnavailableFile extends StandaloneFiles {
  _UnavailableFile(super.dir) : super(keychain: false);

  @override
  String? largeStatePath(int minBytes) => '${super.largeStatePath(minBytes)!}.missing';
}

/// In-memory non-folder store (mirrors browser/memory path).
class _MemoryStore implements StandaloneStore {
  String? state;
  String? identity = '1' * 64;
  int writes = 0;

  @override
  Future<void> open() async {}
  @override
  Future<String?> readState() async => state;
  @override
  Future<void> unreadableState() async => state = null;
  @override
  Future<void> writeState(String text) async {
    writes++;
    state = text;
  }

  @override
  Future<String?> readIdentity() async => identity;
  @override
  Future<void> writeIdentity(String hex, {bool imported = false}) async => identity = hex;
  @override
  Future<String?> readSecret(String name) async => null;
  @override
  Future<void> writeSecret(String name, String value) async {}
  @override
  Future<void> deleteSecret(String name) async {}
  @override
  Future<void> wipe() async {
    state = null;
    identity = null;
  }

  @override
  void close() {}
}

/// Custom [FolderStore] (not [StandaloneFiles]) to exercise the `encodeStandaloneStateBytes` -> `writeStateBytes` path.
class _CustomFolderStore implements FolderStore {
  Uint8List? stateBytes;
  String? identity = '2' * 64;
  final Map<String, String> beside = {};
  int byteWrites = 0;

  @override
  Future<void> open() async {}
  @override
  Future<String?> readState() async => stateBytes == null ? null : utf8.decode(stateBytes!);
  @override
  Future<void> unreadableState() async => stateBytes = null;
  @override
  Future<void> writeState(String text) async => stateBytes = Uint8List.fromList(utf8.encode(text));
  @override
  Future<void> writeStateBytes(Uint8List record) async {
    byteWrites++;
    stateBytes = record;
  }

  @override
  Future<String?> readBeside(String name) async => beside[name];
  @override
  Future<void> writeBeside(String name, String text) async => beside[name] = text;
  @override
  Future<void> removeBeside() async => beside.clear();
  @override
  Future<String?> readIdentity() async => identity;
  @override
  Future<void> writeIdentity(String hex, {bool imported = false}) async => identity = hex;
  @override
  Future<String?> readSecret(String name) async => null;
  @override
  Future<void> writeSecret(String name, String value) async {}
  @override
  Future<void> deleteSecret(String name) async {}
  @override
  Future<void> wipe() async {
    stateBytes = null;
    beside.clear();
  }

  @override
  void close() {}
}

String _buddyJson(List<String> names) => jsonEncode([
      for (var i = 0; i < names.length; i++)
        {'u': names[i], 'i': i.toRadixString(16).padLeft(32, 'a'), 'k': base64Encode(List.filled(33, 2)), 'n': 'Friend $i', 'b': '', 's': 'yes', 'a': 0},
    ]);

/// Writes a synthetic `standalone.json` directly to [file] without building giant Maps in the test isolate.
void _writeSyntheticStandaloneJson(
  File file, {
  required int threadCount,
  required int rowsPerThread,
  int bodyLength = 153,
  bool includeMids = false,
  Map<String, String> prefs = const {'theme': 'dark'},
  String? buddies,
  String? rev,
}) {
  final raf = file.openSync(mode: FileMode.write);
  try {
    final names = [for (var t = 0; t < threadCount; t++) 'friend$t'];
    final bud = buddies ?? _buddyJson(names);
    final header = <String, Object?>{'prefs': prefs, 'buddies': bud, 'rev': ?rev};
    final headStr = jsonEncode(header);
    raf.writeStringSync('${headStr.substring(0, headStr.length - 1)},"next":${threadCount * rowsPerThread + 1},"threads":[');
    var nextId = 1;
    final baseAt = 1700000000000;
    final filler = 'a' * (bodyLength - 28).clamp(0, bodyLength);
    final sb = StringBuffer();
    for (var t = 0; t < threadCount; t++) {
      if (t > 0) sb.write(',');
      final threadId = 1001 + t * 2;
      final lastAt = baseAt + (rowsPerThread - 1) * 1000 + t;
      sb.write('{"id":$threadId,"a":"@friend$t","m":$baseAt,"u":false,"ra":$lastAt,"ar":false,"p":${t == 0},"mu":false,"d":null,"rows":[');
      for (var r = 0; r < rowsPerThread; r++) {
        if (r > 0) sb.write(',');
        final id = nextId++;
        final at = baseAt + r * 1000 + t;
        final out = r % 5 == 0;
        final state = out ? 'sent' : 'received';
        final body = 'msg-${t.toString().padLeft(2, '0')}-${r.toString().padLeft(5, '0')} $filler';
        sb.write('{"i":$id,"b":${jsonEncode(body)},"t":$at,"o":$out,"s":"$state"');
        if (includeMids) sb.write(',"m":"mid-$t-$r"');
        sb.write(',"k":${at + 10}}');
        if (sb.length >= 64 * 1024) {
          raf.writeStringSync(sb.toString());
          sb.clear();
        }
      }
      sb.write(']}');
    }
    sb.write(']}');
    raf.writeStringSync(sb.toString());
    raf.flushSync();
  } finally {
    raf.closeSync();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  setUp(() {
    for (final c in ['ghost_desktop/system', 'ghost_messaging/sms']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(c), (_) async => null);
    }
    root = Directory.systemTemp.createTempSync('standalone-hist-mem-');
    StandaloneFiles.written.clear();
    StandaloneFiles.encoded = 0;
    StandaloneCalls.escaped = 0;
  });
  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  group('bounded _historyFields snapshot cache', () {
    test('small non-folder history caches snapshot and clears on history mutation/close/wipe', () async {
      final store = _MemoryStore();
      final calls = StandaloneCalls.on(store);
      await calls.load();
      calls.chats.textIn('@bee', 'hello', 1000);
      await calls.flushed();
      expect(calls.hasCachedHistorySnapshot, isTrue);

      // Pref change reuses the small cached snapshot.
      await calls.invokeMethod<void>('setPref', {'key': 'theme', 'value': 'dark'});
      await calls.flushed();
      expect(calls.hasCachedHistorySnapshot, isTrue);

      // History mutation invalidates before next write and re-caches only while small.
      calls.chats.textIn('@bee', 'second', 2000);
      expect(calls.hasCachedHistorySnapshot, isFalse);
      await calls.flushed();
      expect(calls.hasCachedHistorySnapshot, isTrue);

      calls.close();
      expect(calls.hasCachedHistorySnapshot, isFalse);
    });

    test('large history is never retained in _historyFields on folder, custom folder, or memory store', () async {
      // 1. StandaloneFiles (streaming file worker path)
      final dir = Directory('${root.path}/folder')..createSync();
      final stateFile = File('${dir.path}/standalone.json');
      _writeSyntheticStandaloneJson(stateFile, threadCount: 4, rowsPerThread: 400);
      expect(stateFile.lengthSync(), greaterThan(StandaloneCalls.historySnapshotCacheMax));

      final folderCalls = StandaloneCalls(dir, keychain: false);
      await folderCalls.load();
      expect(folderCalls.hasCachedHistorySnapshot, isFalse);
      await folderCalls.invokeMethod<void>('setPref', {'key': 'theme', 'value': 'light'});
      await folderCalls.flushed();
      expect(folderCalls.hasCachedHistorySnapshot, isFalse);
      folderCalls.chats.textIn('@friend0', 'brand new', 1800000000000);
      await folderCalls.flushed();
      expect(folderCalls.hasCachedHistorySnapshot, isFalse);

      // 2. Custom FolderStore (encodeStandaloneStateBytes -> writeStateBytes path)
      final customStore = _CustomFolderStore()..stateBytes = stateFile.readAsBytesSync();
      final customCalls = StandaloneCalls.on(customStore);
      await customCalls.load();
      await customCalls.invokeMethod<void>('setPref', {'key': 'theme', 'value': 'sepia'});
      await customCalls.flushed();
      expect(customStore.byteWrites, 1);
      expect(customCalls.hasCachedHistorySnapshot, isFalse);
      expect(
        customStore.stateBytes,
        utf8.encode(jsonEncode({
          'prefs': await customCalls.invokeMethod<Map>('prefs'),
          'buddies': await customCalls.invokeMethod<String>('buddiesKept'),
          ...customCalls.chats.toJson(),
        })),
      );

      // 3. Non-folder memory store (e.g. browser store path) with large history
      final memStore = _MemoryStore()..state = stateFile.readAsStringSync();
      final memCalls = StandaloneCalls.on(memStore);
      await memCalls.load();
      await memCalls.invokeMethod<void>('setPref', {'key': 'theme', 'value': 'ocean'});
      await memCalls.flushed();
      expect(memCalls.hasCachedHistorySnapshot, isFalse);
    });
  });

  group('lazy paged materialization and operations', () {
    test('load, list, paged messages, mutations, sync, and save keep cold threads unmaterialized', () async {
      final dir = Directory('${root.path}/paged')..createSync();
      final stateFile = File('${dir.path}/standalone.json');
      _writeSyntheticStandaloneJson(stateFile, threadCount: 6, rowsPerThread: 600, includeMids: true);

      final calls = StandaloneCalls(dir, keychain: false);
      await calls.load();

      expect(calls.chats.threads, hasLength(6));
      for (final t in calls.chats.threads.values) {
        expect(t.isMaterialized, isFalse, reason: '${t.address} stays paged after load');
        expect(t.coldPageCount, greaterThan(0));
        expect(t.coldRowCount, greaterThan(500));
      }

      // Conversation list, sorting, read marks, and paged message fetch do not materialize cold pages.
      final convs = (await calls.invokeMethod<List>('conversations'))!;
      expect(convs, hasLength(6));
      expect((convs.first as Map)['people'], isNotEmpty);

      final t0 = calls.chats.threadWith('@friend0');
      final recent50 = (await calls.invokeMethod<List>('messages', {'thread': t0.id, 'limit': 50}))!;
      expect(recent50, hasLength(50));
      expect((recent50.first as Map)['body'], startsWith('msg-00-00599'));
      expect((recent50.last as Map)['body'], startsWith('msg-00-00550'));
      expect(t0.isMaterialized, isFalse);

      // New outgoing message + state update + incoming message + duplicate mid check keep thread paged.
      final outId = calls.chats.textOut('@friend0', 'fresh outgoing', at: 1700001000000, mid: 'out-new-1');
      calls.chats.textState(outId, 'delivered');
      // Duplicate of an older cold-page mid is caught without materializing the thread!
      final dupCold = calls.chats.textIn('@friend0', 'duplicate body', 1700000000000, fresh: false, mid: 'mid-0-10');
      expect(dupCold.added, isFalse);
      expect(dupCold.at, 1700000000000 + 10 * 1000);
      expect(t0.isMaterialized, isFalse);

      // Backfilled older message inserts into a cold page in chronological order without materializing the thread.
      final backfill = calls.chats.textIn('@friend0', 'backfill old', 1700000005500, fresh: false, mid: 'mid-backfill');
      expect(backfill.added, isTrue);
      expect(t0.isMaterialized, isFalse);

      // Updating state and deleting a row inside a cold page keeps thread paged.
      expect(calls.chats.ownsRow(1), isTrue);
      expect(calls.chats.ownsRow(999999), isFalse);
      calls.chats.deleteRow(2);
      expect(calls.chats.ownsRow(2), isFalse);
      expect(t0.isMaterialized, isFalse);

      // History handover (initial 300) and catch-up (`keptSince`) keep all threads paged.
      final initialHandover = calls.chats.history(most: Friends.historyMost);
      expect(initialHandover, hasLength(6));
      expect(initialHandover.first.rows, hasLength(Friends.historyMost));
      final catchUp = calls.chats.history(most: null, keptSince: 1700000590000);
      expect(catchUp, isNotEmpty);
      for (final t in calls.chats.threads.values) {
        expect(t.isMaterialized, isFalse);
      }

      // Incremental keepHistory on recent timestamps skips cold pages and deduplicates properly.
      final added = calls.chats.keepHistory(
        '@friend1',
        [
          (t: 'duplicate tail', at: 1700000599001, o: false),
          (t: 'brand new sync line', at: 1700002000000, o: false),
        ],
        readAt: 1700002000000,
        ids: ['mid-1-599', 'mid-sync-new-1'],
      );
      expect(added, 1);
      expect(calls.chats.threadWith('@friend1').isMaterialized, isFalse);

      // Full streaming save & reload preserves every row and keeps threads paged.
      StandaloneFiles.encoded = 0;
      StandaloneCalls.escaped = 0;
      await calls.flushed();
      expect(StandaloneFiles.encoded, 0);
      expect(StandaloneCalls.escaped, 0);
      for (final t in calls.chats.threads.values) {
        expect(t.isMaterialized, isFalse);
      }

      // Verify on-disk bytes match `jsonEncode` to the exact byte.
      final expectedBytes = utf8.encode(jsonEncode({
        'prefs': await calls.invokeMethod<Map>('prefs'),
        'buddies': await calls.invokeMethod<String>('buddiesKept'),
        ...calls.chats.toJson(),
      }));
      expect(stateFile.readAsBytesSync(), expectedBytes);

      // Reload and verify exact contents via direct `.rows` materialization.
      final reloaded = StandaloneCalls(dir, keychain: false);
      await reloaded.load();
      final r0 = reloaded.chats.threadWith('@friend0');
      expect(r0.isMaterialized, isFalse);
      final rows = r0.rows;
      expect(r0.isMaterialized, isTrue);
      expect(r0.coldPageCount, 0);
      expect(rows, hasLength(601)); // 600 + out + backfill - deleted row 2
      expect(rows.any((r) => r.id == 2), isFalse);
      expect(rows.any((r) => r.body == 'backfill old' && r.at == 1700000005500), isTrue);
      // Verify backfill is in exact sorted position by timestamp.
      final backfillIdx = rows.indexWhere((r) => r.body == 'backfill old');
      expect(rows[backfillIdx - 1].at, lessThanOrEqualTo(1700000005500));
      expect(rows[backfillIdx + 1].at, greaterThan(1700000005500));
      expect(rows.last.body, 'fresh outgoing');
      expect(rows.last.state, 'delivered');
      // State strings are interned.
      final received = rows.where((r) => r.state == 'received').take(2).toList();
      expect(identical(received[0].state, received[1].state), isTrue);

      final r1 = reloaded.chats.threadWith('@friend1');
      expect(r1.rows, hasLength(601));
      expect(r1.rows.last.body, 'brand new sync line');
    });

    test('deleting all tail rows smoothly promotes previous cold page into tail', () async {
      final dir = Directory('${root.path}/tail-drain')..createSync();
      final stateFile = File('${dir.path}/standalone.json');
      _writeSyntheticStandaloneJson(stateFile, threadCount: 1, rowsPerThread: 350);
      final calls = StandaloneCalls(dir, keychain: false);
      await calls.load();
      final t = calls.chats.threadWith('@friend0');
      expect(t.isMaterialized, isFalse);

      // Delete the newest 30 rows one by one (exceeds chatRowTailKeep = 16).
      for (var id = 350; id > 320; id--) {
        calls.chats.deleteRow(id);
      }
      expect(t.isMaterialized, isFalse);
      final latest = (await calls.invokeMethod<List>('messages', {'thread': t.id, 'limit': 5}))!;
      expect((latest.first as Map)['id'], 320);
      expect(t.rows, hasLength(320));
      expect(t.rows.last.id, 320);
    });
  });

  group('streaming JSON parser parity, unicode, recovery, and legacy compatibility', () {
    test('handles unicode, escapes, surrogate pairs, chunk boundaries, reordered keys, unknown fields, and legacy rows', () async {
      final dir = Directory('${root.path}/parity')..createSync();
      final stateFile = File('${dir.path}/standalone.json');

      // Build a >256 KiB JSON with tricky strings crossing 64 KiB read boundaries, reordered keys, and unknown fields.
      final tricky = 'Quote " \\ / \b \f \n \r \t 漢字 😀 \u{1F30D} café ' * 12;
      final rows = <Map<String, Object?>>[
        for (var i = 0; i < 650; i++)
          {
            's': i % 3 == 0 ? 'sent' : 'received',
            't': 1700000000000 + (i == 100 ? 99999999 : i * 100), // intentionally unsorted row at i=100
            'b': i % 7 == 0 ? '$tricky #$i' : 'plain-$i ${'z' * 300}',
            'o': i % 3 == 0,
            'i': i + 1,
            if (i == 5) 'n': 'call',
            if (i % 11 == 0) 'm': 'mid-"$i"-漢字',
            if (i % 2 == 0) 'k': 1700000000500 + i,
            'future_extra': {'nested': [1, true, null, -3.5e2]},
          },
      ];
      // Legacy thread with no `ra` (must get readAt = newest when unread == false) and keys in non-canonical order.
      final rawJson = jsonEncode({
        'future_top': [1, 2, {'a': 'b'}],
        'threads': [
          {
            'rows': rows,
            'd': 'half "written"\n😀',
            'mu': true,
            'p': true,
            'ar': false,
            'u': false,
            'm': 1699999999000,
            'a': '@alice',
            'id': 77,
            'unknown_thread_field': 'ignored',
          },
        ],
        'next': 651,
        'rev': 'abcdef0123456789',
        'buddies': _buddyJson(['alice']),
        'prefs': {'theme': 'dark', 'unicode_pref': tricky, 'numeric_pref': 42},
      });
      expect(utf8.encode(rawJson).length, greaterThan(StandaloneCalls.historySnapshotCacheMax));
      stateFile.writeAsStringSync(rawJson);

      final calls = StandaloneCalls(dir, keychain: false);
      await calls.load();
      final t = calls.chats.threads[77]!;
      expect(t.isMaterialized, isFalse);
      expect(t.draft, 'half "written"\n😀');
      expect(t.muted, isTrue);
      expect(t.pinned, isTrue);
      // Legacy readAt fixup took the true max timestamp (from unsorted row i=100!).
      expect(t.readAt, 1700000000000 + 99999999);
      expect(await calls.invokeMethod<Map>('prefs'), {'theme': 'dark', 'unicode_pref': tricky, 'numeric_pref': '42'});

      // Compare every single row against reference `jsonDecode` + `UsernameChats.load`.
      final ref = UsernameChats(save: () {}, buddies: () => const [])..load(jsonDecode(rawJson) as Map);
      expect(jsonEncode(calls.chats.toJson()), jsonEncode(ref.toJson()));
      expect(t.newest, ref.threads[77]!.newest);
      expect(t.newestIn, ref.threads[77]!.newestIn);

      // Save via streaming worker and verify byte-for-byte match against `jsonEncode`.
      await calls.invokeMethod<void>('setPref', {'key': 'theme', 'value': 'light'});
      await calls.flushed();
      final saved = jsonDecode(stateFile.readAsStringSync()) as Map;
      final rev = saved['rev'];
      expect(
        stateFile.readAsBytesSync(),
        utf8.encode(jsonEncode({
          'prefs': await calls.invokeMethod<Map>('prefs'),
          'buddies': await calls.invokeMethod<String>('buddiesKept'),
          'rev': ?rev,
          ...ref.toJson(),
        })),
      );
    });

    test('large records survive I/O errors and move aside on corruption', () async {
      final dir = Directory('${root.path}/recover')..createSync();
      final stateFile = File('${dir.path}/standalone.json');
      _writeSyntheticStandaloneJson(stateFile, threadCount: 2, rowsPerThread: 800);
      expect(stateFile.lengthSync(), greaterThan(StandaloneCalls.historySnapshotCacheMax));

      final denied = StandaloneCalls.on(_UnavailableFile(dir));
      await expectLater(denied.loadAgain(tries: 2, apart: Duration.zero), throwsA(isA<FileSystemException>()));
      expect(File('${dir.path}/identity.key').existsSync(), isFalse);
      expect(dir.listSync().where((f) => f.path.contains('.unreadable-')), isEmpty);

      // Truncated large JSON is moved aside and the app starts empty.
      final validBytes = stateFile.readAsBytesSync();
      stateFile.writeAsBytesSync(validBytes.sublist(0, validBytes.length - 40));
      final recovered = StandaloneCalls(dir, keychain: false);
      await recovered.load();
      expect(recovered.chats.threads, isEmpty);
      expect(dir.listSync().where((f) => f.path.contains('standalone.json.unreadable-')), hasLength(1));
    });

    test('large split-history record (>256 KiB header) still migrates safely', () async {
      final dir = Directory('${root.path}/large-split')..createSync();
      final stateFile = File('${dir.path}/standalone.json');
      final sideFile = File('${stateFile.path}.history');
      final header = jsonEncode({'prefs': {'theme': 'dark', 'big': 'x' * 300000}, 'buddies': '[]', 'history': 1});
      stateFile.writeAsStringSync(header);
      sideFile.writeAsStringSync(jsonEncode({
        'next': 3,
        'threads': [
          {
            'id': 5,
            'a': '@alice',
            'm': 1000,
            'u': false,
            'ra': 1000,
            'ar': false,
            'p': false,
            'mu': false,
            'd': null,
            'rows': [
              {'i': 1, 'b': 'migrated', 't': 1000, 'o': false, 's': 'received'},
            ],
          },
        ],
      }));
      final calls = StandaloneCalls(dir, keychain: false);
      await calls.load();
      expect(sideFile.existsSync(), isFalse);
      expect(calls.chats.threads[5]!.rows.single.body, 'migrated');
      final saved = jsonDecode(stateFile.readAsStringSync()) as Map;
      expect(saved.containsKey('history'), isFalse);
      expect((saved['prefs'] as Map)['theme'], 'dark');
    });
  });

  group('100,000-message Linux memory benchmark fixture', () {
    test('loads, queries, mutates, saves, and reloads 100,000 messages (~20.5 MiB) with compact retained storage', () async {
      final dir = Directory('${root.path}/bench100k')..createSync();
      final stateFile = File('${dir.path}/standalone.json');
      _writeSyntheticStandaloneJson(stateFile, threadCount: 20, rowsPerThread: 5000, bodyLength: 153);
      final fileBytes = stateFile.lengthSync();
      expect(fileBytes, greaterThan(18 * 1024 * 1024));

      final rssBeforeLoad = ProcessInfo.currentRss;
      final loadSw = Stopwatch()..start();
      final calls = StandaloneCalls(dir, keychain: false);
      await calls.load();
      loadSw.stop();
      final rssAfterLoad = ProcessInfo.currentRss;

      expect(calls.chats.threads, hasLength(20));
      var totalColdPages = 0;
      var totalColdRows = 0;
      var totalCompressedBytes = 0;
      for (final t in calls.chats.threads.values) {
        expect(t.isMaterialized, isFalse);
        totalColdPages += t.coldPageCount;
        totalColdRows += t.coldRowCount;
      }
      final snap = calls.chats.snapshotForWrite();
      for (final t in snap.threads) {
        for (final p in t.pages ?? const <ChatRowPage>[]) {
          totalCompressedBytes += p.bytes.length;
        }
      }
      expect(totalColdRows, greaterThan(99000));
      expect(totalColdPages, greaterThan(350));
      // Compact compressed backing is dramatically smaller than the ~20.5 MiB raw JSON.
      expect(totalCompressedBytes, lessThan(fileBytes ~/ 4));

      // Startup sidebar + opening 1 chat (50 messages) keeps every thread paged.
      final convs = (await calls.invokeMethod<Map>('conversationsPage', {'limit': 30, 'offset': 0, 'pinned': true}))!;
      expect((convs['items'] as List), hasLength(20));
      final firstId = ((convs['items'] as List).first as Map)['id'] as int;
      final openMsgs = (await calls.invokeMethod<List>('messages', {'thread': firstId, 'limit': 50}))!;
      expect(openMsgs, hasLength(50));

      // Mutate 1 message and 1 pref, then stream-save without caching _historyFields.
      StandaloneFiles.encoded = 0;
      StandaloneCalls.escaped = 0;
      calls.chats.textIn('@friend0', 'one live message after load', 1800000000000);
      await calls.invokeMethod<void>('setPref', {'key': 'theme', 'value': 'light'});
      final saveSw = Stopwatch()..start();
      await calls.flushed();
      saveSw.stop();

      expect(calls.hasCachedHistorySnapshot, isFalse);
      expect(StandaloneFiles.encoded, 0);
      expect(StandaloneCalls.escaped, 0);
      for (final t in calls.chats.threads.values) {
        expect(t.isMaterialized, isFalse);
      }

      final rssAfterSave = ProcessInfo.currentRss;
      // ignore: avoid_print
      print(
        'BENCH100K|fileBytes=$fileBytes|coldBytes=$totalCompressedBytes|coldPages=$totalColdPages|'
        'loadMs=${loadSw.elapsedMilliseconds}|saveMs=${saveSw.elapsedMilliseconds}|'
        'rssBeforeMiB=${(rssBeforeLoad / (1024 * 1024)).toStringAsFixed(1)}|'
        'rssAfterLoadMiB=${(rssAfterLoad / (1024 * 1024)).toStringAsFixed(1)}|'
        'rssAfterSaveMiB=${(rssAfterSave / (1024 * 1024)).toStringAsFixed(1)}|'
        'maxRssMiB=${(ProcessInfo.maxRss / (1024 * 1024)).toStringAsFixed(1)}',
      );

      // Reload and verify the new message and total count survived intact.
      final again = StandaloneCalls(dir, keychain: false);
      await again.load();
      final t0 = again.chats.threadWith('@friend0');
      final latest = (await again.invokeMethod<List>('messages', {'thread': t0.id, 'limit': 2}))!;
      expect((latest.first as Map)['body'], 'one live message after load');
      expect((latest.last as Map)['body'], startsWith('msg-00-04999'));
      expect(t0.rows, hasLength(5001));
    });
  });
}
