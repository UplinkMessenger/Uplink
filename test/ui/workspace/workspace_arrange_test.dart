import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/workspace_layout.dart';
import 'package:ghost_messaging/app/keys.dart' show KeyCommand;
import 'package:ghost_messaging/ui/command_palette/command_palette.dart' show CommandPalette;
import 'package:ghost_messaging/ui/motion/fold.dart' show FoldMark;
import 'package:ghost_messaging/ui/shell/shell.dart' show AppShell, AppShellState;
import 'package:ghost_messaging/ui/workspace/arrange_channels.dart';
import 'package:ghost_messaging/ui/workspace/workspace_pages.dart';
import 'package:ghost_messaging/ui/workspace/workspace_screen.dart' show WorkspaceScreen;

import '../../inbox/inbox_account_helper_test.dart' show FakeHelper, settle;
import '../../support/list_harness.dart' as ui;
import '../../support/space_call_harness.dart';
import '../../inbox/map_helper.dart';

/// Channels and their groups moved in an integrated Discord server and Slack workspace
/// (lib/inbox/workspace_layout.dart), kept in Uplink: nothing is asked of the helper.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
    dir = Directory.systemTemp.createTempSync('ghost-workspace-arrange');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  // Book Club: news and general in no category; Clubs (sci-fi); Games (chess, and the voice channel Duo); Lounge, a voice
  // channel in no category, with Ann in it.
  Object? discord(Map<String, Object?> r) => switch (r['op']) {
        'workspaces' => [
            {'id': '100', 'name': 'Book Club', 'domain': '', 'url': 'https://discord.com/channels/100', 'me': '9', 'connected': true},
          ],
        'channels' => [
            {'id': 'guild:100:5', 'name': 'news', 'member': true, 'category_position': -1, 'position': 0},
            {'id': 'guild:100:1', 'name': 'general', 'member': true, 'category_position': -1, 'position': 1},
            {'id': 'guild:100:4', 'name': 'sci-fi', 'member': true, 'category': 'Clubs', 'category_id': '50', 'category_position': 0, 'position': 0},
            {'id': 'guild:100:6', 'name': 'chess', 'member': true, 'category': 'Games', 'category_id': '60', 'category_position': 1, 'position': 0},
          ],
        'voice_channels' => [
            {
              'id': '300',
              'name': 'Lounge',
              'category_position': -1,
              'position': 0,
              'people': [
                {'id': '11', 'name': 'Ann Lee'},
              ],
            },
            {'id': '301', 'name': 'Duo', 'category': 'Games', 'category_id': '60', 'category_position': 1, 'position': 1},
          ],
        _ => null,
      };

  Future<(AccountHelper, FakeHelper)> started(WidgetTester tester, Object? Function(Map<String, Object?>) answer, String network) async {
    final helper = FakeHelper()..linked = true;
    helper.answer = answer;
    final n = AccountHelper(network == 'discord' ? discordService : slackService, link: () async => helper.lines, folder: '${dir.path}/$network');
    await tester.runAsync(() async {
      await n.start(AppState());
      await settle();
    });
    return (n, helper);
  }

  double top(WidgetTester tester, String text) => tester.getTopLeft(find.text(text).first).dy;

  Object? slack(Map<String, Object?> r, {String channel = 'daily'}) => switch (r['op']) {
    'workspaces' => [
      {'id': 'T1', 'name': 'Acme', 'domain': 'acme', 'me': 'U1', 'connected': true},
    ],
    'channels' => [
      {'id': 'T1-C1', 'name': channel, 'member': true},
    ],
    _ => null,
  };

  testWidgets('a channel removed by Slack disappears from the cached sidebar too', (tester) async {
    final h = await SpaceHarness.load(tester);
    final (n, helper) = await started(tester, (r) {
      if (r['op'] == 'chats') {
        return [
          {'id': 'T1-C1', 'team': 'T1', 'kind': 'channel', 'title': '#daily', 'member': true, 'group': true},
        ];
      }
      return slack(r);
    }, 'slack');
    addTearDown(n.dispose);
    await h.shoot(tester, WorkspaceScreen(network: n, workspace: 'T1'), 'left-channel');
    await tester.runAsync(settle);
    await tester.pumpAndSettle();
    expect(find.text('daily'), findsOneWidget);
    await tester.runAsync(() async {
      helper.event({'ev': 'left', 'chat': 'T1-C1'});
      await settle();
    });
    await tester.pumpAndSettle();
    expect(n.channelOf('T1-C1')?.member, isFalse);
    expect(find.text('daily'), findsNothing);
    expect(find.text('Not in any channels yet. Browse them to join one.'), findsOneWidget);
  });

  testWidgets('replacing the account in the same workspace clears the old account’s channels', (tester) async {
    final h = await SpaceHarness.load(tester);
    final (first, _) = await started(tester, slack, 'slack');
    final (second, _) = await started(tester, (r) => slack(r, channel: 'planning'), 'slack-second');
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    final account = ValueNotifier(first);
    addTearDown(account.dispose);
    await h.shoot(
      tester,
      ValueListenableBuilder(
        valueListenable: account,
        builder: (_, n, _) => WorkspaceScreen(network: n, workspace: 'T1'),
      ),
      'switch-account',
    );
    await tester.runAsync(settle);
    await tester.pumpAndSettle();
    expect(find.text('daily'), findsOneWidget);
    account.value = second;
    await tester.pump();
    await tester.runAsync(settle);
    await tester.pumpAndSettle();
    expect(find.text('daily'), findsNothing);
    expect(find.text('planning'), findsOneWidget);
  });

  testWidgets('a channel list failure can recover after switching away and back', (tester) async {
    final h = await SpaceHarness.load(tester);
    final (n, helper) = await started(tester, (r) {
      if (r['op'] == 'channels') throw StateError('Listing paused');
      return slack(r);
    }, 'slack');
    addTearDown(n.dispose);
    final team = ValueNotifier('T1');
    addTearDown(team.dispose);
    await h.shoot(
      tester,
      ValueListenableBuilder(
        valueListenable: team,
        builder: (_, id, _) => WorkspaceScreen(network: n, workspace: id),
      ),
      'switch-team',
    );
    await tester.runAsync(settle);
    await tester.pumpAndSettle();
    expect(find.textContaining('Listing paused'), findsOneWidget);
    expect(find.text('Not in any channels yet. Browse them to join one.'), findsNothing);
    team.value = 'gone';
    await tester.pumpAndSettle();
    expect(find.text('Not signed in to this workspace'), findsOneWidget);
    helper.answer = slack;
    team.value = 'T1';
    await tester.pump();
    await tester.runAsync(settle);
    await tester.pumpAndSettle();
    expect(find.textContaining('Listing paused'), findsNothing);
    expect(find.text('daily'), findsOneWidget);
  });

  testWidgets('Slack sidebar omits activity and opens channel browsing and a new conversation in the current team', (
    tester,
  ) async {
    final h = await SpaceHarness.load(tester);
    final (n, _) = await started(tester, slack, 'slack');
    addTearDown(n.dispose);
    await h.shoot(
      tester,
      WorkspaceScreen(network: n, workspace: 'T1'),
      'sidebar-navigation',
      choices: const {'look': 'sharp'},
    );
    await tester.runAsync(settle);
    await tester.pumpAndSettle();
    for (final heading in ['CHANNELS', 'DIRECT MESSAGES']) {
      await tester.tap(find.text(heading));
      await tester.pumpAndSettle();
      if (heading == 'CHANNELS') expect(find.text('daily'), findsNothing);
      await tester.tap(find.text(heading));
      await tester.pumpAndSettle();
    }
    expect(find.text('daily'), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace-activity')), findsNothing);
    for (final (button, page) in [
      (find.byKey(const ValueKey('workspace-browse')), WorkspaceChannelsPage),
      (find.bySemanticsLabel('New message'), WorkspaceMembersPage),
    ]) {
      await tester.tap(button);
      await tester.pump();
      await tester.runAsync(settle);
      await tester.pumpAndSettle();
      final screen = find.byType(page);
      expect(screen, findsOneWidget);
      if (page == WorkspaceMembersPage) expect(tester.widget<WorkspaceMembersPage>(screen).toWrite, isTrue);
      Navigator.of(tester.element(screen)).pop();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('Mark all read in the command palette targets the Slack workspace above Messages', (tester) async {
    final h = await SpaceHarness.load(tester);
    final (n, wire) = await started(tester, (r) => r['op'] == 'channels' ? [
      {'id': 'T1-C1', 'name': 'daily', 'member': true, 'unread': 1},
      {'id': 'T1-C2', 'name': 'notes', 'member': true, 'unread': 1},
    ] : slack(r), 'slack');
    addTearDown(n.dispose);
    final phone = ui.ListPhone([ui.ListPhone.conversation(1, '+15550101', 'Hello', name: 'Jo', unread: true)])..install();
    await ui.pumpScreen(tester, h.sheet, const AppShell(), AppState(), size: SpaceHarness.computer, platform: 'desktop');
    final shell = AppShellState.live!;
    shell.openWorkspace(n, n.workspaces.single, bare: true);
    await tester.pump();
    await tester.runAsync(settle);
    await ui.settle(tester);
    expect(shell.workspaceUnread, 2);
    shell.quickSwitch();
    await ui.settle(tester);
    final palette = CommandPalette.live!;
    expect(palette.rows.singleWhere((r) => r.id == 'do:mark-read').command.detail, '2 unread');
    palette.choose('do:mark-read');
    await ui.settle(tester);
    expect(shell.workspaceUnread, 0);
    expect(wire.asked.where((r) => r['op'] == 'read').map((r) => r['to']), unorderedEquals(['T1-C1', 'T1-C2']));
    expect(phone.asked, isNot(contains('markRead 1')));
    expect(phone.conversations.single['unread'], isTrue);
    await n.flush();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a clear Slack workspace disables Mark all read even while Messages behind it has an unread conversation', (tester) async {
    final h = await SpaceHarness.load(tester);
    final (n, wire) = await started(tester, slack, 'slack');
    addTearDown(n.dispose);
    final phone = ui.ListPhone([ui.ListPhone.conversation(42, '+15550142', 'Still unread', name: 'Quinn', unread: true)])..install();
    await ui.pumpScreen(tester, h.sheet, const AppShell(), AppState(), size: SpaceHarness.computer, platform: 'desktop');
    final shell = AppShellState.live!;
    final team = n.workspaces.single;
    shell.openWorkspace(n, team, bare: true);
    await tester.pump();
    await tester.runAsync(settle);
    await ui.settle(tester);
    expect(find.text('daily'), findsOneWidget);
    expect(shell.workspaceUnread, 0);

    Future<void> checkCommand({required bool enabled, String? detail}) async {
      shell.quickSwitch();
      await ui.settle(tester);
      final command = CommandPalette.live!.rows.singleWhere((row) => row.id == 'do:mark-read').command;
      expect(command.disabled, !enabled);
      expect(command.detail, detail);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await ui.settle(tester);
      expect(shell.paletteOpen, isFalse);
    }

    await checkCommand(enabled: false);
    // The shortcut can still be invoked independently of the disabled row.
    expect(shell.runCommand(KeyCommand.markRead), isTrue);
    await ui.settle(tester);
    expect(wire.ops, isNot(contains('read')));
    expect(phone.asked, isNot(contains('markRead 42')));
    expect(phone.conversations.single['unread'], isTrue);

    shell.closeWorkspace(team.key);
    await ui.settle(tester);
    expect(shell.workspaceUnread, isNull);
    await checkCommand(enabled: true, detail: '1 unread');
    expect(phone.conversations.single['unread'], isTrue);
    await n.flush();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Slack channel and workspace menus clear different selections and leave a second team untouched', (tester) async {
    final h = await SpaceHarness.load(tester);
    final (n, wire) = await started(tester, (r) => switch (r['op']) {
      'workspaces' => [
        for (final id in ['T1', 'T2']) {'id': id, 'name': 'Team $id', 'me': 'U1', 'connected': true},
      ],
      'channels' => [
        {'id': 'T1-C1', 'name': 'daily', 'member': true, 'unread': 4, 'mentions': 2},
        {'id': 'T1-C2', 'name': 'notes', 'member': true, 'unread': 1},
      ],
      _ => null,
    }, 'slack');
    addTearDown(n.dispose);
    await ui.pumpScreen(tester, h.sheet, WorkspaceScreen(network: n, workspace: 'T1'), AppState());
    await tester.runAsync(() async {
      wire.event({'ev': 'chat', 'id': 'T1-D1', 'team': 'T1', 'kind': 'dm', 'title': 'Sam', 'unread': 3});
      wire.event({'ev': 'chat', 'id': 'T2-D1', 'team': 'T2', 'kind': 'dm', 'title': 'Lee', 'unread': 5});
      await settle();
    });
    await tester.pumpAndSettle();
    expect(n.unreadInWorkspace('T1'), unorderedEquals(['T1-C1', 'T1-C2', 'T1-D1']));
    final channel = find.byKey(const ValueKey('workspace-chat-T1-C1'));
    await tester.longPress(channel);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as read'));
    await tester.pumpAndSettle();
    final reads = wire.asked.where((r) => r['op'] == 'read').map((r) => r['to']);
    expect(reads, ['T1-C1']);
    expect(n.channelOf('T1-C1')?.unread, 0);
    expect(n.channelOf('T1-C1')?.mentions, 0);
    expect(n.unreadInWorkspace('T1'), unorderedEquals(['T1-C2', 'T1-D1']));
    await tester.longPress(channel);
    await tester.pumpAndSettle();
    expect(find.text('Members'), findsOneWidget);
    expect(find.text('Mark as read'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('workspace-title')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark all as read'));
    await tester.pumpAndSettle();
    expect(reads, unorderedEquals(['T1-C1', 'T1-C2', 'T1-D1']));
    expect(n.unreadInWorkspace('T1'), isEmpty);
    expect(n.chatById('T2-D1')?.unread, 5);
    await n.flush();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Slack workspace menu clears a joined channel before it has any cached history', (tester) async {
    final h = await SpaceHarness.load(tester);
    final (n, wire) = await started(tester, (r) => r['op'] == 'channels' ? [
      {'id': 'T1-C1', 'name': 'daily', 'member': true, 'unread': 2, 'mentions': 1},
    ] : slack(r), 'slack');
    addTearDown(n.dispose);
    await h.shoot(tester, WorkspaceScreen(network: n, workspace: 'T1'), 'read-team');
    await tester.runAsync(settle);
    await tester.pumpAndSettle();
    expect(n.channelOf('T1-C1')?.unread, 2);
    await tester.tap(find.byKey(const ValueKey('workspace-title')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark all as read'));
    await tester.pumpAndSettle();
    expect(wire.asked.singleWhere((r) => r['op'] == 'read')['to'], 'T1-C1');
    expect(n.channelOf('T1-C1')?.unread, 0);
    expect(n.channelOf('T1-C1')?.mentions, 0);
    await n.flush();
  });

  testWidgets('a custom section can be created for a channel, renamed, then removed without losing its channel', (
    tester,
  ) async {
    final h = await SpaceHarness.load(tester);
    final (n, _) = await started(tester, discord, 'discord');
    addTearDown(n.dispose);
    await h.shoot(
      tester,
      WorkspaceScreen(network: n, workspace: '100'),
      'custom-sections',
      size: SpaceHarness.computer,
    );
    expect(find.byKey(const ValueKey('workspace-activity')), findsNothing);
    await tester.runAsync(settle);
    await tester.pumpAndSettle();
    Future<void> choose(String text, {bool menu = false}) async {
      final row = find.text(text);
      if (menu) {
        await tester.longPress(row);
      } else {
        await tester.tap(row);
      }
      await tester.pumpAndSettle();
    }

    Future<void> name(String label) async {
      await tester.enterText(find.byType(EditableText), label);
      await tester.tap(find.byKey(const ValueKey('words-save')));
      await tester.pumpAndSettle();
    }

    await choose('news', menu: true);
    await choose('Move to…');
    await choose('New section…');
    await name('  Incoming  ');
    expect(top(tester, 'INCOMING'), lessThan(top(tester, 'news')));
    await choose('INCOMING', menu: true);
    await choose('Rename');
    await name('Alerts');
    expect(find.text('INCOMING'), findsNothing);
    expect(top(tester, 'ALERTS'), lessThan(top(tester, 'news')));
    await choose('ALERTS', menu: true);
    await choose('Remove section');
    expect(find.text('ALERTS'), findsNothing);
    expect(top(tester, 'news'), lessThan(top(tester, 'CLUBS')));
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a Discord server drawn as arranged: a category moved up, a channel and a voice channel moved into it', (tester) async {
    final h = await SpaceHarness.load(tester);
    final (n, helper) = await started(tester, discord, 'discord');
    final layout = jsonEncode({
      'groups': ['60', '', '50'],
      'placed': {'guild:100:1': '60', '300': '60'},
      'order': {'60': ['guild:100:1', 'guild:100:6', '300', '301']},
      'own': <String, String>{},
    });
    await h.shoot(tester, WorkspaceScreen(network: n, workspace: '100'), 'discord-arranged', choices: {WorkspaceLayouts.pref('discord:100'): layout});
    await tester.runAsync(settle);
    await h.again(tester, 'discord-arranged');
    // Games first, general at its top before chess; news (no category) after, then Clubs.
    expect(top(tester, 'GAMES'), lessThan(top(tester, 'general')));
    expect(top(tester, 'general'), lessThan(top(tester, 'chess')));
    expect(top(tester, 'chess'), lessThan(top(tester, 'news')));
    expect(top(tester, 'news'), lessThan(top(tester, 'CLUBS')));
    // Lounge, with Ann still under it, is in Games among the voice channels now, before Duo.
    expect(find.text('VOICE CHANNELS'), findsNothing);
    expect(top(tester, 'Duo'), lessThan(top(tester, 'news')));
    expect(find.text('GAMES'), findsOneWidget);
    expect(top(tester, 'Lounge'), lessThan(top(tester, 'Ann Lee')));
    expect(top(tester, 'Ann Lee'), lessThan(top(tester, 'Duo')));
    expect(tester.getTopLeft(find.text('GAMES').last).dy, lessThan(top(tester, 'Lounge')));
    final labelBounds = tester.getRect(find.text('GAMES'));
    final labelStart = labelBounds.left;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: labelBounds.center);
    await tester.pump();
    expect(tester.getRect(find.text('GAMES')), labelBounds);
    await mouse.removePointer();
    await tester.pump();
    expect(tester.getRect(find.text('GAMES')), labelBounds);
    await tester.tap(find.text('GAMES'));
    await tester.pump();
    final heading = find.ancestor(of: find.text('GAMES'), matching: find.byType(Row)).first;
    final arrow = find.descendant(of: heading, matching: find.byWidgetPredicate((w) => w is FoldMark && w.folded));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.getTopLeft(find.text('GAMES')).dx, labelStart);
    expect(tester.getCenter(arrow).dx, greaterThan(tester.getTopRight(find.text('GAMES')).dx));
    expect(find.text('Duo'), findsNothing);
    expect(find.text('chess'), findsNothing);
    expect(find.text('Lounge'), findsOneWidget, reason: 'occupied voice channels stay visible');
    // Leave the server entirely, then reopen it. The layout and fold are both local choices.
    final app = AppState.of(tester.element(find.byType(WorkspaceScreen)));
    await tester.pumpWidget(const SizedBox.shrink());
    await h.shoot(tester, WorkspaceScreen(network: n, workspace: '100'), 'discord-reopened', choices: {...app.withPrefix('workspace_layout:'), ...app.withPrefix('sidebar_folded:')});
    await tester.runAsync(settle);
    await h.again(tester, 'discord-reopened');
    expect(find.text('GAMES'), findsOneWidget);
    expect(find.text('chess'), findsNothing);
    expect(find.text('Duo'), findsNothing);
    expect(find.text('Lounge'), findsOneWidget);
    expect(find.text('sci-fi'), findsOneWidget);
    await tester.tap(find.text('GAMES'));
    await tester.pumpAndSettle();
    expect(find.text('chess'), findsOneWidget);
    // Nothing of it went to Discord.
    expect(helper.ops.where((o) => RegExp('order|position|move|section|category').hasMatch(o)), isEmpty, reason: '${helper.ops}');
    await tester.pump(const Duration(seconds: 6));
    n.dispose();
  });

  testWidgets('Move to puts a channel in another category, kept with the app\'s choices; Use Discord\'s order undoes it', (tester) async {
    final h = await SpaceHarness.load(tester);
    final (n, _) = await started(tester, discord, 'discord');
    await h.shoot(tester, WorkspaceScreen(network: n, workspace: '100'), 'discord-move-to');
    await tester.runAsync(settle);
    await h.again(tester, 'discord-move-to');
    final app = AppState.of(tester.element(find.byType(WorkspaceScreen)));
    expect(top(tester, 'news'), lessThan(top(tester, 'CLUBS')));
    await tester.longPress(find.text('news'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Games').last);
    await tester.pumpAndSettle();
    expect(top(tester, 'GAMES'), lessThan(top(tester, 'news')), reason: 'news is under Games now');
    expect(app.choice(WorkspaceLayouts.pref('discord:100'), ''), contains('"guild:100:5":"60"'));
    // The list's menu, from its heading: back to Discord's own order.
    await tester.longPress(find.text('CHANNELS'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use Discord\'s order'));
    await tester.pumpAndSettle();
    expect(top(tester, 'news'), lessThan(top(tester, 'CLUBS')));
    expect(app.choice(WorkspaceLayouts.pref('discord:100'), ''), isEmpty);
    await tester.pump(const Duration(seconds: 6));
    n.dispose();
  });

  testWidgets('Move to creates an ungrouped section when every Discord channel has a category', (tester) async {
    final (n, helper) = await started(tester, (r) => switch (r['op']) {
      'channels' => [
        {'id': 'guild:100:4', 'name': 'sci-fi', 'member': true, 'category': 'Clubs', 'category_id': '50', 'position': 0},
        {'id': 'guild:100:6', 'name': 'chess', 'member': true, 'category': 'Games', 'category_id': '60', 'position': 1},
      ],
      'voice_channels' => [],
      _ => discord(r),
    }, 'discord');
    addTearDown(n.dispose);
    await ui.pumpScreen(tester, await ui.loadSheet(tester), WorkspaceScreen(network: n, workspace: '100'), AppState());
    await tester.runAsync(settle);
    await tester.pumpAndSettle();
    expect(find.text('CHANNELS'), findsNothing);
    await tester.longPress(find.text('chess'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('No category'));
    await tester.pumpAndSettle();
    expect(top(tester, 'CLUBS'), lessThan(top(tester, 'sci-fi')));
    expect(top(tester, 'sci-fi'), lessThan(top(tester, 'CHANNELS')));
    expect(top(tester, 'CHANNELS'), lessThan(top(tester, 'chess')));
    final app = AppState.of(tester.element(find.byType(WorkspaceScreen)));
    expect(app.choice(WorkspaceLayouts.pref('discord:100'), ''), contains('"guild:100:6":""'));
    await tester.tap(find.text('CHANNELS'));
    await tester.pumpAndSettle();
    expect(find.text('chess'), findsNothing);
    expect(find.text('sci-fi'), findsOneWidget);
    expect(helper.ops.where((op) => op.contains('move')), isEmpty);
  });

  testWidgets('dragging sidebar channels and categories updates the local order only', (tester) async {
    final h = await SpaceHarness.load(tester);
    final (n, helper) = await started(tester, discord, 'discord');
    addTearDown(n.dispose);
    await h.shoot(tester, WorkspaceScreen(network: n, workspace: '100'), 'discord-sidebar-sort', size: SpaceHarness.computer);
    await tester.runAsync(settle);
    await tester.pumpAndSettle();

    Future<void> drag(String row, Finder target) async {
      final from = tester.getCenter(find.text(row));
      final to = tester.getCenter(target) - Offset(0, tester.getSize(target).height / 4);
      final gesture = await tester.startGesture(from, kind: PointerDeviceKind.mouse);
      for (var i = 1; i <= 12; i++) {
        await gesture.moveTo(Offset.lerp(from, to, i / 12)!);
        await tester.pump(const Duration(milliseconds: 17));
      }
      await gesture.up();
      await tester.pumpAndSettle();
    }

    final requests = helper.ops.length;
    await drag('GAMES', find.text('CLUBS'));
    expect(top(tester, 'GAMES'), lessThan(top(tester, 'CLUBS')));
    await drag('sci-fi', find.text('chess'));
    expect(top(tester, 'GAMES'), lessThan(top(tester, 'sci-fi')));
    expect(top(tester, 'sci-fi'), lessThan(top(tester, 'chess')));
    await drag('chess', find.byKey(const ValueKey('workspace-drop-top')));
    expect(top(tester, 'chess'), lessThan(top(tester, 'news')));
    expect(helper.ops.skip(requests), isEmpty);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a channel dragged with the mouse onto another category\'s heading goes in at its top', (tester) async {
    final h = await SpaceHarness.load(tester);
    final (n, _) = await started(tester, discord, 'discord');
    await h.shoot(tester, WorkspaceScreen(network: n, workspace: '100'), 'discord-drag', size: SpaceHarness.computer);
    await tester.runAsync(settle);
    await h.again(tester, 'discord-drag');
    final from = tester.getCenter(find.text('chess'));
    final to = tester.getCenter(find.text('CLUBS'));
    final g = await tester.startGesture(from, kind: PointerDeviceKind.mouse);
    for (var i = 1; i <= 10; i++) {
      await g.moveTo(Offset.lerp(from, to, i / 10)!);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await tester.pumpAndSettle();
    expect(top(tester, 'CLUBS'), lessThan(top(tester, 'chess')));
    expect(top(tester, 'chess'), lessThan(top(tester, 'sci-fi')));
    await tester.pump(const Duration(seconds: 6));
    n.dispose();
  });

  testWidgets('Slack: a section of one\'s own, with channels in it, and the Arrange channels page', (tester) async {
    final h = await SpaceHarness.load(tester);
    final (n, _) = await started(
        tester,
        (r) => switch (r['op']) {
              'workspaces' => [
                  {'id': 'T1', 'name': 'Acme', 'domain': 'acme', 'url': 'https://acme.slack.com', 'me': 'U1', 'connected': true},
                ],
              'channels' => [
                  {'id': 'T1:C1', 'name': 'general', 'member': true},
                  {'id': 'T1:C2', 'name': 'design', 'member': true},
                  {'id': 'T1:C3', 'name': 'random', 'member': true},
                ],
              _ => null,
            },
        'slack');
    final layout = jsonEncode({
      'groups': ['own:w', ''],
      'placed': {'T1:C3': 'own:w'},
      'order': <String, List<String>>{},
      'own': {'own:w': 'Work'},
    });
    await h.shoot(tester, WorkspaceScreen(network: n, workspace: 'T1'), 'slack-sections', choices: {WorkspaceLayouts.pref('slack:T1'): layout});
    await tester.runAsync(settle);
    await h.again(tester, 'slack-sections');
    // Work, with random in it, above the rest (by name, as Slack has them).
    expect(top(tester, 'WORK'), lessThan(top(tester, 'random')));
    expect(top(tester, 'random'), lessThan(top(tester, 'design')));
    expect(top(tester, 'design'), lessThan(top(tester, 'general')));
    await tester.tap(find.text('WORK'));
    await tester.pumpAndSettle();
    expect(find.text('random'), findsNothing);
    final app = AppState.of(tester.element(find.byType(WorkspaceScreen)));
    await tester.pumpWidget(const SizedBox.shrink());
    await h.shoot(tester, WorkspaceScreen(network: n, workspace: 'T1'), 'slack-reopened', choices: {...app.withPrefix('workspace_layout:'), ...app.withPrefix('sidebar_folded:')});
    await tester.runAsync(settle);
    await h.again(tester, 'slack-reopened');
    expect(find.text('random'), findsNothing);
    expect(find.text('general'), findsOneWidget);
    await tester.tap(find.text('WORK'));
    await tester.pumpAndSettle();
    expect(find.text('random'), findsOneWidget);
    // The Arrange channels page: every group's heading, none too, and its channels.
    await tester.longPress(find.text('WORK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Arrange channels'));
    await tester.pumpAndSettle();
    expect(find.byType(ArrangeChannelsScreen), findsOneWidget);
    for (final k in ['arrange-group-own:w', 'arrange-group-', 'arrange-channel-T1:C3', 'arrange-channel-T1:C1', 'arrange-reset']) {
      expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
    }
    expect(tester.widget<ArrangeChannelsScreen>(find.byType(ArrangeChannelsScreen)).usagePage, 'workspace/slack/arrange');
    final first = find.byKey(const ValueKey('arrange-channel-T1:C3'));
    final last = find.byKey(const ValueKey('arrange-channel-T1:C1'));
    final grip = find.descendant(of: first, matching: find.byType(ReorderableDragStartListener));
    final from = tester.getCenter(grip);
    final to = Offset(from.dx, tester.getBottomRight(last).dy + 24);
    final finger = await tester.startGesture(from);
    await tester.pump();
    for (var step = 1; step <= 12; step++) {
      await finger.moveTo(Offset.lerp(from, to, step / 12)!);
      await tester.pump(const Duration(milliseconds: 40));
    }
    await tester.pump(const Duration(milliseconds: 300));
    await finger.up();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(first).dy, greaterThan(tester.getTopLeft(last).dy));
    await tester.tap(find.byKey(const ValueKey('arrange-new-section')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), '  Projects  ');
    await tester.tap(find.byKey(const ValueKey('words-save')));
    await tester.pumpAndSettle();
    expect(find.text('PROJECTS'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('arrange-reset')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('arrange-reset')), findsNothing);
    expect(find.byKey(const ValueKey('arrange-group-own:w')), findsNothing);
    expect(find.text('PROJECTS'), findsNothing);
    expect(first, findsOneWidget);
    await h.again(tester, 'slack-arrange');
    await tester.pump(const Duration(seconds: 6));
    n.dispose();
  });
}
