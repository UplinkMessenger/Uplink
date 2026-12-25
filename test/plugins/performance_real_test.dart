import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/ai/summary_pacer.dart';
import 'package:ghost_messaging/perf/app_usage.dart';
import 'package:ghost_messaging/perf/profile.dart';

/// Opt in with QWEN_GGUF. No access to the user's settings or message store.
void main() {
  final gguf = Platform.environment['QWEN_GGUF'];
  test(
    'compare the same installed model with and without pacing',
    () async {
      final folder = await Directory.systemTemp.createTemp('uplink-profiler-');
      final models = await Directory('${folder.path}/models').create();
      // This benchmark explicitly opts into the installed GGUF even on
      // machines where system summaries are the default.
      final inference = Qwen.debugInference;
      Qwen.debugInference = true;
      addTearDown(() => Qwen.debugInference = inference);
      final qwen = Qwen.instance;
      final usage = AppUsage();
      final pacer = SummaryPacer.instance;
      final previous = pacer.paced;
      addTearDown(() async {
        usage.stop();
        pacer.paced = previous;
        await qwen.useForSummaries(null);
        Qwen.folder = null;
        qwen.debugReset();
        await folder.delete(recursive: true);
      });

      final length = await File(gguf!).length();
      final model = QwenModel.values.singleWhere((m) => m.bytes == length);
      await Link('${models.path}/${model.file}').create(gguf);
      Qwen.folder = folder.path;
      await qwen.look();
      await qwen.useForSummaries(model);
      expect(qwen.summaryModel, model);
      usage.start();
      for (final paced in [false, true]) {
        pacer.paced = () => paced;
        usage.record(benchmark: true, refreshHz: 60, screen: () => 'settings');
        final profile = usage.profile!;
        await profile.finished;
        // ignore: avoid_print
        print(profile.report('test').text);
        expect(profile.end, ProfileEnd.completed);
        expect(profile.summary, contains('3 of 3 summaries returned'));
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    },
    skip: gguf == null ? 'Set QWEN_GGUF to an installed model' : false,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
