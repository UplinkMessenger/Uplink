// Times reading a chat's unread lines for a notification, and decoding a page of kept history in Rust and in Dart.
// Needs a Mac or Windows: it fails where the Rust library is not used.
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/standalone/chat_notice.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/standalone/history_codec.dart';

String _body(int i) => i % 6 == 0
    ? 'Can we update the schedule for the next flight to Berlin on Friday $i?'
    : 'Boarding pass for flight $i, seat ${i % 120}. Please meet at the gate before the deadline!';

int _stamp(int i) => 1770000000000 + 30000 * i;

int _time(void Function() f) {
  final sw = Stopwatch()..start();
  f();
  return sw.elapsedMicroseconds;
}

String _stats(List<int> us) {
  final sorted = us..sort();
  return '${sorted[sorted.length ~/ 2]}/${sorted[(sorted.length * .95).ceil() - 1]}';
}

/// Run with flutter test --no-pub tool/perf/history_decode_bench.dart.
/// Measure notification delivery data on fresh and reused snapshots. Exclude
/// thread construction, platform delivery and the deliberate debounce.
void main() {
  test('time synthetic history reads, in microseconds', () {
    expect(useNativeCompute, isTrue, reason: 'Run on a native history target');
    final chats = UsernameChats(save: () {}, buddies: () => const []);
    final notice = ChatNotice(chats, say: (_) {});
    for (final n in [1000, 10000, 50000]) {
      final data = {
        'id': 5,
        'a': '@j',
        'u': true,
        'ra': _stamp(n - 8),
        'rows': [
          for (var i = 1; i <= n; i++) {'i': i, 't': _stamp(i), 'b': _body(i), 's': 'received', 'o': false},
        ],
      };
      final cold = <int>[], warm = <int>[], all = <int>[];
      var pages = 0;
      for (var k = 0; k < 23; k++) {
        final t = ChatThread.fromJson(data);
        chats.threads[t.id] = t;
        int pageCount() => chats.snapshotForWrite().threads.single.pages?.length ?? 0;
        pages = pageCount();
        late Map<String, Object?> result;
        void read() {
          result = notice.of(t, _body(n));
        }

        final a = _time(read);
        expect(result['unread'], 8);
        final b = _time(read);
        expect(result['unread'], 8);
        t.readAt = 0;
        final c = _time(read);
        expect(result['unread'], n);
        expect(result['lines'], hasLength(8));
        expect(pageCount(), pages);
        if (k < 2) continue;
        cold.add(a);
        warm.add(b);
        all.add(c);
      }
      // ignore: avoid_print
      print('rows=$n retainedPages=$pages median/p95 µs first=${_stats(cold)} reused=${_stats(warm)} allUnread=${_stats(all)}');
    }

    // Interleave a full page and a 120-row window against the old decoder.
    // Both consume the same compressed bytes. Fail if native dispatch is lost.
    final p = ChatRowPage.fromRows([
      for (var i = 1; i <= 256; i++) ChatRow(id: i, body: _body(i), at: _stamp(i), out: false, state: 'received'),
    ]);
    final decoder = utf8.decoder.fuse(json.decoder);
    for (final take in [120, 256]) {
      final original = <int>[], native = <int>[];
      for (var k = 0; k < 125; k++) {
        late List<ChatRow> old, actual;
        void dart() {
          final raw = decoder.convert(p.rawBytes()) as List;
          final decoded = [for (final v in raw) ChatRow.fromJson(v as Map)];
          old = take == p.count ? decoded : decoded.sublist(p.count - take);
        }

        void rust() {
          actual = nativeHistoryPage(p.bytes, p.rawByteLength, p.count, compressed: p.compressed, take: take)!.rows;
        }

        final first = _time(k.isEven ? dart : rust);
        final second = _time(k.isEven ? rust : dart);
        expect(actual.length, old.length);
        expect(actual.first.body, old.first.body);
        expect(actual.last.id, old.last.id);
        if (k < 24) continue;
        original.add(k.isEven ? first : second);
        native.add(k.isEven ? second : first);
      }
      // ignore: avoid_print
      print('page=256 take=$take median/p95 µs Dart=${_stats(original)} Rust=${_stats(native)}');
    }
  });
}
