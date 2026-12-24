// Saved recaps for the TL;DR page (lib/ai/tldr_cache.dart): kept apart by card, model and exact input.
// The store has a size limit, and failed or oversized answers are not kept.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/ai/tldr_cache.dart';
import 'package:ghost_messaging/app_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'), (_) async => null,
    );
  });
  tearDown(() => Qwen.instance.debugReset());

  test('isolate recaps by card, model and exact input and tolerate a damaged preference', () {
    final app = AppState();
    TldrCache lookup(String card, String input) => TldrCache(app, card, input);
    lookup('alpha', 'hash1').save('First answer');
    expect(lookup('beta', 'hash1').read(), isNull);
    expect(lookup('alpha', 'hash2').read(), isNull);
    expect(lookup('alpha', 'hash1').read(), 'First answer');
    Qwen.instance.debugReset(state: QwenState.ready, model: QwenModel.qwen35Four);
    expect(lookup('alpha', 'hash1').read(), isNull);
    Qwen.instance.debugReset();
    final bucket = app.withPrefix('tldr_summaries_').keys.single;
    expect(app.choice(bucket, ''), isNot(contains('alpha')));
    app.keep(bucket, '{');
    expect(lookup('alpha', 'hash1').read(), isNull);
    lookup('alpha', 'hash1').save('Recovered');
    expect(lookup('alpha', 'hash1').read(), 'Recovered');
    lookup('alpha', 'hash2').save('Changed');
    expect(lookup('alpha', 'hash1').read(), isNull);
    expect(lookup('alpha', 'hash2').read(), 'Changed');
  });

  test('bound the cache and skip failed or oversized results', () {
    final app = AppState();
    final card = TldrCache(app, 'card', 'hash');
    for (final result in [null, ' ', 'x' * 2049]) {
      card.save(result);
    }
    expect(app.withPrefix('tldr_summaries_'), isEmpty);
    for (var i = 0; i < 400; i++) {
      TldrCache(app, 'card-$i', 'hash').save('Recap $i');
    }
    final buckets = app.withPrefix('tldr_summaries_');
    expect(buckets.length, inInclusiveRange(1, 16));
    for (final raw in buckets.values) {
      expect((jsonDecode(raw) as Map).length, lessThanOrEqualTo(12));
    }
    expect(TldrCache(app, 'card-399', 'hash').read(), 'Recap 399');
  });
}
