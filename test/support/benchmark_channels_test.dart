import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'benchmark_channels.dart';

void main() {
  testWidgets('unhandled benchmark calls finish on this clock and still report a missing plugin', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final before = messenger.pendingMessageCount;
    answerBenchmarkChannels();
    for (final name in ['ghost_desktop/system', 'ghost_desktop/drop']) {
      await expectLater(MethodChannel(name).invokeMethod<void>('check'), throwsA(isA<MissingPluginException>()));
    }
    expect(await SystemChannels.processText.invokeMethod<Object?>('ProcessText.queryTextActions'), isNull);
    await tester.idle();
    expect(messenger.pendingMessageCount, before);
  });

  testWidgets('a benchmark fixture can install its own platform answer', (tester) async {
    const channel = MethodChannel('ghost_desktop/system');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async => 42);
    answerBenchmarkChannels();
    expect(await channel.invokeMethod<int>('check'), 42);
  });
}
