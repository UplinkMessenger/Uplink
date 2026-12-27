// Threads in Discord and Slack (lib/ui/inbox/inbox_thread.dart): opening, starting, replying and reading them, with the
// helper's events arriving late, twice or out of order. Nothing may cross from one workspace into another.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/alerts.dart';
import 'package:ghost_messaging/inbox/chat_links.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/merged_chats.dart';
import 'package:ghost_messaging/inbox/threads.dart';
import 'package:ghost_messaging/ui/inbox/inbox_thread.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/chat/paste_images.dart';
import 'package:ghost_messaging/ui/workspace/workspace_pages.dart';
import 'package:ghost_messaging/plugins/workspace_access.dart';

import '../../inbox/inbox_account_helper_test.dart' show FakeHelper, msg, settle;
import '../../support/list_harness.dart' as ui;
import '../../inbox/map_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late AppState app;
  const channel = 'T2-C1';
  const root = '1700000001.000000';
  const child = '1700000002.000000';
  const sentAt = 1700000001000;

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (_) async => null,
    );
    dir = Directory.systemTemp.createTempSync('uplink-probe-');
    app = AppState();
    ChatLinks.reset(app);
    MergedChats.reset();
  });
  tearDown(() {
    Inbox.instance = null;
    ChatLinks.reset();
    MergedChats.reset();
    dir.deleteSync(recursive: true);
  });

  Future<(AccountHelper, FakeHelper)> start(HelperService service, {bool threadActions = false}) async {
    final wire = FakeHelper()..linked = true;
    wire.answer = (request) => switch (request['op']) {
      'workspaces' =>
        service == slackService
            ? [
                {'id': 'T1', 'name': 'One', 'me': 'me-1', 'connected': true},
                {'id': 'T2', 'name': 'Two', 'me': 'U2', 'connected': true},
              ]
            : [
                {'id': '10', 'name': 'Server', 'me': 'me-1', 'connected': true},
              ],
      'chats' => [],
      'send' => {'id': '9001', 'ts': sentAt + 3000},
      // Stop at dispatch. No file is opened, copied or transmitted.
      'send_media' => throw StateError('Stopped by the probe'),
      _ => null,
    };
    final network = AccountHelper(service, link: () async => wire.lines, folder: '${dir.path}/${service.id}');
    await network.start(app);
    expect(network.state, InboxState.ready);
    wire.event({
      'ev': 'linked',
      'linked': true,
      'conversation_v2': true,
      'thread_actions': threadActions,
      'connected': true,
      'me': 'me-1',
      'name': 'Matt',
      'handle': 'matt',
    });
    for (var i = 0; i < 8; i++) {
      await Future<void>.value();
    }
    return (network, wire);
  }

  const parent = 'guild:10:100';
  const thread = 'guild:10:201';
  const textChannel = {
    'ev': 'chat',
    'id': parent,
    'team': '10',
    'kind': 'channel',
    'title': '#work',
    'name': 'work',
    'member': true,
    'group': true,
    'can_send': true,
    'can_start_thread': true,
    'can_browse_threads': true,
  };
  const childChat = {
    'id': thread,
    'team': '10',
    'title': 'Project',
    'name': 'Project',
    'kind': 'channel',
    'group': true,
    'member': true,
    'can_send': true,
    'thread': true,
    'parent': parent,
    'parent_name': 'work',
  };
  const archived = {'kind': 'thread', 'id': '201', 'name': 'Project', 'parent': '100', 'archived': true, 'can_reopen': true};

  test('Discord thread actions require the negotiated helper, original workspace and exact child', () async {
    final (old, legacy) = await start(discordService);
    legacy.event(textChannel);
    await settle();
    await expectLater(old.startDiscordThread(parent, 'Project', epoch: old.accessEpoch), throwsStateError);
    expect(legacy.ops, isNot(contains('start_thread')));
    old.dispose();
    final (n, w) = await start(discordService, threadActions: true);
    addTearDown(n.dispose);
    w.event(textChannel);
    w.event({...msg(parent, '201', 'Original'), 'group': true});
    await settle();
    final epoch = n.accessEpoch;
    for (final title in ['  ', 'a' * 101, 'line\nbreak']) {
      await expectLater(n.startDiscordThread(parent, title, epoch: epoch), throwsStateError);
    }
    await expectLater(n.startDiscordThread('100', 'Project', epoch: epoch), throwsStateError);
    await expectLater(n.startDiscordThread(parent, 'Project', message: '404', epoch: epoch), throwsStateError);
    expect(w.ops, isNot(contains('start_thread')));
    expect(w.ops, isNot(contains('start_message_thread')));
    w.answer = (r) => {...childChat, 'team': '11', 'id': 'guild:11:201'};
    await expectLater(n.reopenDiscordThread(parent, '201', epoch: epoch), throwsStateError);
    expect(n.chatById('guild:11:201'), isNull);
    w.answer = (r) => childChat;
    final created = n.startDiscordThread(parent, '  Project  ', epoch: epoch);
    await expectLater(n.startDiscordThread(parent, 'Project', epoch: epoch), throwsStateError);
    expect(await created, thread);
    final request = w.asked.singleWhere((r) => r['op'] == 'start_thread');
    expect(request['target'], isNull);
    expect(request['name'], 'Project');
    expect(request['actor'], 'me-1');
    expect(request['to'], parent);
    w.event({'ev': 'left', 'chat': thread});
    await settle();
    await expectLater(n.reopenDiscordThread(parent, '201', epoch: epoch), throwsStateError);
    expect(n.chatById(thread), isNull);
    expect(w.ops.where((op) => op == 'reopen_thread'), hasLength(1));
    expect(await n.reopenDiscordThread(parent, '201', epoch: n.accessEpoch), thread);
    expect(n.accessRevoked(thread), isFalse);
  });

  test('Discord ignores a late child after the server is turned off', () async {
    final (n, w) = await start(discordService, threadActions: true);
    addTearDown(n.dispose);
    w.event(textChannel);
    await settle();
    final epoch = n.accessEpoch;
    w.answer = (r) {
      if (r['op'] == 'reopen_thread') {
        n.setSynced('10', false);
        return childChat;
      }
      return null;
    };
    await expectLater(n.reopenDiscordThread(parent, '201', epoch: epoch), throwsStateError);
    expect(n.chatById(thread), isNull);
    expect(n.discordThreadWorkspace(parent, epoch), isNull);
    expect(w.ops.where((op) => op == 'reopen_thread'), hasLength(1));
  });

  testWidgets('Discord Start thread keeps the name on refusal, then opens the confirmed child', (tester) async {
    final (n, w) = await start(discordService, threadActions: true);
    Inbox.instance = Inbox.of([n]);
    w.event(textChannel);
    w.event({...msg(parent, '201', 'Original question'), 'group': true});
    await tester.pump();
    var denied = true;
    w.answer = (r) => switch (r['op']) {
      'start_message_thread' => denied ? throw StateError('Permission denied') : childChat,
      'history' => {'messages': []},
      _ => null,
    };
    final sheet = await ui.loadSheet(tester);
    await ui.pumpScreen(tester, sheet, InboxChatScreen(network: n, chatId: parent), app);
    await ui.settle(tester);
    await tester.longPress(find.text('Original question').last);
    await ui.settle(tester);
    await tester.tap(find.text('Start thread'));
    await ui.settle(tester);
    final input = find.descendant(of: find.byKey(const ValueKey('discord-thread-name')), matching: find.byType(EditableText));
    final submit = find.byKey(const ValueKey('discord-thread-submit'));
    await tester.enterText(input, 'Project');
    await ui.settle(tester);
    expect(w.ops, isNot(contains('start_message_thread')));
    await tester.showKeyboard(input);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await ui.settle(tester);
    expect(find.text('Permission denied'), findsOneWidget);
    expect(tester.widget<EditableText>(input).controller.text, 'Project');
    denied = false;
    await tester.tap(submit);
    await ui.settle(tester);
    expect(tester.widget<InboxChatScreen>(find.byType(InboxChatScreen).last).chatId, thread);
    expect(n.childThread(parent, '201'), thread);
    expect(n.threadOrigin(thread), (parent, '201'));
    await tester.tap(find.text('Back to original'));
    await ui.settle(tester);
    expect(tester.widget<InboxChatScreen>(find.byType(InboxChatScreen).last).chatId, parent);
    expect(find.text('Original question'), findsWidgets);
    await tester.tap(find.text('Open thread'));
    await ui.settle(tester);
    expect(tester.widget<InboxChatScreen>(find.byType(InboxChatScreen).last).chatId, thread);
    expect(w.ops.where((op) => op == 'start_message_thread'), hasLength(2));
    final request = w.asked.lastWhere((r) => r['op'] == 'start_message_thread');
    expect((request['to'], request['team'], request['target'], request['name']), (parent, '10', '201', 'Project'));
    expect(w.ops, isNot(contains('send')));
    await tester.pumpWidget(const SizedBox.shrink());
    n.dispose();
    await ui.settle(tester);
  });

  testWidgets('a completed thread request cannot pop a newer page above the confirmation', (tester) async {
    final (n, w) = await start(discordService, threadActions: true);
    addTearDown(n.dispose);
    Inbox.instance = Inbox.of([n]);
    w.event(textChannel);
    await tester.pump();
    await ui.pumpScreen(tester, await ui.loadSheet(tester), const Text('Room'), app);
    showWorkspaceChannelMenu(tester.element(find.text('Room')), n, parent);
    await ui.settle(tester);
    await tester.tap(find.text('Start thread'));
    await ui.settle(tester);
    final input = find.descendant(of: find.byKey(const ValueKey('discord-thread-name')), matching: find.byType(EditableText));
    final submit = find.byKey(const ValueKey('discord-thread-submit'));
    await tester.enterText(input, 'Project');
    await ui.settle(tester);
    final nav = Navigator.of(tester.element(submit));
    w.answer = (r) {
      if (r['op'] == 'start_thread') {
        nav.push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => const Text('Incoming call')));
        return childChat;
      }
      return null;
    };
    await tester.tap(submit);
    await ui.settle(tester);
    expect(find.text('Incoming call'), findsOneWidget);
    expect(n.channelOf(thread)?.name, 'Project');
    nav.pop();
    await ui.settle(tester);
    expect(tester.widget<EditableText>(input).controller.text, 'Project');
    expect(w.ops.where((op) => op == 'start_thread'), hasLength(1));
    await n.flush();
    await tester.pumpWidget(const SizedBox.shrink());
    await ui.settle(tester);
  });

  testWidgets('Discord private threads use a separate action in the channel menu', (tester) async {
    final (n, w) = await start(discordService, threadActions: true);
    Inbox.instance = Inbox.of([n]);
    w.event({...textChannel, 'can_start_thread': false, 'can_start_private_thread': true});
    await tester.pump();
    w.answer = (r) => switch (r['op']) {
      'start_private_thread' => {...childChat, 'kind': 'private'},
      'history' => {'messages': []},
      _ => null,
    };
    final sheet = await ui.loadSheet(tester);
    await ui.pumpScreen(tester, sheet, const Text('Room'), app);
    showWorkspaceChannelMenu(tester.element(find.text('Room')), n, parent);
    await ui.settle(tester);
    expect(find.text('Start thread'), findsNothing);
    await tester.tap(find.text('Start private thread'));
    await ui.settle(tester);
    expect(find.textContaining('Only invited members'), findsOneWidget);
    await tester.enterText(
      find.descendant(of: find.byKey(const ValueKey('discord-thread-name')), matching: find.byType(EditableText)),
      'Project',
    );
    await ui.settle(tester);
    await tester.tap(find.byKey(const ValueKey('discord-thread-submit')));
    await ui.settle(tester);
    expect(w.ops, isNot(contains('start_thread')));
    expect(w.ops, contains('start_private_thread'));
    expect(n.channelOf(thread)?.private, isTrue);
    expect(tester.widget<InboxChatScreen>(find.byType(InboxChatScreen).last).chatId, thread);
    await tester.pumpWidget(const SizedBox.shrink());
    n.dispose();
    await ui.settle(tester);
  });

  testWidgets('Discord directory opens forums outside the app and browses only their public archives', (tester) async {
    final (n, w) = await start(discordService, threadActions: true);
    addTearDown(n.dispose);
    final links = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method != 'openLink') return null;
      links.add(call.arguments['url'] as String);
      return true;
    });
    w.event(textChannel);
    await tester.pump();
    w.answer = (r) => switch (r['op']) {
      'thread_directory' => [
        {'kind': 'forum', 'id': '100', 'name': 'Forum', 'can_browse_threads': true},
        {'kind': 'thread', 'id': '125', 'name': 'Restricted', 'archived': true},
      ],
      'archived_threads' => {'threads': [archived]},
      _ => null,
    };
    await ui.pumpScreen(tester, await ui.loadSheet(tester), DiscordThreadDirectory(network: n, team: n.workspaceOf(parent)!), app);
    await ui.settle(tester);
    await tester.tap(find.text('Forum in Discord'));
    await tester.tap(find.text('Restricted'));
    await ui.settle(tester);
    expect(links, ['https://discord.com/channels/10/100']);
    expect(w.ops, isNot(contains('reopen_thread')));
    await tester.tap(find.text('Archived posts in Forum'));
    await ui.settle(tester);
    final request = w.asked.singleWhere((r) => r['op'] == 'archived_threads');
    expect((request['to'], request['private']), (parent, false));
    expect(find.text('Joined private'), findsNothing);
    expect(find.text('Project'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await ui.settle(tester);
  });

  testWidgets('confirmed directory reopen refreshes the listing and opens a member thread locally', (tester) async {
    final (n, w) = await start(discordService, threadActions: true);
    addTearDown(n.dispose);
    Inbox.instance = Inbox.of([n]);
    w.event(textChannel);
    await tester.pump();
    w.answer = (r) => switch (r['op']) {
      'thread_directory' => [if (w.ops.contains('reopen_thread')) {...archived, 'archived': false} else archived],
      'reopen_thread' => childChat,
      'history' => {'messages': []},
      _ => null,
    };
    await ui.pumpScreen(tester, await ui.loadSheet(tester), DiscordThreadDirectory(network: n, team: n.workspaceOf(parent)!), app);
    await ui.settle(tester);
    await tester.tap(find.text('Reopen'));
    await ui.settle(tester);
    expect(w.ops, isNot(contains('reopen_thread')));
    await tester.tap(find.byKey(const ValueKey('discord-thread-submit')));
    await ui.settle(tester);
    final opened = find.byType(InboxChatScreen);
    expect(tester.widget<InboxChatScreen>(opened).chatId, thread);
    expect(w.ops.where((o) => o == 'thread_directory'), hasLength(2));
    Navigator.of(tester.element(opened)).pop();
    await ui.settle(tester);
    await tester.tap(find.text('Project'));
    await ui.settle(tester);
    expect(tester.widget<InboxChatScreen>(opened).chatId, thread);
    expect(w.ops.where((o) => o == 'reopen_thread'), hasLength(1));
    expect(w.ops, isNot(contains('send')));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2)); // kept
    await ui.settle(tester);
  });

  testWidgets('Discord activity attributes replies to a starter only while its thread is public', (tester) async {
    final (n, w) = await start(discordService);
    w.event(textChannel);
    w.event({'ev': 'chat', ...childChat});
    w.event({...msg(parent, '201', 'Original'), 'mine': true, 'group': true});
    w.event({...msg(thread, '301', 'Follow-up'), 'group': true});
    await tester.pump();
    await ui.pumpScreen(tester, await ui.loadSheet(tester), WorkspaceActivity(network: n, team: n.workspaceOf(parent)!), app);
    await ui.settle(tester);
    await tester.tap(find.text('Replies to me'));
    await ui.settle(tester);
    expect(find.text('Follow-up'), findsOneWidget);
    w.event({'ev': 'chat', ...childChat, 'kind': 'private'});
    await ui.settle(tester);
    expect(n.threadOrigin(thread), isNull);
    expect(find.text('Follow-up'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    n.dispose();
    await ui.settle(tester);
  });

  testWidgets('a failed public archive can be retried and distinguished from an empty listing', (tester) async {
    final (n, w) = await start(discordService, threadActions: true);
    addTearDown(n.dispose);
    w.event(textChannel);
    await tester.pump();
    var available = false;
    w.answer = (r) => switch (r['op']) {
      'archived_threads' => available ? {'threads': []} : throw StateError('Archive temporarily offline'),
      _ => null,
    };
    await ui.pumpScreen(tester, await ui.loadSheet(tester), DiscordArchivePage(
      network: n,
      parent: parent,
      title: 'Work',
      includePrivate: false,
    ), app);
    await ui.settle(tester);
    expect(find.text('Archive temporarily offline'), findsOneWidget);
    expect(find.text('No archived threads here.'), findsNothing);
    available = true;
    await tester.tap(find.text('Retry'));
    await ui.settle(tester);
    expect(find.text('Archive temporarily offline'), findsNothing);
    expect(find.text('No archived threads here.'), findsOneWidget);
    expect(w.ops.where((op) => op == 'archived_threads'), hasLength(2));
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('Discord archives are paged and a reopen requires confirmation without sending text', (tester) async {
    final (n, w) = await start(discordService, threadActions: true);
    Inbox.instance = Inbox.of([n]);
    w.event(textChannel);
    await tester.pump();
    w.answer = (r) => switch (r['op']) {
      'archived_threads' when r['private'] == true => {
        'threads': [
          archived,
          {...archived, 'id': '203', 'name': 'By invitation', 'private': true},
        ],
      },
      'archived_threads' =>
        r['cursor'] == null
            ? {
                'threads': [
                  {...archived, 'id': '200', 'name': 'Closed', 'can_reopen': false, 'locked': true},
                  {...archived, 'id': '202', 'parent': '101', 'name': 'Other channel'},
                ],
                'next': 'next-page',
              }
            : {
                'threads': [archived],
              },
      'reopen_thread' => childChat,
      'history' => {'messages': []},
      _ => null,
    };
    final sheet = await ui.loadSheet(tester);
    await ui.pumpScreen(tester, sheet, const Text('Room'), app);
    showWorkspaceChannelMenu(tester.element(find.text('Room')), n, parent);
    await ui.settle(tester);
    expect(find.text('Start thread'), findsOneWidget);
    expect(find.text('Start private thread'), findsNothing);
    await tester.tap(find.text('Archived threads'));
    await ui.settle(tester);
    await tester.tap(find.text('Joined private'));
    await ui.settle(tester);
    expect(find.text('By invitation'), findsOneWidget);
    expect(find.text('Project'), findsNothing);
    await tester.tap(find.text('Public'));
    await ui.settle(tester);
    expect(find.text('By invitation'), findsNothing);
    expect(find.text('Other channel'), findsNothing);
    expect(find.text('Locked'), findsOneWidget);
    expect(find.text('Reopen'), findsNothing);
    await tester.tap(find.text('Load more'));
    await ui.settle(tester);
    expect(w.asked.lastWhere((r) => r['op'] == 'archived_threads')['cursor'], 'next-page');
    await tester.tap(find.text('Reopen'));
    await ui.settle(tester);
    await tester.tap(find.text('Cancel'));
    await ui.settle(tester);
    expect(w.ops, isNot(contains('reopen_thread')));
    await tester.tap(find.text('Reopen'));
    await ui.settle(tester);
    await tester.tap(find.byKey(const ValueKey('discord-thread-submit')));
    await ui.settle(tester);
    final operation = w.asked.singleWhere((r) => r['op'] == 'reopen_thread');
    expect((operation['target'], operation['to'], operation['team']), ('201', parent, '10'));
    expect(w.ops, isNot(contains('send')));
    expect(tester.widget<InboxChatScreen>(find.byType(InboxChatScreen).last).chatId, thread);
    await tester.pumpWidget(const SizedBox.shrink());
    n.dispose();
    await ui.settle(tester);
  });

  test('Slack thread, mention, alert and read targets', () async {
    final (n, wire) = await start(slackService);
    addTearDown(n.dispose);
    wire.event({'ev': 'chat', 'id': channel, 'title': '#release', 'group': true, 'team': 'T2', 'kind': 'channel', 'member': true});
    wire.event({
      ...msg(channel, root, 'Build ready', ts: sentAt),
      'group': true,
      'replies': 42,
      'reply_users': ['U3'],
      'last_reply': sentAt + 1000,
    });
    await settle();
    expect(n.workspaceOf(channel)?.me, 'U2');
    final messages = <InboxAlert>[];
    final inbox = Inbox.of([n]);
    final alerts = InboxAlerts(
      notify: messages.add,
      cancel: (_) {},
      keepAlive: (_) {},
      inFront: () => false,
      now: () => DateTime.fromMillisecondsSinceEpoch(sentAt - 100),
    );
    alerts.check(n, inbox);
    final before = InboxThreads.of(n.messagesOf(channel)).lineOf(root);
    wire.event({
      ...msg(channel, child, '@Sam Lee check this', ts: sentAt + 1000),
      'group': true,
      'thread': root,
      'quote': {'id': root},
      'mentions': ['U2'],
      'entities': [
        {'start': 0, 'length': 8, 'user': 'U2'},
      ],
    });
    await settle();
    alerts.check(n, inbox);
    final rows = n.messagesOf(channel);
    final split = InboxThreads.of(rows);
    expect(rows.map((m) => m.id), containsAll([root, child]));
    expect(before?.count, 42);
    expect(split.lineOf(root)?.count, 42);
    expect(rows.last.mentions.single.user, 'U2');
    expect(n.channelOf(channel)?.mentions, 1);
    expect(messages.single.body, '@Sam Lee check this');
    expect(InboxAlerts.destination(messages.single.key), ('slack:$channel', child, root));
    expect(InboxAlerts.destination('discord:guild:10:200'), ('discord:guild:10:200', null, null));
    await n.markRead(channel);
    expect(wire.asked.lastWhere((r) => r['op'] == 'read')['upto'], root);
    expect(n.channelOf(channel)?.unread, 1);
    await n.readThread(channel, root, child);
    expect(n.channelOf(channel)?.unread, 0);
    expect(wire.asked.last['op'], 'thread_read');
    await n.replyInThread(channel, root, 'On it');
    expect(n.messagesOf(channel).last.senderId, 'U2');
    expect(n.canSendFilesInThreads, isTrue);
  });

  for (final service in [slackService, discordService]) {
    test('${service.id} keeps one visible row when the echo beats the send result', () async {
      final (n, wire) = await start(service);
      addTearDown(n.dispose);
      // Finish the linked event's workspace and chat turns before observing a send.
      // A workspace list notification has no pending message.
      await settle();
      final chat = service == slackService ? channel : parent;
      final counts = <int>[];
      InboxMessage? first;
      n.addListener(() {
        counts.add(n.messagesOf(chat).length);
        first ??= n.messagesOf(chat).firstOrNull;
      });
      wire.answer = (r) {
        if (r['op'] != 'send') return null;
        wire.event({...msg(chat, '41', 'Hi Sam!', ts: sentAt, mine: true), 'pinned': true});
        return {'id': '41', 'ts': sentAt};
      };
      await n.send(chat, 'Hi Sam');
      await settle();
      final pending = first!;
      expect(pending.state, 'sending');
      expect(counts, everyElement(1));
      final sent = n.messagesOf(chat).single;
      expect((sent.id, sent.rowId, sent.state, sent.text, sent.pinned), ('41', pending.rowId, 'sent', 'Hi Sam!', true));
      wire.event(msg(chat, '41', 'Hi Sam!', ts: sentAt, mine: true));
      await settle();
      expect(n.messagesOf(chat).single.rowId, pending.rowId);
    });
  }

  test('Slack workspace read includes uncached channels, DMs and each thread, only in this team', () async {
    final (n, wire) = await start(slackService);
    addTearDown(n.dispose);
    wire.answer = (r) => r['op'] == 'channels' ? [
      {'id': 'T2-C9', 'member': true, 'name': 'daily', 'unread': 3, 'mentions': 2, 'last': sentAt},
      {'id': 'T2-C8', 'member': false, 'name': 'other', 'unread': 2},
    ] : null;
    await n.channels('T2', all: true);
    wire.event({'ev': 'chat', 'id': 'T2-D1', 'team': 'T2', 'kind': 'dm', 'unread': 1});
    wire.event({'ev': 'chat', 'id': 'T1-D1', 'team': 'T1', 'kind': 'dm', 'unread': 2});
    wire.event({...msg(channel, root, 'Root', ts: sentAt), 'group': true});
    wire.event({...msg(channel, child, 'Reply'), 'thread': root});
    wire.event({...msg(channel, '1700000004.000000', 'Later'), 'thread': root});
    wire.event({...msg(channel, '1700000006.000000', 'Different'), 'thread': '1700000005.000000'});
    await settle();
    expect(n.unreadInWorkspace('T2'), unorderedEquals([channel, 'T2-D1', 'T2-C9']));
    await n.markWorkspaceRead('T2');
    await settle();
    expect(n.unreadInWorkspace('T2'), isEmpty);
    expect(n.chatById('T1-D1')?.unread, 2);
    final reads = wire.asked.where((r) => r['op'] == 'read');
    expect(reads.map((r) => (r['to'], r['upto'], r['paged'])),
        unorderedEquals([(channel, root, true), ('T2-C9', null, null), ('T2-D1', null, null)]));
    expect(wire.asked.where((r) => r['op'] == 'thread_read').map((r) => r['upto']),
        unorderedEquals(['1700000004.000000', '1700000006.000000']));
    wire.event({'ev': 'chat', 'id': 'T2-C9', 'unread': 3, 'mentions': 2, 'last': sentAt});
    await settle();
    expect(n.channelOf('T2-C9')?.mentions, 0);
    expect(n.unreadInWorkspace('T2'), isEmpty);
    wire.event(msg('T2-C9', child, 'Next', ts: sentAt + 1000));
    await settle();
    wire.event({'ev': 'receipt', 'chat': 'T2-C9', 'from': 'U2', 'id': root, 'ts': sentAt, 'kind': 'read'});
    await settle();
    expect(n.channelOf('T2-C9')?.unread, 1);
  });

  test('opening Slack refreshes an old full cache and acknowledges the displayed timeline', () async {
    final (n, wire) = await start(slackService);
    addTearDown(n.dispose);
    for (var i = 0; i < 20; i++) {
      wire.event(msg(channel, 'm$i', 'Earlier', ts: sentAt - 100 + i));
    }
    wire.event({'ev': 'chat', 'id': channel, 'kind': 'channel', 'team': 'T2', 'unread': 1, 'last': sentAt});
    await settle();
    wire.answer = (r) => r['op'] == 'history' ? {
      'messages': [msg(channel, root, 'Latest', ts: sentAt)],
    } : null;
    await Future.wait([n.load(channel), n.load(channel)]);
    expect(wire.ops.where((op) => op == 'history'), hasLength(1));
    wire.event({...msg(channel, child, 'Visible reply'), 'thread': 'missing'});
    wire.event({...msg(channel, '1700000003.000000', 'Hidden reply'), 'thread': root});
    await settle();
    await n.markSlackTimelineRead(channel);
    expect(wire.asked.singleWhere((r) => r['op'] == 'read')['upto'], root);
    expect(wire.asked.singleWhere((r) => r['op'] == 'thread_read')['upto'], child);
    expect(n.messagesOf(channel).where((m) => m.unreadReply).single.text, 'Hidden reply');
  });

  testWidgets('an open Slack channel reads a late count and refreshes after a missed message event', (tester) async {
    final (n, wire) = await start(slackService);
    Inbox.instance = Inbox.of([n]);
    wire.event({'ev': 'chat', 'id': channel, 'team': 'T2', 'kind': 'channel', 'group': true, 'title': '#release'});
    await tester.pump();
    var latest = msg(channel, root, 'First', ts: sentAt);
    wire.answer = (r) => r['op'] == 'history' ? {'messages': [latest]} : null;
    await ui.pumpScreen(tester, await ui.loadSheet(tester), InboxChatScreen(network: n, chatId: channel), app);
    expect(find.text('First'), findsOneWidget);
    wire.event({'ev': 'chat', 'id': channel, 'unread': 1, 'last': sentAt});
    await ui.settle(tester);
    expect(n.channelOf(channel)?.unread, 0);
    latest = msg(channel, child, 'Back online', ts: sentAt + 1000);
    wire.event({'ev': 'chat', 'id': channel, 'unread': 1, 'last': sentAt + 1000});
    await ui.settle(tester);
    expect(find.text('Back online'), findsOneWidget);
    expect(n.channelOf(channel)?.unread, 0);
    expect(wire.asked.where((r) => r['op'] == 'read').map((r) => r['upto']), [root, child]);
    await tester.pumpWidget(const SizedBox.shrink());
    n.dispose();
  });

  test('Same text in two Slack threads, second echo arrives first', () async {
    final (n, wire) = await start(slackService);
    addTearDown(n.dispose);
    const other = '1700000003.000000';
    wire.event(msg(channel, root, 'First', ts: sentAt));
    wire.event(msg(channel, other, 'Second', ts: sentAt + 2000));
    await settle();
    var calls = 0;
    wire.answer = (r) {
      if (r['op'] != 'send') return null;
      calls++;
      if (calls == 2) {
        // An own-message event can arrive before either send response.
        wire.event({
          ...msg(channel, '1700000005.000000', 'OK', ts: sentAt + 4000, mine: true),
          'quote': {'id': other},
          'thread': other,
        });
      }
      return {'id': '170000000${3 + calls}.000000', 'ts': sentAt + (2 + calls) * 1000};
    };
    await Future.wait([n.replyInThread(channel, root, 'OK'), n.replyInThread(channel, other, 'OK')]);
    await settle();
    expect(calls, 2);
    expect(
      n.messagesOf(channel).where((m) => m.mine).map((m) => (m.id, m.thread)),
      unorderedEquals([('1700000004.000000', root), ('1700000005.000000', other)]),
    );
  });

  test('Slack history, edits and reactions', () async {
    final (n, wire) = await start(slackService);
    addTearDown(n.dispose);
    wire.answer = (r) => r['op'] == 'history'
        ? {
            'messages': [
              {
                ...msg(channel, root, 'Build ready', ts: sentAt),
                'edited': true,
                'reactions': [
                  {'from': 'U3', 'emoji': '👍'},
                  {'from': 'U3', 'emoji': '🎉'},
                ],
              },
              for (var i = 1; i <= 19; i++)
                {
                  ...msg(channel, '1700000001.0000${i.toString().padLeft(2, '0')}', 'Next $i', ts: sentAt),
                  'thread': root,
                  'quote': {'id': root},
                },
            ],
          }
        : null;
    await n.load(channel);
    final rows = n.messagesOf(channel);
    expect(rows.length, 20);
    final first = rows.singleWhere((m) => m.id == root);
    expect(first.edited, isTrue);
    expect(first.reactions, hasLength(2));
    await n.load(channel);
    expect(wire.ops.where((op) => op == 'history'), hasLength(2));
  });

  testWidgets('Open a partially cached Slack thread and simulate a refused reply', (tester) async {
    final (n, wire) = await start(slackService);
    Inbox.instance = Inbox.of([n]);
    wire.event({'ev': 'chat', 'id': channel, 'title': '#release', 'group': true, 'team': 'T2', 'kind': 'channel', 'member': true});
    wire.event({...msg(channel, root, 'Build ready', ts: sentAt), 'group': true, 'replies': 42});
    wire.event({
      ...msg(channel, child, 'First reply', ts: sentAt + 1000),
      'group': true,
      'thread': root,
      'quote': {'id': root},
    });
    await tester.pump();
    wire.answer = (r) => r['op'] == 'thread' ? throw StateError('Temporary error') : null;
    final sheet = await ui.loadSheet(tester);
    await ui.pumpScreen(tester, sheet, InboxThreadScreen(network: n, chatId: channel, root: n.messagesOf(channel).first, chat: '#release'), app);
    await ui.settle(tester);
    expect(find.text('First reply'), findsOneWidget);
    expect(wire.ops.where((op) => op == 'thread'), hasLength(1));
    expect(find.text('Could not load replies · Retry'), findsOneWidget);
    wire.answer = (r) => r['op'] == 'thread' ? {'messages': [], 'next': 'page-two'} : null;
    await tester.tap(find.text('Could not load replies · Retry'));
    await ui.settle(tester);
    expect(find.text('Load more replies'), findsOneWidget);
    wire.answer = (r) => r['op'] == 'send' ? throw StateError('restricted_action') : null;
    final field = find.byType(EditableText);
    await tester.enterText(field, 'Try again');
    await ui.settle(tester);
    await tester.tap(find.byKey(const ValueKey('composer-send')));
    await ui.settle(tester);
    expect(wire.ops, contains('send'));
    expect(tester.widget<EditableText>(field).controller.text, 'Try again');
    expect(n.messagesOf(channel).last.state, 'failed');
    await tester.pumpWidget(const SizedBox.shrink());
    n.dispose();
    await ui.settle(tester);
  });

  test('Slack media keeps the root across a partial upload and an id-less acknowledgement', () async {
    final (n, w) = await start(slackService);
    addTearDown(n.dispose);
    w.event(msg(channel, root, 'Root'));
    w.event({...msg(channel, child, 'Child'), 'thread': root});
    await settle();
    var received = 0;
    w.answer = (r) {
      if (r['op'] != 'send_media') return null;
      if (received == 1) throw StateError('Upload rejected');
      return {'id': ''};
    };
    await expectLater(
      n.sendFiles(channel, ['one.txt', 'two.txt'], target: child, caption: 'Hi', acceptedFile: () => received++),
      throwsStateError,
    );
    final requests = w.asked.where((r) => r['op'] == 'send_media');
    expect(received, 1);
    expect(requests.map((r) => (r['quote'] as Map)['id']), [root, root]);
    expect(requests.map((r) => r['text']), ['', 'Hi']);
    expect(n.messagesOf(channel), hasLength(2));
  });

  test('Linked Slack reply survives a Discord arrival and fails after unlink', () async {
    final (n, w) = await start(slackService);
    final (d, dw) = await start(discordService);
    Inbox.instance = Inbox.of([n, d]);
    addTearDown(n.dispose);
    addTearDown(d.dispose);
    w.event({'ev': 'chat', 'id': 'T1-D1', 'title': 'Sam', 'group': false, 'team': 'T1', 'kind': 'dm'});
    dw.event({'ev': 'chat', 'id': '100', 'title': 'Sam', 'group': false});
    w.event(msg('T1-D1', root, 'Hello', ts: sentAt));
    await settle();
    final chat = ChatLinks.instance.link('discord:100', 'slack:T1-D1');
    final merged = MergedChats.instance;
    final selected = merged.messagesOf(chat).single;
    dw.event(msg('100', '251', 'Arrived later', ts: sentAt + 2000));
    await settle();
    await merged.reply(chat, selected.id, 'Answer');
    expect(w.asked.lastWhere((r) => r['op'] == 'send')['quote'], containsPair('id', root));
    ChatLinks.instance.unlink('slack:T1-D1');
    await expectLater(merged.reply(chat, selected.id, 'Try again'), throwsStateError);
    expect(dw.ops, isNot(contains('send')));
    expect(w.ops.where((op) => op == 'send'), hasLength(1));
  });

  testWidgets('A linked Slack child keeps its DM and root when a Discord DM becomes the latest during composition', (tester) async {
    final (slack, sw) = await start(slackService);
    final (discord, dw) = await start(discordService);
    Inbox.instance = Inbox.of([slack, discord]);
    const dm = 'T1-D1';
    sw.event({'ev': 'chat', 'id': dm, 'title': 'Sam', 'group': false, 'team': 'T1', 'kind': 'dm'});
    dw.event({'ev': 'chat', 'id': '100', 'title': 'Sam', 'group': false});
    sw.event(msg(dm, root, 'Proposal', ts: sentAt));
    sw.event({
      ...msg(dm, child, 'Original question', ts: sentAt + 1000),
      'thread': root,
      'quote': {'id': root},
    });
    await tester.pump();
    final chat = ChatLinks.instance.link('discord:100', 'slack:$dm');
    final n = MergedChats.instance;
    final sheet = await ui.loadSheet(tester);
    await ui.pumpScreen(tester, sheet, InboxChatScreen(network: n, chatId: chat), app);
    await ui.settle(tester);
    await tester.longPress(find.text('Original question').last);
    await ui.settle(tester);
    await tester.tap(find.text('Reply'));
    await ui.settle(tester);
    await tester.enterText(find.byType(EditableText), 'See attachment');
    dw.event(msg('100', '900', 'Meanwhile', ts: sentAt + 2000));
    await ui.settle(tester);
    expect(PasteImages.pastedForTest('${dir.path}/reply.txt'), isTrue);
    await ui.settle(tester);
    await tester.tap(find.byKey(const ValueKey('composer-send')));
    await ui.settle(tester);
    expect(dw.ops, isNot(contains('send_media')));
    final sent = sw.asked.singleWhere((r) => r['op'] == 'send_media');
    expect(sent['to'], dm);
    expect(sent['quote'], containsPair('id', root));
    expect(sent['text'], 'See attachment');
    await tester.pumpWidget(const SizedBox.shrink());
    discord.dispose();
    slack.dispose();
    await ui.settle(tester);
  });

  test('Slack broadcasts appear once in each view and thread reads are isolated', () async {
    final (n, w) = await start(slackService);
    addTearDown(n.dispose);
    w.event({...msg(channel, root, 'Root'), 'replies': 2});
    w.event({...msg(channel, child, 'Question'), 'thread': root, 'broadcast': true});
    w.event({...msg(channel, 'another', 'Reply'), 'thread': root});
    w.event({...msg(channel, 'other', 'Elsewhere'), 'thread': 'second-root'});
    await settle();
    final split = InboxThreads.of(n.messagesOf(channel));
    expect(split.timeline.where((m) => m.id == child), hasLength(1));
    expect(split.repliesOf(root).where((m) => m.id == child), hasLength(1));
    w.event({'ev': 'receipt', 'chat': channel, 'from': 'U2', 'thread': root, 'id': 'another', 'kind': 'read'});
    await settle();
    expect(n.messagesOf(channel).where((m) => m.unreadReply).single.id, 'other');
  });

  testWidgets('People with the same display name have distinct mention targets', (tester) async {
    final (n, w) = await start(slackService);
    Inbox.instance = Inbox.of([n]);
    w.event({'ev': 'chat', 'id': channel, 'team': 'T2', 'title': '#release', 'kind': 'channel', 'group': true, 'member': true});
    await tester.pump();
    w.answer = (r) => switch (r['op']) {
      'people' => [
        {'id': 'U3', 'name': 'Alex', 'handle': 'alex1'},
        {'id': 'U4', 'name': 'Alex', 'handle': 'alex2'},
      ],
      'send' => {'id': child, 'ts': sentAt + 1000},
      _ => null,
    };
    final sheet = await ui.loadSheet(tester);
    await ui.pumpScreen(tester, sheet, InboxChatScreen(network: n, chatId: channel), app);
    await ui.settle(tester);
    await tester.enterText(find.byType(EditableText), '  😀 @Al');
    await tester.pump(const Duration(milliseconds: 300));
    await ui.settle(tester);
    expect(w.asked.lastWhere((r) => r['op'] == 'people')['team'], 'T2');
    await tester.tap(find.byKey(const ValueKey('mention-U4')));
    await ui.settle(tester);
    await tester.tap(find.byKey(const ValueKey('composer-send')));
    await ui.settle(tester);
    final sent = w.asked.singleWhere((r) => r['op'] == 'send');
    expect(sent['text'], '😀 @Alex');
    expect(sent['entities'], [
      {'start': 3, 'length': 5, 'user': 'U4'},
    ]);
    await tester.pumpWidget(const SizedBox.shrink());
    n.dispose();
    await ui.settle(tester);
  });

  test('Concurrent Slack thread opens share a request, keep the cursor on failure and enrich cached replies on retry', () async {
    final (n, w) = await start(slackService);
    addTearDown(n.dispose);
    w.event(msg(channel, root, 'Root', ts: sentAt));
    await settle();
    var fail = true;
    w.answer = (r) {
      if (r['op'] != 'thread') return null;
      if (r['cursor'] == null) {
        return {
          'next': 'next-page',
          'messages': [
            {...msg(channel, child, 'Initial', ts: sentAt + 100), 'thread': root},
            {...msg(channel, 'foreign', 'Other thread'), 'thread': 'different'},
          ],
        };
      }
      if (fail) throw StateError('Rate limited');
      return {
        'messages': [
          {...msg(channel, child, 'Final', ts: sentAt + 100), 'thread': root, 'edited': true},
          {...msg(channel, 'another', 'Later', ts: sentAt + 200), 'thread': root},
        ],
      };
    };
    final [cursor, beside] = await Future.wait([n.loadThread(channel, root), n.loadThread(channel, root)]);
    expect((cursor, beside), ('next-page', 'next-page'));
    expect(w.ops.where((op) => op == 'thread'), hasLength(1));
    await expectLater(n.loadThread(channel, root, cursor: cursor), throwsStateError);
    expect(n.messagesOf(channel).map((m) => m.text), ['Root', 'Initial']);
    fail = false;
    expect(await n.loadThread(channel, root, cursor: cursor), '');
    final rows = n.messagesOf(channel);
    expect(rows.map((m) => m.text), ['Root', 'Final', 'Later']);
    expect(rows[1].edited, isTrue);
    expect(w.asked.where((r) => r['op'] == 'thread').map((r) => r['cursor']), [null, cursor, cursor]);
  });

  test('Discord connects a public thread to a known starter and drops revoked content and late events', () async {
    final (n, w) = await start(discordService);
    addTearDown(n.dispose);
    const parent = 'guild:10:100', thread = 'guild:10:201';
    const active = {
      'ev': 'chat',
      'id': thread,
      'team': '10',
      'title': 'Review',
      'member': true,
      'group': true,
      'kind': 'channel',
      'thread': true,
      'parent': parent,
    };
    w.event({'ev': 'chat', 'id': parent, 'team': '10', 'title': '#work', 'member': true, 'group': true, 'kind': 'channel'});
    w.event(active);
    await settle();
    expect(n.threadOrigin(thread), isNull);
    w.event({...msg(parent, '201', 'Original'), 'group': true});
    w.event({...msg(thread, '301', 'Follow-up'), 'group': true});
    await settle();
    expect(n.threadOrigin(thread), (parent, '201'));
    expect(n.childThread(parent, '201'), thread);
    expect(n.originalUrl(thread, '301'), 'https://discord.com/channels/10/201/301');
    await n.compose(thread, 'Reply', target: '301', notify: true);
    final request = w.asked.singleWhere((r) => r['op'] == 'send');
    expect(request['to'], thread);
    expect(request['quote'], containsPair('id', '301'));
    expect(request['notify_author'], true);
    w.event({...active, 'kind': 'private'});
    await settle();
    expect(n.threadOrigin(thread), isNull);
    w.event({'ev': 'left', 'chat': thread});
    w.event({...msg(thread, '401', 'Delayed'), 'group': true});
    await settle();
    expect(n.messagesOf(thread), isEmpty);
    expect(n.originalUrl(thread, '301'), isNull);
    await expectLater(n.reply(thread, '301', 'No'), throwsStateError);
    expect(w.ops.where((op) => op == 'send'), hasLength(1));
    w.event(active);
    await settle();
    expect(n.threadOrigin(thread), (parent, '201'));
    w.event({
      'ev': 'thread_sync',
      'team': '10',
      'parents': ['100'],
      'active': [],
    });
    await settle();
    expect(n.threadOrigin(thread), isNull);
  });

  test('A Slack channel broadcast requires an explicit thread and cannot be used in a DM', () async {
    final (n, w) = await start(slackService);
    addTearDown(n.dispose);
    w.event({'ev': 'chat', 'id': channel, 'team': 'T2', 'title': '#work', 'member': true, 'group': true, 'kind': 'channel'});
    w.event({'ev': 'chat', 'id': 'T2-D1', 'team': 'T2', 'title': 'Sam', 'kind': 'dm', 'group': false});
    w.event({...msg(channel, root, 'Root'), 'group': true});
    await settle();
    await expectLater(n.compose(channel, 'No', broadcast: true), throwsStateError);
    await expectLater(n.compose('T2-D1', 'No', target: root, broadcast: true), throwsStateError);
    await n.compose(channel, 'Yes', target: root, broadcast: true);
    final request = w.asked.singleWhere((r) => r['op'] == 'send');
    expect(request['broadcast'], true);
    expect(request['quote'], containsPair('id', root));
  });

  testWidgets('Slack user groups require a selection and confirmation before sending', (tester) async {
    final (n, w) = await start(slackService);
    Inbox.instance = Inbox.of([n]);
    w.event({'ev': 'chat', 'id': channel, 'team': 'T2', 'title': '#release', 'kind': 'channel', 'group': true, 'member': true});
    await tester.pump();
    w.answer = (r) => switch (r['op']) {
      'people' => [],
      'mention_roles' => {'S1': 'oncall'},
      'send' => {'id': child, 'ts': sentAt + 1000},
      _ => null,
    };
    final sheet = await ui.loadSheet(tester);
    await ui.pumpScreen(tester, sheet, InboxChatScreen(network: n, chatId: channel), app);
    await ui.settle(tester);
    await tester.enterText(find.byType(EditableText), 'Hello @on');
    await ui.settle(tester);
    expect(w.ops, isNot(contains('mention_roles')));
    await tester.tap(find.text('Find user groups'));
    await ui.settle(tester);
    await tester.tap(find.byKey(const ValueKey('mention-role:S1')));
    await ui.settle(tester);
    await tester.tap(find.byKey(const ValueKey('composer-send')));
    await ui.settle(tester);
    expect(w.ops, isNot(contains('send')));
    await tester.tap(find.text('Send with group mentions'));
    await ui.settle(tester);
    final sent = w.asked.singleWhere((r) => r['op'] == 'send');
    expect(sent['text'], 'Hello @oncall');
    expect(sent['entities'], [
      {'start': 6, 'length': 7, 'user': 'role:S1'},
    ]);
    await tester.pumpWidget(const SizedBox.shrink());
    n.dispose();
    await ui.settle(tester);
  });

  test('Removing the last workspace revokes queued Slack history and replies', () async {
    final (n, w) = await start(slackService);
    addTearDown(n.dispose);
    const dm = 'T2-D1';
    w.event({'ev': 'chat', 'id': dm, 'team': 'T2', 'kind': 'dm', 'title': 'Sam', 'group': false});
    w.event(msg(dm, root, 'Private'));
    await settle();
    final epoch = n.accessEpoch;
    w.answer = (r) => r['op'] == 'workspaces' ? [] : null;
    w.event({'ev': 'workspaces'});
    await settle();
    expect(n.accessEpoch, greaterThan(epoch));
    w.event(msg(dm, child, 'Late'));
    await settle();
    expect(n.messagesOf(dm), isEmpty);
    expect(n.chatById(dm), isNull);
    await expectLater(n.reply(dm, root, 'Hello'), throwsStateError);
    await n.load(dm);
    expect(w.ops, isNot(contains('history')));
    expect(w.ops, isNot(contains('send')));
  });

  testWidgets('Workspace activity filters and deduplicates the first unread reply without crossing teams', (tester) async {
    final (n, w) = await start(slackService);
    Inbox.instance = Inbox.of([n]);
    for (final id in [channel, 'T1-C1']) {
      w.event({'ev': 'chat', 'id': id, 'team': id.split('-').first, 'title': '#work', 'group': true, 'kind': 'channel', 'member': true});
    }
    w.event({...msg(channel, root, 'From me', mine: true, ts: sentAt), 'group': true});
    await tester.pump();
    final ref = WorkspaceRef.capture(n, channel, message: n.messagesOf(channel).single)!;
    n.sources.save(WorkspaceVault.personal, ref, 'From me', watch: true);
    w.event({
      ...msg(channel, child, 'First reply', ts: sentAt + 1),
      'group': true,
      'thread': root,
      'mentions': ['U2'],
    });
    w.event({...msg(channel, 'next', 'Later reply', ts: sentAt + 2), 'group': true, 'thread': root});
    w.event({
      ...msg(channel, 'direct', 'Standalone mention', ts: sentAt + 3),
      'group': true,
      'mentions': ['U2'],
    });
    w.event({
      ...msg('T1-C1', 'other', 'Another team', ts: sentAt + 4),
      'group': true,
      'mentions': ['me-1'],
    });
    await tester.pump();
    final sheet = await ui.loadSheet(tester);
    await ui.pumpScreen(tester, sheet, WorkspaceActivity(network: n, team: n.workspaceOf(channel)!), app);
    await ui.settle(tester);
    expect(find.text('First reply'), findsOneWidget);
    expect(find.text('Later reply'), findsNothing);
    expect(find.text('Another team'), findsNothing);
    expect(find.text('Standalone mention'), findsOneWidget);
    for (final filter in ['Following', 'Replies to me', 'Mentions']) {
      await tester.tap(find.text(filter));
      await ui.settle(tester);
      expect(find.text('First reply'), findsOneWidget);
      expect(find.text('Standalone mention'), filter == 'Mentions' ? findsOneWidget : findsNothing);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    n.dispose();
    await ui.settle(tester);
  });

  test('Discord reply after its target disappears', () async {
    final (n, wire) = await start(discordService);
    addTearDown(n.dispose);
    wire.event(msg('100', '200', 'Build ready'));
    await settle();
    final selected = n.messagesOf('100').single;
    wire.event({'ev': 'deleted', 'chat': '100', 'target': selected.id});
    await settle();
    expect(n.messagesOf('100'), isEmpty);
    await expectLater(n.reply('100', selected.id, 'OK'), throwsStateError);
    expect(wire.ops, isNot(contains('send')));
  });

  for (final linked in [false, true]) {
    testWidgets('Discord reply with a file, linked = $linked', (tester) async {
      final (discord, dw) = await start(discordService);
      final (slack, sw) = await start(slackService);
      Inbox.instance = Inbox.of([discord, slack]);
      dw.event({'ev': 'chat', 'id': '100', 'title': 'Sam', 'group': false});
      sw.event({'ev': 'chat', 'id': 'T1-D1', 'title': 'Sam', 'group': false, 'team': 'T1', 'kind': 'dm'});
      dw.event(msg('100', '200', 'Build ready', ts: sentAt));
      sw.event(msg('T1-D1', '1700000002.000000', 'Later DM', ts: sentAt + 1000));
      await tester.pump();
      final InboxNetwork n = linked ? MergedChats.instance : discord;
      final chat = linked ? ChatLinks.instance.link('discord:100', 'slack:T1-D1') : '100';
      if (linked) expect(MergedChats.instance.target(chat), 'slack:T1-D1');
      if (linked) {
        await n.reply(chat, n.messagesOf(chat).first.id, 'Text reply');
        final request = dw.asked.singleWhere((r) => r['op'] == 'send');
        expect(request['to'], '100');
        expect(request['quote'], containsPair('id', '200'));
        MergedChats.instance.choose(chat, 'slack:T1-D1');
        expect(MergedChats.instance.target(chat), 'slack:T1-D1');
      }
      final sheet = await ui.loadSheet(tester);
      await ui.pumpScreen(tester, sheet, InboxChatScreen(network: n, chatId: chat), app);
      await ui.settle(tester);
      await tester.longPress(find.text('Build ready').last);
      await ui.settle(tester);
      await tester.tap(find.text('Reply'));
      await ui.settle(tester);
      expect(find.byType(InboxReplyBar), findsOneWidget);
      await tester.enterText(find.byType(EditableText), 'Review attached');
      expect(PasteImages.pastedForTest('${dir.path}/example.txt'), isTrue);
      await ui.settle(tester);
      await tester.tap(find.byKey(const ValueKey('composer-send')));
      await ui.settle(tester);
      expect(sw.ops, isNot(contains('send_media')));
      final upload = dw.asked.singleWhere((r) => r['op'] == 'send_media');
      expect(upload['to'], '100');
      expect(upload['quote'], containsPair('id', '200'));
      expect(upload['text'], 'Review attached');
      expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, 'Review attached');
      await tester.pumpWidget(const SizedBox.shrink());
      discord.dispose();
      slack.dispose();
      await ui.settle(tester);
    });
  }
}
