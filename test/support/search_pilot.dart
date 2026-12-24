import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/ui/command_palette/command_palette.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';

import '../inbox/inbox_screens_test.dart' show FakeNetwork;
import 'list_harness.dart';

/// Drive the shipped Messages tab with a synthetic local inbox.
Future<FakeNetwork> openSearchPilot(WidgetTester t, Map<String, List<InboxMessage>> histories, {bool mobile = false}) async {
  final plugins = PluginRegistry.instance;
  final oldReads = CommandPalette.debugMessagesRead;
  addTearDown(() {
    Inbox.instance = null;
    PluginRegistry.instance = plugins;
    CommandPalette.debugMessagesRead = oldReads;
  });
  ListPhone([]).install();
  PluginRegistry.instance = PluginRegistry(const []);
  final chats = [
    for (final id in histories.keys) InboxChat(network: 'telegram', id: id, title: 'Harbor', date: DateTime.utc(2026), group: true),
  ];
  final network = FakeNetwork('telegram', 'Telegram', chats, histories);
  Inbox.instance = Inbox.of([network]);
  final app = AppState()
    ..setTheme('dark')
    ..set(NavStyle.pref, NavStyle.rail.name);
  await pumpScreen(
    t,
    await loadSheet(t),
    const AppShell(),
    app,
    theme: 'dark',
    platform: mobile ? 'mobile' : 'desktop',
    size: mobile ? const Size(412, 892) : const Size(1240, 850),
  );
  AppShellState.live!.quickSwitch();
  await settle(t);
  CommandPalette.debugMessagesRead = 0;
  await t.tap(find.byKey(const ValueKey('command-filter-messages')));
  await settle(t);
  return network;
}

Finder get searchPilotField =>
    find.descendant(of: find.byKey(const ValueKey('command-query')), matching: find.byType(EditableText));

Future<void> closeSearchPilot(WidgetTester t, FakeNetwork network) async {
  expect(network.read, isEmpty);
  expect(network.wanted, isEmpty);
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 5));
}
