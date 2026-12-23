import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/search_factory.dart';
import 'package:ghost_messaging/compute/search_web.dart' as web;

const _snapshot = (epoch: 2, revision: 7);
const _hasLibrary = bool.hasEnvironment('UPLINK_SEARCH_TEST_LIBRARY');
const _shadow = String.fromEnvironment('UPLINK_SEARCH') == 'shadow';

MessageWorker _worker(List<SearchRow> rows, {bool native = true}) {
  final worker = platformSearch!((snapshot: _snapshot, length: rows.length, row: (i) => rows[i]), native: native);
  addTearDown(worker.close);
  return worker;
}

void main() {
  test('web uses the existing palette', () => expect(web.platformSearch, isNull));

  test('the entire reply must refer to this query and contain exactly the visible distinct slots', () {
    final q = MessageQuery(_snapshot, 7, '');
    bool valid({Snapshot snapshot = _snapshot, int id = 7, int total = 2, List<int> slots = const [0, 1]}) =>
        MessageReply(snapshot, id, total, slots, native: true).validFor(q, 75);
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

  for (final native in [false, true]) {
    test('every v1 fixture through a real isolate, native requested = $native', () async {
      final file = File('../../native/uplink_compute/fixtures/search_v1.json');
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
        final worker = _worker(byId.values.toList(), native: native);
        var request = 0;
        for (final query in snapshot['queries'] as List) {
          final input = MessageQuery(_snapshot, ++request, query['typed'] as String);
          final result = (await worker.find(input))!;
          expect(result.native, native && _hasLibrary && !_shadow);
          expect(result.validFor(input, byId.length), isTrue);
          expect(result.slots.map(byId.keys.elementAt), query['ids']);
          expect(result.total, query['total']);
        }
        worker.close();
      }
    });
  }

  test('unpaired UTF-16 stays on Dart and embedded NUL survives both paths', () async {
    final raw = String.fromCharCodes([65, 55296]);
    final dart = _worker([(title: raw, date: 0, detail: '', keywords: '')]);
    final found = (await dart.find(MessageQuery(_snapshot, 1, raw)))!;
    expect(found.native, isFalse);
    expect(found.slots, [0]);
    final both = _worker([(title: 'A\x00B🚀', date: -1, detail: '', keywords: '')]);
    final result = (await both.find(MessageQuery(_snapshot, 1, '\x00b🚀')))!;
    expect(result.native, _hasLibrary && !_shadow);
    expect(result.slots, [0]);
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
    _worker([]).close();
  });
}
