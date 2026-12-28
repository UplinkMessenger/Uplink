import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/ai/summary_sync.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/topics/topics.dart';
import 'package:ghost_messaging/ai/local_ai.dart';
import 'package:ghost_messaging/sms.dart' show Message;
import 'package:ghost_messaging/ui/chat/chat_rail.dart';

import '../ai/summary_storage.dart';
import '../support/list_harness.dart';
import '../support/topic_chat.dart';

// Asked 2026-12-13: the chat map understands topics. The device's own model finds where a conversation moves from one
// thing to another (a new game, someone's dog, being broke, the game again), and the map shows each stretch with a
// short name, a return to an earlier topic linked to it. lib/topics/chat_topics.dart.

final _now = DateTime(2026, 12, 13, 20).millisecondsSinceEpoch;

class _CountedMark extends RailMark {
  _CountedMark(RailMark m, this.read) : super(at: m.at, who: m.who, mine: m.mine, name: m.name, text: m.text);
  final void Function() read;

  @override
  String get excerpt {
    read();
    return super.excerpt;
  }
}

/// Names every piece of [marks] as the test's model would, at once.
String? Function(TopicChunk) _named(List<RailMark> marks) {
  final names = {for (final c in ChatTopics.chunksOf(marks)) c.key: nameTopic(c.lines)};
  return (c) => names[c.key];
}

void main() {
  group('pieces', () {
    test('every message said in one section, what happened in none', () {
      final marks = [
        ...topicMarks(_now),
        RailMark(at: _now - 100 * 60 * 1000, who: '', mine: false, text: 'Lee joined', quiet: true),
      ];
      final chunks = ChatTopics.chunksOf(marks);
      expect(chunks.expand((c) => c.said).toList(), [for (var i = topicTalk.length - 1; i >= 0; i--) i], reason: 'oldest first, the quiet one left out');
      for (final c in chunks) {
        expect(c.size, inInclusiveRange(ChatTopics.fewest, ChatTopics.most));
      }
      expect(chunks.first.lines.split('\n').first, 'Maya Chen: did anyone try the new game Starfall yet');
    });

    test('cut the same way when new messages come below or older ones are read in above: a named piece keeps its name', () {
      final all = topicMarks(_now);
      final closed = {for (final c in ChatTopics.chunksOf(all)) c.key};
      // Older ones read in: the newest 30 at first.
      final fewer = ChatTopics.chunksOf(all.sublist(0, 30));
      final kept = {for (final c in fewer.skip(1)) c.key};
      expect(closed.containsAll(kept), isTrue, reason: 'every whole piece of the shorter chat is a piece of the longer');
      // New ones come: the oldest 30, then all.
      final before = ChatTopics.chunksOf(all.sublist(all.length - 30));
      expect(closed.containsAll({for (final c in before.take(before.length - 1)) c.key}), isTrue);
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

  test('a different question opens a section and keeps its answer', () {
    const lines = ['Free on Friday?', 'After 7', 'That works', 'See you then', 'Can you send the invoice?', 'Sent it'];
    final marks = [
      for (var i = lines.length - 1; i >= 0; i--)
        RailMark(at: _now + i * 1000, who: i.isEven ? 'Lee' : 'Sam', mine: false, text: lines[i]),
    ];
    final sections = ChatTopics.sectionsOf(marks);
    expect(sections.map((s) => s.count), [4, 2]);
    expect(sections.last.reply(marks)?.text, 'Sent it');
  });

  test('a short delay after a question keeps the answer in the fold', () {
    final lines = ['Are we meeting?', 'Yes', 'I can bring snacks', 'What time? 👋', '5:30'];
    final marks = [
      for (var i = lines.length - 1; i >= 0; i--)
        RailMark(at: _now + (i == 4 ? 10 : i) * 60000, who: i.isEven ? 'Lee' : 'Sam', mine: false, text: lines[i]),
    ];
    expect(ChatTopics.sectionsOf(marks).single.count, 5);
    expect(ChatTopics.sectionsOf(marks).single.excerpts(marks).last?.text, '5:30');
  });

  test('the fallback skips blocked messages, small talk and events but keeps the correction', () {
    final marks = [
      for (final (i, text) in ['Thanks!', 'ok', 'Actually 5:30 at the cafe', 'The library?', 'hey', 'hidden', 'joined'].indexed)
        RailMark(at: _now - i * 1000, who: 'sam', mine: false, text: text, quiet: i == 6, summarize: i != 5),
    ];
    final quotes = ChatTopics.sectionsOf(marks).single.excerpts(marks);
    expect(quotes.first?.text, 'The library?');
    expect(quotes.last?.text, 'Actually 5:30 at the cafe');
    expect(ChatTopics.chunksOf(marks).single.lines, isNot(contains('hidden')));
  });

  test('the map keeps one-line attachment labels as speech and leaves notices quiet', () {
    RailMark mark(String body, {String? notice}) => ChatMapData.text(Message(
      id: 1, kind: 'sms', address: 'sam', body: body, notice: notice,
      date: DateTime.fromMillisecondsSinceEpoch(_now), outgoing: true, state: 'sent',
    ), 'Sam');
    const label = '📎 photo.jpg (1 MB)';
    expect(mark(label).text, label);
    expect(mark('first\nsecond').text, 'first\nsecond');
    expect(mark(label, notice: 'device').quiet, isTrue);
    expect(mark(label, notice: 'device').text, isEmpty);
    expect(mark(label, notice: 'other').quiet, isFalse);
  });

  test('long responses keep both ends and file cards never count as speech', () {
    final file = ChatMapData.text(Message(
      id: 1, kind: 'sms', address: 'sam', body: '📎 photo.jpg (1 MB)\nGhost file: {}',
      date: DateTime.fromMillisecondsSinceEpoch(_now), outgoing: true, state: 'sent',
    ), 'Sam');
    expect(file.excerpt, '📎 photo.jpg (1 MB)');
    TopicChunk chunk(String time) => ChatTopics.chunksOf([
      file,
      RailMark(at: _now - 1000, who: 'sam', mine: false, name: 'Sam', text: 'The train ${'🚄 goes ' * 300}Actually, it leaves at $time.'),
      RailMark(at: _now - 2000, who: 'me', mine: true, text: 'Which train?'),
    ]).single;
    final c = chunk('5:30');
    expect(c.size, 2);
    expect(c.worthSummarizing, isTrue);
    expect(c.lines, startsWith('You: Which train?\nSam: The train'));
    expect(c.lines, endsWith('Actually, it leaves at 5:30.'));
    expect(c.lines, isNot(contains('photo.jpg')));
    expect(c.lines.characters.length, lessThan(1000));
    expect(c.key, isNot(chunk('6:30').key));
  });

  test('a recap with an invented time, wrong asker or model preamble falls back to quotes', () {
    const transcript = 'You: Meet at 5?\nSam: Give me 30 minutes\nSam: Is the library open?\nYou: 👀';
    expect(ChatTopics.recap('Sam asks if the library is open.', transcript), 'Sam asks if the library is open.');
    expect(ChatTopics.recap('You asked if the library was open.', transcript), isNull);
    expect(ChatTopics.recap('Meet at the library at 5:30.', transcript), isNull);
    expect(ChatTopics.recap('Sam: Meet at the library.', transcript), isNull);
    expect(ChatTopics.recap('There are 15 guests.', 'Lee15: Guests are here!'), isNull);
    expect(ChatTopics.recap('As an AI I cannot help.', transcript), isNull);
    expect(ChatTopics.recap('👍', transcript), isNull);
    expect(ChatTopics.recap('Sam wants another 30 minutes.', transcript), isNotNull);
  });

  test('the first answer survives closing reactions until there is a correction', () {
    ({RailMark? first, RailMark? last}) quotes(List<String> lines) {
      final marks = [
        for (final (i, text) in lines.indexed)
          RailMark(at: _now + i * 1000, who: i.isEven ? 'Luz' : 'Sol', mine: false, text: text),
      ].reversed.toList();
      return ChatTopics.sectionsOf(marks).single.excerpts(marks);
    }
    const dinner = ['¿Cenamos a las siete?', 'A las ocho mejor.', 'Vale, en la terraza.', '¡Perfecto!'];
    expect(quotes(dinner).last?.text, 'A las ocho mejor.');
    expect(quotes([...dinner, 'A las 8:30']).last?.text, 'A las 8:30');
  });

  test('do not infer a day or change the time of day from an ambiguous plan', () {
    const plan = 'Lee: Meet at 5:30?\nSam: The cafe works';
    expect(ChatTopics.recap('Meet today at 5:30.', plan), isNull);
    expect(ChatTopics.recap('Meet at 5:30 PM.', plan), isNull);
    expect(ChatTopics.recap('Meet at 5:30.', plan), isNotNull);
    const confirmed = 'Lee: Monday at 5:30pm?\nSam: Yes';
    expect(ChatTopics.recap('Meet Monday at 5:30 p.m.', confirmed), isNotNull);
    expect(ChatTopics.recap('Meet Monday at 5:30 am.', confirmed), isNull);
  });

  test('keep the final condition on a decision, including in the fallback', () {
    const lines = ['Ready for version 3?', 'Yes, the certificate is renewed.', 'Don’t deploy until QA signs off.', 'ok'];
    final marks = [
      for (final (i, text) in lines.indexed)
        RailMark(at: _now + i * 1000, who: i.isEven ? 'Raj' : 'Sam', mine: false, text: text),
    ].reversed.toList();
    final chunk = ChatTopics.chunksOf(marks).single;
    expect(ChatTopics.recap('The certificate is renewed for version 3.', chunk.lines), isNull);
    expect(ChatTopics.recap('Deployment requires QA sign-off.', chunk.lines), isNotNull);
    expect(chunk.section.excerpts(marks).last?.text, lines[2]);
  });

  test('the words that say something: none of the commonest, a plural or a possessive as the word itself', () {
    expect(ChatTopics.wordsOf('New game'), {'game'});
    expect(ChatTopics.wordsOf("Maya's dogs"), {'maya', 'dog'});
    expect(ChatTopics.wordsOf('Being broke'), {'being', 'broke'});
  });

  group('stretches', () {
    test('a game, a dog, being broke, the game again: four stretches, where each began, the game twice as one topic', () {
      final marks = topicMarks(_now);
      final topics = ChatTopics.topicsOf(marks, ChatTopics.chunksOf(marks), _named(marks));
      expect(topics.map((t) => t.label), ['New game', "Maya's dog", 'Being broke', 'New game']);
      expect(topics.map((t) => t.group), [0, 1, 2, 0], reason: 'the return to the game is the game, by its colour');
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
        final said = nameTopic(c.lines);
        names[c.key] = said == 'New game' ? gameNames[games++ % gameNames.length] : said;
      }
      expect(games, 2, reason: 'each return to the game is a separate section');
      final topics = ChatTopics.topicsOf(marks, chunks, (c) => names[c.key]);
      expect(topics.map((t) => t.group), [0, 1, 2, 0]);
      expect(topics.first.label, 'Starfall');
      expect(gameNames, contains(topics.last.label), reason: 'each stretch is named by its own first piece, in its topic\'s colour');
      expect([for (final t in topics) marks.length - 1 - t.oldest], topicStarts);
    });

    test('pieces that only share a word or two are not linked', () {
      final marks = topicMarks(_now);
      final chunks = ChatTopics.chunksOf(marks);
      final names = {for (final c in chunks) c.key: nameTopic(c.lines)};
      final groups = ChatTopics.topicsOf(marks, chunks, (c) => names[c.key]).map((t) => t.group).toSet();
      expect(groups, hasLength(3), reason: 'the game, the dog and being broke stay three topics');
    });

    test('a single summary can be shown as soon as it is ready', () {
      final marks = topicMarks(_now);
      final chunks = ChatTopics.chunksOf(marks);
      final all = _named(marks);
      // Only the oldest section is ready.
      expect(ChatTopics.topicsOf(marks, chunks, (c) => identical(c, chunks.first) ? all(c) : null).single.label, 'New game');
      // None: nothing.
      expect(ChatTopics.topicsOf(marks, chunks, (_) => null), isEmpty);
    });

    test('finds the subject changes before any summaries arrive', () {
      final marks = topicMarks(_now);
      final sections = ChatTopics.sectionsOf(marks);
      expect([for (final s in sections) marks.length - 1 - s.oldest], topicStarts);
      expect(sections.map((s) => s.count), [12, 10, 10, 8]);
      expect(sections[1].reply(marks)?.text, 'oh no is the dog ok');
    });

    test('an unanswered prompt and each complete assistant exchange have a section', () {
      final marks = [
        for (var i = 0; i < 7; i++)
          RailMark(at: _now - i * 1000, who: i.isEven ? 'me' : 'claude', mine: i.isEven, text: 'message $i'),
      ];
      final sections = ChatTopics.sectionsOf(marks, turns: true);
      expect(sections.map((s) => s.count), [2, 2, 2, 1]);
      expect(sections.first.reply(marks)?.text, 'message 5');
      expect(sections.last.reply(marks), isNull);
    });

    test('pauses, midnight and bookmarks stay boundaries even for the same subject', () {
      final start = DateTime(2026, 12, 12, 23, 58);
      final marks = [
        for (final i in [26, 25, 24, 23, 3, 2, 1, 0])
          RailMark(id: '$i', at: start.add(Duration(minutes: i)).millisecondsSinceEpoch, who: 'sam', mine: false, text: 'Trip to the beach $i'),
      ];
      final sections = ChatTopics.sectionsOf(marks, bookmarks: {'25'});
      expect(sections.map((s) => marks[s.oldest].id), ['0', '2', '23', '25']);
      final topics = ChatTopics.topicsOf(marks, ChatTopics.chunksOf(marks, sections: sections), (_) => 'Beach');
      expect(topics.map((t) => t.group), [0, 0, 0, 0]);
    });

    test('a long uninterrupted chat has navigable sections throughout, with bounded model work', () {
      final marks = [for (var i = 0; i < 2000; i++) RailMark(at: _now - i * 1000, who: 'me', mine: true, text: 'line $i')];
      final sections = ChatTopics.sectionsOf(marks);
      expect(sections.first.oldest, marks.length - 1);
      expect(sections.last.newest, 0);
      expect(sections.every((s) => s.count <= ChatTopics.most), isTrue);
      expect(sections.fold<int>(0, (n, s) => n + s.count), marks.length);
      expect(ChatTopics.chunksOf(marks).expand((c) => c.said).length, lessThanOrEqualTo(ChatTopics.reach));
    });
  });

  group('asking the device\'s model', () {
    late List<String> asked;
    late List<Object?> kinds;
    setUp(() {
      asked = [];
      kinds = [];
      ChatTopics.instance.debugReset();
      LocalAi.instance.debugReset();
      ChatTopics.debugOn = () => true;
      LocalAi.debugCalls = (method, args) async {
        if (method != 'summarize') return null;
        kinds.add(args['kind']);
        asked.add(args['text'] as String);
        return nameTopic(args['text'] as String);
      };
    });
    tearDown(() {
      ChatTopics.debugOn = null;
      LocalAi.debugCalls = null;
      ChatTopics.instance.debugReset();
    });

    testWidgets('off the chat\'s way, a piece at a time, each piece once; a new message asks only about what is new', (tester) async {
      var marks = topicMarks(_now);
      ChatTopics.instance.ask('group', marks);
      expect(asked, isEmpty, reason: 'nothing at once');
      await tester.pump(const Duration(seconds: 2));
      final pieces = ChatTopics.chunksOf(marks).where((c) => c.size >= ChatTopics.fewest).length;
      expect(asked, hasLength(pieces));
      expect(asked.map((x) => x.length).toList(), [300, 455, 431, 577]);
      expect(kinds, everyElement('chatMap'));
      expect(asked.first, startsWith('You: ok back to the game'));
      expect(asked.first, isNot(contains('rent')));
      expect(ChatTopics.instance.topicsFor('group', marks).map((t) => t.label), ['New game', "Maya's dog", 'Being broke', 'New game']);
      // Drawn again, nothing more is asked.
      ChatTopics.instance.ask('group', marks);
      await tester.pump(const Duration(seconds: 2));
      expect(asked, hasLength(pieces));
      // A new message: at most the newest piece is asked about again.
      asked.clear();
      marks = [RailMark(at: _now + 60 * 1000, who: 'maya', mine: false, name: 'Maya Chen', text: 'the game boss is down'), ...marks];
      ChatTopics.instance.ask('group', marks);
      await tester.pump(const Duration(seconds: 2));
      expect(asked.length, lessThanOrEqualTo(1));
      expect(ChatTopics.instance.topicsFor('group', marks), hasLength(4));
    });

    testWidgets('temporary map failures cool down and retry only missing sections on demand', (tester) async {
      final marks = topicMarks(_now);
      final model = ChatTopics.instance;
      final provider = LocalAi.debugCalls!;
      var calls = 0;
      LocalAi.debugCalls = (method, args) async {
        calls++;
        if (calls == 1) return null;
        return provider(method, args);
      };
      model.ask('map', marks);
      await tester.pump(const Duration(seconds: 2));
      final first = calls;
      expect(first, greaterThan(1));
      model.ask('map', marks);
      await tester.pump(const Duration(minutes: 2));
      expect(calls, first, reason: 'no background timer or immediate retry');
      model.ask('map', marks);
      await tester.pump(const Duration(seconds: 2));
      expect(calls, first + 1);
      expect(model.topicsFor('map', marks), hasLength(4));
    });

    testWidgets('successive answers use the groups already on the map without rereading excerpts', (tester) async {
      final model = ChatTopics.instance;
      var reads = 0;
      final marks = [for (final m in topicMarks(_now)) _CountedMark(m, () => reads++)];
      final chunks = ChatTopics.chunksOf(marks);
      final updates = <List<int>>[];
      void regroup() => updates.add(model.topicsFor('group', marks, chunks: chunks).map((t) => t.group).toList());
      model.addListener(regroup);
      addTearDown(() => model.removeListener(regroup));
      model.ask('group', marks, chunks: chunks);
      reads = 0;
      await tester.pump(const Duration(seconds: 2));
      expect(updates, [[0], [2, 0], [1, 2, 0], [0, 1, 2, 0]]);
      expect(reads, 0);
      expect(model.topicsFor('group', marks, chunks: chunks).map((t) => t.group), [0, 1, 2, 0]);
      expect(reads, 0);
    });

    testWidgets('a reader takes priority and background summaries cover only whole recent sections', (tester) async {
      final topics = ChatTopics.instance;
      final marks = topicMarks(_now);
      final chunks = ChatTopics.chunksOf(marks);
      final open = marks.sublist(18, 28);
      topics.prepare('unopened', marks, allowed: () => true);
      topics.ask('open', open);
      topics.prepare('unopened', marks, allowed: () => true);
      await tester.pump(const Duration(seconds: 2));
      expect(asked, [chunks[1].lines, chunks.last.lines, chunks[2].lines]);
      expect(topics.topicsFor('unopened', marks).map((t) => t.label), ['Being broke', 'New game']);
      topics.ask('unopened', marks);
      await tester.pump(const Duration(seconds: 2));
      expect(asked, hasLength(4));
      expect(asked.last, chunks.first.lines);
      expect(topics.topicsFor('unopened', marks), hasLength(4));
    });

    testWidgets('restart uses persisted summaries before background or foreground requests, invalidating only edited input', (tester) async {
      final phone = ListPhone([])..install();
      final marks = topicMarks(_now);
      final topics = ChatTopics.instance;
      const chat = 'inbox:discord:general';
      Future<AppState> restart() async {
        topics.debugReset();
        LocalAi.instance.debugReset();
        asked.clear();
        final app = AppState();
        await app.load();
        return app;
      }
      topics.prepare(chat, marks, app: AppState(), allowed: () => true);
      await tester.pump(const Duration(seconds: 2));
      expect(asked, hasLength(2));
      expect(phone.prefs.values.join(), isNot(contains('money stress is the worst')));
      final again = await restart();
      topics.prepare(chat, marks, app: again, allowed: () => true);
      expect(topics.topicsFor(chat, marks), hasLength(2));
      await tester.pump(const Duration(seconds: 2));
      expect(asked, isEmpty);
      topics.ask(chat, marks, app: again);
      await tester.pump(const Duration(seconds: 2));
      expect(asked, hasLength(2), reason: 'only the older sections are missing');
      final reopened = await restart();
      topics.ask(chat, marks, app: reopened);
      expect(topics.topicsFor(chat, marks), hasLength(4));
      await tester.pump(const Duration(seconds: 2));
      expect(asked, isEmpty);
      final m = marks[24];
      marks[24] = RailMark(id: m.id, at: m.at, mine: m.mine, who: m.who, name: m.name, text: 'the dog is back from the vet');
      topics.ask(chat, marks, app: await restart());
      expect(topics.topicsFor(chat, marks), hasLength(3));
      await tester.pump(const Duration(seconds: 2));
      expect(asked.single, contains('the dog is back from the vet'));
    });

    testWidgets('persisted answers are scoped to the chat and model and ignore damaged data', (tester) async {
      ListPhone([]).install();
      addTearDown(Qwen.instance.debugReset);
      final app = AppState();
      ChatMapStore.saveSummary(app, 'first', 'words', 'Saved');
      expect(ChatMapStore.summary(app, 'first', 'words'), 'Saved');
      expect(ChatMapStore.summary(app, 'second', 'words'), isNull);
      Qwen.instance.debugReset(state: QwenState.ready, model: QwenModel.qwen35Two);
      expect(ChatMapStore.summary(app, 'first', 'words'), isNull);
      Qwen.instance.debugReset();
      app.keep(app.withPrefix('map_summaries_').keys.single, '{bad');
      expect(ChatMapStore.summary(app, 'first', 'words'), isNull);
      expect(ChatMapStore.folds('[["ok","end"],[3,null],[""],null]'), {'ok': ['ok', 'end']});
      expect(ChatMapStore.folds('{bad'), isEmpty);
    });

    testWidgets('an open account keeps its map in the database and rejects writes from a stale app', (tester) async {
      ListPhone([]).install();
      final app = AppState(), stale = AppState();
      final storage = (await tester.runAsync(summaryStorage))!;
      final sync = SummarySync(desktop: true, account: () => 'mine', send: (_) async => false, host: storage);
      final prior = SummarySync.debugInstance;
      SummarySync.debugInstance = sync;
      addTearDown(() {
        SummarySync.debugInstance = prior;
        sync.dispose();
      });
      ChatMapStore.saveSummary(app, 'first', 'words', 'Old preference');
      final bucket = app.withPrefix('map_summaries_').entries.single;
      sync.start(app);
      await sync.settled;
      expect(app.choice(bucket.key, 'missing'), isEmpty);
      app.keep(bucket.key, bucket.value);
      expect(ChatMapStore.summary(app, 'first', 'words'), isNull);
      ChatMapStore.saveSummary(app, 'first', 'words', 'In the account');
      await sync.settled;
      expect(app.choice(bucket.key, ''), bucket.value);
      expect(ChatMapStore.summary(app, 'second', 'words'), 'In the account');
      expect(ChatMapStore.summary(stale, 'first', 'words'), isNull);
      ChatMapStore.saveSummary(stale, 'first', 'words', 'Stale');
      await sync.settled;
      expect(ChatMapStore.summary(app, 'first', 'words'), 'In the account');
      expect(stale.withPrefix('map_summaries_'), isEmpty);
    });

    testWidgets('switching models invalidates unchanged map sections', (tester) async {
      final marks = topicMarks(_now);
      final topics = ChatTopics.instance;
      addTearDown(Qwen.instance.debugReset);
      topics.ask('group', marks);
      await tester.pump(const Duration(seconds: 2));
      expect(topics.topicsFor('group', marks), hasLength(4));
      Qwen.instance.debugReset(state: QwenState.ready, model: QwenModel.qwen35Two);
      expect(topics.topicsFor('group', marks), isEmpty);
      expect(topics.versionOf('group'), 0);
      LocalAi.debugCalls = (method, args) async => 'A new summary.';
      topics.ask('group', marks);
      await tester.pump(const Duration(seconds: 2));
      expect(topics.topicsFor('group', marks).map((t) => t.label), List.filled(4, 'A new summary.'));
    });

    testWidgets('with no model, nothing is asked and there are no topics', (tester) async {
      ChatTopics.debugOn = () => false;
      final marks = topicMarks(_now);
      ChatTopics.instance.ask('group', marks);
      await tester.pump(const Duration(seconds: 2));
      expect(asked, isEmpty);
      expect(ChatTopics.instance.topicsFor('group', marks), isEmpty);
    });

    testWidgets('a model that can\'t say leaves the map as it was', (tester) async {
      LocalAi.debugCalls = (method, args) async {
        asked.add(method);
        return null;
      };
      final marks = topicMarks(_now);
      ChatTopics.instance.ask('group', marks);
      await tester.pump(const Duration(seconds: 2));
      expect(asked, isNotEmpty);
      expect(ChatTopics.instance.topicsFor('group', marks), isEmpty);
    });
  });

  test('a short summary keeps the outcome, trims a prefix and fits the card', () {
    expect(ChatTopics.brief('Summary: Maya asks what everyone is working on today. Sam says a website.'), 'Maya asks what everyone is working on today. Sam says a website.');
    expect(ChatTopics.brief('  "the group plans a game night on friday"  '), 'The group plans a game night on friday');
    final long = ChatTopics.brief('Maya and Sam talk through the new game, the ice boss on level four, the patch that fixed it, and who brings the controllers to game night. ' * 3);
    expect(long!.length, lessThanOrEqualTo(ChatTopics.briefMost));
    expect(long, endsWith('…'));
    expect(ChatTopics.brief('  '), isNull);
    expect(ChatTopics.brief(null), isNull);
  });
}
