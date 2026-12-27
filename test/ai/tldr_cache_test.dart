// A recap is kept by the digest of the transcript, kind and language.
// Cards sharing the input can reuse it. Older per-card buckets are cleared.
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/ai/summary_language.dart';
import 'package:ghost_messaging/ai/summary_prompt.dart';
import 'package:ghost_messaging/ai/summary_sync.dart';
import 'package:ghost_messaging/ai/tldr_cache.dart';
import 'package:ghost_messaging/app_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const owner = 'account';
  const transcript = 'Maya: Dinner at 5?\nJo: See you there.';
  const inbox = 'summary_inbox_$owner';
  const sms = MethodChannel('ghost_messaging/sms');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late AppState app;
  late SummarySync sync;

  String key(String lines) => SummarySync.key(SummaryKind.tldr, lines);
  TldrCache card(String id, String lines, {bool week = false}) => TldrCache(app, id, key(lines), week: week);

  setUp(() {
    messenger.setMockMethodCallHandler(sms, (_) async => null);
    Qwen.instance.debugReset(state: QwenState.ready, model: QwenModel.qwen25);
    app = AppState()
      ..keep('summaries', 'on')
      ..keep(SummarySync.receiveKey, 'on');
    SummaryLanguage.bind(app);
    sync = SummarySync(desktop: false, account: () => owner, send: (_) async => fail('A phone must not send recaps.'));
    SummarySync.debugInstance = sync;
  });

  tearDown(() {
    sync.dispose();
    SummarySync.debugInstance = null;
    Qwen.instance.debugReset();
    SummaryLanguage.bind(AppState());
    app.dispose();
    messenger.setMockMethodCallHandler(sms, null);
  });

  test('day and week cards share exact inputs while edits, languages, kinds and models stay separate', () async {
    sync.start(app);
    final first = card('alpha', transcript);
    final same = card('beta', transcript, week: true);
    final edited = card('alpha', transcript.replaceFirst('5', '6'));
    expect(first.input, matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(first.input, same.input);
    expect(first.input, isNot(edited.input));
    first.save('Meeting at 5.');
    await SummarySync.instance.settled;
    expect(first.read(), 'Meeting at 5.');
    expect(same.read(), 'Meeting at 5.');
    expect(edited.read(), isNull);
    expect(sync.cached(SummaryKind.chatMap, first.input), isNull);

    edited.save('Meeting at 6.');
    await SummarySync.instance.settled;
    expect(first.read(), 'Meeting at 5.');
    expect(edited.read(), 'Meeting at 6.');
    app.set(SummaryLanguage.key, 'fr');
    await SummarySync.instance.settled;
    expect(card('alpha', transcript).read(), isNull);
    app.set(SummaryLanguage.key, SummaryLanguage.original);
    await SummarySync.instance.settled;
    expect(card('alpha', transcript).read(), 'Meeting at 5.');

    Qwen.instance.debugReset(state: QwenState.ready, model: QwenModel.qwen35Four);
    await SummarySync.instance.settled;
    expect(first.read(), isNull);
    expect(edited.read(), isNull);
    same.save('New model’s answer');
    await SummarySync.instance.settled;
    expect(first.read(), 'New model’s answer');
    expect(app.withPrefix('tldr_summaries_'), isEmpty);
    expect(app.withPrefix('tldr_week_'), isEmpty);
  });

  test('failed, blank, malformed and oversized saves cannot fill or overwrite the cache', () async {
    sync.start(app);
    final entry = card('alpha', transcript);
    final broken = TldrCache(app, 'alpha', 'damaged digest');
    broken.save('Do not keep this');
    void reject() {
      for (final result in [null, '', ' \n ', 'x' * 2049, '🎈' * 1025]) {
        entry.save(result);
      }
    }

    reject();
    await SummarySync.instance.settled;
    expect(broken.read(), isNull);
    expect(entry.read(), isNull);
    final longest = '🎈' * 1024;
    entry.save(longest);
    await SummarySync.instance.settled;
    expect(entry.read(), longest);
    reject();
    await SummarySync.instance.settled;
    expect(entry.read(), longest);
  });

  test('the 2,001st distinct transcript evicts only the oldest of 2,000 answers', () async {
    var now = DateTime.utc(2026, 12, 24);
    await withClock(Clock(() => now), () async {
      sync.start(app);
      final cards = [for (var i = 0; i <= 2000; i++) card('same card', 'Maya: Message $i')];
      cards.first.save('Recap 0');
      await SummarySync.instance.settled;
      now = now.add(const Duration(seconds: 1));
      for (var i = 1; i < 2000; i++) {
        cards[i].save('Recap $i');
        if (i % 100 == 0) await SummarySync.instance.settled;
      }
      await SummarySync.instance.settled;
      expect(cards.first.read(), 'Recap 0');
      expect(cards.last.read(), isNull);
      expect(cards.where((c) => c.read() != null), hasLength(2000));

      now = now.add(const Duration(seconds: 1));
      cards.last.save('Recap 2000');
      await SummarySync.instance.settled;
      expect(cards.first.read(), isNull);
      for (var i = 1; i <= 2000; i++) {
        expect(cards[i].read(), 'Recap $i');
      }
    });
  });

  test('old card buckets are cleared, only the signed-in phone inbox is taken over', () async {
    final digest = key(transcript);
    final obsolete = {
      'summary_42': '3000\told answer',
      'tldr_summaries_0': jsonEncode({digest: 'old card'}),
      'tldr_week_1': '{',
      'map_summaries_7': 'damaged map',
    };
    obsolete.forEach(app.keep);
    app.keep('summary_inbox_other', 'another account');
    app.keep(SummaryLanguage.key, SummaryLanguage.original);
    app.keep(inbox, jsonEncode({
      'rows': [
        ['tldr', digest, 'From the computer', 'qwen35Four', DateTime.now().millisecondsSinceEpoch],
        ['tldr', key('Damaged'), 'truncated'],
      ],
    }));
    sync.start(app);
    await SummarySync.instance.settled;
    for (final bucket in obsolete.keys) {
      expect(app.choice(bucket, ''), isEmpty, reason: bucket);
    }
    expect(app.choice(inbox, ''), isEmpty);
    expect(app.choice('summary_inbox_other', ''), 'another account');
    expect(app.choice(SummaryLanguage.key, ''), SummaryLanguage.original);
    expect(sync.lookup(SummaryKind.tldr, transcript), 'From the computer');
    expect(sync.lookup(SummaryKind.tldr, 'Damaged'), isNull);
    expect(card('alpha', transcript).read(), isNull, reason: 'Received answers are separate from local generations.');
  });

  test('a damaged inbox is discarded and a fresh local recap can be saved', () async {
    app.keep(inbox, '{');
    sync.start(app);
    await SummarySync.instance.settled;
    final entry = card('alpha', transcript);
    expect(app.choice(inbox, ''), isEmpty);
    expect(sync.hasReceived, isFalse);
    expect(entry.read(), isNull);
    entry.save('Recovered');
    await SummarySync.instance.settled;
    expect(entry.read(), 'Recovered');
  });
}
