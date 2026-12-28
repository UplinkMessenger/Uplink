import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// flutter_tester has no handlers for these channels. Return the same missing
/// plugin reply on the current test clock. An engine reply arriving after this
/// test ends leaves its Future, zone and closed screen in the test messenger.
void answerBenchmarkChannels() {
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  for (final channel in [SystemChannels.processText.name, 'ghost_desktop/system', 'ghost_desktop/drop']) {
    if (messenger.checkMockMessageHandler(channel, null)) {
      messenger.setMockMessageHandler(channel, (_) async => null);
    }
  }
}
