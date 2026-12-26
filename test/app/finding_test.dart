// Finding rows (lib/app/finding.dart). Which rows answer, and in what order, is tested in Rust (native/core/src/search):
// here, that they come back as the rows they are.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app/finding.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:glacier/glacier.dart' show CommandDescriptor, matchCommands;
import 'package:ghost_messaging/ui/command_palette/command_palette.dart';

void main() {
  test('a menu of commands is filtered as the kit filters one', () {
    const commands = [
      CommandDescriptor(id: 'a', label: 'Backspace', group: 'Editing', keywords: 'leave this space now'),
      CommandDescriptor(id: 'b', label: 'Open Space', group: 'Do'),
      CommandDescriptor(id: 'c', label: 'Space news', group: 'Go', band: 1),
      CommandDescriptor(id: 'd', label: 'Unrelated', keywords: 'back to another space now'),
      CommandDescriptor(id: 'e', label: ' Space now ', group: 'Go'),
      CommandDescriptor(id: 'f', label: 'X-1 日本語 🚀', group: 'Do', keywords: '123'),
    ];
    for (final typed in ['', ' ', 'space', 'space now', 'BACK', 'editing', 'other back', ' -1', '1', '🚀', '日本', 'to  space', 'z', 'space space']) {
      expect(CommandPalette.matches(commands, typed), matchCommands(commands, typed), reason: typed);
    }
  });

  test('with nothing typed a list is what it was, and no row is looked at', () {
    final rows = List.generate(10000, (i) => i);
    core.SearchRow unread(int row) => fail('row $row was read');
    expect(filterInbox(rows, '', unread), same(rows));
    expect(filterInbox(rows.take(2), '', unread), [0, 1]);
  });

  test('a number is found by three digits of it', () {
    core.SearchRow row(int _) => foundBy('hello', title: '123456');
    expect(filterInbox([1], '+1-2', row, digits: '12'), isEmpty);
    expect(filterInbox([1], '+1-23', row, digits: '123'), [1]);
  });

  test('the best of many rows are given, and all are counted, also with letters UTF-8 has no way to write', () {
    final random = Random(7);
    final rows = List.generate(10000, (_) => random.nextInt(1300));
    final best = select(rows, Matching.ranked, '', (i) => foundBy('', at: i), limit: 60);
    rows.sort((a, b) => b.compareTo(a));
    expect(best.total, rows.length);
    expect(best.items, rows.take(60));
    expect(select(['a \uD800', 'b'], Matching.ranked, 'a', foundBy).items, ['a \uD800']);
  });

  test('a name or an emoji being written is told by where it begins', () {
    expect(Writing.name('😀 @Maya ch', 11), const Writing(3, 'Maya ch'));
    expect(Writing.name('@Maya Chen @d', 13, made: [(from: 0, to: 10)]), const Writing(11, 'd'));
    expect(Writing.name('@Maya Chen', 10, made: [(from: 0, to: 10)]), isNull);
    expect(Writing.code('hi :jo there', 6), const Writing(3, 'jo'));
    expect([Writing.code(':jo', -1), Writing.name('@', 5)], [null, null]);
  });
}
