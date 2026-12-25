// The search behind the command palette and message search: the native engine must rank and filter exactly as the web
// one does (lib/compute/palette_web.dart), broken UTF-16 and very long rows included.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:glacier/glacier.dart' show CommandDescriptor, matchCommands;
import 'package:ghost_messaging/compute/classic_io.dart';
import 'package:ghost_messaging/compute/message_search.dart';
import 'package:ghost_messaging/compute/palette.dart';
import 'package:ghost_messaging/compute/native_search.dart' as native;
import 'package:ghost_messaging/compute/palette_web.dart' as web;
import 'package:ghost_messaging/kit/fold.dart';

void main() {
  test('native ranking and filters agree with web for mixed kinds, dates, ties and UTF-16', () {
    final rng = Random(10);
    final words = ['launch', 'Αθήνα', 'train launch', 'Launch calendar', '🚀', '\uE001', 'launch\x00', 'a\uD800', "I’m", '行く', ''];
    final rows = List.generate(1800, (i) {
      final label = words[rng.nextInt(words.length)];
      return MatchFields(
        fold(label),
        title: label,
        other: '${fold(label)}\nroom ${i % 7}\nβ',
        group: i % 6,
        date: (i % 5 - 2) * 0x100000001,
      );
    });
    for (final mode in MatchMode.values.where((mode) => mode != MatchMode.classic)) {
      for (final query in [...words, 'launch room', 'room 3 β', 'absent', "'m", '\uD800', '123']) {
        final q = fold(query);
        final terms = splitTerms(q);
        for (final limit in [0, 60]) {
          final expected = web.selectBatch(rows, mode, q, terms, limit);
          final actual = selectRows(List.generate(rows.length, (i) => i), mode, q, (i) => rows[i], limit: limit, terms: terms);
          expect(actual.total, expected.total, reason: '$mode, $query');
          expect(actual.items, expected.slots, reason: '$mode, $query, $limit');
        }
      }
    }
  });

  test('rules keep every hit in encounter order, even for malformed UTF-16 and large rows', () {
    final rows = List.generate(2300, (i) => i);
    final selected = selectRows(rows, MatchMode.allMatches, '\uD800', (i) {
      final text = i == 0 ? 'x' * 72000 + '\uD800' : 'n$i\uD800';
      return MatchFields(text, other: text);
    });
    expect(selected.items, rows);
    expect(selected.total, rows.length);
    expect(selectRows(rows, MatchMode.ranked, 'n', (i) => const MatchFields('n', title: 'n'), limit: 60).items, rows.take(60));
  });

  test('classic word boundaries, band ordering and keyword snippets agree with Glacier', () {
    const commands = [
      CommandDescriptor(id: 'a', label: 'Backspace', group: 'Editing', keywords: 'leave this space now'),
      CommandDescriptor(id: 'b', label: 'Open Space', group: 'Do'),
      CommandDescriptor(id: 'c', label: 'Space news', group: 'Go', band: 1),
      CommandDescriptor(id: 'd', label: 'Unrelated', keywords: 'back to another space now'),
      CommandDescriptor(id: 'e', label: ' Space now ', group: 'Go'),
      CommandDescriptor(id: 'f', label: 'X-1 日本語 🚀', group: 'Do', keywords: '123'),
    ];
    for (final q in [
      '',
      ' ',
      'space',
      'space now',
      'BACK',
      'editing',
      'other back',
      ' -1',
      '1',
      '🚀',
      '日本',
      'to  space',
      'z',
      'space space',
    ]) {
      expect(classicMatches(commands, q), matchCommands(commands, q), reason: q);
    }
  });

  test('native intersections retain source order and histogram examples stop at four', () {
    final groups = [
      [
        <int>{9, 2, 3},
        <int>{1, 9, 7},
      ],
      [
        <int>{7, 3, 9, 1},
      ],
    ];
    expect(native.intersectPostings(10, groups), web.intersectPostings(10, groups));
    expect(native.intersectPostings(10, groups), [7, 3, 9, 1]);
    final pairs = [
      for (var i = 0; i < 1100; i++) ...[i % 3, i],
    ];
    expect(native.countValues(pairs, 3), web.countValues(pairs, 3));
    expect(native.countValues(pairs, 3).take(5), [367, 0, 3, 6, 9]);
    expect(() => native.intersectPostings(2, groups), throwsA(isA<SearchUnavailable>()));
    expect(() => native.countValues([10, 1], 1), throwsA(isA<SearchUnavailable>()));
  });

  test('opening the inbox reuses visible rows without preparing a search', () {
    final rows = List.generate(10000, (i) => i);
    MatchFields unused(int id) => fail('unexpected search of row $id');
    expect(filterInbox(rows, '', unused), same(rows));
    expect(filterInbox(rows.take(2), '', unused), [0, 1]);
  });

  test('phone numbers need at least three digits and a failure never exposes unfiltered rows', () {
    MatchFields fields(int id) => MatchFields('hello', title: '123456');
    expect(filterInbox([1], '+1-2', fields, digits: '12'), isEmpty);
    expect(filterInbox([1], '+1-23', fields, digits: '123'), [1]);
    native.debugRejectPalette = true;
    addTearDown(() => native.debugRejectPalette = false);
    expect(filterInbox([1], 'hell', fields), isEmpty);
    expect(() => selectRows([1], MatchMode.allMatches, 'hello', fields), throwsA(isA<SearchUnavailable>()));
  });
}
