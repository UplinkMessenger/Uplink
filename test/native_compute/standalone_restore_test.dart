// Reading saved message history back at launch in Rust (lib/standalone/restore.dart). A file it doesn't fully
// understand is left to the Dart reader, never read in part.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/standalone/history_codec.dart';
import 'package:ghost_messaging/standalone/restore.dart';

void main() {
  late Directory dir;
  late File file;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('restore-tests');
    file = File('${dir.path}/standalone.json');
    addTearDown(() => dir.deleteSync(recursive: true));
  });

  test('native restore matches every field and the encoded snapshot at page and tail boundaries', () {
    if (!useNativeCompute) return;
    final original = UsernameChats(save: () {}, buddies: () => const []);
    for (final n in [0, 1, 64, 65, 271, 272, 273, 527, 528, 529, 900]) {
      final thread = ChatThread(id: n, address: '@room$n', made: 55)
        ..readAt = 120
        ..archived = n.isOdd
        ..pinned = true
        ..muted = n.isEven
        ..draft = 'hello'
        ..unread = true;
      for (var i = 1; i <= n; i++) {
        thread.rows.add(
          ChatRow(
            id: i,
            at: i % 7 == 1 ? i + 200 : i,
            body: i % 18 == 0 ? '' : '\uFEFFboard$i\n"😀"\\\t',
            state: i % 7 == 0 ? 'failed' : 'received',
            out: i.isEven,
            kept: i == 1 ? 9999999999999 : i + 1200,
            notice: i % 17 == 0 ? 'call' : null,
            mid: n == 273 ? null : '👋mid-$i',
          ),
        );
      }
      original.threads[n] = thread;
    }
    const prefs = {'z': '最後', 'a': 'first'};
    final data = encodeStandaloneStateBytes(prefs, '[]', 'r1', original.snapshotForWrite());
    file.writeAsBytesSync(data);
    final (header, length) = restorePackedHistory(file.path)!;
    expect(length, data.length);
    expect(header['prefs'], prefs);
    expect(header['rev'], 'r1');
    final loaded = UsernameChats(save: () {}, buddies: () => const [])..load(header);
    expect(encodeStandaloneStateBytes(prefs, '[]', 'r1', loaded.snapshotForWrite()), data);
    for (final entry in loaded.threads.entries) {
      final old = original.threads[entry.key]!;
      final thread = entry.value;
      expect(thread.toJson(), old.toJson());
      expect(thread.isMaterialized, entry.key <= chatRowPageThreshold);
      expect(thread.newest, old.newest);
      expect(thread.newestIn, old.newestIn);
      expect(thread.notificationRows(8).total, old.notificationRows(8).total);
    }
    for (final t in loaded.snapshotForWrite().threads) {
      final expectedLayout = packRowsIfLarge(original.threads[t.id]!.rows);
      expect(t.pages?.map((p) => p.count), expectedLayout.pages?.map((p) => p.count));
      expect(t.tail.map((r) => r.id), expectedLayout.tail.map((r) => r.id));
      for (final p in t.pages ?? const <ChatRowPage>[]) {
        final rows = p.decodeRows();
        final expected = ChatRowPage.fromRows(rows);
        expect(p.midBloom, expected.midBloom);
        expect(
          [p.minAt, p.maxAt, p.newestInAt, p.minId, p.maxId, p.minKept, p.maxKept, p.incomingMessages, p.handedCount],
          [
            expected.minAt,
            expected.maxAt,
            expected.newestInAt,
            expected.minId,
            expected.maxId,
            expected.minKept,
            expected.maxKept,
            expected.incomingMessages,
            expected.handedCount,
          ],
        );
      }
    }
    expect(file.readAsBytesSync(), data);
  });

  test('an account with little in long chats is left to the Dart reader, untouched', () {
    // Dart reads the rows of a short chat either way, so asking Rust first only adds to it.
    for (final (chats, rows, native) in [(0, 0, false), (300, 1, false), (40, 50, false), (3, 64, false), (3, 100, true)]) {
      final original = UsernameChats(save: () {}, buddies: () => const []);
      for (var id = 1; id <= chats; id++) {
        original.threads[id] = ChatThread(id: id, address: '@f$id')
          ..rows.addAll([for (var i = 0; i < rows; i++) ChatRow(id: id * 100 + i, body: 'hey 👋 $i', at: i, out: i.isOdd, state: 'sent')]);
      }
      final data = encodeStandaloneStateBytes(const {}, '[]', null, original.snapshotForWrite());
      file.writeAsBytesSync(data);
      expect(restorePackedHistory(file.path), native && useNativeCompute ? isNotNull : isNull, reason: '$chats chats of $rows');
      expect(file.readAsBytesSync(), data);
    }
  });

  test('rejects unknown schema, malformed files and lone surrogates for the original reader', () {
    final t = ChatThread(id: 1, address: '@r')..rows.addAll([for (var i = 0; i < 500; i++) ChatRow(id: i, body: 'where?', at: i, out: false, state: 'received')]);
    final record = {
      'prefs': {},
      'next': 1,
      'buddies': '[]',
      'threads': [t.toJson()],
    };
    for (final raw in [
      '{"history":1}',
      '{"prefs":',
      jsonEncode({...record, 'v2': true}),
      jsonEncode(record).replaceFirst('where?', r'\ud800'),
      jsonEncode(record).replaceFirst('"i":0', '"i":false'),
      // Fail only after one page was completed. Nothing can escape the scratch buffer.
      jsonEncode(record).replaceFirst('"i":499', '"i":false'),
      jsonEncode(record).replaceFirst(jsonEncode(t.rows.last.toJson()), '[499,"where?",499,false,"received",null,null,null]'),
      jsonEncode({...record, 'threads': [t.toJson().values.toList()]}),
      jsonEncode(record).replaceFirst('"i":499', r'"i":499,"m":"\udfff"'),
    ]) {
      file.writeAsStringSync(raw);
      expect(restorePackedHistory(file.path), isNull);
      expect(file.readAsStringSync(), raw);
    }
  });
}
