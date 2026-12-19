import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:uplink_voice/rtc.dart';

/// Run with `flutter test integration_test/wayland_voice_test.dart -d linux`
/// in a Wayland session with a microphone. No signalling or peers are needed.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('joining voice and refreshing the Wayland screen picker', (tester) async {
    final media = RtcMedia();
    addTearDown(media.stop);
    await media.start();

    // WebRTC crashes in native code if asked to enumerate individual windows.
    // Exercise both the initial list and the refresh while the picker is open.
    for (var i = 0; i < 2; i++) {
      final sources = await media.screenSources();
      expect(sources, isNotEmpty);
      expect(sources.where((source) => source.window), isEmpty);
    }
  }, skip: !Platform.isLinux || Platform.environment['XDG_SESSION_TYPE'] != 'wayland');
}
