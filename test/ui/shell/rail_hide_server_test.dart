import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind, kLongPressTimeout, kSecondaryButton;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/rail_order.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/workspace/workspace_screen.dart' show WorkspaceScreen;

import '../../inbox/inbox_account_helper_test.dart' show FakeHelper;
import '../../inbox/inbox_account_helper_test.dart' as helper show settle;
import '../../support/list_harness.dart';

/// A Discord server hidden from the rail by its menu (GMFB-171, Matt, 2026-12-12: "It'd be nice to be able to right
/// click discord servers and hide them"), in the app's own shell. That hiding stops nothing of the server, and the
/// settings page's way back, are in test/inbox/discord_servers_test.dart.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late AppState state;
  setUp(() {
    ListPhone([ListPhone.conversation(1, '+15551230001', 'See you at 7', name: 'Maya Chen')]).install();
    dir = Directory.systemTemp.createTempSync('ghost-hide-server');
    state = AppState();
  });
  tearDown(() {
    Inbox.instance = null;
    dir.deleteSync(recursive: true);
  });

  Finder face(String id) => find.byKey(ValueKey('rail-workspace-discord:$id'));

  /// The shell with [service] signed in to three servers.
  Future<AccountHelper> shell(WidgetTester tester, {HelperService? service, TextDirection? direction}) async {
    final link = FakeHelper()..linked = true;
    link.answer = (r) => switch (r['op']) {
          'workspaces' => [
              for (final (id, name) in const [('100', 'Book Club'), ('200', 'Chess'), ('300', 'Gardening')]) {'id': id, 'name': name, 'domain': '', 'url': 'https://discord.com/channels/$id', 'me': '9', 'connected': true},
            ],
          'chats' => [
              {'id': 'guild:100:1', 'title': 'Book Club › #general', 'group': true, 'team': '100', 'kind': 'channel', 'name': 'general', 'unread': 1, 'mentions': 2},
            ],
          _ => const [],
        };
    final n = AccountHelper(service ?? discordService, link: () async => link.lines, folder: dir.path);
    Inbox.instance = Inbox.of([n]);
    await tester.runAsync(() async {
      await n.start(state);
      await helper.settle();
    });
    state.set(NavStyle.pref, NavStyle.rail.name);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const AppShell(), state, size: const Size(1000, 760), platform: 'desktop', direction: direction);
    await settle(tester);
    return n;
  }

  Future<void> rightClick(WidgetTester tester, Finder on) async {
    final g = await tester.startGesture(tester.getCenter(on), kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
    await g.up();
    await settle(tester);
  }

  for (final direction in TextDirection.values) {
    testWidgets('right clicked and hidden, a server is off the rail; Undo brings it back to its place (${direction.name})', (tester) async {
      final n = await shell(tester, direction: direction);
      final at = tester.getCenter(face('200'));
      await rightClick(tester, face('200'));
      await tester.tap(find.text('Hide server'));
      await settle(tester);
      expect(face('200'), findsNothing);
      expect(face('100'), findsOneWidget);
      expect(n.synced('200'), isTrue);
      expect(find.text('Chess is hidden. Show it again in Discord\'s settings.'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await settle(tester);
      expect(tester.getCenter(face('200')), at);
      expect(n.hidden('200'), isFalse);
      await tester.pump(const Duration(seconds: 10));
    });
  }

  testWidgets('held with a finger, the same menu', (tester) async {
    final n = await shell(tester);
    final g = await tester.startGesture(tester.getCenter(face('200')), kind: PointerDeviceKind.touch);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
    await g.up();
    await settle(tester);
    await tester.tap(find.text('Hide server'));
    await settle(tester);
    expect(n.hidden('200'), isTrue);
    expect(face('200'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('the server open when it is hidden is closed, and Messages are there again', (tester) async {
    final n = await shell(tester);
    await tester.tap(face('100'));
    await settle(tester);
    expect(find.byType(WorkspaceScreen), findsOneWidget);
    // Another one hidden leaves it open.
    await rightClick(tester, face('300'));
    await tester.tap(find.text('Hide server'));
    await settle(tester);
    expect(find.byType(WorkspaceScreen), findsOneWidget);
    // Its toast gone, not over the sheet.
    await tester.pump(const Duration(seconds: 10));
    await settle(tester);
    // From the menu under its own name, which is the same one.
    await tester.tap(find.byKey(const ValueKey('workspace-title')));
    await settle(tester);
    await tester.tap(find.text('Hide server'));
    await settle(tester);
    expect(n.hidden('100'), isTrue);
    expect(find.byType(WorkspaceScreen), findsNothing);
    expect(find.text('Maya Chen'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Undo'));
    await settle(tester);
    expect(face('100'), findsOneWidget, reason: 'the page its menu was opened on is gone, and Undo still works');
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('hidden in a folder, it keeps its place there for when it is shown', (tester) async {
    final n = await shell(tester);
    final order = RailOrder.of(state);
    final keys = [for (final id in ['100', '200', '300']) RailOrder.workspaceKey('discord:$id')];
    final f = (await order.change.railCombine(present: keys, key: keys[1], onto: keys[0]))!;
    await order.change.railToggle(f);
    await settle(tester);
    expect(find.byKey(ValueKey('rail-folder-$f')), findsOneWidget);
    // One of its two left: drawn as that one alone.
    n.setHidden('200', true);
    await settle(tester);
    expect(find.byKey(ValueKey('rail-folder-$f')), findsNothing);
    expect(face('100'), findsOneWidget);
    n.setHidden('100', true);
    await settle(tester);
    expect(face('100'), findsNothing);
    expect(face('300'), findsOneWidget);
    n.setHidden('100', false);
    n.setHidden('200', false);
    await settle(tester);
    expect(find.byKey(ValueKey('rail-folder-$f')), findsOneWidget);
    expect(order.folder(f)!.items, [keys[0], keys[1]]);
  });

  testWidgets('a Slack workspace\'s menu has no hiding: it is signed out of, and is in no list to come back from', (tester) async {
    await shell(tester, service: slackService);
    await rightClick(tester, find.byKey(const ValueKey('rail-workspace-slack:200')));
    expect(find.text('Add another workspace'), findsOneWidget);
    expect(find.text('Hide server'), findsNothing);
  });
}
