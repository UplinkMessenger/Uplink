// A chat on another network over several steps (lib/ui/inbox/inbox_ui.dart): replying, editing and deleting, where the
// network refuses or answers late. What was typed since is never overwritten.

import 'dart:async';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/inbox/inbox_thread.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/chat/message_line.dart';
import 'package:ghost_messaging/ui/chat/poof.dart';
import 'package:ghost_messaging/vault/vault_screen.dart' show VaultScreen;
import 'package:glacier/glacier.dart' show TokenSheet;

import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../support/chat_vault.dart';
import '../../support/list_harness.dart';

InboxMessage _note(String id, String text, {bool mine = false, String? thread}) => InboxMessage(
  id: id,
  text: text,
  mine: mine,
  date: DateTime(2026, 12, 12, 10, int.parse(id)),
  sender: mine ? 'Me' : 'Ava',
  senderId: mine ? 'me' : 'ava',
  thread: thread,
);

class _Network extends FakeNetwork {
  _Network(this.history, {String service = 'telegram'})
    : super(service, service == 'sms' ? 'Texts' : 'Telegram', [
        InboxChat(network: service, id: 'a', title: 'Ava', date: DateTime(2026), unread: 4),
      ], {});
  final List<InboxMessage> history;
  final edits = <(String, String, String)>[];
  final replies = <(String, String, String)>[];
  final removed = <(String, String, bool)>[];
  final refuse = <String>{};
  Completer<void>? saving;
  bool threads = false;
  String? issue;
  @override
  String? get error => issue;
  @override
  List<InboxMessage> messagesOf(String chatId) => history;
  @override
  Future<void> load(String chatId, {bool older = false}) async {
    if (refuse.contains('load')) throw StateError('History unavailable');
  }

  @override
  Future<void> markRead(String chatId) async {
    if (refuse.contains('read')) throw StateError('Read not accepted');
    await super.markRead(chatId);
  }

  @override
  bool get canReply => true;
  @override
  bool get hasThreads => threads;
  @override
  bool canEdit(String chatId, InboxMessage m) => m.mine;
  @override
  bool canDeleteForEveryone(String chatId, InboxMessage message) => message.mine;
  @override
  Future<void> send(String chatId, String text) async {
    if (refuse.contains('send')) {
      await saving?.future;
      throw StateError('Message refused');
    }
    await super.send(chatId, text);
  }

  @override
  Future<void> editMessage(String chatId, String messageId, String text) async {
    edits.add((chatId, messageId, text));
    if (refuse.contains('edit')) throw StateError('Change refused');
    await saving?.future;
    final index = history.indexWhere((m) => m.id == messageId);
    history[index] = _note(messageId, text, mine: true);
    notifyChat(chatId);
  }

  @override
  Future<void> reply(String chatId, String messageId, String text) async {
    if (refuse.contains('reply')) throw StateError('Reply refused');
    replies.add((chatId, messageId, text));
  }

  @override
  Future<void> deleteMessage(String chatId, String messageId, {bool forEveryone = false}) async {
    removed.add((chatId, messageId, forEveryone));
    if (refuse.contains('delete')) throw StateError('Delete refused');
    if (refuse.contains('provider')) {
      // Some adapters publish the refusal on the network itself.
      issue = 'Not allowed here';
    } else {
      issue = null;
      history.removeWhere((m) => m.id == messageId);
    }
    notifyChat(chatId);
  }
}

Finder _icon(String label) => find.byWidgetPredicate((w) => w is IconTap && w.label == label, description: label);
final _send = find.byKey(const ValueKey('composer-send'));
final _field = find.byType(EditableText);

void main() {
  late _Network n;
  late ListPhone phone;
  setUp(() {
    phone = ListPhone([])..install();
    n = _Network([_note('1', 'Old question'), _note('2', 'My answer', mine: true)]);
    Inbox.instance = Inbox.of([n]);
    addTearDown(() => Inbox.instance = null);
    addTearDown(n.dispose);
  });
  Future<void> open(
    WidgetTester t, {
    String? show,
    String? response,
    String? draft,
    bool transcript = false,
    AppState? state,
    double width = 480,
  }) async {
    final app = state ?? AppState();
    n.listStore = app;
    final sheet = await loadSheet(t);
    final tokens = transcript
        ? TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules])
        : sheet;
    await pumpScreen(
      t,
      tokens,
      InboxChatScreen(network: n, chatId: 'a', showMessage: show, response: response, draft: draft),
      app,
      size: Size(width, 960),
    );
  }

  Future<void> tap(WidgetTester t, Finder found) async {
    await t.ensureVisible(found);
    await t.tap(found);
    await settle(t);
  }

  Future<void> choose(WidgetTester t, String body, String label, {bool pointer = false}) async {
    final message = find.text(body).first;
    if (pointer) {
      await t.tap(message, buttons: kSecondaryButton);
    } else {
      await t.longPress(message);
    }
    await settle(t);
    await tap(t, find.text(label).last);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  Future<void> expire(WidgetTester t) async {
    await t.pump(const Duration(seconds: 6));
    await settle(t);
  }

  Future<void> type(WidgetTester t, String words) async {
    await t.enterText(_field, words);
    await settle(t);
  }

  String draft(WidgetTester t) => t.widget<EditableText>(_field).controller.text;

  testWidgets('cancelling deletion mid-animation restores a centered row and lets one later deletion finish', (
    t,
  ) async {
    final removed = ValueNotifier(false);
    addTearDown(removed.dispose);
    int deletions = 0;
    final row = Center(
      child: ValueListenableBuilder<bool>(
        valueListenable: removed,
        builder: (context, gone, _) => Poof(gone: gone, onDone: () => deletions++, child: const Text('Pending review')),
      ),
    );
    await pumpScreen(t, await loadSheet(t), row, AppState());
    final message = find.text('Pending review');
    final height = t.getSize(message).height;
    removed.value = true;
    await t.pump();
    await t.pump(const Duration(milliseconds: 110));
    removed.value = false;
    await settle(t);
    expect(deletions, 0);
    expect(t.getSize(message).height, height);
    removed.value = true;
    await settle(t);
    expect(deletions, 1);
    await close(t);
  });

  testWidgets('a late inbox refusal keeps the newer draft and offers the earlier text for copying', (t) async {
    final sending = n.saving = Completer<void>();
    n.refuse.add('send');
    await open(t, draft: 'Lost on the way');
    await tap(t, _send);
    await type(t, 'Continue editing');
    sending.complete();
    await settle(t);
    expect(draft(t), 'Continue editing');
    expect(n.sent, isEmpty);
    await tap(t, find.text('Copy unsent text'));
    expect(phone.copied, ['Lost on the way']);
    n.refuse.clear();
    await tap(t, _send);
    expect(n.sent, [('a', 'Continue editing')]);
    await close(t);
  });

  testWidgets('a missing result does not fall through to replying to another message', (t) async {
    await open(t, show: 'gone', response: 'Proposed');
    expect(find.text('This message is unavailable.'), findsOneWidget);
    expect(draft(t), isEmpty);
    expect(n.replies, isEmpty);
    await close(t);
  });
  testWidgets('a delayed reply uses the original message id and keeps both words and target after refusal', (t) async {
    await open(t, show: '1', response: 'Proposed');
    expect(draft(t), 'Proposed');
    expect(find.text('Replying to Ava'), findsOneWidget);
    n.refuse.add('reply');
    await tap(t, _send);
    expect(find.textContaining('Reply refused'), findsOneWidget);
    expect(draft(t), 'Proposed');
    n.refuse.clear();
    await expire(t);
    await tap(t, _send);
    expect(n.replies, [('a', '1', 'Proposed')]);
    expect(draft(t), isEmpty);
    expect(find.byType(InboxReplyBar), findsNothing);
    await close(t);
  });
  testWidgets('an open draft survives a proposed answer and a copy from the context menu', (t) async {
    await open(t, show: '1', response: 'Suggestion', draft: 'Typed instead');
    expect(draft(t), 'Typed instead');
    await choose(t, 'Old question', 'Copy', pointer: true);
    expect(phone.copied, ['Old question']);
    expect(find.byType(InboxReplyBar), findsNothing);
    await close(t);
  });
  testWidgets('editing from a reply restores its target and words on cancel and on save', (t) async {
    await open(t, draft: 'Answer draft');
    await choose(t, 'Old question', 'Reply');
    await choose(t, 'My answer', 'Edit');
    expect(draft(t), 'My answer');
    await tap(t, _icon('Stop editing'));
    expect(draft(t), 'Answer draft');
    expect(find.text('Replying to Ava'), findsOneWidget);
    await choose(t, 'My answer', 'Edit');
    await type(t, 'Edited once');
    await tap(t, _send);
    expect(n.edits, [('a', '2', 'Edited once')]);
    expect(draft(t), 'Answer draft');
    await tap(t, _send);
    expect(n.replies, [('a', '1', 'Answer draft')]);
    await close(t);
  });
  testWidgets('saving the unchanged network message never asks for a write', (t) async {
    await open(t, draft: 'Held');
    await choose(t, 'My answer', 'Edit');
    await tap(t, _send);
    expect(n.edits, isEmpty);
    expect(draft(t), 'Held');
    await close(t);
  });
  testWidgets('an edit refusal leaves words available and a later successful save restores the draft', (t) async {
    await open(t, draft: 'Held');
    await choose(t, 'My answer', 'Edit');
    await type(t, 'Latest edit');
    n.refuse.add('edit');
    await tap(t, _send);
    expect(find.textContaining('Change refused'), findsOneWidget);
    expect(draft(t), 'Latest edit');
    n.refuse.clear();
    await expire(t);
    await tap(t, _send);
    expect(draft(t), 'Held');
    expect(find.text('Latest edit'), findsOneWidget);
    await close(t);
  });
  testWidgets('a second save cannot race an in-flight edit or replace newer typing', (t) async {
    await open(t, draft: 'Held');
    final saving = n.saving = Completer<void>();
    await choose(t, 'My answer', 'Edit');
    await type(t, 'First change');
    await tap(t, _send);
    await tap(t, _send);
    await type(t, 'Newer change');
    saving.complete();
    await settle(t);
    expect(n.edits, [('a', '2', 'First change')]);
    expect(draft(t), 'Newer change');
    await tap(t, _send);
    expect(n.edits.last, ('a', '2', 'Newer change'));
    expect(draft(t), 'Held');
    await close(t);
  });

  for (final mode in ['provider', 'delete']) {
    testWidgets('a refused deletion ($mode) restores a visible row and a second delete works', (t) async {
      n.refuse.add(mode);
      await open(t);
      await choose(t, 'My answer', 'Delete for everyone');
      await settle(t);
      expect(t.takeException(), isNull);
      expect(n.removed, [('a', '2', true)]);
      expect(find.textContaining(mode == 'provider' ? 'Not allowed here' : 'Delete refused'), findsOneWidget);
      await expire(t);
      expect(find.text('My answer').hitTestable(), findsOneWidget);
      n.refuse.clear();
      await choose(t, 'My answer', 'Delete for me');
      await settle(t);
      expect(n.removed.last, ('a', '2', false));
      expect(find.text('My answer'), findsNothing);
      await close(t);
    });
  }

  for (final failure in ['load', 'read']) {
    testWidgets('the chat keeps cached history visible through a failed $failure request', (t) async {
      n.refuse.add(failure);
      await open(t);
      expect(t.takeException(), isNull);
      expect(find.text('Old question'), findsOneWidget);
      expect(find.textContaining(failure == 'load' ? 'History unavailable' : 'Read not accepted'), findsOneWidget);
      expect(n.read, isEmpty);
      n.refuse.clear();
      n.history.add(_note('3', 'Later note'));
      n.notifyChat('a');
      await settle(t);
      expect(n.read, ['a']);
      await close(t);
    });
  }

  testWidgets('SMS bubbles reached through the inbox open a quoted message and keep its separate attachments', (
    t,
  ) async {
    n = _Network([
      _note('1', 'Question'),
      InboxMessage(
        id: '3',
        date: DateTime(2026, 12, 12, 10, 3),
        mine: true,
        text: 'Two photos',
        replyTo: '1',
        replyText: 'Question',
        replySender: 'Ava',
        media: const [
          InboxMedia(kind: 'photo', fileId: 10, name: 'one.png', width: 140, height: 180),
          InboxMedia(kind: 'photo', fileId: 11, name: 'two.png', width: 140, height: 180),
          InboxMedia(kind: 'file', fileId: 12, name: 'report.pdf', size: 275),
        ],
      ),
    ], service: 'sms');
    Inbox.instance = Inbox.of([n]);
    addTearDown(n.dispose);
    await open(t);
    expect(find.text('Two photos'), findsOneWidget);
    expect(find.text('report.pdf'), findsOneWidget);
    final quote = find.byType(InboxQuote);
    expect(quote, findsOneWidget);
    await tap(t, quote);
    expect(find.text('Question'), findsWidgets);
    expect(n.sent, isEmpty);
    await choose(t, 'Two photos', 'Copy');
    expect(phone.copied, ['Two photos']);
    await close(t);
  });

  testWidgets('the context menu for an inbox video keeps its name and handles a missing download', (t) async {
    n.history.add(
      InboxMessage(
        id: '3',
        date: DateTime(2026, 12, 12, 10, 3),
        mine: false,
        text: 'One clip',
        media: const [InboxMedia(kind: 'video', fileId: 48, name: 'demo.mp4', duration: 72, width: 160, height: 90)],
      ),
    );
    await open(t);
    final video = find.byType(InboxMediaView);
    expect(video, findsOneWidget);
    expect(find.text('1:12'), findsOneWidget);
    await t.tap(video, buttons: kSecondaryButton);
    await settle(t);
    await tap(t, find.text('Copy file name'));
    expect(phone.copied, ['demo.mp4']);
    await expire(t);
    await t.tap(video, buttons: kSecondaryButton);
    await settle(t);
    await tap(t, find.text('Save file'));
    expect(find.text('File unavailable'), findsOneWidget);
    expect(n.sent, isEmpty);
    await close(t);
  });

  testWidgets('an inbox transcript holds the identity of each speaker and message', (t) async {
    await open(t, transcript: true);
    final lines = t.widgetList<MessageLine>(find.byType(MessageLine));
    expect(lines.firstWhere((m) => m.body == 'Old question').mine, isFalse);
    expect(lines.firstWhere((m) => m.body == 'My answer').mine, isTrue);
    await close(t);
  });
  testWidgets('sharing to the current inbox account cannot replace a draft or send after the page closes', (t) async {
    await open(t, state: chatWithVault(), draft: 'Unsent');
    await tap(t, find.byKey(const ValueKey('composer-vault')));
    final page = find.byType(VaultScreen);
    final chat = t.widget<VaultScreen>(page).chat!;
    expect(chat.destination, 'Ava (Telegram)');
    expect(chat.unencrypted, isFalse);
    expect(n.sent, isEmpty);
    await chat.send('Example text');
    Navigator.of(t.element(page)).pop();
    await settle(t);
    expect(n.sent, [('a', 'Example text')]);
    expect(draft(t), 'Unsent');
    await close(t);
    await expectLater(chat.send('No longer here'), throwsStateError);
    expect(n.sent, hasLength(1));
  });

  testWidgets('on a large display the adjacent thread can be closed without losing the main draft', (t) async {
    n.threads = true;
    n.history.add(_note('3', 'Adjacent reply', thread: '1'));
    await open(t, show: '3', response: 'Reply draft', draft: 'Main draft', width: 1380);
    expect(find.byType(InboxThreadPanel), findsOneWidget);
    expect(find.byType(InboxThreadScreen), findsNothing);
    expect(find.text('Reply draft'), findsOneWidget);
    expect(find.text('Main draft'), findsOneWidget);
    t.widget<InboxThreadPanel>(find.byType(InboxThreadPanel)).onClose();
    await settle(t);
    expect(find.byType(InboxThreadPanel), findsNothing);
    expect(draft(t), 'Main draft');
    expect(n.sent, isEmpty);
    await close(t);
  });

  testWidgets('a reply to an uncached root targets its original id rather than the visible reply', (t) async {
    n.threads = true;
    n.history.add(_note('4', 'Last part', thread: 'missing'));
    await open(t, show: '4', response: 'Answer the original');
    expect(find.text('Last part'), findsOneWidget);
    await tap(t, _send);
    expect(n.replies, [('a', 'missing', 'Answer the original')]);
    await close(t);
  });

  testWidgets(
    'opening an older reply holds back newer replies until requested and handles deletion errors in the thread',
    (t) async {
      n.threads = true;
      n.history.addAll([_note('3', 'First part', thread: '1'), _note('4', 'My next reply', thread: '1', mine: true)]);
      await open(t, show: '3');
      expect(find.text('First part'), findsOneWidget);
      expect(find.text('My next reply'), findsNothing);
      await tap(t, find.text('Show newer replies'));
      expect(find.text('My next reply'), findsOneWidget);
      n.refuse.add('delete');
      await choose(t, 'My next reply', 'Delete for everyone');
      await settle(t);
      expect(n.removed, [('a', '4', true)]);
      expect(find.textContaining('Delete refused'), findsOneWidget);
      await expire(t);
      expect(find.text('My next reply').hitTestable(), findsOneWidget);
      n.refuse.clear();
      await choose(t, 'My next reply', 'Delete for me');
      await settle(t);
      expect(n.removed.last, ('a', '4', false));
      expect(find.text('My next reply'), findsNothing);
      expect(find.text('First part'), findsOneWidget);
      await close(t);
    },
  );

  testWidgets('following a reply opens the right root and fills only the thread composer', (t) async {
    n.threads = true;
    n.history.add(_note('3', 'Follow up', thread: '1'));
    await open(t, show: '3', response: 'Thread draft');
    expect(find.byType(InboxThreadScreen), findsOneWidget);
    expect(find.text('Thread draft'), findsOneWidget);
    expect(find.text('Follow up'), findsOneWidget);
    await tap(t, _send);
    expect(n.replies, [('a', '1', 'Thread draft')]);
    await close(t);
  });
}
