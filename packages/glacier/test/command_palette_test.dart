// The command palette's rules (lib/src/logic/command_palette.dart): what a query keeps, in what order, how the
// cursor moves over it, and what is marked in a row.
import 'package:flutter_test/flutter_test.dart';
import 'package:glacier/glacier.dart';

const commands = [
  CommandDescriptor(id: 'open', label: 'Open file', group: 'Files', shortcut: '⌘O'),
  CommandDescriptor(id: 'reopen', label: 'Reopen closed tab', group: 'Files'),
  CommandDescriptor(id: 'save', label: 'Save', group: 'Files', keywords: 'write store keep'),
  CommandDescriptor(id: 'theme', label: 'Change theme', group: 'Appearance', keywords: 'dark light open-sky'),
  CommandDescriptor(id: 'quit', label: 'Quit', disabled: true),
];

List<String> ids(String query) => matchCommands(commands, query).map((m) => m.item.id).toList();

void main() {
  group('matchCommands', () {
    test('an empty query keeps every command in the order given', () {
      expect(ids(''), ['open', 'reopen', 'save', 'theme', 'quit']);
      expect(ids('   '), ['open', 'reopen', 'save', 'theme', 'quit']);
    });

    test('where the query lands orders the list: start of the label, start of a word, inside, keywords', () {
      // "open" starts one label, is inside another ("Reopen"), and is a keyword of a third.
      expect(ids('open'), ['open', 'reopen', 'theme']);
      expect(ids('closed'), ['reopen']);
    });

    test('every term must land somewhere, in any field', () {
      // "file" is in both rows' heading, Files, so the row whose label only holds "open" inside it is kept too.
      expect(ids('file open'), ['open', 'reopen']);
      expect(ids('tab open'), ['reopen']);
      expect(ids('files save'), ['save']);
      expect(ids('open nothing'), isEmpty);
    });

    test('case and outer space do not matter', () {
      expect(ids('  SAVE '), ['save']);
    });

    test('a keyword hit says which word it was, and a label hit does not', () {
      final byKeyword = matchCommands(commands, 'store').single;
      expect(byKeyword.item.id, 'save');
      expect(byKeyword.matchedKeyword, 'store');
      expect(matchCommands(commands, 'save').single.matchedKeyword, isNull);
    });

    test('each match has its place in the flat list', () {
      final matches = matchCommands(commands, 'open');
      expect(matches.map((m) => m.index), [0, 1, 2]);
    });

    test('a lower band comes first, however well a higher one matched', () {
      const mixed = [
        CommandDescriptor(id: 'setting', label: 'Open at login', band: 1),
        CommandDescriptor(id: 'command', label: 'Reopen', band: 0),
      ];
      expect(matchCommands(mixed, 'open').map((m) => m.item.id), ['command', 'setting']);
    });

    test('a query of signs a pattern would read is only text', () {
      expect(() => matchCommands(commands, r'(.*[\'), returnsNormally);
      expect(ids(r'(.*[\'), isEmpty);
    });
  });

  group('groupCommands', () {
    test('matches are gathered under their headings, in the order the headings first appear', () {
      final groups = groupCommands(matchCommands(commands, ''));
      expect(groups.map((g) => g.group), ['Files', 'Appearance', null]);
      expect(groups.first.matches.map((m) => m.item.id), ['open', 'reopen', 'save']);
      expect(groups.expand((g) => g.matches).length, commands.length);
    });
  });

  group('the cursor', () {
    final all = matchCommands(commands, '');

    test('starts on the first command that can be run', () {
      expect(firstCommandCursor(all), 0);
      expect(firstCommandCursor(matchCommands(commands, 'quit')), -1);
      expect(firstCommandCursor(<CommandMatch<CommandDescriptor>>[]), -1);
    });

    test('moves by one and passes over what cannot be run', () {
      expect(moveCommandCursor(all, 0, 1), 1);
      expect(moveCommandCursor(all, 1, -1), 0);
      // "quit" is last and disabled: down from the one before it never rests on it.
      final afterLast = moveCommandCursor(all, 3, 1);
      expect(afterLast, isNot(4));
      expect(all[afterLast].item.disabled, isFalse);
      final beforeFirst = moveCommandCursor(all, 0, -1);
      expect(beforeFirst, isNot(4));
      expect(all[beforeFirst].item.disabled, isFalse);
    });
  });

  test('the shortcut is K with the command or control key', () {
    expect(isCommandShortcut(key: 'k', metaKey: true), isTrue);
    expect(isCommandShortcut(key: 'K', ctrlKey: true), isTrue);
    expect(isCommandShortcut(key: 'k'), isFalse);
    expect(isCommandShortcut(key: 'j', metaKey: true), isFalse);
  });

  group('highlightSegments', () {
    List<(String, bool)> marks(String text, String query) => highlightSegments(text, query).map((s) => (s.text, s.match)).toList();

    test('nothing to mark is one plain run', () {
      expect(marks('Open file', ''), [('Open file', false)]);
      expect(marks('Open file', 'zzz'), [('Open file', false)]);
      expect(marks('', 'open'), [('', false)]);
    });

    test('each term is marked wherever it lands, in the label as it is written', () {
      expect(marks('Open file', 'open'), [('Open', true), (' file', false)]);
      expect(marks('Open file', 'file open'), [('Open', true), (' ', false), ('file', true)]);
      expect(marks('tic tac tic', 'tic'), [('tic', true), (' tac ', false), ('tic', true)]);
    });

    test('runs that touch or overlap are one run', () {
      expect(marks('textarea', 'text textarea'), [('textarea', true)]);
      expect(marks('abcd', 'ab cd'), [('abcd', true)]);
    });

    test('the pieces put together are the text', () {
      for (final (text, query) in [('Reopen closed tab', 'open tab'), ('İstanbul', 'i'), ('Save', 'save as')]) {
        expect(highlightSegments(text, query).map((s) => s.text).join(), text);
      }
    });
  });
}
