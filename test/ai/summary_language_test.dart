// Summaries are written in the language the person chose (lib/ai/summary_language.dart).
// Saved ones are kept apart by language, and one still being written cannot land under the new language.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/ai/summary_language.dart';
import 'package:ghost_messaging/ai/summary_sync.dart';
import 'package:ghost_messaging/ai/tldr_cache.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/topics/chat_map_store.dart';
import 'package:ghost_messaging/l10n/words.dart';
import 'package:ghost_messaging/ai/local_ai.dart';
import 'package:ghost_messaging/sms.dart';

class _Desktop extends Fake implements SmsCalls {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ai = LocalAi.instance;
  late AppState app;
  const lines = 'Marta: Llega mañana a las cinco.';
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const phone = MethodChannel('ghost_messaging/sms');

  setUp(() {
    messenger.setMockMethodCallHandler(phone, (_) async => null);
    app = AppState();
    SummaryLanguage.bind(app);
  });
  tearDown(() {
    LocalAi.debugCalls = null;
    Qwen.debugInference = null;
    ai.debugReset();
    SummaryLanguage.bind(AppState());
  });

  test('all recap kinds and topic names share one target, replies and indices do not', () async {
    final calls = <Map<String, Object?>>[];
    LocalAi.debugCalls = (method, args) async {
      calls.add(args);
      return method == 'replies' ? ['Hola'] : 'They arrive tomorrow.';
    };
    app.set(SummaryLanguage.key, 'en');
    for (final kind in SummaryKind.values) {
      await ai.summarize(lines, kind: kind);
      expect(calls.last['language'], kind == SummaryKind.actions ? null : 'en');
      if (kind == SummaryKind.chatMap || kind == SummaryKind.tldr) {
        expect(calls.last['instructions'], contains('English (en)'));
      }
    }
    await ai.topic(lines);
    expect(calls.last['language'], 'en');
    await ai.replies([(mine: false, who: 'Marta', at: 4, text: 'Hola')]);
    expect(calls.last.containsKey('language'), isFalse);
    app.set(SummaryLanguage.key, 'de');
    await ai.summarize(lines);
    expect(calls.last['language'], 'de');
    app.set(SummaryLanguage.key, SummaryLanguage.appLanguage);
    expect(SummaryLanguage.code, Words.instance.language);
    app.set(SummaryLanguage.key, 'not-a-language');
    expect(SummaryLanguage.code, isEmpty);
  });

  test('language changes separate saved summaries without invalidating actions or chat folds', () {
    String digest() => SummarySync.key(SummaryKind.tldr, lines);
    TldrCache card(bool week) => TldrCache(app, 'one', digest(), week: week);
    final actions = SummarySync.key(SummaryKind.actions, lines);
    ChatMapStore.saveSummary(app, 'chat', lines, 'Original');
    for (final week in [true, false]) {
      card(week).save('Original');
    }
    app.set(SummaryLanguage.key, 'en');
    expect(ChatMapStore.summary(app, 'chat', lines), isNull);
    expect(SummarySync.key(SummaryKind.actions, lines), actions);
    expect(card(true).read(), isNull);
    expect(card(false).read(), isNull);
    app.set(SummaryLanguage.key, SummaryLanguage.original);
    expect(ChatMapStore.summary(app, 'chat', lines), 'Original');
    expect(card(false).read(), 'Original');
  });

  test('an in-flight old language cannot populate the new cache', () async {
    final held = Completer<String>();
    LocalAi.debugCalls = (method, args) async => held.future;
    final stale = ai.summarize(lines, kind: SummaryKind.chatMap);
    app.set(SummaryLanguage.key, 'en');
    held.complete('Old output');
    expect(await stale, isNull);
    LocalAi.debugCalls = (_, args) async => 'English output';
    expect(await ai.summarize(lines, kind: SummaryKind.chatMap), 'English output');
  });

  test('Android uses only installed translation packs for explicit summary targets', () async {
    app.set(SummaryLanguage.key, 'en');
    final seen = <String>[];
    messenger.setMockMethodCallHandler(phone, (call) async {
      seen.add(call.method);
      if (call.method == 'summarize') return 'Llega mañana.';
      if (call.method == 'translate') {
        expect(call.arguments['fetch'], false);
        expect(call.arguments['to'], 'en');
        return {'state': 'done', 'text': 'Arrives tomorrow.'};
      }
      return null;
    });
    expect(await ai.summarize(lines), 'Arrives tomorrow.');
    expect(seen, ['summarize', 'translate']);
  });

  test('Apple channel serves summaries, topics, replies, and review without touching a selected GGUF', () async {
    final previous = Sms.calls;
    Sms.calls = _Desktop();
    Qwen.debugInference = false;
    final q = Qwen.instance..debugReset(state: QwenState.ready);
    addTearDown(() {
      Sms.calls = previous;
      q.debugReset();
    });
    final methods = <String>[];
    messenger.setMockMethodCallHandler(const MethodChannel('ghost/local_ai'), (call) async {
      methods.add(call.method);
      return call.method == 'replies' ? ['Hola'] : 'Available';
    });
    await ai.summarize(lines);
    await ai.topic(lines);
    await ai.replies([(mine: false, who: 'Marta', at: 4, text: 'Hola')]);
    if (LocalAi.appleDevice) await ai.review('Review', lines);
    expect(methods, ['summarize', 'topic', 'replies', if (LocalAi.appleDevice) 'review']);
  });
}
