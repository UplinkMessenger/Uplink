import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/art/lucide.g.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/workspace_layout.dart';
import 'package:ghost_messaging/ui/workspace/arrange_channels.dart';
import 'package:ghost_messaging/ui/workspace/workspace_screen.dart' show WorkspaceScreen;

import 'inbox_account_helper_test.dart' show FakeHelper, settle;
import 'support/space_call_harness.dart';

/// Channels and their groups moved in an integrated Discord server and Slack workspace (lib/inbox/workspace_layout.dart;
/// Matt, 2026-12-14: "i'd like to be able to move around channels and groups of channels inside a integrated discord and
/// slack community"), kept in Uplink: nothing is asked of the helper.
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
    final n = AccountHelper(network == 'discord' ? discordService : slackService, link: () async => helper, folder: '${dir.path}/$network');
    await tester.runAsync(() async {
      await n.start(AppState());
      await settle();
    });
    return (n, helper);
  }

  double top(WidgetTester tester, String text) => tester.getTopLeft(find.text(text).first).dy;

  testWidgets('a Discord server drawn as arranged: a category moved up, a channel and a voice channel moved into it', (tester) async {
    final h = await SpaceHarness.load(tester);
    final (n, helper) = await started(tester, discord, 'discord');
    final layout = WorkspaceLayout(groups: ['60', '', '50'], placed: {'guild:100:1': '60', '300': '60'}, order: {'60': ['guild:100:1', 'guild:100:6', '300', '301']});
    await h.shoot(tester, WorkspaceScreen(network: n, workspace: '100'), 'discord-arranged', choices: {WorkspaceLayouts.pref('discord:100'): jsonEncode(layout.toJson())});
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
    final arrow = find.descendant(of: heading, matching: find.byWidgetPredicate((w) => w is AppIcon && w.icon == Lucide.chevronRight));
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
    final layout = WorkspaceLayout(groups: ['own:w', ''], placed: {'T1:C3': 'own:w'}, own: {'own:w': 'Work'});
    await h.shoot(tester, WorkspaceScreen(network: n, workspace: 'T1'), 'slack-sections', choices: {WorkspaceLayouts.pref('slack:T1'): jsonEncode(layout.toJson())});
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
    await h.again(tester, 'slack-arrange');
    await tester.pump(const Duration(seconds: 6));
    n.dispose();
  });
}
