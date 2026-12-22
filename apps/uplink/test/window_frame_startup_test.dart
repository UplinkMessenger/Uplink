import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ui/window_chrome.dart';

void main() {
  testWidgets('the title strip follows native frames after the initial snapshot failed', (tester) async {
    const channel = MethodChannel('ghost_desktop/window');
    final strip = MacChrome.stripEnabled;
    final windows = MacChrome.windowsButtons;
    final frame = MacChrome.frame.value;
    MacChrome.stripEnabled = true;
    MacChrome.windowsButtons = true;
    addTearDown(() {
      MacChrome.stripEnabled = strip;
      MacChrome.windowsButtons = windows;
      MacChrome.frame.value = frame;
    });
    int requests = 0;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      requests++;
      throw PlatformException(code: 'not-ready');
    });
    MacChrome.listenFrame();
    await tester.pump();
    expect(requests, 1);
    expect(MacChrome.frame.value, frame);
    final delivered = Completer<void>();
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(const MethodCall('frame', {'maximized': true, 'active': false})),
      (_) => delivered.complete(),
    );
    await delivered.future;
    expect(MacChrome.frame.value, const WindowFrame(maximized: true, active: false));
    MacChrome.listenFrame();
    await tester.pump();
    expect(requests, 1);
    expect(tester.takeException(), isNull);
  });
}
