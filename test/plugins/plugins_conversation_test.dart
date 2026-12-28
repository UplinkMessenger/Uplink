import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/plugins/actions.dart' show ActionsPlugin, ActionChips;
import 'package:ghost_messaging/plugins/conversation.dart';
import 'package:ghost_messaging/plugins/plugin.dart' show SlotFill, Slots;
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/replies.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/common/common.dart';
import 'package:ghost_messaging/ui/chat/message_popover.dart';

import '../support/list_harness.dart';
import '../support/test_plugins.dart';

/// The three slots in a conversation (its header, its composer, a message's menu) as lib/plugins/conversation.dart
/// answers them, on a page made for the test: lib/ui/chat/thread.dart does not ask for them yet.
Message _message(String body, {bool outgoing = false}) => Message(id: 1, kind: 'sms', address: outgoing ? '' : '70001', body: body, date: DateTime(2026), outgoing: outgoing, state: 'received');

class _Tickets extends TicketsPlugin {
  _Tickets({required this.inline});
  final bool inline;

  @override
  List<SlotFill> get slots => [
    for (final fill in super.slots)
      if (inline || fill.slot == Slots.messageMenu) fill,
    if (inline) Slots.underMessage.fill((context, place, prefs) => [
      if (place.tags.detail('ticket') case final number?) Text('Ticket $number'),
    ]),
  ];
}

class _Page extends StatelessWidget {
  const _Page(this.plugins, this.newest);
  final ConversationPlugins plugins;
  final Message newest;

  @override
  Widget build(BuildContext context) => GhostPage(
        title: 'A conversation',
        actions: plugins.header(context, newest: newest),
        body: Column(children: [
          Row(children: plugins.composer(context, text: 'so far')),
          IconTap(icon: Lucide.ellipsis, label: 'Menu', onPressed: () => showChoices(context, choices: plugins.message(context, newest))),
        ]),
      );
}

Finder _icon(String label) => find.byWidgetPredicate((w) => w is IconTap && w.label == label);

void main() {
  late PluginRegistry shipped;
  setUp(() => shipped = PluginRegistry.instance);
  tearDown(() => PluginRegistry.instance = shipped);

  testWidgets('quick actions need no tags, but the menu and newly installed cards still get them', (tester) async {
    ListPhone([]).install();
    final menu = _Tickets(inline: false);
    final registry = PluginRegistry([const ActionsPlugin(), menu]);
    final plugins = ConversationPlugins(thread: 7, people: () => const [Person(address: '70001')], registry: registry);
    final state = AppState();
    final ticket = _message('Your ticket 4411 is ready');
    await pumpScreen(tester, await loadSheet(tester), _Page(plugins, ticket), state);
    final context = tester.element(find.byType(_Page));
    final chips = plugins.under(context, _message('Your code is 482913')).whereType<ActionChips>().single;
    expect(chips.actions.map((a) => a.label), ['Copy 482913']);
    expect(menu.asked, 0, reason: 'neither an empty header nor Quick Actions reads tags');
    expect(plugins.message(context, ticket).map((c) => c.label), ['Copy 4411']);
    expect(menu.asked, 1);

    final inline = _Tickets(inline: true);
    expect(registry.replace(inline), isNull);
    expect(plugins.header(context, newest: ticket).whereType<IconTap>().single.label, 'Copy 4411');
    expect(plugins.composer(context).whereType<IconTap>().single.label, 'Ask for a ticket');
    expect(plugins.under(context, ticket).whereType<Text>().single.data, 'Ticket 4411');
    expect(inline.asked, 2, reason: 'header and message facts are distinct');

    state.setFlag(PluginRegistry.switchKey(inline), false);
    await settle(tester);
    expect(plugins.header(context, newest: ticket), isEmpty);
    expect(plugins.under(context, ticket).whereType<Text>(), isEmpty);
    expect(registry.uninstall(inline.id), isTrue);
    expect(plugins.composer(context), isEmpty);
    expect(plugins.under(context, _message('Your code is 482913')).whereType<ActionChips>(), hasLength(1));
  });

  testWidgets('empty message slots never classify a visible bubble just to present an empty list', (tester) async {
    ListPhone([]).install();
    final menu = _Tickets(inline: false);
    final plugins = ConversationPlugins(
      thread: 7, people: () => const [Person(address: '70001')], registry: PluginRegistry([menu]),
    );
    final message = _message('Your ticket 4411 is ready');
    await pumpScreen(tester, await loadSheet(tester), _Page(plugins, message), AppState());
    final context = tester.element(find.byType(_Page));
    expect(plugins.under(context, message), isEmpty);
    expect(menu.asked, 0);
    expect(plugins.message(context, message).single.label, 'Copy 4411');
  });

  testWidgets('inline times wrap with large text and use the local 24-hour clock', (tester) async {
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final state = AppState();
    const key = ValueKey('message');
    await pumpScreen(tester, await loadSheet(tester), const SizedBox(key: key), state, size: const Size(320, 480));
    final now = DateTime.now();
    final times = remindTimes(DateTime(now.year, now.month, now.day, 17, 15));
    var chosen = -1;
    showMessagePopover(tester.element(find.byKey(key)), bubble: const Rect.fromLTWH(12, 110, 160, 36), outgoing: true, choices: [
      Choice('Unrelated bell', Lucide.bell, () {}),
      for (final (i, time) in times.indexed)
        Choice('Option $i', Lucide.bell, () => chosen = i, reminderAt: time.at.toUtc()),
      Choice('Snooze', Lucide.clock, () {}),
    ]);
    await settle(tester);
    expect(find.text('Unrelated bell'), findsOneWidget);
    expect(find.text('Remind me'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Tomorrow'), findsNWidgets(2));
    expect(tester.getCenter(find.text('09:00')).dy, greaterThan(tester.getCenter(find.text('18:15')).dy));
    await tester.ensureVisible(find.text('18:00'));
    await tester.tap(find.text('18:00'));
    await settle(tester);
    expect(chosen, 1);
  });

  testWidgets('one reminder row uses the plugin times across midnight in each message menu', (tester) async {
    final today = DateTime.now();
    final late = DateTime(today.year, today.month, today.day, 23, 25);
    final plugin = RepliesPlugin(now: () => late);
    final registry = PluginRegistry([plugin, TicketsPlugin()]);
    final plugins = ConversationPlugins(thread: 7, people: () => const [Person(address: '70001')], registry: registry);
    final message = _message('Your ticket 4411 is ready');
    final scheduled = <int>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method != 'remind') return null;
      scheduled.add(call.arguments['at'] as int);
      return true;
    });
    final state = AppState();
    await pumpScreen(tester, await loadSheet(tester), _Page(plugins, message), state);
    final context = tester.element(find.byType(_Page));
    final choices = plugins.message(context, message);
    final times = remindTimes(late);
    expect(choices.map((c) => c.reminderAt).whereType<DateTime>(), times.map((t) => t.at));
    for (var i = 0; i < times.length; i++) {
      if (i == 0) {
        showMessagePopover(context, bubble: const Rect.fromLTWH(20, 100, 195, 40), outgoing: false, choices: choices);
      } else {
        showChoices(context, anchor: i == 1 ? const Offset(35, 110) : null, choices: choices);
      }
      await settle(tester);
      expect(find.text('Remind me'), findsOneWidget);
      expect(find.text('Tomorrow'), findsNWidgets(3));
      final buttons = [for (final t in times) find.text(clock(t.at))];
      expect(buttons.map((b) => tester.getCenter(b).dy).toSet(), hasLength(1), reason: 'Menu $i, ${buttons.map(tester.getRect)}');
      await tester.tap(buttons[i]);
      await settle(tester);
      expect(scheduled, times.take(i + 1).map((t) => t.at.millisecondsSinceEpoch));
      expect(find.text('Remind me'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
    }
    state.setFlag('plugin_replies_nudge', false);
    await settle(tester);
    expect(plugins.message(context, message).map((c) => c.label), ['Copy 4411']);
  });

  testWidgets('a plugin\'s buttons for the header and the composer, and its line in a message\'s menu, each do their work', (tester) async {
    final registry = PluginRegistry([TicketsPlugin()]);
    final phone = ListPhone([])..install();
    final sheet = await loadSheet(tester);
    final wrote = <String>[];
    final plugins = ConversationPlugins(thread: 7, people: () => const [Person(address: '70001')], write: wrote.add, registry: registry);
    await pumpScreen(tester, sheet, _Page(plugins, _message('Your ticket 4411 is ready')), AppState());

    // The header: the plugin's button for a conversation whose newest words name a ticket.
    await tester.tap(_icon('Copy 4411'));
    await settle(tester);
    expect(phone.copied, ['4411']);
    expect(find.text('Copied 4411'), findsOneWidget);

    // The composer: its button writes into the message.
    await tester.tap(_icon('Ask for a ticket'));
    await settle(tester);
    expect(wrote, ['Ticket please']);

    // A message's menu: its line, which copies. (The first copy's toast is let pass: it is where the menu rises.)
    await tester.pump(const Duration(seconds: 6));
    await settle(tester);
    await tester.tap(_icon('Menu'));
    await settle(tester);
    await tester.tap(find.text('Copy 4411').last);
    await settle(tester);
    expect(phone.copied, ['4411', '4411']);
  });

  testWidgets('with the plugin off, or a message it has nothing for, there is nothing to draw', (tester) async {
    final plugin = TicketsPlugin();
    final registry = PluginRegistry([plugin]);
    ListPhone([]).install();
    final sheet = await loadSheet(tester);
    final plugins = ConversationPlugins(thread: 7, people: () => const [Person(address: '70001')], registry: registry);
    final state = AppState();
    await pumpScreen(tester, sheet, _Page(plugins, _message('See you at 7')), state);
    expect(_icon('Copy 4411'), findsNothing);
    expect(_icon('Ask for a ticket'), findsOneWidget);
    final context = tester.element(find.byType(_Page));
    expect(plugins.message(context, _message('See you at 7')), isEmpty);
    state.setFlag(PluginRegistry.switchKey(plugin), false);
    await settle(tester);
    expect(_icon('Ask for a ticket'), findsNothing);
    expect(plugins.message(context, _message('Your ticket 4411 is ready')), isEmpty);
  });

  testWidgets('as the app ships, a message with a sign-in code has "Copy 482913" in its menu, and one of your own does not', (tester) async {
    final phone = ListPhone([])..install();
    final sheet = await loadSheet(tester);
    final plugins = ConversationPlugins(thread: 4, people: () => const [Person(address: '28849')]);
    final code = _message('Your verification code is 482913.');
    await pumpScreen(tester, sheet, _Page(plugins, code), AppState());
    final context = tester.element(find.byType(_Page));
    // Replies' reminders are in every message's menu (lib/plugins/replies.dart); Copy is a code's alone, and not in
    // one of your own.
    expect(plugins.message(context, _message('My code is 482913', outgoing: true)).map((c) => c.label), isNot(contains('Copy 482913')));
    expect(plugins.message(context, code).map((c) => c.label).first, 'Copy 482913');
    expect(plugins.message(context, code).map((c) => c.label), contains('Remind me in an hour'));
    expect(plugins.header(context, newest: code), isEmpty, reason: 'no plugin the app ships with puts anything in the header');
    await tester.tap(_icon('Menu'));
    await settle(tester);
    await tester.tap(find.text('Copy 482913'));
    await settle(tester);
    expect(phone.copied, ['482913']);
  });
}
