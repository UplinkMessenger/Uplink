// Finding rows and messages (lib/app/finding.dart). Which rows answer, and in what order, is tested in Rust
// (native/core/src/search): here, that they come back as the rows they are, and that only the latest answer does.
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app/finding.dart';
import 'package:ghost_messaging/core/core.dart' as core;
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

  test('many messages, and letters UTF-8 has no way to write', () async {
    final search = MessageSearch(3073, (i) => (at: i, title: i == 1023 ? '‘BÉTA’ 🚀' : 'item $i', about: i == 1024 ? 'Ελλάδα FILe' : 'Ελλάδα \uD800'));
    addTearDown(search.close);
    expect((await search.find("'béta' 🚀"))!.places, [1023]);
    expect((await search.find('Ελλάδα file'))!.places, [1024]);
    final every = (await search.find('ΕΛΛΆΔΑ'))!;
    expect(every.total, 3073);
    expect(every.places, List.generate(60, (i) => 3072 - i));
  });

  for (final inline in [true, false]) {
    test('only what was asked last is answered, and nothing once it is closed, inline = $inline', () async {
      core.debugCoreInline = inline;
      addTearDown(() => core.debugCoreInline = true);
      final search = MessageSearch(5000, (i) => (at: i, title: 'test $i', about: null));
      final first = search.find('test'), second = search.find('test 10');
      expect(await first, isNull);
      expect((await second)!.total, 199);
      final late = search.find('test');
      search.close();
      expect(await late, isNull);
      expect(await search.find('test'), isNull);
    });
  }
}
