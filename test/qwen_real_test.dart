import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/local_ai.dart';

/// The real model, through the app's own [Qwen] and llama.cpp, where a copy of its file is given:
///
///   QWEN_GGUF=/path/to/qwen2.5-1.5b-instruct-q4_k_m.gguf flutter test test/qwen_real_test.dart
///
/// Accepts any of the supported GGUFs. Checks the plumbing and shape of the answers.
void main() {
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
    await Qwen.instance.use(model);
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
