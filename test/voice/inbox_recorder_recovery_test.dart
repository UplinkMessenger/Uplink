// Recording a voice message on another network when the microphone is refused or the recording can't be finished, with
// the voice changer on (lib/voice/voice_changer.dart). Both return to the composer and send nothing.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/calls/voice.dart';
import 'package:ghost_messaging/voice/voice_changer.dart';

import '../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../support/list_harness.dart';

class _Room extends FakeNetwork {
  _Room()
    : super('telegram', 'Telegram', [
        InboxChat(network: 'telegram', id: '42', title: 'Notes', date: DateTime(2026, 12, 14)),
      ], {});
  final uploads = <String>[];
  @override
  Future<void> sendFiles(
    String chatId,
    List<String> paths, {
    String caption = '',
    bool voice = false,
    bool sticker = false,
  }) async {
    uploads.addAll(paths);
  }
}

void main() {
  testWidgets(
    'Denying microphone access and failing to finish a voice recording both return to the composer without sending',
    (t) async {
      final room = _Room();
      Inbox.instance = Inbox.of([room]);
      final dir = Directory.systemTemp.createTempSync('test-inbox-voice');
      final changer = VoiceChanger.instance;
      final folder = changer.folder;
      final enabled = changer.isOn;
      addTearDown(() {
        changer.folder = folder;
        changer.isOn = enabled;
        dir.deleteSync(recursive: true);
        Inbox.instance = null;
        room.dispose();
      });
      File(
        '${dir.path}/elevenlabs.json',
      ).writeAsStringSync('{"key":"local fixture","voice":{"id":"testvoice","n":"Test voice"}}');
      changer.folder = dir.path;
      changer.isOn = () => true;
      expect(changer.active, isTrue);
      var attempts = 0;
      var finishes = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('ghost_messaging/sms'),
        (call) async {
          if (call.method == 'voiceStart') return {'ok': ++attempts > 1, 'seconds': 60};
          if (call.method == 'voiceLevel') return .1;
          if (call.method == 'voiceFinish') {
            finishes++;
            // The recorder fails before there is any audio to transform.
            throw PlatformException(code: 'failed', message: 'Capture interrupted');
          }
          return null;
        },
      );
      await pumpScreen(
        t,
        await loadSheet(t),
        Align(
          alignment: Alignment.bottomCenter,
          child: InboxComposer(network: room, chatId: '42', title: 'Notes'),
        ),
        AppState(),
      );
      final mic = find.byKey(const ValueKey('composer-mic'));
      await t.tap(mic);
      await settle(t);
      expect(find.text(micRefusedWords()), findsWidgets);
      expect(find.byType(VoiceRecorder), findsNothing);
      await t.pump(const Duration(seconds: 6));
      await t.tap(mic);
      await settle(t);
      expect(find.byType(VoiceRecorder), findsOneWidget);
      final submit = find.byWidgetPredicate((w) => w is IconTap && w.label == 'Send voice message');
      await t.tap(submit);
      await settle(t);
      expect(find.textContaining('Capture interrupted'), findsWidgets);
      expect(mic, findsOneWidget);
      expect(attempts, 2);
      expect(finishes, 1);
      expect(room.sent, isEmpty);
      expect(room.uploads, isEmpty);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(seconds: 6));
    },
  );
}
