// Assorted screens around calls and media: the device menus, the notice for a store that can't be opened, a new space,
// draft attachments and saved recordings. docs/development/testing.md says what a pass proves.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaDeviceInfo;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/standalone/chats.dart' show NoRoom;
import 'package:ghost_messaging/standalone/unreadable.dart';
import 'package:ghost_messaging/ui/circles/new_circle.dart';
import 'package:ghost_messaging/ui/calls/recording_ui.dart';
import 'package:ghost_messaging/ui/spaces/space_chat_files.dart';
import 'package:ghost_messaging/ui/calls/voice_screen.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:uplink_voice/rtc.dart' show RtcMedia;
import 'package:ghost_messaging/voice/scribe.dart';
import 'package:ghost_messaging/voice/voice.dart' show SpaceKind;

import '../support/list_harness.dart';

void main() {
  testWidgets(
    'call device menus only switch the chosen device, including back to the system default',
    (tester) async {
      ListPhone(const []).install();
      final app = AppState();
      final voice = Voice.instance..testApp = app;
      const inputs = [
        ('audioinput', 'Microphone', 'input'),
        ('audiooutput', 'Speaker', 'output'),
        ('videoinput', 'Camera', 'camera'),
      ];
      RtcMedia.enumerate = () async => [
        for (final (kind, label, id) in inputs) ...[
          MediaDeviceInfo(
            kind: kind,
            deviceId: 'default',
            label: 'Default $label',
          ),
          MediaDeviceInfo(kind: kind, deviceId: id, label: 'USB $label'),
        ],
      ];
      addTearDown(() {
        RtcMedia.enumerate = null;
        voice.testApp = null;
      });
      const anchor = ValueKey('call-controls');
      await pumpScreen(
        tester,
        await loadSheet(tester),
        const SizedBox(key: anchor),
        app,
      );
      Future<void> pick(String kind, String label, String target) async {
        final closed = showDeviceChoices(
          tester.element(find.byKey(anchor)),
          kind,
        );
        await settle(tester);
        expect(find.text('System default'), findsOneWidget);
        expect(find.text('Default $label'), findsNothing);
        expect(find.textContaining('USB '), findsOneWidget);
        await tester.tap(find.text(target));
        await settle(tester);
        await closed;
        expect(find.text('System default'), findsNothing);
      }

      for (final (kind, label, _) in inputs) {
        await pick(kind, label, 'USB $label');
      }
      expect(
        (voice.settings.input, voice.settings.output, voice.settings.camera),
        ('input', 'output', 'camera'),
      );
      await pick('audioinput', 'Microphone', 'System default');
      expect(
        (voice.settings.input, voice.settings.output, voice.settings.camera),
        ('', 'output', 'camera'),
      );
    },
  );

  testWidgets(
    'startup distinguishes a locked keychain from an unreadable store before loading the app',
    (tester) async {
      await tester.pumpWidget(const StoreUnreadableNotice(device: 'iPhone'));
      expect(find.textContaining('this iPhone'), findsOneWidget);
      expect(find.textContaining('Nothing was changed'), findsOneWidget);
      await tester.pumpWidget(
        const StoreUnreadableNotice(device: 'computer', keychain: true),
      );
      expect(find.textContaining('login keychain'), findsOneWidget);
      expect(
        find.textContaining('won’t replace your saved keys'),
        findsOneWidget,
      );
      expect(find.textContaining('short of space'), findsNothing);
      await tester.pumpWidget(
        StoreUnreadableNotice.of(const NoRoom(61_400_000), device: 'iPhone'),
      );
      expect(
        find.textContaining('more free space on this iPhone'),
        findsOneWidget,
      );
      expect(find.textContaining('about 62 MB free'), findsOneWidget);
      expect(find.textContaining('Nothing was changed'), findsOneWidget);
      await tester.pumpWidget(
        StoreUnreadableNotice.of(StateError('busy'), device: 'computer'),
      );
      expect(
        find.textContaining('couldn\'t read what it keeps on this computer'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'new space keeps the draft name as switching to text replaces the call action',
    (tester) async {
      ListPhone(const []).install();
      await pumpScreen(
        tester,
        await loadSheet(tester),
        const NewChannelScreen(),
        AppState(),
      );
      SpaceKind selection() =>
          tester.widget<SpaceKindCards>(find.byType(SpaceKindCards)).value;
      expect(selection(), SpaceKind.voice);
      await tester.enterText(find.byType(EditableText), 'Planning');
      await tester.tap(find.text('Text'));
      await settle(tester);
      expect(selection(), SpaceKind.text);
      expect(find.text('Planning'), findsOneWidget);
      final action = find.byKey(const ValueKey('new-space-make'));
      await tester.ensureVisible(action);
      expect(
        find.descendant(of: action, matching: find.text('Make the space')),
        findsOneWidget,
      );
      expect(find.text('Start the call'), findsNothing);
      await tester.tap(find.text('Chat & voice'));
      await settle(tester);
      expect(selection(), SpaceKind.voice);
      expect(find.text('Planning'), findsOneWidget);
    },
  );

  testWidgets(
    'removing a draft attachment in RTL preserves the other file and its ownership',
    (tester) async {
      ListPhone(const []).install();
      const note = (path: '/user/notes.txt', owned: false);
      const export = (path: '/cache/report.pdf', owned: true);
      final files = [note, export];
      await pumpScreen(
        tester,
        await loadSheet(tester),
        Center(
          child: StatefulBuilder(
            builder: (context, update) => SpacePickedStrip(
              files: files,
              onRemove: (file) => update(() => files.remove(file)),
            ),
          ),
        ),
        AppState(),
        direction: TextDirection.rtl,
      );
      expect(find.text('notes.txt'), findsOneWidget);
      expect(find.text('report.pdf'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Take off report.pdf'));
      await settle(tester);
      expect(files, [note]);
      expect(find.text('notes.txt'), findsOneWidget);
      expect(find.text('report.pdf'), findsNothing);
      await tester.tap(find.bySemanticsLabel('Take off notes.txt'));
      await settle(tester);
      expect(files, isEmpty);
      expect(find.text('notes.txt'), findsNothing);
    },
  );

  testWidgets(
    'recordings hide missing media and open the saved speaker transcript for copying',
    (tester) async {
      final phone = ListPhone(const [])..install();
      final folder = Directory.systemTemp.createTempSync('uplink-transcript-');
      CallRecorder.folderForTest = folder;
      addTearDown(() {
        CallRecorder.folderForTest = null;
        folder.deleteSync(recursive: true);
      });
      Recording clip(String id) => Recording(
        id: id,
        path: '${folder.path}/$id.mp4',
        space: 'Planning',
        at: DateTime(2026, 12, 5, 18),
        seconds: 12,
        people: const ['Maya'],
      );
      final saved = clip('saved');
      File(saved.path).createSync();
      File(
        '${folder.path}/recordings.json',
      ).writeAsStringSync(jsonEncode([saved, clip('missing')]));
      const words = Transcript(
        summary: 'Agenda',
        lines: [
          SaidLine(
            who: 'Maya',
            start: Duration(seconds: 3),
            end: Duration(seconds: 5),
            text: 'Meet at noon.',
          ),
        ],
      );
      File(
        '${folder.path}/saved.transcript.json',
      ).writeAsStringSync(jsonEncode(words));
      await pumpScreen(
        tester,
        await loadSheet(tester),
        const RecordingsScreen(),
        AppState(),
      );
      expect(find.byKey(const ValueKey('recording-missing')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('recording-saved')));
      await settle(tester);
      await tester.tap(find.text('Read the words'));
      await settle(tester);
      expect(find.text('Agenda'), findsOneWidget);
      expect(find.text('Maya · 0:03'), findsOneWidget);
      expect(find.text('Meet at noon.'), findsOneWidget);
      expect(find.bySemanticsLabel('Send the words to Planning'), findsNothing);
      await tester.tap(find.bySemanticsLabel('Copy the words'));
      await settle(tester);
      expect(phone.copied, ['Agenda\n\n[0:03] Maya: Meet at noon.']);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    },
  );
}
