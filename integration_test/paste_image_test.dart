import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/list_harness.dart';

/// Run with -d linux --dart-define=PASTE_IMAGE=true after copying a screenshot.
/// Keep the real desktop clipboard channel. Only the conversation is simulated.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  testWidgets('Ctrl+V previews the clipboard image in the desktop chat draft', (tester) async {
    final previous = Sms.calls;
    final chat = _Chat();
    Sms.calls = chat;
    addTearDown(() async {
      Sms.calls = previous;
      final file = chat.picture;
      if (file != null && file.path.startsWith('${Directory.systemTemp.path}/uplink-paste-')) await file.delete();
    });
    const screen = ThreadScreen(thread: 9, people: [Person(address: '+15551230042', name: 'Maya')]);
    await pumpScreen(tester, await loadSheet(tester), screen, AppState(), platform: 'desktop');
    final field = tester.widget<EditableText>(find.byType(EditableText).last);
    field.focusNode.requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    Finder preview() => find.descendant(of: find.byKey(ValueKey(chat.picture!.path)), matching: find.byType(RawImage));
    for (var i = 0; i < 80; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (chat.picture != null && preview().evaluate().any((e) => (e.widget as RawImage).image != null)) break;
    }
    expect(chat.picture, isNotNull, reason: 'Copy a screenshot before running this test');
    expect(tester.widget<RawImage>(preview()).image, isNotNull);
    expect(field.controller.text, isEmpty);
    expect(chat.sent, isFalse);
    await tester.pumpWidget(const SizedBox());
  }, skip: !Platform.isLinux || !const bool.fromEnvironment('PASTE_IMAGE'));
}

class _Chat implements SmsCalls, CapableCalls {
  @override
  Set<String> get caps => {'sendPictures'};
  File? picture;
  bool sent = false;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method == 'photo') {
      picture = File(arguments['uri'] as String);
      return await picture!.readAsBytes() as T;
    }
    if (method == 'send') sent = true;
    return (switch (method) {
      'messages' => const <dynamic>[],
      'status' => const {'isDefault': false, 'contacts': true, 'notifications': true, 'phone': true},
      'e2e' => const {'address': '+15551230042', 'state': 'none', 'verified': false, 'changed': false},
      'prefs' => <String, String>{},
      'ghostPeers' || 'netSmsAvailable' => false,
      _ => null,
    }) as T?;
  }
}
