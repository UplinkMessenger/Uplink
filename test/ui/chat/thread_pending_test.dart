import 'package:clock/clock.dart' as time;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/friends.dart' show Friends;
import 'package:ghost_messaging/sms.dart' show Person, Sms, gmGroupOf, gmGroupUnavailable;
import 'package:ghost_messaging/ui/look/background_picker.dart';
import 'package:ghost_messaging/ui/chat/chat_rows.dart' show SendBubble;
import 'package:ghost_messaging/ui/common/common.dart' show messageWhen;
import 'package:ghost_messaging/ui/chat/thread.dart';

import '../../support/list_harness.dart';

/// A text to someone nobody has texted yet, beside Google Messages. Android lets only the default SMS app make
/// a conversation, so the phone opens a stand-in (below zero, empty: android Store.threadFor), and the page gives its
/// place to the real conversation the first text made.

/// The phone: [sent] what it was asked to send; its answer is the conversation [madeThread].
List<String> _phone({
  required int madeThread,
  void Function(MethodCall)? observe,
  List<Map<String, Object?>> Function(int thread)? messages,
  List<String> picks = const [],
  List<String>? photos,
}) {
  final sent = <String>[];
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
  messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
    observe?.call(call);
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
      case 'sendGmGroup':
        return a['thread'];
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

  test('Google group identifiers stay outside number and friend matching', () async {
    const address = 'ALT15551230042@RCS.GOOGLE.COM ';
    expect(Friends.digits(address), isNot(Friends.digits(maya.address)));
    expect(gmGroupOf(const [Person(address: address), maya]), '');
    expect(gmGroupOf(const [Person(address: 'shop@bot.rcs.google.com')]), isNull);
    expect(gmGroupOf(const [Person(address: '1', gmGroup: 'a'), Person(address: '2', gmGroup: 'b')]), '');
    await expectLater(Sms.instance.send([maya.address, address], 'wrong'), throwsA(isA<PlatformException>()));
  });

  testWidgets('an unresolved group keeps the draft without handing it to a private route', (tester) async {
    final calls = <MethodCall>[];
    _phone(madeThread: 9, observe: calls.add);
    final sheet = await loadSheet(tester);
    const standIn = Person(address: 'GROUP15551230042@rcs.google.com');
    await pumpScreen(tester, sheet, const ThreadScreen(thread: 9, people: [standIn]), AppState());
    await _send(tester, 'keep me');
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, 'keep me');
    expect(calls.where((c) => {'send', 'sendGmGroup', 'e2e'}.contains(c.method)), isEmpty);
    expect(find.textContaining('looks like a business'), findsNothing);
    expect(find.textContaining(gmGroupUnavailable), findsOneWidget);
  });

  testWidgets('background sharing cannot text a group’s only visible writer', (tester) async {
    final calls = <MethodCall>[];
    _phone(madeThread: 9, observe: calls.add);
    final sheet = await loadSheet(tester);
    const person = Person(address: '+15551230042', name: 'Maya', gmGroup: 'gm:shortcut:chosen');
    await pumpScreen(tester, sheet, const BackgroundPicker(thread: -42, people: [person]), AppState());
    expect(find.text('Sync with Maya'), findsNothing);
    expect(calls.where((c) => {'ghostPeers', 'shareBackground', 'send'}.contains(c.method)), isEmpty);
  });

  testWidgets('a single group writer cannot become a private fallback after a canceled action', (tester) async {
    final calls = <MethodCall>[];
    var canceled = true;
    _phone(madeThread: 9, observe: (call) {
      calls.add(call);
      if (call.method == 'sendGmGroup' && canceled) throw PlatformException(code: 'group', message: gmGroupUnavailable);
    });
    final sheet = await loadSheet(tester);
    final writer = Person.from({'address': maya.address, 'gmGroup': 'gm:shortcut:chosen'});
    await pumpScreen(tester, sheet, ThreadScreen(thread: -42, people: [writer]), AppState());
    await _send(tester, 'stay together');
    final group = calls.where((c) => c.method == 'sendGmGroup');
    expect(group.single.arguments, {'thread': -42, 'conv': 'gm:shortcut:chosen', 'body': 'stay together', 'attachments': []});
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, 'stay together');
    // Wait for the failure toast covering the send button to dismiss.
    await tester.pump(const Duration(seconds: 6));
    await settle(tester);
    canceled = false;
    await tester.tap(find.byKey(const ValueKey('composer-send')));
    await settle(tester);
    expect(group, hasLength(2));
    expect(calls.where((c) => c.method == 'send' || c.method == 'e2e'), isEmpty);
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, isEmpty);
  });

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

  testWidgets('an identical recent message cannot confirm a new send and its actual confirmation keeps the row', (tester) async {
    var count = 1;
    final at = time.clock.now().millisecondsSinceEpoch;
    final sent = _phone(madeThread: 9, messages: (t) => [
      for (var id = count; id > 0; id--)
        {'id': id, 'kind': 'sms', 'address': maya.address, 'body': 'OK', 'date': at + id,
         'outgoing': true, 'state': 'sent', 'read': true, 'thread': t},
    ]);
    await pumpScreen(tester, await loadSheet(tester), const ThreadScreen(thread: 9, people: [maya]), AppState());
    await _send(tester, 'OK');
    expect(sent, ['OK']);
    expect(find.text('OK'), findsNWidgets(2));
    final newest = find.byWidgetPredicate((w) => w is SendBubble && w.newest);
    final row = tester.element(newest);
    final faint = find.byWidgetPredicate((w) => w is Opacity && w.opacity == 0.6);
    expect(find.descendant(of: newest, matching: faint), findsOneWidget);
    count++;
    Sms.instance.changes.add(9);
    await settle(tester);
    expect(find.text('OK'), findsNWidgets(2));
    expect(find.descendant(of: newest, matching: faint), findsNothing);
    expect(tester.element(newest), same(row));
  });

  testWidgets('two identical sends confirm oldest first and each keeps its own row', (tester) async {
    var confirmed = 0;
    final sent = _phone(madeThread: 9, messages: (thread) => [
      for (var id = confirmed; id > 0; id--)
        {
          'thread': thread,
          'kind': 'sms',
          'id': id,
          'address': maya.address,
          'body': 'Same words',
          'date': time.clock.now().millisecondsSinceEpoch + id,
          'outgoing': true,
          'state': 'sent',
          'read': true,
        },
    ]);
    await pumpScreen(tester, await loadSheet(tester), const ThreadScreen(thread: 9, people: [maya]), AppState());
    final newest = find.byWidgetPredicate((w) => w is SendBubble && w.newest);
    final sending = find.byWidgetPredicate((w) => w is Opacity && w.opacity == 0.6);
    await _send(tester, 'Same words');
    final first = tester.element(newest);
    await _send(tester, 'Same words');
    final second = tester.element(newest);
    expect(first, isNot(same(second)));
    expect(sent, ['Same words', 'Same words']);
    for (confirmed = 1; confirmed <= 2; confirmed++) {
      Sms.instance.changes.add(9);
      await settle(tester);
      expect(find.text('Same words'), findsNWidgets(2));
      expect(tester.element(newest), same(second));
      final older = find.byWidgetPredicate((w) => w is SendBubble && !w.newest);
      expect(tester.element(older), same(first));
      expect(find.descendant(of: older, matching: sending), findsNothing);
      expect(find.descendant(of: newest, matching: sending), confirmed == 1 ? findsOneWidget : findsNothing);
    }
  });

  testWidgets('unconfirmed text expires after two minutes while a video gets five', (tester) async {
    final sent = _phone(madeThread: 9, picks: ['/missing/late.mp4']);
    await pumpScreen(tester, await loadSheet(tester), const ThreadScreen(thread: 9, people: [maya]), AppState());
    await _send(tester, 'Waiting for SMS');
    await tester.tap(find.byKey(const ValueKey('composer-plus')));
    await settle(tester);
    await _send(tester, 'Waiting for MMS');
    expect(sent, ['Waiting for SMS', 'Waiting for MMS']);
    expect(find.byType(SendBubble), findsNWidgets(2));
    await tester.pump(const Duration(minutes: 2, seconds: 1));
    Sms.instance.changes.add(9);
    await settle(tester);
    expect(find.text('Waiting for SMS'), findsNothing);
    expect(find.byType(SendBubble), findsOneWidget);
    expect(find.text('Waiting for MMS'), findsOneWidget);
    await tester.pump(const Duration(minutes: 3));
    Sms.instance.changes.add(9);
    await settle(tester);
    expect(find.byType(SendBubble), findsNothing);
    expect(sent, hasLength(2));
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
      // A grouped internet line has no author timestamp of its own. The ticks announce it instead.
      Finder receipt(String status) {
        final label = kind == 'net' ? '$status, ${messageWhen(at)}' : status;
        return find.byWidgetPredicate((w) => w is Semantics && w.properties.label == label);
      }
      expect(receipt('Sending'), findsOneWidget);
      if (kind == 'sms') expect(find.text(messageWhen(at)), findsOneWidget);
      final before = texts.map(tester.getRect).toList();

      state = 'sent';
      Sms.instance.changes.add(9);
      await settle(tester);
      expect(find.textContaining('Sent'), findsNothing, reason: 'the ticks say it');
      expect(receipt('Sent'), findsOneWidget);
      expect(receipt('Sending'), findsNothing);
      if (kind == 'sms') expect(find.text(messageWhen(at)), findsOneWidget);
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
