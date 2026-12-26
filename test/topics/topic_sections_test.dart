// How a chat is cut into the sections of its map (ChatTopics.sectionsOf), over made up chats of all lengths.
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/topics/chat_topics.dart';
import 'package:ghost_messaging/ui/chat/chat_rail.dart' show RailMark;

void main() {
  tearDown(ChatTopics.instance.debugReset);

  test('sections and what they are about are what they always were', () {
    final rng = Random(109), all = StringBuffer();
    final text = [
      'Campus train',
      'train campus',
      'delivery',
      'delivery boxes',
      '',
      'Sure!',
      'Can we park? 😃',
      'Really? yes.',
      'いいですか？',
      'السفر؟',
      'L’édition',
      'abc?\uD800',
      'Meet me at 4?',
      '👩‍🚀?',
      '↪',
      'bridge',
      'courtyard',
      'the',
      'coffee',
      'abc?９',
      '${'x' * 255}🌄 end?',
      'stop?\n',
      '東京で会いましょう',
      'صباح النور',
    ];
    for (var round = 0; round < 64; round++) {
      final n = [20, 120, 398, 400, 405, 519, 810, 1500][round % 8];
      var at = DateTime(2026, 1, 15, 23, 57).millisecondsSinceEpoch;
      final rows = List.generate(n, (i) {
        at += [0, 30000, 60000, 299999, 300000, 1200000][rng.nextInt(6)];
        final speaker = rng.nextInt(3);
        return RailMark(
          at: at,
          id: i.isOdd ? 'm$i' : '',
          who: '$speaker',
          mine: speaker == 0,
          quiet: rng.nextInt(10) == 0,
          summarize: rng.nextInt(6) > 0,
          text: text[rng.nextInt(text.length)],
        );
      });
      final spoken = [
        for (final m in rows)
          if (!m.quiet) m.identity,
      ];
      final folds = <Object, List<Object>>{};
      if (spoken.length >= 10 && round.isEven) {
        folds[spoken[2]] = spoken.sublist(2, 10);
        folds[spoken.last] = [spoken.last, 'missing'];
        folds[spoken.first] = [spoken.first, 'edited'];
      }
      final marks = rows.reversed.toList();
      final bookmarks = {for (var i = 7; i < n; i += 24) 'm$i'};
      for (final turns in [true, false]) {
        for (final s in ChatTopics.sectionsOf(marks, turns: turns, bookmarks: bookmarks, collapsed: folds)) {
          all.writeln('${s.oldest} ${s.newest} ${s.count} ${s.group}');
        }
      }
    }
    expect(sha256.convert(utf8.encode('$all')).toString(), 'f456ed1106970782dc488a216bdc50a4c0a82fc4b5f31096d4443ae1724017b6');
  });

  test('a question may end in emoji and marks, and not in letters or digits', () {
    for (final (text, asks) in [
      ('Next?', true),
      ('在哪裡？', true),
      ('متى؟', true),
      ('Next?🗓️', true),
      ('Next? a', false),
      ('Next?７', false),
      ('Next?\uD800', true),
      ('Next?${'!' * 2048}', true),
    ]) {
      final marks = [
        for (var i = 4; i >= 0; i--) RailMark(at: i * 1000, who: i == 4 ? 'B' : 'A', mine: false, text: i == 4 ? text : 'Harbor route'),
      ];
      expect(ChatTopics.sectionsOf(marks).length, asks ? 2 : 1, reason: text);
    }
  });

  test('word overlap at the 400-row boundary uses the preceding five spoken messages', () {
    final marks = [
      for (var i = 404; i >= 0; i--) RailMark(at: i * 1000, who: 'A', mine: false, text: i < 5 ? 'Harbor route' : 'Coffee corner'),
    ];
    expect([for (final s in ChatTopics.sectionsOf(marks).take(3)) (s.count, s.group)], [(5, 0), (18, 1), (18, 1)]);
  });
}
