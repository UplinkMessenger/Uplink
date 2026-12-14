import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/chat_topics.dart';
import 'package:ghost_messaging/local_ai.dart';
import 'package:ghost_messaging/ui/chat_rail.dart';

import 'support/topic_chat.dart';

// Asked 2026-12-13: the chat map understands topics. The device's own model finds where a conversation moves from one
// thing to another (a new game, someone's dog, being broke, the game again), and the map shows each stretch with a
// short name, a return to an earlier topic linked to it. lib/chat_topics.dart.

final _now = DateTime(2026, 12, 13, 20).millisecondsSinceEpoch;

/// Names every piece of [marks] as the test's model would, at once.
String? Function(TopicChunk) _named(List<RailMark> marks) {
  final earlier = <String>[];
  final names = <String, String?>{};
  for (final c in ChatTopics.chunksOf(marks)) {
    final said = ChatTopics.tidy(nameTopic(c.lines, earlier));
    final name = said == null ? null : (earlier.where((e) => ChatTopics.sameTopic(e, said)).firstOrNull ?? said);
    if (name != null && !earlier.any((e) => ChatTopics.sameTopic(e, name))) earlier.add(name);
    names[c.key] = name;
  }
  return (c) => names[c.key];
}

void main() {
  group('pieces', () {
    test('four to ten messages each, every message said in one, what happened in none', () {
      final marks = [
        ...topicMarks(_now),
        RailMark(at: _now - 100 * 60 * 1000, who: '', mine: false, text: 'Lee joined', quiet: true),
      ];
      final chunks = ChatTopics.chunksOf(marks);
      expect(chunks.expand((c) => c.said).toList(), [for (var i = topicTalk.length - 1; i >= 0; i--) i], reason: 'oldest first, the quiet one left out');
      for (final c in chunks.take(chunks.length - 1)) {
        expect(c.size, inInclusiveRange(ChatTopics.fewest, ChatTopics.most));
        expect(c.open, isFalse);
      }
      expect(chunks.last.open, isTrue, reason: 'the newest piece is still growing');
      expect(chunks.first.lines.split('\n').first, 'Maya Chen: did anyone try the new game Starfall yet');
    });

    test('cut the same way when new messages come below or older ones are read in above: a named piece keeps its name', () {
      final all = topicMarks(_now);
      final closed = {for (final c in ChatTopics.chunksOf(all)) if (!c.open) c.key};
      // Older ones read in: the newest 30 at first.
      final fewer = ChatTopics.chunksOf(all.sublist(0, 30));
      final kept = {for (final c in fewer.skip(1)) if (!c.open) c.key};
      expect(closed.containsAll(kept), isTrue, reason: 'every whole piece of the shorter chat is a piece of the longer');
      // New ones come: the oldest 30, then all.
      final before = ChatTopics.chunksOf(all.sublist(all.length - 30));
      expect(closed.containsAll({for (final c in before) if (!c.open) c.key}), isTrue);
    });

    test('always cut at a long pause', () {
      final marks = [
        for (var i = 0; i < 6; i++) RailMark(at: _now - i * 60 * 1000, who: 'maya', mine: false, text: 'later $i'),
        for (var i = 0; i < 6; i++) RailMark(at: _now - 3 * 60 * 60 * 1000 - i * 60 * 1000, who: 'maya', mine: false, text: 'earlier $i'),
      ];
      final chunks = ChatTopics.chunksOf(marks);
      expect(chunks.any((c) => c.said.contains(5) && c.said.contains(6)), isFalse);
    });
  });

  group('names', () {
    test('a model\'s answer made a short name', () {
      expect(ChatTopics.tidy('Topic: "New game".'), 'New game');
      expect(ChatTopics.tidy('the topic is money'), 'Money');
      expect(ChatTopics.tidy('dog\nbecause they talk about a dog'), 'Dog');
      expect(ChatTopics.tidy('Planning the big weekend trip'), 'Planning the big', reason: 'three words at most');
      expect(ChatTopics.tidy('They are talking about many different things at once here'), isNull, reason: 'a sentence is no name');
      expect(ChatTopics.tidy('  '), isNull);
    });

    test('one topic by its words', () {
      expect(ChatTopics.sameTopic('New game', 'Game'), isTrue);
      expect(ChatTopics.sameTopic("Maya's dog", 'Dog'), isTrue);
      expect(ChatTopics.sameTopic('Dogs', 'dog'), isTrue);
      expect(ChatTopics.sameTopic('Being broke', 'Game'), isFalse);
      expect(ChatTopics.sameTopic('Rent', 'Money'), isFalse);
    });

    test('from a summary, where the device\'s model only sums up', () {
      const lines = 'Maya Chen: my dog ate a sock\nSam Okafor: is the dog ok\nMaya Chen: the vet says the dog is fine';
      expect(topicFromSummary('Maya says her dog ate a sock and the vet says he is fine.', lines), 'Dog');
      expect(topicFromSummary('Maya says her dog ate a sock.', lines, earlier: ["Maya's dog"]), "Maya's dog", reason: 'an earlier topic with that word');
    });
  });

  group('stretches', () {
    test('a game, a dog, being broke, the game again: four stretches, where each began, the game twice as one topic', () {
      final marks = topicMarks(_now);
      final topics = ChatTopics.topicsOf(marks, ChatTopics.chunksOf(marks), _named(marks));
      expect(topics.map((t) => t.label), ['New game', "Maya's dog", 'Being broke', 'New game']);
      expect(topics.map((t) => t.group), [0, 1, 2, 0], reason: 'the return to the game is the game, by name and colour');
      // Where each began, from the oldest, and each runs up to where the next begins.
      final n = marks.length;
      expect([for (final t in topics) n - 1 - t.oldest], topicStarts);
      for (var k = 0; k + 1 < topics.length; k++) {
        expect(topics[k].newest, topics[k + 1].oldest + 1);
      }
      expect(topics.last.newest, 0);
    });

    // As Apple's model did in the running app: "New game", then "Boss rush" for more of the same, and "Boss rush"
    // again when the chat came back to it.
    test('a model that names one topic differently each time: what the pieces say links them', () {
      final marks = topicMarks(_now);
      final chunks = ChatTopics.chunksOf(marks);
      final gameNames = ['Starfall', 'Boss rush', 'Game night', 'Co-op plans'];
      var games = 0;
      final names = <String, String?>{};
      // (A piece of fewer than four is never asked about.)
      for (final c in chunks.where((c) => c.size >= ChatTopics.fewest)) {
        final said = nameTopic(c.lines, const []);
        names[c.key] = said == 'New game' ? gameNames[games++ % gameNames.length] : said;
      }
      expect(games, greaterThan(2), reason: 'the game in several pieces, each named differently');
      final topics = ChatTopics.topicsOf(marks, chunks, (c) => names[c.key]);
      expect(topics.map((t) => t.group), [0, 1, 2, 0]);
      expect(topics.first.label, 'Starfall');
      expect(gameNames, contains(topics.last.label), reason: 'each stretch is named by its own first piece, in its topic\'s colour');
      expect([for (final t in topics) marks.length - 1 - t.oldest], topicStarts);
    });

    test('pieces that only share a word or two are not linked', () {
      final marks = topicMarks(_now);
      final chunks = ChatTopics.chunksOf(marks);
      final names = {for (final c in chunks) c.key: nameTopic(c.lines, const [])};
      final groups = ChatTopics.topicsOf(marks, chunks, (c) => names[c.key]).map((t) => t.group).toSet();
      expect(groups, hasLength(3), reason: 'the game, the dog and being broke stay three topics');
    });

    test('pieces not named yet break no stretch apart and join none together', () {
      final marks = topicMarks(_now);
      final chunks = ChatTopics.chunksOf(marks);
      final all = _named(marks);
      // Only the oldest pieces named: one stretch, nothing to find one's way by.
      expect(ChatTopics.topicsOf(marks, chunks, (c) => identical(c, chunks.first) ? all(c) : null), isEmpty);
      // None: nothing.
      expect(ChatTopics.topicsOf(marks, chunks, (_) => null), isEmpty);
    });

    test('the cut moved to where the words change', () {
      // The last two of the first are about the second's thing.
      expect(ChatTopics.refine(['game boss', 'game level', 'boss fight', 'dog sock', 'dog vet'], ['dog puppy', 'vet dog', 'beagle dog']), -2);
      expect(ChatTopics.refine(['game boss', 'game level', 'boss fight'], ['game boss', 'dog puppy', 'vet dog', 'beagle dog']), 1);
      expect(ChatTopics.refine(['lol', 'ok', 'hmm'], ['yes', 'sure', 'right']), 0, reason: 'no clearer: it stays');
    });
  });

  group('asking the device\'s model', () {
    late List<String> asked;
    setUp(() {
      asked = [];
      ChatTopics.instance.debugReset();
      LocalAi.instance.debugReset();
      ChatTopics.debugOn = () => true;
      LocalAi.debugCalls = (method, args) async {
        if (method != 'summarize') return null;
        asked.add(args['text'] as String);
        return nameTopic(args['text'] as String, const []);
      };
    });
    tearDown(() {
      ChatTopics.debugOn = null;
      LocalAi.debugCalls = null;
      ChatTopics.instance.debugReset();
    });

    test('off the chat\'s way, a piece at a time, each piece once; a new message asks only about what is new', () {
      fakeAsync((async) {
        var marks = topicMarks(_now);
        ChatTopics.instance.ask('group', marks);
        expect(asked, isEmpty, reason: 'nothing at once');
        async.elapse(const Duration(seconds: 2));
        final pieces = ChatTopics.chunksOf(marks).where((c) => c.size >= ChatTopics.fewest).length;
        expect(asked, hasLength(pieces));
        expect(ChatTopics.instance.topicsFor('group', marks).map((t) => t.label), ['New game', "Maya's dog", 'Being broke', 'New game']);
        // Drawn again, nothing more is asked.
        ChatTopics.instance.ask('group', marks);
        async.elapse(const Duration(seconds: 2));
        expect(asked, hasLength(pieces));
        // A new message: at most the newest piece is asked about again.
        asked.clear();
        marks = [RailMark(at: _now + 60 * 1000, who: 'maya', mine: false, name: 'Maya Chen', text: 'the game boss is down'), ...marks];
        ChatTopics.instance.ask('group', marks);
        async.elapse(const Duration(seconds: 2));
        expect(asked.length, lessThanOrEqualTo(1));
        expect(ChatTopics.instance.topicsFor('group', marks), hasLength(4));
      });
    });

    test('with no model, nothing is asked and there are no topics', () {
      fakeAsync((async) {
        ChatTopics.debugOn = () => false;
        final marks = topicMarks(_now);
        ChatTopics.instance.ask('group', marks);
        async.elapse(const Duration(seconds: 2));
        expect(asked, isEmpty);
        expect(ChatTopics.instance.topicsFor('group', marks), isEmpty);
      });
    });

    test('a model that can\'t say leaves the map as it was', () {
      fakeAsync((async) {
        LocalAi.debugCalls = (method, args) async {
          asked.add(method);
          return null;
        };
        final marks = topicMarks(_now);
        ChatTopics.instance.ask('group', marks);
        async.elapse(const Duration(seconds: 2));
        expect(asked, isNotEmpty);
        expect(ChatTopics.instance.topicsFor('group', marks), isEmpty);
      });
    });
  });

  test('a summary as the map shows it: its first sentence, no "Summary:", at most a line and a bit', () {
    expect(ChatTopics.brief('Summary: Maya asks what everyone is working on today. Sam says a website.'), 'Maya asks what everyone is working on today.');
    expect(ChatTopics.brief('  "the group plans a game night on friday"  '), 'The group plans a game night on friday');
    final long = ChatTopics.brief('Maya and Sam talk through the new game, the ice boss on level four, the patch that fixed it, and who brings the controllers to game night');
    expect(long!.length, lessThanOrEqualTo(ChatTopics.briefMost));
    expect(long, endsWith('…'));
    expect(ChatTopics.brief('  '), isNull);
    expect(ChatTopics.brief(null), isNull);
  });
}
