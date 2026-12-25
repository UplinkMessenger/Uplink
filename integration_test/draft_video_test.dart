import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:ghost_messaging/ui/calls/video.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/list_harness.dart';

/// Run with -d linux --dart-define=VIDEO_DIR=/folder/containing/long.mp4.
/// Only the message channel is simulated. The native player decodes a real file.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  testWidgets('a picked video keeps its frame from the composer through send', (tester) async {
    const dir = String.fromEnvironment('VIDEO_DIR');
    expect(dir, isNotEmpty);
    final calls = <String>[];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'pickImages' => ['$dir/long.mp4'],
        'messages' => const [],
        'status' => const {'isDefault': false, 'contacts': true, 'notifications': true, 'phone': true},
        'e2e' => const {'address': '+15551230042', 'state': 'none', 'verified': false, 'changed': false},
        'send' => 9,
        'prefs' => <String, String>{},
        'ghostPeers' || 'netSmsAvailable' => false,
        _ => null,
      };
    });
    const chat = ThreadScreen(
      thread: 9,
      people: [Person(address: '+15551230042', name: 'Maya')],
    );
    await pumpScreen(tester, await loadSheet(tester), chat, AppState(), platform: 'desktop');
    await tester.tap(find.byKey(const ValueKey('composer-plus')));
    final preview = find.descendant(of: find.byKey(const ValueKey('$dir/long.mp4')), matching: find.byType(RawImage));
    for (var i = 0; i < 250 && !preview.evaluate().any((e) => (e.widget as RawImage).image != null); i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tester.widget<RawImage>(preview).image, isNotNull);
    expect(tester.getSize(preview), const Size.square(72));
    await tester.tap(find.byKey(const ValueKey('composer-send')));
    await settle(tester);
    final sent = find.descendant(of: find.byType(VideoBubble), matching: find.byType(RawImage));
    expect(tester.widget<RawImage>(sent).image, isNotNull);
    expect(calls, contains('send'));
    expect(calls, isNot(contains('photo')));
    expect(calls, isNot(contains('videoPreview')));
    await tester.pumpWidget(const SizedBox());
  });
}
