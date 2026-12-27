import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_core/uplink_core.dart' as core;

void main() {
  test('a topic listens to the original inboxes and scans each partition once in the released order', () {
    final sources = core.topicScanSources([
      (id: 'joined', composite: true),
      (id: 'two', composite: false),
      (id: 'one', composite: false),
      (id: 'two', composite: false),
    ]);
    expect(sources.linked, [1, 2, 3]);
    expect(sources.groups, ['two', 'one', 'two', 'space', 'call', 'text']);
    expect(sources.order, ['two', 'one', 'space', 'call', 'text']);
    expect(sources.voice, ['space', 'call']);
    expect(sources.people, ['space', 'call', 'text']);
  });

  test('scan paging preserves order, caps work and stops on repeated offsets', () {
    expect(core.topicScanPositions(['c', 'b', 'a'], ['a', 'c']), [0, 2]);
    expect(core.topicScanPositions(['c', 'b', 'a'], null), [0, 1, 2]);
    expect(core.topicScanPositions(['c', 'b', 'a'], []), isEmpty);
    final chunks = core.topicScanChunks(101);
    expect(chunks.map((c) => (c.end, c.pause)), [(50, true), (100, true), (101, false)]);
    final page = core.topicScanPage(
      rows: [for (final id in [4, 1, 1, 2]) (id: id, seen: id == 4)], offset: 15, next: 15,
    );
    expect(page.next, isNull);
    expect(page.positions, [1, 3]);
  });

  test('interrupted threads stay with their scan and do not spin a new pass', () {
    final pass = (state: core.topicScanState(), providers: ['text', 'space'], threads: [3]);
    final end = core.topicScanEnd(pass, true);
    expect(end.again, isFalse);
    expect(end.state.dirty, ['space']);
    expect(end.state.threads, [3]);
    final changed = core.topicScanEnd(pass, false);
    expect(changed.again, isTrue);
    expect(changed.state.threads, isEmpty);
    expect(changed.state.dirty, isEmpty);
  });

  test('pruning leaves the independent text and room queues alone', () {
    final stale = core.mapWarmPrune(
      chosen: ['inbox:a'], pending: ['inbox:a', 'sms:7', 'space:c', 'inbox:b'], history: ['x', 'inbox:a'],
    );
    expect(stale.pending, ['inbox:b']);
    expect(stale.history, ['x']);
    final people = core.mapWarmPeople([(address: '@one', label: 'One')], ['@two']);
    expect(people.friend, isTrue);
    expect(people.labels, ['One']);
  });
}
