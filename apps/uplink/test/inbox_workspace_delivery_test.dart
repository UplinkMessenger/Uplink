import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/plugins/workspace_access.dart';
import 'package:ghost_messaging/ui/inbox_thread.dart';
import 'package:ghost_messaging/ui/inbox_ui.dart';

import 'inbox_account_helper_test.dart' as bridge show FakeHelper, msg, settle;
import 'support/list_harness.dart';

/// Keep the real workspace adapter and its message destination checks. The
/// fixture answers its platform calls locally, including partial upload errors.
void main() {
  const team = 'T1', channel = 'T1-C';
  final send = find.byKey(const ValueKey('composer-send'));
  final add = find.byKey(const ValueKey('composer-plus'));
  final field = find.byType(EditableText);
  late AppState state;
  late AccountHelper network;
  late bridge.FakeHelper helper;
  late Directory folder;
  late WorkspaceRef source;
  bool refuse = false;
  List<Map<String, Object?>> requests(String op) => helper.asked.where((r) => r['op'] == op).toList();

  setUp(() {
    refuse = false;
    folder = Directory.systemTemp.createTempSync('uplink-workspace-chat-');
    addTearDown(() => folder.deleteSync(recursive: true));
    state = AppState();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async => switch (call.method) {
        'pickFiles' => ['content:agenda.pdf', 'content:venue.pdf'],
        'cacheCopy' => (call.arguments['uri'] as String).substring(8),
        _ => null,
      },
    );
    helper = bridge.FakeHelper()..linked = true;
    helper.answer = (r) => switch (r['op']) {
      'workspaces' => [
        {'id': team, 'me': 'me-1', 'name': 'Project', 'connected': true},
      ],
      'chats' => [
        {
          'id': channel,
          'title': '#logistics',
          'team': team,
          'kind': 'channel',
          'group': true,
          'name': 'logistics',
          'member': true,
          'can_send': true,
        },
      ],
      'send_media' when refuse && r['name'] == 'venue.pdf' => throw StateError('Upload refused'),
      // Slack may report a successful upload before the message is echoed.
      'send_media' => <String, dynamic>{},
      'send' => {'id': 'sent-1'},
      _ => null,
    };
    network = AccountHelper(slackService, link: () async => helper, folder: folder.path);
    Inbox.instance = Inbox.of([network]);
    addTearDown(() => Inbox.instance = null);
    addTearDown(network.dispose);
  });
  Future<void> connect(WidgetTester t) async {
    await t.runAsync(() async {
      await network.start(state);
      await bridge.settle();
      helper.event({...bridge.msg(channel, 'r', 'Meet here', mine: true, from: 'me-1'), 'group': true});
      helper.event({
        ...bridge.msg(channel, 'reply', 'At noon', ts: 1763200001000),
        'group': true,
        'quote': {'id': 'r'},
      });
      await bridge.settle();
    });
    source = WorkspaceRef.capture(network, channel, message: network.messagesOf(channel).last)!;
    expect(source.root, 'r');
  }

  Future<void> open(WidgetTester t, {bool jump = false, double width = 520}) async {
    await pumpScreen(
      t,
      await loadSheet(t),
      InboxChatScreen(network: network, chatId: channel, source: jump ? source : null),
      state,
      size: Size(width, 1020),
    );
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.tap(target);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  testWidgets('a dated reply and workspace buttons stay readable at the narrowest two-pane width', (t) async {
    await connect(t);
    await open(t, jump: true, width: 640);
    expect(t.takeException(), isNull);
    expect(find.byType(InboxThreadPanel), findsOneWidget);
    expect(find.byKey(const ValueKey('thread-count')), findsOneWidget);
    expect(find.text('At noon'), findsWidgets);
    await close(t);
  });

  testWidgets('a saved workspace reply reopens its own thread and keeps a new answer in that thread', (t) async {
    await connect(t);
    await open(t, jump: true);
    expect(find.byType(InboxThreadScreen), findsOneWidget);
    expect(find.text('At noon'), findsOneWidget);
    await t.enterText(field, '  See you there  ');
    await settle(t);
    await tap(t, send);
    final request = requests('send').single;
    expect(request['to'], channel);
    expect(request['text'], 'See you there');
    expect((request['quote'] as Map)['id'], 'r');
    await close(t);
  });
  testWidgets('a saved source deleted while the workspace was closed cannot open a different reply', (t) async {
    await connect(t);
    await t.runAsync(() async {
      helper.event({'ev': 'deleted', 'chat': channel, 'target': 'reply'});
      await bridge.settle();
    });
    await open(t, jump: true);
    expect(find.text('This saved source is unavailable.'), findsOneWidget);
    expect(find.byType(InboxThreadScreen), findsNothing);
    expect(find.text('Meet here'), findsOneWidget);
    expect(requests('send'), isEmpty);
    await close(t);
  });
  testWidgets('editing in a workspace addresses the original message and preserves the channel draft', (t) async {
    await connect(t);
    await open(t);
    await t.enterText(field, 'Channel draft');
    await t.longPress(find.text('Meet here'));
    await settle(t);
    await tap(t, find.text('Edit').last);
    await t.enterText(field, '  Meet at the door  ');
    await settle(t);
    await tap(t, send);
    final change = requests('edit').single;
    expect(change['to'], channel);
    expect(change['target'], 'r');
    expect(change['text'], 'Meet at the door');
    expect(find.text('Channel draft'), findsOneWidget);
    expect(requests('send'), isEmpty);
    await close(t);
  });
  for (final thread in [false, true]) {
    testWidgets('a partial workspace upload retries only the failed file with its caption (thread $thread)', (t) async {
      await connect(t);
      await open(t, jump: thread);
      await tap(t, add);
      await t.enterText(field, '  Friday plans  ');
      await settle(t);
      refuse = true;
      await tap(t, send);
      expect(find.text("Couldn't send: Upload refused"), findsOneWidget);
      expect(find.text('agenda.pdf'), findsNothing);
      expect(find.text('venue.pdf'), findsOneWidget);
      expect(t.widget<EditableText>(field).controller.text.trim(), 'Friday plans');
      refuse = false;
      await t.pump(const Duration(seconds: 6));
      await settle(t);
      await tap(t, send);
      final files = requests('send_media');
      expect(files.map((r) => r['name']), ['agenda.pdf', 'venue.pdf', 'venue.pdf']);
      expect(files.map((r) => r['text']), ['', 'Friday plans', 'Friday plans']);
      for (final file in files) {
        expect(file['to'], channel);
        expect((file['quote'] as Map?)?['id'], thread ? 'r' : null);
      }
      expect(find.text('venue.pdf'), findsNothing);
      expect(t.widget<EditableText>(field).controller.text, isEmpty);
      await close(t);
    });
  }
}
