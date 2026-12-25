import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/ai/local_ai.dart';

/// The real model, through the app's own [Qwen] and llama.cpp, where a copy of its file is given:
///
///   QWEN_GGUF=/path/to/qwen2.5-1.5b-instruct-q4_k_m.gguf flutter test test/ai/qwen_real_test.dart
///
/// Accepts any of the supported GGUFs. Checks the plumbing and shape of the answers.
void main() {
  setUp(() => Qwen.debugInference = true);
  tearDown(() => Qwen.debugInference = null);
  test('Ollama summarizes a synthetic conversation using the installed local 27B without a second download', () async {
    final dir = await Directory.systemTemp.createTemp('uplink-ollama-test');
    final q = Qwen.instance;
    addTearDown(() async {
      Qwen.folder = null;
      q.debugReset();
      await dir.delete(recursive: true);
    });
    Qwen.folder = dir.path;
    q.debugReset();
    await q.useOllamaForSummaries();
    expect(q.usingOllama, isTrue, reason: q.error);
    q.debugReset();
    await q.look();
    expect(q.usingOllama, isTrue);
    expect(q.active, isNull);
    expect(q.stateOf(QwenModel.qwen35TwentySeven), QwenState.absent);
    final watch = Stopwatch()..start();
    final recap = await LocalAi.instance.summarize('Maya: The meeting was at 2 PM.\nSam: Correction, the meeting moved to 4 PM on Friday.\nMaya: See you Friday at 4 PM.', kind: SummaryKind.tldr, refresh: true);
    // ignore: avoid_print
    print('Ollama 27B in ${watch.elapsedMilliseconds} ms · $recap');
    expect(recap, contains('4'), reason: q.summaryFailure);
    expect(recap, contains('Friday'));
    await q.useForSummaries(null);
    expect(q.usingOllama, isFalse);
  }, skip: Platform.environment['UPLINK_TEST_OLLAMA_27B'] != '1' ? 'Set UPLINK_TEST_OLLAMA_27B=1 with 27B installed' : false,
    timeout: const Timeout(Duration(minutes: 4)));

  final gguf = Platform.environment['QWEN_GGUF'];
  test('Qwen sums up a chat and suggests three replies, on this machine', () async {
    final dir = await Directory.systemTemp.createTemp('qwen');
    await Directory('${dir.path}/models').create();
    addTearDown(() async {
      Qwen.folder = null;
      Qwen.instance.debugReset();
      await dir.delete(recursive: true);
    });
    final bytes = await File(gguf!).length();
    final model = QwenModel.values.singleWhere((m) => m.bytes == bytes);
    await Link('${dir.path}/models/${model.file}').create(gguf);
    Qwen.folder = dir.path;
    Qwen.instance.debugReset();
    await Qwen.instance.look();
    if (model.summaryOnly) {
      await Qwen.instance.useForSummaries(model);
      expect(Qwen.instance.summaryModel, model);
      expect(await LocalAi.instance.summarize('Maya: Lunch at noon?\nSam: Meet you there.', kind: SummaryKind.tldr), isNotEmpty);
      return;
    }
    await Qwen.instance.use(model);
    await Qwen.instance.useForSummaries(model);
    expect(Qwen.instance.active, model);
    expect(Qwen.instance.state, QwenState.ready);
    const chat = 'Mom: Dad\'s birthday dinner is Sunday at 6 at Lucia\'s\nMom: can you pick up the cake on your way? It\'s under our name';
    final sw = Stopwatch()..start();
    final summary = await Qwen.instance.summarize(chat);
    final replies = await Qwen.instance.replies(chat);
    const section = 'Maya: DM test\nSam: hey it works\nMaya: what are you working on today?\nSam: building a website that shows the sun\'s position\nMaya: oh nice!';
    final digest = await LocalAi.instance.summarize('You: Dinner tonight? 🍜\nMaya Chen: I found a place near the station\nMaya Chen: Still on for 7?', kind: SummaryKind.tldr);
    final map = await LocalAi.instance.summarize(section, kind: SummaryKind.chatMap);
    // ignore: avoid_print
    print('${sw.elapsedMilliseconds} ms\n$summary\n$replies\nTL;DR: $digest\nMap: $map');
    expect(digest, isNotEmpty);
    expect(map, isNotEmpty);
    expect(summary, isNotNull);
    expect(summary!.split(' ').length, lessThan(45));
    expect(replies, hasLength(3));
    await Qwen.instance.delete(model); // Only the link goes: the file it points at stays.
    expect(File(gguf).existsSync(), isTrue);
  }, skip: gguf == null ? 'QWEN_GGUF not set' : false, timeout: const Timeout(Duration(minutes: 3)));
}
