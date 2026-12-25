// The places built-in plugins show themselves: controls over a conversation, inbox actions, the translation picker and
// the reminder offered after a promise.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/chat/effects.dart';
import 'package:ghost_messaging/kit/settings_kit.dart';
import 'package:ghost_messaging/plugins/conversation.dart';
import 'package:ghost_messaging/plugins/live_captions.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/replies.dart';
import 'package:ghost_messaging/plugins/settings.dart';
import 'package:ghost_messaging/plugins/strangers.dart';
import 'package:ghost_messaging/plugins/translate.dart';
import 'package:ghost_messaging/plugins/ui.dart';
import 'package:ghost_messaging/plugins/watch_together.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/circles/circle_face.dart';
import 'package:ghost_messaging/ui/inbox/discord_cloner_screen.dart';
import 'package:ghost_messaging/ui/plugins_page/catalog_art.dart';
import 'package:ghost_messaging/ui/plugins_page/plugins_page.dart';
import 'package:ghost_messaging/ui/calls/voice_changer_ui.dart';
import '../support/list_harness.dart';

Future<void> _show(WidgetTester tester, Widget child) async {
  ListPhone(const []).install();
  await pumpScreen(tester, await loadSheet(tester), child, AppState());
  await settle(tester);
}

Finder _key(String id) => find.byKey(ValueKey(id));

void main() {
  testWidgets('only an active call or watch party may put controls over a conversation', (tester) async {
    await _show(
      tester,
      const Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CaptionsPanel(),
          WatchingLine(),
          LiveChangerLine(),
          BubbleEntrance(
            effect: BubbleEffect.gentle,
            play: true,
            child: TitleBarMark(icon: Lucide.plus, child: Text('Ready')),
          ),
        ],
      ),
    );
    for (final type in [CaptionsPanel, WatchingLine, LiveChangerLine]) {
      expect(tester.getSize(find.byType(type)).height, 0);
    }
    expect(find.text('Ready'), findsOneWidget);
    expect(tester.getSize(find.byType(BubbleEntrance)).height, greaterThan(0));
  });
  testWidgets('inbox actions distinguish empty counts and defer unknown business contacts', (tester) async {
    final actions = <String>[];
    await _show(
      tester,
      Column(
        children: [
          for (final unread in [0, 3]) MarkAllRead(unread: unread, onPress: () => actions.add('$unread')),
          StrangerLine(address: '5550123', guess: 'business', away: () => actions.add('dismiss')),
          GoWord('Continue', onPress: () => actions.add('continue')),
        ],
      ),
    );
    expect(find.textContaining('looks like a business'), findsOneWidget);
    for (final label in ['nothing unread', '3 unread']) {
      await tester.tap(find.bySemanticsLabel('Mark all read, $label'));
    }
    await tester.tap(find.text('Not now'));
    await tester.tap(find.text('Continue'));
    expect(actions, ['3', 'dismiss', 'continue']);
  });
  testWidgets('a translation spotlight, the plugin entry and server importer are separate targets', (tester) async {
    var opened = 0;
    final registry = PluginRegistry([const TranslatePlugin()]);
    await _show(
      tester,
      Column(
        children: [
          const SpotlightArt(plugin: TranslatePlugin()),
          PluginsEntry(registry: registry, onOpen: () => opened++),
          const DiscordClonerRow(),
        ],
      ),
    );
    expect(find.text('¡Hola!'), findsOneWidget);
    expect(find.text('Hello!'), findsOneWidget);
    expect(find.text('Clone a Discord server'), findsOneWidget);
    await tester.tap(_key('plugins-entry'));
    expect(opened, 1);
  });
  testWidgets('choose a translation target by its native name and keep it after closing the picker', (tester) async {
    const plugin = TranslatePlugin();
    final registry = PluginRegistry([plugin]);
    final app = AppState();
    final store = AppStore(app);
    registry.setOn(plugin, store, true);
    ListPhone(const []).install();
    await pumpScreen(
      tester,
      await loadSheet(tester),
      Builder(builder: (context) => ListView(children: pluginOwnSettings(context, plugin, registry, app))),
      app,
    );
    await settle(tester);
    await tester.tap(find.text('Your language'));
    await settle(tester);
    await tester.enterText(find.byType(EditableText), 'Français');
    await settle(tester);
    expect(find.text('German'), findsNothing);
    await tester.tap(find.byWidgetPredicate((w) => w is Pick && w.label == 'French'));
    await settle(tester);
    expect(registry.prefsOf(plugin, store).get('to'), 'fr');
  });
  testWidgets('a reminder is offered after a promise and disappears once I start typing', (tester) async {
    final replies = RepliesPlugin(now: () => DateTime(2026, 1, 1, 10));
    final registry = PluginRegistry([replies]);
    final plugins = ConversationPlugins(
      thread: 7,
      people: () => const [Person(address: '70001')],
      registry: registry,
    );
    final draft = ValueNotifier('');
    addTearDown(draft.dispose);
    ListPhone(const []).install();
    final app = AppState();
    registry.setOn(replies, AppStore(app), true);
    await pumpScreen(
      tester,
      await loadSheet(tester),
      ValueListenableBuilder<String>(
        valueListenable: draft,
        builder: (context, text, _) => Column(
          children: plugins.aboveComposer(context, text: text, lastOut: "I'll send you the photos tonight at 8", title: 'Maya'),
        ),
      ),
      app,
    );
    await settle(tester);
    final reminder = find.textContaining('You promised something');
    expect(reminder, findsOneWidget);
    draft.value = 'Here they are';
    await tester.pump();
    expect(reminder, findsNothing);
  });
}
