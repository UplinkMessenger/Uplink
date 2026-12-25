// Message search in the Rust library (lib/compute/search_factory.dart, native/uplink_compute), run on the fixtures the
// Rust tests use too. An answer to an older question is thrown away.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/search_factory.dart';
import 'package:ghost_messaging/compute/native_search_web.dart' as web;

const _snapshot = (epoch: 2, revision: 7);
MessageWorker _worker(List<SearchRow> rows, {bool isolate = false}) {
  final SearchInput input = (snapshot: _snapshot, length: rows.length, row: (i) => rows[i]);
  final worker = isolate ? SearchIsolate(input) : platformSearch!(input);
  addTearDown(worker.close);
  return worker;
}

void main() {
  test('web uses the existing palette', () => expect(web.platformSearch, isNull));

  test('the entire reply must refer to this query and contain exactly the visible distinct slots', () {
    final q = MessageQuery(_snapshot, 7, '');
    bool valid({Snapshot snapshot = _snapshot, int id = 7, int total = 2, List<int> slots = const [0, 1]}) =>
        MessageReply(snapshot, id, total, slots).validFor(q, 75);
    expect(valid(), isTrue);
    expect(valid(snapshot: (epoch: 3, revision: 7)), isFalse);
    expect(valid(snapshot: (epoch: 2, revision: 8)), isFalse);
    expect(valid(id: 6), isFalse);
    expect(valid(total: 0), isFalse);
    expect(valid(slots: [1, 1]), isFalse);
    expect(valid(slots: [-1, 0]), isFalse);
    expect(valid(slots: [0, 75]), isFalse);
    final page = List.generate(messageLimit, (i) => i);
    expect(valid(total: 75, slots: page), isTrue);
    expect(valid(total: 76, slots: page), isFalse);
  });

  for (final isolate in [false, true]) {
    test('every fixture using the bundled Rust library, force isolate = $isolate', () async {
      final file = File('native/uplink_compute/fixtures/search_v1.json');
      final fixtures = jsonDecode(file.readAsStringSync()) as Map;
      for (final snapshot in fixtures['snapshots'] as List) {
        final byId = <int, SearchRow>{};
        for (final row in snapshot['rows'] as List) {
          final sender = row['sender'] as String? ?? '';
          for (var j = 0; j < (row['copies'] as int? ?? 1); j++) {
            byId[(row['id'] as int) + j] = (
              title: row['title'] as String,
              date: row['atMs'] as int,
              detail: sender.isEmpty ? 'Harbor' : '$sender · Harbor',
              keywords: 'Harbor ',
            );
          }
        }
        final worker = _worker(byId.values.toList(), isolate: isolate);
        var request = 0;
        for (final query in snapshot['queries'] as List) {
          final input = MessageQuery(_snapshot, ++request, query['typed'] as String);
          final result = (await worker.find(input))!;
          expect(result.validFor(input, byId.length), isTrue);
          expect(result.slots.map(byId.keys.elementAt), query['ids']);
          expect(result.total, query['total']);
        }
        worker.close();
      }
    });
  }

  test('unpaired UTF-16 bypasses the compact UTF-8 index and embedded NUL survives both paths', () async {
    final raw = String.fromCharCodes([65, 55296]);
    final rows = [(title: raw, date: 0, detail: '', keywords: '')];
    expect(() => _worker(rows), throwsFormatException);
    final queued = _worker(rows, isolate: true);
    expect(await queued.find(MessageQuery(_snapshot, 1, raw)), isNull);
    final both = _worker([(title: 'A\x00B🚀', date: -1, detail: '', keywords: '')]);
    final result = (await both.find(MessageQuery(_snapshot, 1, '\x00b🚀')))!;
    expect(await both.find(MessageQuery(_snapshot, 2, raw)), isNull);
    expect(result.slots, [0]);
  });

  test('small inputs finish immediately and a large title alone switches to the worker', () async {
    final small = _worker([(title: 'message', detail: '', date: 42, keywords: '')]);
    final q = MessageQuery(_snapshot, 1, 'message');
    expect(small.find(q), isA<MessageReply>());
    expect(small.find(MessageQuery((epoch: 2, revision: 8), 2, 'message')), isNull);
    small.close();
    expect(small.find(q), isNull);
    final large = _worker([(title: '🌊' * 40000 + ' message', detail: 'Room', date: 42, keywords: '')]);
    final pending = large.find(q);
    expect(pending, isA<Future<MessageReply?>>());
    expect((await pending)!.slots, [0]);
    expect(await large.find(MessageQuery(_snapshot, 2, 'a' * 65536)), isNull);
  });

  test('across batches, keep UTF-16 order and metadata, including a changed keyword with the same detail', () async {
    final worker = _worker([
      for (var i = 0; i < 3073; i++)
        (title: i == 1023 ? '‘BÉTA’ 🚀' : 'item $i', detail: 'Ελλάδα', date: i, keywords: i == 1024 ? 'FILe' : 'other'),
    ]);
    final folded = await worker.find(MessageQuery(_snapshot, 1, "'béta' 🚀"));
    expect(folded!.slots, [1023]);
    final across = await worker.find(MessageQuery(_snapshot, 2, 'Ελλάδα file'));
    expect(across!.slots, [1024]);
    final every = await worker.find(MessageQuery(_snapshot, 3, 'ΕΛΛΆΔΑ'));
    expect(every!.total, 3073);
    expect(every.slots, List.generate(60, (i) => 3072 - i));
  });

  test('only the latest edit completes, including while loading and on shutdown', () async {
    final worker = _worker(List.generate(5000, (i) => (title: 'test $i', detail: '', date: i, keywords: '')));
    final first = worker.find(MessageQuery(_snapshot, 1, 'test'));
    final second = worker.find(MessageQuery(_snapshot, 2, 'test 10'));
    final latest = worker.find(MessageQuery(_snapshot, 3, 'test 4999'));
    expect(await first, isNull);
    expect(await second, isNull);
    expect((await latest)!.slots, [4999]);
    final cancelled = worker.find(MessageQuery(_snapshot, 4, 'test'));
    worker.cancel();
    expect(await cancelled, isNull);
    expect((await worker.find(MessageQuery(_snapshot, 5, 'test 4999')))!.slots, [4999]);
    expect(await worker.find(MessageQuery((epoch: 3, revision: 7), 6, 'test')), isNull);
    final inFlight = worker.find(MessageQuery(_snapshot, 7, 'test'));
    worker.close();
    expect(await inFlight, isNull);
    expect(await worker.find(MessageQuery(_snapshot, 8, 'test')), isNull);
    _worker([], isolate: true).close();
  });
}
