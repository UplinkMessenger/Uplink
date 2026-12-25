// The controls of two built-in filters: chats held back by the human check (lib/plugins/human_check.dart), and the
// Cleaner (lib/plugins/cleaner.dart), which goes on after one conversation fails to delete.
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/inbox/human_check.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/plugins/cleaner.dart';
import 'package:ghost_messaging/plugins/human_check.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/ui.dart';
import 'package:glacier/glacier.dart' show TokenSheet;

import '../inbox/human_check_test.dart' show GateNet;
import 'pack_plugin_test.dart' show Recorder;
import '../support/list_harness.dart';

class _Network extends GateNet {
  _Network() : super('signal');
  bool offline = true;
  @override
  Future<void> block(String chatId, {required String name, bool on = true}) async {
    if (offline) throw StateError('offline');
    await super.block(chatId, name: name, on: on);
  }
}

class _CleanerHost extends Recorder {
  late WidgetBuilder sheet;
  @override
  void present(WidgetBuilder page) => sheet = page;
  @override
  Future<void> deleteThread(int thread) async {
    if (thread == 2) throw StateError('already removed');
    await super.deleteThread(thread);
  }
}

void main() {
  testWidgets('Reopened held chats show cached status and can be blocked after reconnecting', (t) async {
    ListPhone(const []).install();
    final saved = PluginRegistry.instance;
    addTearDown(() {
      InboxNetwork.holding = null;
      Inbox.instance = null;
      HumanCheck.instance = null;
      PluginRegistry.instance = saved;
    });
    final net = _Network();
    final inbox = Inbox.of([net]);
    Inbox.instance = inbox;
    const plugin = HumanCheckPlugin();
    final registry = PluginRegistry.instance = PluginRegistry(const [plugin]);
    final app = AppState()..setFlag('plugin_humancheck', true);
    final prefs = registry.prefsOf(plugin, AppStore(app));
    final summary = plugin.settingsPage!.summary!;
    expect(summary(prefs), 'No networks chosen');
    app.setFlag('plugin_humancheck_net_signal', true);
    expect(summary(prefs), 'Signal');
    app.keep(
      HumanCheck.keyOf('signal'),
      jsonEncode({
        'since': 1,
        'chats': {
          for (final s in [HoldState.unsent, HoldState.manual, HoldState.failed])
            s.name: HoldRecord(state: s, title: s.name, at: DateTime.now().millisecondsSinceEpoch).toJson(),
        },
      }),
    );
    startHumanCheck(app);
    final check = HumanCheck.instance!;
    await pumpScreen(
      t,
      await loadSheet(t),
      HeldPage(check: check, inbox: inbox),
      app,
      size: const Size(490, 1120),
    );
    expect(find.text('Waiting for your review'), findsOneWidget);
    expect(find.text('Answered wrong twice'), findsOneWidget);
    expect(find.text("The question couldn't be sent"), findsOneWidget);
    final row = find.byKey(const ValueKey('humancheck-held-signal:manual'));
    Future<void> block() async {
      await t.tap(row);
      await settle(t);
      await t.tap(find.text('Block'));
      await settle(t);
    }

    await block();
    expect(find.textContaining('offline'), findsOneWidget);
    expect(row, findsOneWidget);
    expect(net.blocked, isEmpty);
    await t.pump(const Duration(seconds: 8));
    await settle(t);
    net.offline = false;
    await block();
    expect(row, findsNothing);
    expect(net.blocked, ['manual']);
    expect(check.recordOf('signal', 'manual')!.state, HoldState.blocked);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 8));
  });

  testWidgets('Each connected inbox remains reachable in a narrow sidebar and the filter opens in Dial-Up', (t) async {
    String? selected;
    final base = await loadSheet(t);
    final sheet = TokenSheet.kept([...base.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]);
    await pumpScreen(
      t,
      sheet,
      StatefulBuilder(
        builder: (context, rebuild) {
          final tabs = SectionTabs(
            sections: const [],
            counts: const {},
            unread: const {},
            chosen: selected,
            onPick: (id) => rebuild(() => selected = id),
            extra: [for (var i = 1; i <= 9; i++) (id: '$i', icon: Lucide.messageSquare, label: 'Choice $i', count: 0)],
            marks: {for (var i = 1; i <= 9; i++) '$i': Text('N$i')},
          );
          return InboxBarTheme(
            builder: (tabs, filter, standard) => standard,
            child: Column(
              children: [
                SizedBox(width: 175, child: tabs),
                FilterButton(hidden: 2, rows: (_) => [const Text('Only special')]),
              ],
            ),
          );
        },
      ),
      AppState(),
    );
    final last = find.text('N9');
    final bounds = t.getRect(find.byType(SectionTabs));
    expect(bounds.contains(t.getCenter(last)), isFalse);
    await t.drag(find.byType(SectionTabs), const Offset(-340, 0));
    await settle(t);
    expect(bounds.contains(t.getCenter(last)), isTrue);
    await t.tapAt(t.getCenter(last));
    await settle(t);
    expect(selected, '9');
    expect(find.text('2'), findsOneWidget);
    await t.tap(find.byType(FilterButton));
    await settle(t);
    expect(find.text('Only special'), findsOneWidget);
  });

  testWidgets('Cleaner keeps processing the selected group after a single failed deletion', (t) async {
    ListPhone(const []).install();
    const plugin = CleanerPlugin();
    final registry = PluginRegistry(const [plugin]);
    const place = ListPlace(
      groups: [
        ListGroup(id: 'spam', label: 'Spam', icon: Lucide.triangleAlert, threads: [1, 2, 3]),
        ListGroup(id: ListGroup.othersId, label: 'Personal', icon: Lucide.messageSquare, threads: [4]),
      ],
    );
    final app = AppState();
    final action = registry.actions(Slots.listHeader, place, AppStore(app)).single.action;
    expect(action.label, 'Clean up');
    expect(plugin.adds.single, contains('brush'));
    expect(plugin.reaches.single.label, contains('Deletes whole conversations'));
    final host = _CleanerHost();
    action.run(host);
    await pumpScreen(t, await loadSheet(t), Builder(builder: host.sheet), app);
    expect(t.widget<CleanerSheet>(find.byType(CleanerSheet)).usagePage, 'drawer/cleaner');
    for (final text in ['Spam', 'Delete 3 conversations', 'Delete']) {
      await t.tap(find.text(text));
      await settle(t);
    }
    expect(host.did, ['delete 1', 'delete 3', 'reload']);
    expect(find.text("2 conversations deleted, 1 couldn't be."), findsOneWidget);
  });
}
