// The composer and title menu of a chat on another network (lib/ui/inbox/inbox_ui.dart): voice messages, attachments and
// proposed drafts. Nothing goes to a chat that has been left.

import 'dart:async';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/calls/voice.dart';

import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../support/list_harness.dart';

class _Network extends FakeNetwork {
  _Network()
    : super('telegram', 'Telegram', [
        InboxChat(network: 'telegram', id: 'a', title: 'Ava', date: DateTime(2026)),
        InboxChat(network: 'telegram', id: 'b', title: 'Book club', date: DateTime(2026), group: true),
      ], {});

  bool refuse = false;
  Completer<void>? history;
  @override
  Future<void> load(String chatId, {bool older = false}) async {
    await history?.future;
  }

  @override
  bool get canReply => true;
  @override
  Future<void> react(String chatId, String messageId, String emoji, {bool remove = false}) async =>
      throw StateError('Not allowed here');
  final deleted = <String>[];
  final uploads = <({String chat, List<String> paths, String caption, bool voice, bool sticker})>[];
  @override
  Future<void> sendFiles(
    String chatId,
    List<String> paths, {
    String caption = '',
    bool voice = false,
    bool sticker = false,
  }) async {
    if (refuse) throw StateError('File refused');
    uploads.add((chat: chatId, paths: List.of(paths), caption: caption, voice: voice, sticker: sticker));
  }

  @override
  Future<void> deleteChat(String chatId) async => deleted.add(chatId);
  @override
  bool get hasProfiles => true;
  @override
  bool get canBlock => true;
  @override
  bool get listsGroupMembers => true;
}

Finder _key(String name) => find.byKey(ValueKey('composer-$name'));
Finder _icon(String label) => find.byWidgetPredicate((w) => w is IconTap && w.label == label, description: label);

void main() {
  late _Network net;
  late ListPhone phone;
  late List<String> calls;
  late List<String> picked;
  bool refusePicker = false;
  late Future<Object?> Function() start;
  late Future<Object?> Function() finish;

  setUp(() {
    net = _Network();
    Inbox.instance = Inbox.of([net]);
    phone = ListPhone([])..install();
    calls = [];
    picked = [];
    refusePicker = false;
    start = () async => {'ok': true, 'seconds': 15};
    finish = () async => {'path': 'clip.m4a'};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async {
        calls.add(call.method);
        switch (call.method) {
          case 'pickFiles':
            if (refusePicker) throw PlatformException(code: 'no-access');
            return picked;
          case 'cacheCopy':
            final uri = (call.arguments as Map)['uri'];
            if (uri == 'content:bad') throw PlatformException(code: 'read');
            return (uri as String).substring(8);
          case 'voiceStart':
            expect(call.arguments, {'file': true});
            return start();
          case 'voiceFinish':
            return finish();
          case 'voiceLevel':
            return .1;
        }
        return null;
      },
    );
  });
  tearDown(() => Inbox.instance = null);

  Future<void> show(WidgetTester t, {String id = 'a'}) async {
    await pumpScreen(
      t,
      await loadSheet(t),
      InboxChatScreen(network: net, chatId: id),
      AppState(),
      size: const Size(620, 920),
    );
  }

  Future<void> tap(WidgetTester t, Finder what) async {
    await t.tap(what);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  testWidgets('an unavailable topic never sends stale words or prevents a later validation', (t) async {
    var attempts = 0;
    await pumpScreen(
      t,
      await loadSheet(t),
      InboxChatScreen(
        network: net,
        chatId: 'a',
        draft: 'Proposal',
        validateDraft: () async {
          if (++attempts == 1) throw StateError('Topic unavailable');
          return attempts > 2;
        },
      ),
      AppState(),
    );
    for (final text in ['check this update', 'out of date']) {
      await tap(t, _key('send'));
      expect(t.takeException(), isNull);
      expect(find.textContaining(text), findsOneWidget);
      expect(net.sent, isEmpty);
      await t.pump(const Duration(seconds: 6));
      await settle(t);
    }
    await tap(t, _key('send'));
    expect(net.sent, hasLength(1));
    expect(net.messagesOf('a').single.text, 'Proposal');
    await close(t);
  });

  for (final latePermission in [false, true]) {
    testWidgets('leaving a connected chat cancels the microphone even when permission arrives late ($latePermission)', (
      t,
    ) async {
      final permission = Completer<Object?>();
      if (latePermission) start = () => permission.future;
      await show(t);
      await tap(t, _key('mic'));
      expect(calls, contains('voiceStart'));
      expect(find.byType(VoiceRecorder), latePermission ? findsNothing : findsOneWidget);
      await t.pumpWidget(const SizedBox());
      if (latePermission) permission.complete({'ok': true, 'seconds': 5});
      await t.pump();
      expect(calls.where((name) => name == 'voiceCancel'), hasLength(1));
      expect(calls, isNot(contains('voiceFinish')));
      expect(net.uploads, isEmpty);
    });
  }

  testWidgets('a voice draft can be denied, discarded or sent once to its original chat', (t) async {
    await show(t);
    final permit = start;
    start = () async => null;
    await tap(t, _key('mic'));
    expect(find.byType(VoiceRecorder), findsNothing);
    start = () async => throw PlatformException(code: 'mic');
    await tap(t, _key('mic'));
    expect(find.byType(VoiceRecorder), findsNothing);
    start = permit;
    await tap(t, _key('mic'));
    await tap(t, _icon('Discard the recording'));
    expect(calls, contains('voiceCancel'));
    expect(net.uploads, isEmpty);
    await tap(t, _key('mic'));
    await tap(t, _icon('Send voice message'));
    expect(net.uploads.single.paths, ['clip.m4a']);
    expect(net.uploads.single.voice, isTrue);
    expect(net.uploads.single.chat, 'a');
    finish = () async => throw PlatformException(code: 'finished');
    await tap(t, _key('mic'));
    await tap(t, _icon('Send voice message'));
    expect(net.uploads, hasLength(1));
    await close(t);
    expect(calls.where((m) => m == 'voiceCancel'), hasLength(1));
  });

  testWidgets('a large file selection stops at ten and keeps the original order', (t) async {
    picked = List.generate(14, (i) => 'content:planning-$i.txt');
    await show(t);
    await tap(t, _key('plus'));
    await settle(t);
    await tap(t, _key('send'));
    expect(net.uploads.single.paths, [for (int i = 0; i < 10; i++) 'planning-$i.txt']);
    expect(net.uploads.single.chat, 'a');
    await close(t);
  });

  testWidgets('bad attachments are skipped and a refused caption and its file can be sent again', (t) async {
    picked = ['content:bad', 'content:notes.txt', 'draft.zip'];
    await show(t);
    await tap(t, _key('plus'));
    expect(find.text('notes.txt'), findsOneWidget);
    await tap(t, _icon('Take off draft.zip'));
    expect(find.text('draft.zip'), findsNothing);
    final input = find.byType(EditableText).last;
    await t.enterText(input, 'Some text');
    await settle(t);
    net.refuse = true;
    await tap(t, _key('send'));
    expect(net.uploads, isEmpty);
    expect(find.text('notes.txt'), findsOneWidget);
    expect(find.text('Some text'), findsOneWidget);
    net.refuse = false;
    await tap(t, _key('send'));
    expect(net.uploads.single.caption, 'Some text');
    expect(net.uploads.single.paths, ['notes.txt']);
    expect(find.text('notes.txt'), findsNothing);
    expect(find.text('Some text'), findsNothing);
    await close(t);
  });

  testWidgets('a proposed workspace draft never clobbers newer typing or a reply', (t) async {
    await show(t);
    final state = t.state<InboxComposerState>(find.byType(InboxComposer));
    expect(state.insertWorkspaceDraft('', 'proposed'), isTrue);
    await t.pump();
    expect(find.text('proposed'), findsOneWidget);
    await t.enterText(find.byType(EditableText), 'my version');
    expect(state.insertWorkspaceDraft('proposed', 'stale'), isFalse);
    state.reply(InboxMessage(id: 'm1', text: 'Hey', date: DateTime(2026), mine: false));
    await settle(t);
    expect(state.workspaceDraft, isNull);
    expect(state.insertWorkspaceDraft('my version', 'overwrite'), isFalse);
    expect(find.text('my version'), findsOneWidget);
    await close(t);
  });

  testWidgets('a closed chat does not acknowledge unread history when the load completes', (t) async {
    net.history = Completer<void>();
    await show(t);
    expect(net.read, isEmpty);
    await t.pumpWidget(const SizedBox());
    net.history!.complete();
    await t.pump();
    expect(net.read, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('a picker error keeps the draft and leaves Add usable', (t) async {
    await show(t);
    await t.enterText(find.byType(EditableText), 'keep this');
    await settle(t);
    refusePicker = true;
    await tap(t, _key('plus'));
    expect(t.takeException(), isNull);
    expect(find.text('keep this'), findsOneWidget);
    refusePicker = false;
    picked = ['next.txt'];
    await tap(t, _key('plus'));
    expect(find.text('next.txt'), findsOneWidget);
    await close(t);
  });

  testWidgets('two presses while permission is pending start only one recorder', (t) async {
    final permission = Completer<Object?>();
    start = () => permission.future;
    await show(t);
    await tap(t, _key('mic'));
    await tap(t, _key('mic'));
    permission.complete({'ok': true, 'seconds': 6});
    await t.pump();
    expect(calls.where((m) => m == 'voiceStart'), hasLength(1));
    await close(t);
  });

  testWidgets('editing history copies the selected version and signals a missing original', (t) async {
    await show(t);
    final context = t.element(find.byType(InboxChatScreen));
    InboxMessage edited(List<String> versions) =>
        InboxMessage(id: '1', text: 'current', date: DateTime(2026), mine: false, edited: true, versions: versions);
    showInboxOriginal(context, net, edited(['first', 'second']));
    await settle(t);
    await tap(t, find.text('Copy original'));
    expect(phone.copied, ['first']);
    showInboxOriginal(context, net, edited(['first', 'second']));
    await settle(t);
    await tap(t, find.text('second'));
    expect(phone.copied, ['first', 'second']);
    await inboxReact(context, net, 'a', edited([]), '👍');
    await settle(t);
    expect(find.textContaining('Not allowed here'), findsOneWidget);
    showInboxOriginal(context, net, edited([]));
    await settle(t);
    expect(find.textContaining('Edited before Uplink'), findsOneWidget);
    expect(find.text('Copy original'), findsNothing);
    await close(t);
  });

  for (final id in ['a', 'b']) {
    testWidgets('a secondary click on the chat title exposes only actions for $id', (t) async {
      await show(t, id: id);
      final group = id == 'b';
      await t.tap(find.text(group ? 'Book club' : 'Ava').first, buttons: kSecondaryButton);
      await settle(t);
      expect(find.text('Group details'), group ? findsOneWidget : findsNothing);
      expect(find.text('Members'), group ? findsOneWidget : findsNothing);
      expect(find.text('Contact actions'), group ? findsNothing : findsOneWidget);
      expect(find.text('View profile'), group ? findsNothing : findsOneWidget);
      await close(t);
    });
  }

  for (final group in [false, true]) {
    testWidgets('deleting an inbox ${group ? 'group' : 'DM'} requires an explicit choice', (t) async {
      await show(t, id: group ? 'b' : 'a');
      final context = t.element(find.byType(InboxChatScreen));
      confirmInboxDelete(context, net, net.chats[group ? 1 : 0], slid: true);
      await settle(t);
      expect(net.deleted, isEmpty);
      await tap(t, find.text(group ? 'Leave and delete' : 'Delete'));
      expect(net.deleted, [group ? 'b' : 'a']);
      expect(phone.copied, isEmpty);
      await close(t);
    });
  }
}
