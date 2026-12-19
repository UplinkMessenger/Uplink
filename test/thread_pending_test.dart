import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/sms.dart' show Person, Sms;
import 'package:ghost_messaging/ui/common.dart' show messageWhen;
import 'package:ghost_messaging/ui/thread.dart';

import 'support/list_harness.dart';

/// A text to someone nobody has texted yet, beside Google Messages (Matt, 2026-11-26: "I can't open a new text message
/// conversation"; the phone said "Unable to find or allocate a thread ID"). Android lets only the default SMS app make
/// a conversation, so the phone opens a stand-in (below zero, empty: android Store.threadFor), and the page gives its
/// place to the real conversation the first text made.

/// The phone: [sent] what it was asked to send; its answer is the conversation [madeThread].
List<String> _phone({
  required int madeThread,
  List<Map<String, Object?>> Function(int thread)? messages,
  List<String> picks = const [],
  List<String>? photos,
}) {
  final sent = <String>[];
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
  messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
    final a = (call.arguments as Map?) ?? const {};
    switch (call.method) {
      case 'pickImages':
        return picks;
      case 'photo':
        photos?.add(a['uri'] as String);
        return Uint8List.fromList([0, 0, 0, 24, 102, 116, 121, 112]);
      case 'status':
        return const {'isDefault': false, 'contacts': true, 'notifications': true, 'phone': true};
      case 'messages':
        return messages?.call((a['thread'] as num).toInt()) ?? const [];
      case 'send':
        sent.add('${a['body']}');
        return madeThread;
      case 'e2e':
        return {'address': a['address'], 'state': 'none', 'verified': false, 'changed': false};
      case 'prefs':
        return <String, String>{};
      case 'ghostPeers':
      case 'netSmsAvailable':
        return false;
      default:
        return null;
    }
  });
  return sent;
}

Future<void> _send(WidgetTester tester, String words) async {
  await tester.showKeyboard(find.byType(EditableText));
  tester.testTextInput.updateEditingValue(TextEditingValue(text: words, selection: TextSelection.collapsed(offset: words.length)));
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('composer-send')));
  await settle(tester);
}

void main() {
  const maya = Person(address: '+15551230042', name: 'Maya Chen');

  testWidgets('a damaged image and a document keep their names and can be removed', (tester) async {
    final photos = <String>[];
    _phone(madeThread: 9, picks: ['/missing/bad.jpg', '/missing/file.pdf'], photos: photos);
    await pumpScreen(tester, await loadSheet(tester), const ThreadScreen(thread: 9, people: [maya]), AppState());
    await tester.tap(find.byKey(const ValueKey('composer-plus')));
    await settle(tester);
    for (var i = 0; i < 20 && find.text('bad.jpg').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    expect(photos, ['/missing/bad.jpg']);
    expect(find.text('bad.jpg'), findsOneWidget);
    expect(find.text('file.pdf'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Remove picture').first);
    await settle(tester);
    expect(find.text('bad.jpg'), findsNothing);
    expect(find.text('file.pdf'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a video in the composer never goes through the photo decoder, even while sending', (tester) async {
    final photos = <String>[];
    _phone(madeThread: 9, picks: ['/missing/clip.mp4'], photos: photos);
    await pumpScreen(tester, await loadSheet(tester), const ThreadScreen(thread: 9, people: [maya]), AppState());
    await tester.tap(find.byKey(const ValueKey('composer-plus')));
    await settle(tester);
    expect(photos, isEmpty);
    expect(find.text('clip.mp4'), findsOneWidget);
    await _send(tester, 'video');
    expect(photos, isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final kind in ['sms', 'net']) {
    testWidgets('consecutive outgoing $kind messages keep their positions as sending finishes', (tester) async {
      final at = DateTime(2026, 11, 24, 9);
      var state = 'sending';
      _phone(madeThread: 9, messages: (t) => [
            for (final id in [2, 1])
              {'id': id, 'kind': kind, 'address': maya.address, 'body': 'text $id', 'date': at.millisecondsSinceEpoch + id, 'outgoing': true, 'state': state, 'read': true, 'thread': t},
          ]);
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const ThreadScreen(thread: 9, people: [maya]), AppState());
      final faint = find.byWidgetPredicate((w) => w is Opacity && w.opacity == 0.6);
      final texts = [find.text('text 1'), find.text('text 2')];
      for (final text in texts) {
        expect(find.ancestor(of: text, matching: faint), findsOneWidget);
      }
      expect(find.text('Sending…'), findsNothing);
      expect(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'sending'), findsOneWidget);
      if (kind == 'sms') expect(find.text(messageWhen(at)), findsOneWidget);
      final before = texts.map(tester.getRect).toList();

      state = 'sent';
      Sms.instance.changes.add(9);
      await settle(tester);
      expect(find.text('Sent · ${messageWhen(at)}'), findsOneWidget);
      for (final text in texts) {
        expect(find.ancestor(of: text, matching: faint), findsNothing);
      }
      expect(texts.map(tester.getRect).toList(), before);
    });
  }

  testWidgets('the first text from a stand-in conversation moves the page to the conversation it made', (tester) async {
    final sent = _phone(madeThread: 412);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const ThreadScreen(thread: -991, people: [maya]), AppState());
    expect(find.byType(ThreadScreen), findsOneWidget, reason: 'it opens, empty, instead of failing');
    await _send(tester, 'yo');
    expect(sent, ['yo']);
    expect(tester.widget<ThreadScreen>(find.byType(ThreadScreen)).thread, 412);
  });

  testWidgets('a conversation that is already real, or a bridged one with messages in it, stays where it is', (tester) async {
    _phone(madeThread: 412, messages: (t) => [
          {'id': 1, 'kind': 'sms', 'address': maya.address, 'body': 'earlier', 'date': 1, 'outgoing': false, 'state': 'received', 'read': true, 'thread': t},
        ]);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const ThreadScreen(thread: -55, people: [maya]), AppState());
    await _send(tester, 'again');
    expect(tester.widget<ThreadScreen>(find.byType(ThreadScreen)).thread, -55);
    await pumpScreen(tester, sheet, const ThreadScreen(thread: 9, people: [maya]), AppState());
    await _send(tester, 'hello');
    expect(tester.widget<ThreadScreen>(find.byType(ThreadScreen)).thread, 9);
  });
}
