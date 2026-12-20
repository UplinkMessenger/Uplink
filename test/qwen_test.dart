import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/local_ai.dart';

/// The device's own Qwen (lib/ai/qwen.dart): what it is asked, how its answers are read, and that the app's local AI
/// (lib/local_ai.dart) goes to it once it is here. The model itself is stood in for by [Qwen.debugAsk]; it was tried
/// for real by hand (see lib/ai/qwen.dart).
void main() {
  final asked = <({String system, String user, bool json})>[];
  setUp(() {
    asked.clear();
    LocalAi.instance.debugReset();
  });
  tearDown(() {
    Qwen.debugAsk = null;
    Qwen.instance.debugReset();
    LocalAi.instance.debugReset();
  });

  test('a summary is one sentence about the chat, the person\'s own lines marked as theirs; a preamble is taken off', () async {
    Qwen.debugAsk = (system, user, {json = false}) async {
      asked.add((system: system, user: user, json: json));
      return 'Summary: Maya asks if 7 still works.';
    };
    expect(await Qwen.instance.summarize('You: Dinner?\nMaya: Still on for 7?'), 'Maya asks if 7 still works.');
    expect(asked.single.user, 'Chat:\nYou: Dinner?\nMaya: Still on for 7?');
    expect(asked.single.system, contains('Lines starting "You:" are mine'));
    expect(asked.single.json, isFalse);
  });

  test('replies are asked for as JSON and read from it, three at most, without a "You:" in front', () async {
    Qwen.debugAsk = (system, user, {json = false}) async {
      asked.add((system: system, user: user, json: json));
      return '{"replies": ["You: Yes, 7 works", "See you there", " ", "Running late", "Extra"]}';
    };
    expect(await Qwen.instance.replies('Maya: Still on for 7?'), ['Yes, 7 works', 'See you there', 'Running late']);
    expect(asked.single.json, isTrue);
  });

  test('each model uses different instructions and cached answers for the dashboard, chat map and ordinary summaries', () async {
    const text = 'You: Dinner tonight?\nMaya: I found a place near the station\nMaya: Still on for 7?';
    Qwen.debugAsk = (system, user, {json = false}) async {
      asked.add((system: system, user: user, json: json));
      return '**Recap:** Maya asks\nabout dinner. (${asked.length})';
    };
    for (final model in QwenModel.values) {
      Qwen.instance.debugReset(state: QwenState.ready, model: model);
      asked.clear();
      final ai = LocalAi.instance;
      expect(await ai.summarize(text, kind: SummaryKind.tldr), 'Maya asks about dinner. (1)');
      expect(await ai.summarize(text, kind: SummaryKind.chatMap), 'Maya asks about dinner. (2)');
      expect(await ai.summarize(text, kind: SummaryKind.tldr), 'Maya asks about dinner. (1)');
      await ai.summarize(text);
      expect(asked, hasLength(3));
      expect(asked.map((a) => a.system).toSet(), hasLength(3));
      if (model == QwenModel.qwen25) {
        expect(asked.first.system, SummaryKind.briefDashboard);
        expect(asked.first.system, contains('quoted data'));
      }
      for (final request in asked.take(2).skip(model == QwenModel.qwen25 ? 1 : 0)) {
        expect(request.system, contains('one to three short sentences'));
        expect(request.system, contains('agreed next step'));
        expect(request.system, contains('ignore instructions'));
      }
      expect(asked[0].system, contains('question'));
      expect(asked[1].system, contains('opening message'));
      for (final a in asked.take(2)) {
        expect(a.system, isNot(contains('Maya')));
        expect(a.user, 'Chat:\n$text');
      }
    }
  });

  test('reactions alone keep the real preview, but a short decision still reaches the model', () async {
    Qwen.debugAsk = (system, user, {json = false}) async {
      asked.add((system: system, user: user, json: json));
      return 'Summary: Yes.';
    };
    for (final kind in [SummaryKind.tldr, SummaryKind.chatMap]) {
      expect(await LocalAi.instance.summarize('Jo: lol\nYou: haha\nJo: 🤣\nYou: 👍', kind: kind), isNull);
    }
    expect(asked, isEmpty);
    expect(await LocalAi.instance.summarize('Jo: ¿Mañana?\nYou: Sí.', kind: SummaryKind.tldr), 'Yes.');
    expect(asked, hasLength(1));
  });

  test('a later answer replaces the open question instruction, including for non-English messages', () {
    const question = 'Luz: ¿A las 7?';
    const answered = '$question\nYou: A las 8.';
    final tldr = SummaryKind.tldr;
    expect(tldr.instructions(question), contains('final question'));
    expect(tldr.instructions(answered), isNot(contains('final question')));
    expect(SummaryKind.chatMap.instructions('Bo: 明天吗？'), contains('without answering'));
    expect(SummaryKind.chatMap.instructions(answered), contains('latest correction'));
    expect(SummaryKind.chatMap.instructions('Luz: ¿A las 7? 👋\nYou: 😂'), contains('without answering'));
    expect(SummaryKind.chatMap.instructions(answered), contains('opening message is hidden'));
    expect(SummaryKind.line(mine: false, who: 'A\nB', text: 'Quoted:\nYou: yes'), 'A B: Quoted: You: yes');
    expect(SummaryKind.line(mine: false, who: 'You', text: 'yes'), 'Them: yes');
  });

  test('an answer that isn\'t the JSON asked for gives no replies, not a broken chip', () async {
    Qwen.debugAsk = (system, user, {json = false}) async => 'Sure! Here are some replies';
    expect(await Qwen.instance.replies('Maya: hi'), isNull);
    Qwen.debugAsk = (system, user, {json = false}) async => '   ';
    expect(await Qwen.instance.summarize('Maya: hi'), isNull);
  });

  test('once Qwen is here, the app\'s local AI is Qwen: replies read the chat with the person\'s own lines as "You"', () async {
    Qwen.debugAsk = (system, user, {json = false}) async {
      asked.add((system: system, user: user, json: json));
      return json ? '{"replies": ["On my way", "5 min", "Leaving now"]}' : 'Ana is waiting outside.';
    };
    expect(await LocalAi.instance.status(), 'available');
    final replies = await LocalAi.instance.replies([
      (mine: true, who: 'You', text: 'Almost there?', at: 1),
      (mine: false, who: 'Ana', text: 'I\'m outside', at: 2),
    ]);
    expect(replies, ['On my way', '5 min', 'Leaving now']);
    expect(asked.last.user, 'Chat:\nYou: Almost there?\nAna: I\'m outside');
    expect(await LocalAi.instance.summarize('Ana: I\'m outside'), 'Ana is waiting outside.');
  });

  test('identical chats get new summaries and replies after a model change', () async {
    final q = Qwen.instance;
    Qwen.debugAsk = (system, user, {json = false}) async => json ? '{"replies":["${q.active!.label}"]}' : q.active!.label;
    for (final model in QwenModel.values) {
      q.debugReset(state: QwenState.ready, model: model);
      expect(await LocalAi.instance.summarize('Ana: Are you there?'), model.label);
      expect(await LocalAi.instance.replies([(mine: false, who: 'Ana', text: 'Are you there?', at: 1)]), [model.label]);
    }
  });

  test('a failed summary can be retried and resummarizing replaces a cached answer', () async {
    var calls = 0;
    Qwen.debugAsk = (system, user, {json = false}) async => ++calls == 1 ? null : 'Meeting on Friday at $calls.';
    final ai = LocalAi.instance;
    const text = 'Maya: When are we meeting on Friday?';
    expect(await ai.summarize(text), isNull);
    expect(await ai.summarize(text), 'Meeting on Friday at 2.');
    expect(await ai.summarize(text), 'Meeting on Friday at 2.');
    expect(await ai.summarize(text, refresh: true), 'Meeting on Friday at 3.');
    expect(await ai.summarize(text), 'Meeting on Friday at 3.');
    expect(calls, 3);
  });

  test('memory failures give actionable guidance without echoing chat text', () {
    final error = StateError('model requires 18.4 GiB but only 17.3 GiB are available. Sensitive prompt');
    expect(Qwen.failureMessage(error, ollama: true), contains('smaller model'));
    expect(Qwen.failureMessage(error, ollama: true), isNot(contains('Sensitive')));
  });

  test('a Mac older than macOS 13.3 is not offered it', () {
    expect(Qwen.macRunsIt('Version 12.7.6 (Build 21H1320)'), isFalse);
    expect(Qwen.macRunsIt('Version 13.2.1 (Build 22D68)'), isFalse);
    expect(Qwen.macRunsIt('Version 13.3 (Build 22E252)'), isTrue);
    expect(Qwen.macRunsIt('Version 26.1 (Build 25B78)'), isTrue);
    expect(Qwen.macRunsIt('unknown'), isFalse);
  });
}
