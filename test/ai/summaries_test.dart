import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ai/summary_sync.dart';
import 'package:ghost_messaging/ai/summary_prompt.dart' show SummaryKind;
import 'summary_storage.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ai/summaries.dart';

/// Summaries of unread conversations by the phone's own model (lib/ai/summaries.dart).
Message _m(int id, String body, {bool out = false, String from = '+15551230001'}) =>
    Message.from({'id': id, 'kind': 'sms', 'address': out ? '' : from, 'body': body, 'date': 1000 + id, 'outgoing': out});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const maya = Person(address: '+15551230001', name: 'Maya Chen');

  group('what the model is given', () {
    test('the unread run, oldest first, a line a text with who wrote it', () {
      // Newest first, as the phone gives them: three from Maya since the person last wrote.
      final recent = [_m(5, 'bring the cable'), _m(4, 'and snacks'), _m(3, 'movie at 7?'), _m(2, 'sure!', out: true), _m(1, 'hey')];
      expect(Summaries.conversationFor(recent, const [maya]), 'Maya Chen: movie at 7?\nMaya Chen: and snacks\nMaya Chen: bring the cable');
    });

    test('only the newest 20 are read, however many came in', () {
      final recent = [for (var i = 30; i >= 1; i--) _m(i, 'm$i')];
      final lines = Summaries.conversationFor(recent, const [maya])!.split('\n');
      expect(lines, hasLength(Summaries.most));
      expect(Summaries.most, 20);
      expect(lines.first, 'Maya Chen: m11');
      expect(lines.last, 'Maya Chen: m30');
    });

    test('one short text is left as it is; one long one is summed up', () {
      expect(Summaries.conversationFor([_m(2, 'ok see you'), _m(1, 'hi', out: true)], const [maya]), isNull);
      final long = 'So here is the plan for Saturday. ' * 8;
      expect(Summaries.conversationFor([_m(2, long)], const [maya]), startsWith('Maya Chen: So here is the plan'));
      expect(Summaries.conversationFor([_m(1, 'yes', out: true)], const [maya]), isNull, reason: 'nothing unread from them');
    });

    test('in a group, each line names its writer; someone not known is "Them"', () {
      const sam = Person(address: '+15551230003', name: 'Sam');
      final recent = [_m(3, 'in', from: '+15551230003'), _m(2, 'who is in for pizza?')];
      expect(Summaries.conversationFor(recent, const [maya, sam]), 'Maya Chen: who is in for pizza?\nSam: in');
      expect(Summaries.conversationFor([_m(2, 'b'), _m(1, 'a')], const [Person(address: '+15550000000')]), 'Them: a\nThem: b');
    });
  });

  group('in the app', () {
    late List<String> asked;
    var newer = false;
    setUp(() {
      asked = [];
      newer = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
        asked.add(call.method);
        switch (call.method) {
          case 'summaryStatus':
            return 'available';
          case 'messages':
            return [
              if (newer) {'id': 4, 'kind': 'sms', 'address': '+15551230001', 'body': 'and popcorn', 'date': 4000, 'outgoing': false},
              {'id': 3, 'kind': 'sms', 'address': '+15551230001', 'body': 'bring the cable', 'date': 3000, 'outgoing': false},
              {'id': 2, 'kind': 'sms', 'address': '+15551230001', 'body': 'movie at 7?', 'date': 2000, 'outgoing': false},
            ];
          case 'summarize':
            return 'Maya asks about a movie at 7 and the cable.';
        }
        return null;
      });
    });

    test('chat map summaries default on and respect both switches', () async {
      final app = AppState();
      await Summaries.instance.start(app);
      expect(Summaries.mapChosen(app), isTrue);
      expect(Summaries.instance.topicsChosen, isTrue);
      app.setFlag('chat_map_summaries', false);
      expect(Summaries.instance.topicsChosen, isFalse);
      expect(Summaries.chosen(app), isTrue);
      app.setFlag('chat_map_summaries', true);
      app.setFlag('summaries', false);
      expect(Summaries.instance.topicsChosen, isFalse);
      app.setFlag('summaries', true);
      expect(Summaries.instance.topicsChosen, isTrue);
    });

    const source = 'Maya Chen: movie at 7?\nMaya Chen: bring the cable';
    String? local() => SummarySync.instance.cached(
      SummaryKind.conversation, SummarySync.key(SummaryKind.conversation, source),
    );

    test('switching models invalidates both the live and saved unread summary', () async {
      // Model invalidation should not depend on elapsed wall time under load.
      final app = AppState()..setFlag('pace_summaries', false);
      final q = Qwen.instance;
      final summaries = Summaries.instance;
      final c = Conversation.from({'id': 71, 'date': 3000, 'people': [{'address': '+15551230001', 'name': 'Maya Chen'}], 'snippet': 'bring the cable', 'unread': true});
      Qwen.debugInference = true;
      addTearDown(() => Qwen.debugInference = null);
      Qwen.debugAsk = (_, _, {json = false}) async => 'Answer from ${q.active!.label}';
      addTearDown(() async {
        Qwen.debugAsk = null;
        q.debugReset();
        await pumpEventQueue();
      });
      q.debugReset(state: QwenState.ready);
      await summaries.start(app);
      summaries.want(c);
      await pumpEventQueue();
      expect(summaries.of(c), 'Answer from Qwen2.5 1.5B');
      expect(local(), 'Answer from Qwen2.5 1.5B');
      expect(app.choice('summary_71', ''), isEmpty);
      q.debugReset(state: QwenState.ready, model: QwenModel.qwen35Two);
      expect(summaries.of(c), isNull);
      expect(local(), isNull);
      summaries.want(c);
      await pumpEventQueue();
      expect(summaries.of(c), 'Answer from Qwen3.5 2B');
      expect(local(), 'Answer from Qwen3.5 2B');
    });

    test('an unread conversation is summed up once for its newest text, kept, and made again for a new one', () async {
      final seat = await summaryStorage();
      final sync = SummarySync(desktop: true, account: () => 'local', send: (_) async => false, host: seat);
      SummarySync.debugInstance = sync;
      addTearDown(() {
        sync.dispose();
        SummarySync.debugInstance = null;
      });
      final app = AppState();
      await Summaries.instance.start(app);
      expect(Summaries.instance.status, 'available');
      var appChanges = 0, summaryChanges = 0;
      app.addListener(() => appChanges++);
      void changed() => summaryChanges++;
      Summaries.instance.addListener(changed);
      addTearDown(() => Summaries.instance.removeListener(changed));
      final c = Conversation.from({'id': 7, 'date': 3000, 'people': [{'address': '+15551230001', 'name': 'Maya Chen'}], 'snippet': 'bring the cable', 'unread': true});
      expect(Summaries.instance.of(c), isNull);
      Summaries.instance.want(c);
      await pumpEventQueue();
      expect(Summaries.instance.of(c), 'Maya asks about a movie at 7 and the cable.');
      expect(summaryChanges, 1);
      expect(appChanges, 0);
      expect(asked.where((m) => m == 'summarize'), hasLength(1));
      // Asked again for the same newest text: nothing new is made.
      Summaries.instance.want(c);
      await pumpEventQueue();
      expect(asked.where((m) => m == 'summarize'), hasLength(1));
      expect(app.choice('summary_7', ''), isEmpty);
      sync.stop();
      sync.start(app);
      await sync.settled;
      expect(local(), 'Maya asks about a movie at 7 and the cable.', reason: 'retained when the recap session reopens');
      expect(Summaries.instance.of(c), local());
      // Read: the words come back.
      expect(Summaries.instance.of(Conversation.from({'id': 7, 'date': 3000, 'people': [{'address': '+15551230001', 'name': 'Maya Chen'}], 'snippet': 'x', 'unread': false})), isNull);
      // A newer text: a new summary (the same words again are answered from what the model said, lib/ai/local_ai.dart).
      newer = true;
      final next = Conversation.from({'id': 7, 'date': 4000, 'people': [{'address': '+15551230001', 'name': 'Maya Chen'}], 'snippet': 'x', 'unread': true});
      expect(Summaries.instance.of(next), isNull);
      Summaries.instance.want(next);
      await pumpEventQueue();
      expect(asked.where((m) => m == 'summarize'), hasLength(2));
      // Turned off: none shown.
      app.setFlag('summaries', false);
      expect(Summaries.instance.of(next), isNull);
    });

    // GMFB-173: "it should ignore ignored messages".
    test('one muted or blocked is never summed up, and a sentence made before it was muted is not shown', () async {
      await Summaries.instance.start(AppState());
      Conversation c({bool muted = false, bool blocked = false}) => Conversation.from({'id': 8, 'date': 3000, 'people': [{'address': '+15551230001', 'name': 'Maya Chen'}], 'snippet': 'bring the cable', 'unread': true, 'muted': muted, 'blocked': blocked});
      for (final out in [c(muted: true), c(blocked: true)]) {
        Summaries.instance.want(out);
        await pumpEventQueue();
        expect(asked.where((m) => m == 'messages'), isEmpty, reason: 'not even read');
        expect(Summaries.instance.of(out), isNull);
      }
      Summaries.instance.want(c());
      await pumpEventQueue();
      expect(Summaries.instance.of(c()), isNotNull);
      expect(Summaries.instance.of(c(muted: true)), isNull);
    });
  });
}
