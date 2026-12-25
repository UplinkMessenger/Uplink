// How a chat is cut into topics for the rail beside it: the Rust answer against the Dart one in
// lib/topics/chat_topics.dart, over the same conversation as it grows and is edited.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/platform_info.dart';
import 'package:ghost_messaging/topics/chat_topics.dart';
import 'package:ghost_messaging/ui/chat/chat_rail.dart' show RailMark;

void main() {
  tearDown(() {
    ChatTopics.debugDartSections = false;
    ChatTopics.instance.debugReset();
  });

  test('native section ends and recurring groups match the Dart map across paging and edits', () {
    expect(useNativeCompute, PlatformInfo.isMacOS || PlatformInfo.isWindows || PlatformInfo.isAndroid);
    final rng = Random(109);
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
      var at = DateTime(2026, 3, 7, 23, 57).millisecondsSinceEpoch;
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
        List<(int, int, int, int)> map(bool dart) {
          ChatTopics.debugDartSections = dart;
          return [
            for (final s in ChatTopics.sectionsOf(marks, turns: turns, bookmarks: bookmarks, collapsed: folds))
              (s.oldest, s.newest, s.count, s.group),
          ];
        }

        final before = ChatTopics.debugNativeSections;
        expect(map(false), map(true), reason: 'round $round turns $turns');
        expect(ChatTopics.debugNativeSections - before, useNativeCompute ? 1 : 0);
      }
    }
  });

  test('questions allow closing emoji and punctuation but stop at letters and digits', () {
    for (final text in ['Next?', '在哪裡？', 'متى؟', 'Next?🗓️', 'Next? a', 'Next?７', 'Next?\uD800', 'Next?${'!' * 2048}']) {
      final marks = [
        for (var i = 4; i >= 0; i--) RailMark(at: i * 1000, who: i == 4 ? 'B' : 'A', mine: false, text: i == 4 ? text : 'Harbor route'),
      ];
      ChatTopics.debugDartSections = false;
      final actual = ChatTopics.sectionsOf(marks);
      ChatTopics.debugDartSections = true;
      final expected = ChatTopics.sectionsOf(marks);
      expect(actual.map((s) => s.count), expected.map((s) => s.count));
    }
  });

  test('native packet validation rejects malformed term references and row counts', () {
    expect(nativeTopicSections(1, 8, (packet) => packet.setAll(0, [1, 4, 18, 400, 0, 0, 1, 17])), isNull);
    expect(nativeTopicSections(1, 5, (packet) => packet.setAll(0, [2, 4, 18, 400, 0])), isNull);
    expect(nativeTopicSections(0, 0, (_) => fail('no allocation required')), isNull);
  });

  test('word overlap at the 400-row boundary uses the preceding five spoken messages', () {
    final marks = [
      for (var i = 404; i >= 0; i--) RailMark(at: i * 1000, who: 'A', mine: false, text: i < 5 ? 'Harbor route' : 'Coffee corner'),
    ];
    final actual = ChatTopics.sectionsOf(marks);
    expect(actual.first.count, 5);
    ChatTopics.debugDartSections = true;
    expect(actual.map((s) => s.group), ChatTopics.sectionsOf(marks).map((s) => s.group));
  });
}
