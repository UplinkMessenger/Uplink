// Kept conversations read through the Rust code in native/uplink_compute: unread counts, previews and the last window
// must match what the Dart decoder gives. Runs against the real library, with no fallback to hide a rejected packet.
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/platform_info.dart';
import 'package:ghost_messaging/standalone/chat_notice.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/standalone/history_codec.dart';

ChatRow row(int id, {int? at, bool out = false, String? notice, String? body}) => ChatRow(
  id: id,
  body: body ?? 'Message $id: café 🙂\n"hello"\\',
  at: at ?? id,
  out: out,
  state: out ? 'sent' : 'received',
  notice: notice,
  mid: id.isEven ? 'm$id' : null,
  kept: id % 3 == 0 ? 3210000000000 + id : null,
);

UsernameChats loaded(List<ChatRow> rows, int readAt) => UsernameChats(save: () {}, buddies: () => const [])
  ..load({
    'next': rows.length + 1,
    'threads': [
      {'id': 5, 'a': '@fox', 'u': true, 'ra': readAt, 'rows': rows.map((r) => r.toJson()).toList()},
    ],
  });

void main() {
  test('target platforms resolve both history symbols and decode compressed and raw page fields', () {
    expect(useNativeCompute, PlatformInfo.isMacOS || PlatformInfo.isWindows || PlatformInfo.isAndroid);
    final rows = [
      row(-32, at: -5, body: ''),
      row(-31, body: '\uFEFF', notice: '\uFEFFcall'),
      row(-30, body: '\uFEFF\uFEFFhello')
        ..mid = '\uFEFF\uFEFFid'
        ..state = '\uFEFFsent',
      row(1, notice: 'call'),
      row(2, out: true),
      row(3, notice: ''),
      row(4, at: 1200000000000)..state = 'unknown',
      for (var i = 5; i < 250; i++) row(i, out: i.isEven),
    ];
    for (final compressed in [false, true]) {
      final p = ChatRowPage.fromRows(rows, compress: compressed);
      expect(p.compressed, compressed && !PlatformInfo.isWeb);
      final wire = nativeHistoryPage(p.bytes, p.rawByteLength, p.count, compressed: p.compressed, take: p.count);
      final tail = nativeHistoryUnread(rows, 246, 1);
      if (useNativeCompute) {
        // Call the bindings directly. A rejected packet or a missing native
        // asset returns null and fails this check, even if recovery works.
        expect(wire!.rows.map((r) => r.toJson()), rows.map((r) => r.toJson()));
        expect(tail!.total, 3);
        expect(tail.rows.single, same(rows.last));
        final unread = nativeHistoryPage(p.bytes, p.rawByteLength, p.count, compressed: p.compressed, take: 1, readAt: 246);
        expect(unread!.total, 3);
        expect(unread.rows.single.id, 249);
      } else {
        expect(wire, isNull);
        expect(tail, isNull);
      }
      expect(p.decodeRows().map((r) => r.toJson()), rows.map((r) => r.toJson()));
    }
  });

  test('native unread results do not share a mutable list with an empty tail', () {
    if (!useNativeCompute) return;
    final tail = <ChatRow>[];
    final read = nativeHistoryUnread(tail, 0, 8)!;
    read.rows.add(row(7));
    expect(tail, isEmpty);
  });

  test('paged notifications preserve the newest eight lines, exact counts, original row order and wire data', () {
    final random = Random(313);
    final rows = [
      for (var i = 1; i <= 4105; i++) row(i, at: random.nextInt(97), out: i % 3 == 0 || i > 4082, notice: i % 7 == 0 ? 'call' : null),
    ];
    final chats = loaded(rows, 0);
    final thread = chats.threads[5]!;
    final notice = ChatNotice(chats, say: (_) {});
    final pages = thread.coldPageCount;
    expect(pages, greaterThan(0));
    for (final readAt in [-1, 0, 23, 40, 95, 96, 110]) {
      thread.readAt = readAt;
      final before = encodeHistorySnapshotToString(chats.snapshotForWrite());
      final expected = [
        for (final r in rows)
          if (r.at > readAt && !r.out && r.notice == null) r,
      ];
      final result = notice.of(thread, 'fallback');
      expect(result['unread'], expected.length);
      expect(result['lines'], [
        for (final r in expected.skip(max(0, expected.length - 8))) {'at': r.at, 'body': ChatNotice.words(r.body)},
      ]);
      expect(thread.coldPageCount, useNativeCompute ? pages : 0);
      expect(encodeHistorySnapshotToString(chats.snapshotForWrite()), before);
    }
  });

  test('already read and fully unread pages outside the preview need no decoding', () {
    if (!useNativeCompute) return;
    final rows = [for (var i = 1; i <= 3000; i++) row(i, out: i % 9 == 0, notice: i % 11 == 0 ? 'call' : null)];
    final chats = loaded(rows, 2992);
    final thread = chats.threads[5]!;
    final pages = chats.snapshotForWrite().threads.single.pages!;
    // Poison test-only page buffers. Any speculative decode now fails.
    for (final page in pages) {
      page.bytes.fillRange(0, page.bytes.length, 0);
    }
    for (final marker in [2992, 0]) {
      thread.readAt = marker;
      final expected = selectHistoryRows(rows, 8, marker);
      final read = thread.notificationRows(8);
      expect(read.total, expected.total);
      expect(read.rows.map((r) => r.id), expected.rows.map((r) => r.id));
      expect(thread.coldPageCount, pages.length);
    }
  });

  test('recent window reads handle page boundaries, edits and restart without changing the history', () {
    final rows = [for (var i = 1; i <= 780; i++) row(i)];
    final chats = loaded(rows, 41);
    final pages = chats.threads[5]!.coldPageCount;
    for (final n in [0, 1, 16, 17, 120, 272, 273, 530, 785]) {
      final recent = chats.messages(5, n);
      final expected = rows.reversed.take(n == 0 ? rows.length : n);
      expect(recent.map((m) => m['id']), expected.map((r) => r.id));
      expect(recent.map((m) => m['body']), expected.map((r) => r.body));
      expect(chats.threads[5]!.coldPageCount, pages);
    }
    chats.textIn('@fox', 'late', 45, fresh: false, mid: 'late-arrival');
    final copy = UsernameChats(save: () {}, buddies: () => const [])..load(chats.toJson());
    for (final source in [chats, copy]) {
      final notice = source.threads[5]!.notificationRows(8);
      expect(notice.total, 740);
      expect(notice.rows.last.id, 780);
    }
  });

  test('tail batches preserve lone surrogates and count long materialized threads', () {
    final rows = [for (var i = 0; i < 9000; i++) row(i, out: i.isOdd)];
    rows[8998] = row(8998, body: '\ud800');
    final thread = loaded(rows, 510).threads[5]!;
    expect(thread.isMaterialized, isTrue);
    final result = thread.notificationRows(8);
    expect(result.total, 4244);
    expect(result.rows.last.body.codeUnits, [0xd800]);
    expect(result.rows.first.id, 8984);
  });

  test('unusable native pages never return a partial slice and valid oversized pages use the original decoder', () {
    final p = ChatRowPage.fromRows([for (var i = 0; i < 513; i++) row(i)]);
    expect(nativeHistoryPage(p.bytes, p.rawByteLength, p.count, compressed: p.compressed, take: 4), isNull);
    expect(p.readRows(take: 4).rows.map((r) => r.id), [509, 510, 511, 512]);
    final truncated = Uint8List.sublistView(p.bytes, 0, p.bytes.length - 1);
    expect(nativeHistoryPage(truncated, p.rawByteLength, 512, compressed: true, take: 4), isNull);
  });
}
