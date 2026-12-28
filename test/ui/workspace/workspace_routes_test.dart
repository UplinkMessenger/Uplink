// Where a press in a workspace leads: a thread, the original message, a plugin action, or a hidden server brought back.
// Runs against a made-up Discord server and a small plugin that notes what it was given.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart' show Lucide;
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/inbox.dart' show Inbox;
import 'package:ghost_messaging/inbox/workspaces.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart' show InboxChatScreen;
import 'package:ghost_messaging/ui/shell/shell.dart' show AppShell, AppShellState;
import 'package:ghost_messaging/ui/workspace/workspace_pages.dart';
import 'package:ghost_messaging/ui/workspace/workspace_screen.dart';

import '../../inbox/inbox_account_helper_test.dart' show FakeHelper, msg, settle;
import '../../support/list_harness.dart' show loadSheet, pumpScreen;
import '../../inbox/map_helper.dart';

class _Inspector extends GhostPlugin {
  @override
  String get id => 'workspaceinspector';
  @override
  String get name => 'Workspace inspector';
  @override
  String get description => 'Inspect the selected workspace, channel or message.';
  @override
  bool get onByDefault => true;
  final events = <(String, WorkspacePluginHost)>[];

  PluginAction action(String target) =>
      PluginAction(label: 'Inspect $target', icon: Lucide.search, run: (host) => events.add((target, host as WorkspacePluginHost)));
  @override
  List<SlotFill> get slots => [
    Slots.workspaceMenu.fill((_, _) => [action('workspace')]),
    Slots.workspaceHeader.fill((_, _) => [action('channel')]),
    Slots.workspaceMessage.fill((_, _) => [action('message')]),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = 'guild:100:1';
  const thread = 'guild:100:7';
  const club = {'id': '100', 'name': 'Book Club', 'me': '9', 'connected': true};
  const general = {'id': channel, 'name': 'general', 'member': true, 'can_send': true, 'can_start_thread': true};
  const notes = {'id': thread, 'name': 'Reading notes', 'member': true, 'thread': true, 'parent': channel, 'parent_name': 'general'};
  late Directory dir;
  late AccountHelper n;
  late FakeHelper helper;
  late _Inspector plugin;
  late AppState app;
  final urls = <String>[];

  setUp(() {
    urls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (
      c,
    ) async {
      if (c.method == 'openLink') {
        urls.add(c.arguments['url'] as String);
        return true;
      }
      return null;
    });
    dir = Directory.systemTemp.createTempSync('uplink-workspace-navigation-');
    helper = FakeHelper()..linked = true;
    helper.answer = (r) => switch (r['op']) {
      'workspaces' => [club],
      'chats' => [
        {...general, 'title': '#general', 'team': '100', 'kind': 'channel', 'group': true},
        {'id': '77', 'title': 'Maya', 'team': '100', 'kind': 'dm', 'member': true},
      ],
      'channels' => [general, notes],
      'thread_directory' => [
        {'kind': 'thread', 'id': '7', 'name': 'Reading notes', 'parent': channel},
      ],
      _ => null,
    };
    n = AccountHelper(discordService, link: () async => helper.lines, folder: dir.path);
    plugin = _Inspector();
    final oldRegistry = PluginRegistry.instance;
    PluginRegistry.instance = PluginRegistry([plugin]);
    app = AppState()..setFlag(PluginRegistry.switchKey(plugin), true);
    addTearDown(() async {
      PluginRegistry.instance = oldRegistry;
      await n.flush();
      n.dispose();
      dir.deleteSync(recursive: true);
    });
  });

  Future<void> connected(WidgetTester t, {bool v2 = true}) async {
    await t.runAsync(() async {
      await n.start(app);
      await settle();
      helper.event({'ev': 'linked', 'linked': true, 'connected': true, 'me': 'me-1', 'conversation_v2': v2});
      await settle();
      helper.event({...msg(channel, '123', 'the book starts here'), 'group': true});
      await settle();
    });
  }

  Future<void> frames(WidgetTester t) async {
    await t.runAsync(settle);
    for (var i = 0; i < 9; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> choose(WidgetTester t, Finder finder) async {
    await t.ensureVisible(finder);
    await t.tap(finder);
    await frames(t);
  }

  Future<void> showServer(WidgetTester t) async {
    await connected(t);
    await pumpScreen(t, await loadSheet(t), WorkspaceScreen(network: n, workspace: '100'), app);
    await frames(t);
  }

  testWidgets('channel and message plugin actions get distinct selections, and older Discord bridges open the original message', (t) async {
    await connected(t, v2: false);
    late BuildContext context;
    await pumpScreen(
      t,
      await loadSheet(t),
      Builder(
        builder: (c) {
          context = c;
          return Row(children: workspaceChatActions(c, n, channel, draft: () => 'a draft'));
        },
      ),
      app,
    );
    await choose(t, find.byWidgetPredicate((w) => w is IconTap && w.label == 'Inspect channel'));
    final header = plugin.events.single;
    expect(header.$1, 'channel');
    expect(header.$2.selected?.chat, channel);
    expect(header.$2.selected?.message, isEmpty);
    expect(header.$2.draft?.call(), 'a draft');
    final actions = workspaceMessageChoices(context, n, channel, n.messagesOf(channel).last);
    actions.singleWhere((c) => c.label == 'Inspect message').onPress();
    expect(plugin.events.last.$1, 'message');
    expect(plugin.events.last.$2.selected?.message, '123');
    expect(plugin.events.last.$2.selected?.team, '100');
    expect(plugin.events.last.$2.draft, isNull);
    actions.singleWhere((c) => c.label == 'Start thread in Discord').onPress();
    await frames(t);
    expect(urls, ['https://discord.com/channels/100/1/123']);
    expect(helper.ops, isNot(contains('send')));
    await t.pumpWidget(const SizedBox());
  });

  for (final changed in [false, true]) {
    testWidgets('A workspace header action previews the actual composer and preserves edits (changed $changed)', (
      t,
    ) async {
      await connected(t);
      final previous = Inbox.instance;
      Inbox.instance = Inbox.of([n]);
      addTearDown(() => Inbox.instance = previous);
      await pumpScreen(
        t,
        await loadSheet(t),
        InboxChatScreen(network: n, chatId: channel),
        app,
        size: const Size(850, 980),
      );
      await frames(t);
      final field = find.byType(EditableText).first;
      await t.enterText(field, 'Draft');
      await frames(t);
      final controller = t.widget<EditableText>(field).controller;
      await choose(t, find.byWidgetPredicate((w) => w is IconTap && w.label == 'Inspect channel'));
      final action = plugin.events.single;
      expect(action.$1, 'channel');
      action.$2.write('Second line');
      await frames(t);
      expect(find.text('Draft\nSecond line'), findsOneWidget);
      expect(controller.text, 'Draft');
      if (changed) controller.text = 'Revised';
      await choose(t, find.text('Insert draft'));
      expect(controller.text, changed ? 'Revised' : 'Draft\nSecond line');
      expect(helper.ops, isNot(contains('send')));
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 4));
    });
  }

  testWidgets('the workspace menu keeps plugin selection separate from the thread directory', (t) async {
    await showServer(t);
    final title = find.byKey(const ValueKey('workspace-title'));
    await choose(t, title);
    await choose(t, find.text('Inspect workspace').last);
    expect(plugin.events.single.$1, 'workspace');
    expect(plugin.events.single.$2.selected, isNull);
    await choose(t, title);
    await choose(t, find.text('Threads & forums').last);
    expect(find.byType(DiscordThreadDirectory), findsOneWidget);
    expect(helper.ops, contains('thread_directory'));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('an empty Discord directory explains that there are no threads or forums', (t) async {
    await showServer(t);
    final answer = helper.answer;
    helper.answer = (r) => r['op'] == 'thread_directory' ? [] : answer(r);
    await choose(t, find.byKey(const ValueKey('workspace-title')));
    await choose(t, find.text('Threads & forums').last);
    expect(helper.ops, contains('thread_directory'));
    expect(find.text('No threads or forums available.'), findsOneWidget);
    expect(find.byType(DiscordThreadDirectory), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('hiding the selected Discord server closes its shell and Undo returns the rail entry', (t) async {
    await connected(t);
    final previous = Inbox.instance;
    Inbox.instance = Inbox.of([n]);
    addTearDown(() => Inbox.instance = previous);
    await pumpScreen(t, await loadSheet(t), const AppShell(), app, size: const Size(1220, 860), platform: 'desktop');
    await frames(t);
    final shell = AppShellState.live!;
    shell.openWorkspace(n, n.workspaces.single);
    await frames(t);
    expect(shell.openWorkspaceKey, 'discord:100');
    await choose(t, find.byKey(const ValueKey('workspace-title')));
    await choose(t, find.text('Hide server').last);
    expect(n.hidden('100'), isTrue);
    expect(shell.openWorkspaceKey, isNull);
    await choose(t, find.text('Undo').last);
    expect(n.hidden('100'), isFalse);
    expect(find.byKey(const ValueKey('rail-workspace-discord:100')), findsOneWidget);
    await n.flush();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a listed thread opens even before it has arrived in recent chats', (t) async {
    await showServer(t);
    final row = find.byKey(const ValueKey('workspace-chat-$thread'));
    await t.longPress(row);
    await frames(t);
    expect(find.text('Reading notes'), findsWidgets);
    Navigator.of(t.element(find.text('Reading notes').last)).pop();
    await frames(t);
    await choose(t, row);
    expect(t.widget<InboxChatScreen>(find.byType(InboxChatScreen)).chatId, thread);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a missing cached workspace image falls back to the server initials', (t) async {
    await pumpScreen(
      t,
      await loadSheet(t),
      WorkspaceFace(
        workspace: InboxWorkspace(network: 'discord', id: '100', name: 'Book Club', icon: '${dir.path}/missing.png'),
        size: 48,
      ),
      app,
    );
    for (var i = 0; i < 10 && find.text('BC').evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump();
    }
    expect(find.text('BC'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
}
