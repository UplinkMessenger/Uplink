import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/claude/assistant.dart';
import 'package:ghost_messaging/claude/claude_agent.dart';
import 'package:ghost_messaging/claude/claude_dm.dart';
import 'package:ghost_messaging/claude/claude_network.dart';
import 'package:ghost_messaging/claude/claude_runner.dart';
import 'package:ghost_messaging/claude/uplink_project.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/l10n/words.dart';
import 'package:ghost_messaging/ui/assistant_tasks.dart';
import 'package:ghost_messaging/ui/claude_settings.dart';
import 'package:ghost_messaging/ui/common.dart' show RightClick;
import 'package:ghost_messaging/ui/inbox_ui.dart';
import 'package:ghost_messaging/ui/settings.dart';

import '../tool/l10n.dart' show keyOf;
import 'support/list_harness.dart';

void main() {
  setUpAll(() async {
    RightClick.watch();
    for (final (family, file) in [('Inter Variable', 'InterVariable'), ('JetBrains Mono Variable', 'JetBrainsMonoVariable')]) {
      await (FontLoader(family)..addFont(File('assets/fonts/$file-latin.ttf').readAsBytes().then(ByteData.sublistView))).load();
    }
  });

  late AppState app;
  setUp(() {
    ListPhone(const []).install();
    Inbox.instance = Inbox.of(const []);
    ClaudeNetwork.debugReset();
    app = AppState();
    final now = DateTime.now();
    final noon = DateTime(now.year, now.month, now.day, 12);
    final tasks = [
      ('Polish the mobile composer', 'Should the attachment button stay visible while typing?', ClaudeTaskStatus.asking, .84, 7),
      ('Fix unread counts across devices', 'Running flutter test test/inbox_test.dart', ClaudeTaskStatus.running, .32, 19),
      ('Add keyboard shortcuts to search', 'Added Cmd+K and Escape. All 12 tests passed.', ClaudeTaskStatus.done, 1.16, 66),
      ('Update the release notes', 'Drafted a summary of the new voice controls.', ClaudeTaskStatus.done, .18, 1550),
      ('Review the relay reconnect logic', 'The retry tests pass with the new backoff.', ClaudeTaskStatus.done, .67, 1660),
    ];
    for (final a in Assistant.hosted) {
      final messages = <ClaudeMessage>[];
      final states = <ClaudeTaskState>[];
      for (final (i, (title, reply, status, cost, minutes)) in tasks.indexed) {
        final at = noon.subtract(Duration(minutes: minutes)).millisecondsSinceEpoch;
        messages.add(ClaudeMessage(id: 't$i', by: ClaudeBy.me, text: title, at: at));
        messages.add(ClaudeMessage(id: 'r$i', by: ClaudeBy.claude, root: 't$i', text: reply, at: at + 1000));
        states.add(ClaudeTaskState(task: 't$i', status: status, at: at + 2000, runner: 'MacBook Pro', doing: status.open ? reply : '', cost: cost));
      }
      app.set('plugin_${a.name}', 'on');
      app.keep('${a.name}_desk', jsonEncode({'run': false, 'folder': '/Users/ava/Development'}));
      app.keep('${a.name}_pick_model', a.defaultModel);
      app.keep('${a.name}_pick_effort', 'high');
      app.keep('${a.name}_dm', jsonEncode({'m': messages, 's': states}));
    }
    ClaudeNetwork.codexForTest = (
      send: (_, _, _, _) => throw StateError('unexpected request'),
      log: ClaudeTaskMemory(),
      shell: (_) => FakeClaudeShell((_) => throw StateError('unexpected command')),
      key: 'sk-proj-test-key-123456',
    );
    ClaudeNetwork.startApp(app);
    for (final n in ClaudeNetwork.visible) {
      n.dm.here('MacBook Pro');
    }
  });
  tearDown(() {
    ClaudeNetwork.debugReset();
    ClaudeNetwork.codexForTest = null;
    Inbox.instance = null;
  });

  testWidgets('both plugins have separate layouts, threads, filters, pins and actions', (tester) async {
    final sheet = await loadSheet(tester);
    final n = ClaudeNetwork.codex;
    final claude = ClaudeNetwork.instance;
    expect(ClaudeNetwork.visible.map((a) => a.id), containsAll(['claude', 'codex']));
    expect(n.setup.model, 'gpt-5.5');
    expect(claude.setup.model, 'opus');
    expect(n.picksIn('codex').first.options.map((o) => o.$1), isNot(contains('opus')));
    expect(n.chats.single.network, 'codex');
    expect(n.chats.single.id, 'codex');
    await n.pin('codex', false);
    expect(claude.pinned, isTrue);
    expect(n.pinned, isFalse);
    expect(TaskLayout.values.map((l) => l.name), ['focus', 'timeline', 'board', 'terminal']);
    n.layout = 'inbox';
    expect(n.layout, 'focus');
    await pumpScreen(tester, sheet, InboxChatScreen(network: n, chatId: n.id), app);
    expect(find.byKey(const ValueKey('codex-face')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('task-layout')));
    await settle(tester);
    expect(find.text('Inbox'), findsNothing);
    expect(find.text('Focus'), findsNothing);
    expect(find.text('Focus + Inbox'), findsWidgets);
    await tester.tap(find.text('Board').last);
    await settle(tester);
    expect(n.layout, 'board');
    expect(claude.layout, 'focus');
    await tester.tap(find.byKey(const ValueKey('task-layout')));
    await settle(tester);
    await tester.tap(find.text('Focus + Inbox').last);
    await settle(tester);
    expect(n.layout, 'focus');
    expect(claude.layout, 'focus');
    await tester.tap(find.byKey(const ValueKey('task-action-t1')));
    await settle(tester);
    expect(n.dm.stateOf('t1').status, ClaudeTaskStatus.stopped);
    expect(claude.dm.stateOf('t1').status, ClaudeTaskStatus.running);
    await tester.tap(find.byKey(const ValueKey('filter-you')));
    await settle(tester);
    expect(claude.filterIn(claude.id), 'all');
    expect(find.text('Fix unread counts across devices'), findsNothing);
    await tester.tap(find.text('Answer in thread'));
    await settle(tester);
    expect(find.text('Reply in thread'), findsOneWidget);
    expect(find.byKey(const ValueKey('uplink-prompts')), findsNothing);
    n.setFilterIn(n.id, 'working');
    await settle(tester);
    expect(find.textContaining('Should the attachment button', findRichText: true), findsOneWidget);
    await pumpScreen(tester, sheet, const SizedBox(), app);
    ClaudeNetwork.debugReset();
    ClaudeNetwork.startApp(app);
    expect(ClaudeNetwork.codex.layout, 'focus');
    expect(ClaudeNetwork.codex.pinned, isFalse);
    app.set('plugin_codex', 'off');
    expect(ClaudeNetwork.visible.single.id, 'claude');
  });

  testWidgets('Focus + Inbox promotes a question once, then the active task and finally a regular list', (tester) async {
    final sheet = await loadSheet(tester);
    final n = ClaudeNetwork.instance;
    final task = n.dm.write('A new task');
    await pumpScreen(
      tester,
      sheet,
      InboxChatScreen(network: n, chatId: n.id),
      app,
      size: const Size(414, 1200),
    );
    Finder row(String id) => find.byKey(ValueKey('task-$id'));
    expect(find.text('Answer in thread'), findsOneWidget);
    expect(row('t0'), findsOneWidget);
    expect(tester.getTopLeft(row('t0')).dy, lessThan(tester.getTopLeft(row(task)).dy));
    expect(find.text('Running flutter test test/inbox_test.dart'), findsOneWidget);
    expect(find.text('Added Cmd+K and Escape. All 12 tests passed.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('task-action-t0')));
    await settle(tester);
    expect(row('t0'), findsNothing);
    expect(find.text('Open thread'), findsOneWidget);
    expect(tester.getTopLeft(row('t1')).dy, lessThan(tester.getTopLeft(row(task)).dy));
    n.setFilterIn(n.id, 'archived');
    await settle(tester);
    expect(row('t0'), findsOneWidget);
    expect(find.text('Answer in thread'), findsNothing);
    n.setFilterIn(n.id, 'done');
    await settle(tester);
    expect(row('t2'), findsOneWidget);
    expect(tester.getSize(row('t2')).width, tester.getSize(find.byType(AssistantTasks)).width);
    expect(find.text('Other tasks'), findsNothing);
    expect(find.text('Open thread'), findsNothing);
  });

  testWidgets('finishing the last focused task restores the inbox without animating incompatible borders', (tester) async {
    final sheet = await loadSheet(tester);
    final n = ClaudeNetwork.codex;
    n.dm.say(n.dm.stateOf('t1').copyWith(status: ClaudeTaskStatus.done));
    await pumpScreen(tester, sheet, InboxChatScreen(network: n, chatId: n.id), app);
    expect(find.text('Answer in thread'), findsOneWidget);
    n.dm.say(n.dm.stateOf('t0').copyWith(status: ClaudeTaskStatus.done));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 65));
    expect(tester.takeException(), isNull);
    expect(find.text('Answer in thread'), findsNothing);
    expect(find.text('Other tasks'), findsNothing);
    expect(find.text('Polish the mobile composer'), findsOneWidget);
    await settle(tester);
  });

  testWidgets('Codex settings have a separate key, model and permission controls', (tester) async {
    addClaudeSettings();
    addTearDown(() => SettingsSources.remove(claudeSettingsSections));
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const SettingsSectionScreen('codex'), app, size: const Size(412, 1750));
    expect(find.text('OpenAI API key'), findsOneWidget);
    expect(find.text('…3456'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('codex-model')));
    await settle(tester);
    for (final name in ['GPT-6.3 Astra', 'GPT-6.2 Sol', 'GPT-6.1 Terra', 'GPT-6 Luna', 'GPT-5.4 mini']) {
      expect(find.text(name), findsOneWidget);
    }
    await tester.tap(find.text('GPT-6 Luna'));
    await settle(tester);
    expect(ClaudeNetwork.codex.setup.model, 'gpt-6-luna');
    await tester.tap(find.byKey(const ValueKey('codex-model')));
    await settle(tester);
    await tester.tap(find.text('GPT-5.4 mini'));
    await settle(tester);
    expect(ClaudeNetwork.codex.setup.model, 'gpt-5.4-mini');
    expect(ClaudeNetwork.instance.setup.model, 'opus');
    if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/assistant-layouts/settings.png'));
  });

  final menu = find.byKey(const ValueKey('choice-menu'));
  Finder keyed(String k) => find.byKey(ValueKey(k));

  testWidgets('desktop local assistant opens the download picker instead of hosted controls', (tester) async {
    final n = ClaudeNetwork.local;
    app.setFlag(ClaudeNetwork.localFlag, true);
    await pumpScreen(tester, await loadSheet(tester), InboxChatScreen(network: n, chatId: n.id), app,
        size: const Size(980, 760), platform: 'desktop');
    expect(keyed('pick-effort'), findsNothing);
    expect(keyed('uplink-prompts'), findsNothing);
    await tester.tap(keyed('pick-local-model'), kind: PointerDeviceKind.mouse);
    await settle(tester);
    expect(find.text('Local models'), findsOneWidget);
    expect(find.text('Qwen 3 · 0.6B'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await settle(tester);
    expect(find.text('Local models'), findsNothing);
  });

  for (final a in Assistant.hosted) {
    testWidgets('desktop agent ${a.name} opens model and effort above the composer, layout below the header', (tester) async {
      final n = ClaudeNetwork.of(a);
      await pumpScreen(tester, await loadSheet(tester), InboxChatScreen(network: n, chatId: n.id), app,
          size: const Size(980, 760), platform: 'desktop');
      for (final pick in n.picksIn(n.id)) {
        final chip = keyed('pick-${pick.id}');
        final trigger = tester.getRect(chip);
        await tester.tap(chip, kind: PointerDeviceKind.mouse);
        await settle(tester);
        expect(menu, findsOneWidget);
        final popup = tester.getRect(menu);
        expect(popup.bottom, closeTo(trigger.top - 5, 1));
        expect(popup.left, closeTo(trigger.left, 1));
        final option = pick.options.last;
        await tester.tap(keyed('choice-${option.$2}'));
        await settle(tester);
        expect(menu, findsNothing);
        expect(n.picksIn(n.id).singleWhere((p) => p.id == pick.id).value, option.$1);
        expect(find.descendant(of: chip, matching: find.text(option.$2)), findsOneWidget);
      }
      final prompts = keyed('uplink-prompts');
      await tester.tap(prompts, kind: PointerDeviceKind.mouse);
      await settle(tester);
      expect(tester.getRect(menu).bottom, closeTo(tester.getRect(prompts).top - 5, 1));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(menu, findsNothing);
      final layout = keyed('task-layout');
      final button = tester.getRect(layout);
      await tester.tap(layout, kind: PointerDeviceKind.mouse);
      await settle(tester);
      expect(tester.getRect(menu).top, closeTo(button.bottom + 5, 1));
      await tester.tap(keyed('choice-Board'));
      await settle(tester);
      expect(n.layout, 'board');
    });
  }

  testWidgets('desktop agent thread selectors support the keyboard and secondary clicks', (tester) async {
    final n = ClaudeNetwork.codex;
    await pumpScreen(tester, await loadSheet(tester), Align(
      alignment: Alignment.bottomRight,
      child: SizedBox(width: 500, child: InboxComposer(network: n, chatId: n.id, title: n.name, thread: 't0')),
    ), app, size: const Size(960, 650), platform: 'desktop');
    final chip = keyed('pick-model');
    final trigger = tester.getRect(chip);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(tester.getRect(menu).bottom, closeTo(trigger.top - 5, 1));
    expect(tester.getRect(menu).left, closeTo(trigger.left, 1));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(menu, findsNothing);
    expect(n.pickedModel, n.assistant.defaultModel, reason: 'Enter confirms the checked option');
    await tester.tap(chip, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await settle(tester);
    expect(menu, findsOneWidget);
    await tester.tapAt(const Offset(20, 20));
    await settle(tester);
    expect(menu, findsNothing);
    expect(n.pickedModel, n.assistant.defaultModel);
  });

  testWidgets('desktop agent settings anchor the model menu at its row', (tester) async {
    addClaudeSettings();
    addTearDown(() => SettingsSources.remove(claudeSettingsSections));
    await pumpScreen(tester, await loadSheet(tester), const SettingsSectionScreen('codex'), app,
        size: const Size(960, 1050), platform: 'desktop');
    final row = keyed('codex-model');
    await tester.ensureVisible(row);
    await settle(tester);
    final button = tester.getRect(row);
    await tester.tap(row, kind: PointerDeviceKind.mouse);
    await settle(tester);
    final popup = tester.getRect(menu);
    expect(popup.overlaps(button), isFalse);
    expect(popup.right, closeTo(button.right, 1));
    await tester.tap(keyed('choice-GPT-6 Luna'));
    await settle(tester);
    expect(ClaudeNetwork.codex.setup.model, 'gpt-6-luna');
    expect(menu, findsNothing);
  });

  testWidgets('the chat model menu changes the next task and survives restarting the plugin', (tester) async {
    final sheet = await loadSheet(tester);
    final n = ClaudeNetwork.codex;
    await pumpScreen(tester, sheet, InboxChatScreen(network: n, chatId: n.id), app, size: const Size(390, 844));
    await tester.tap(find.byKey(const ValueKey('pick-model')));
    await settle(tester);
    expect(menu, findsNothing, reason: 'Phone taps keep the mobile sheet');
    for (final name in ['GPT-6.3 Astra', 'GPT-6.2 Sol', 'GPT-6.1 Terra', 'GPT-6 Luna']) {
      expect(find.text(name), findsOneWidget);
    }
    if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/assistant-layouts/codex-models.png'));
    await tester.tap(find.text('GPT-6.1 Terra'));
    await settle(tester);
    await n.send(n.id, 'Check this screenshot');
    expect(n.dm.tasks.singleWhere((m) => m.text == 'Check this screenshot').model, 'gpt-6.1-terra');
    expect(n.setup.model, 'gpt-5.5');
    expect(ClaudeNetwork.instance.pickedModel, 'opus');
    await pumpScreen(tester, sheet, const SizedBox(), app);
    ClaudeNetwork.debugReset();
    ClaudeNetwork.startApp(app);
    expect(ClaudeNetwork.codex.pickedModel, 'gpt-6.1-terra');
  });

  test('every localized starter identifies Uplink on the computer running the task', () {
    for (final lang in Words.languages.keys) {
      final translations = Words.parseArb(File('assets/l10n/app_$lang.arb').readAsStringSync());
      for (final starter in UplinkStarter.values) {
        final opening = translations[keyOf(starter.opening)]!;
        expect(UplinkProject.mentionedIn(opening), isTrue, reason: '$lang · $opening');
      }
    }
  });

  for (final a in Assistant.hosted) {
    testWidgets('${a.label} starters fill the composer and preserve the draft until Send', (tester) async {
      final sheet = await loadSheet(tester);
      ClaudeNetwork.debugReset();
      app.keep('${a.name}_dm', '');
      if (!a.isCodex) app.set('look', 'porcelain');
      ClaudeNetwork.startApp(app);
      final n = ClaudeNetwork.of(a);
      n.dm.here('Computer');
      await pumpScreen(tester, sheet, InboxChatScreen(network: n, chatId: n.id), app,
          size: a.isCodex ? const Size(390, 844) : const Size(1024, 790), theme: a.isCodex ? 'dark' : 'light');
      if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/assistant-layouts/starters-${a.name}.png'));
      final field = find.byType(EditableText);
      EditableText editor() => tester.widget<EditableText>(field);
      for (final starter in UplinkStarter.values) {
        expect(find.text('${starter.opening}…'), findsOneWidget);
        await tester.tap(find.byKey(ValueKey('starter-${starter.name}')));
        await settle(tester);
        expect(editor().controller.text, '${starter.opening} ');
        expect(editor().controller.selection.extentOffset, editor().controller.text.length);
        expect(editor().focusNode.hasFocus, isTrue);
        expect(n.dm.tasks, isEmpty);
      }

      const draft = 'sorts receipts';
      await tester.enterText(field, draft);
      final menu = find.byKey(const ValueKey('uplink-prompts'));
      await tester.tap(menu);
      await settle(tester);
      if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/assistant-layouts/prompts-${a.name}.png'));
      await tester.tap(find.text('Make a plugin'));
      await settle(tester);
      const prompt = "I'd like to build an Uplink plugin that sorts receipts";
      expect(editor().controller.text, prompt);
      expect(editor().focusNode.hasFocus, isTrue);
      expect(n.dm.tasks, isEmpty);
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await settle(tester);
      expect(n.dm.tasks.single.text, prompt);
      expect(n.dm.tasks.single.model, a.defaultModel);
      expect(n.dm.tasks.single.effort, 'high');
      expect(editor().controller.text, isEmpty);
      expect(find.byKey(const ValueKey('starter-plugin')), findsNothing);

      await tester.tap(menu);
      await settle(tester);
      await tester.tap(find.text('Fix a bug'));
      await settle(tester);
      expect(editor().controller.text, 'Fix this Uplink bug ');
      expect(n.dm.tasks, hasLength(1));
    });

    testWidgets('${a.label} layouts on narrow and wide screens', (tester) async {
      final sheet = await loadSheet(tester);
      final n = ClaudeNetwork.of(a);
      for (final layout in TaskLayout.values) {
        n.layout = layout.name;
        for (final width in [320, 414, 1024]) {
          await pumpScreen(
            tester,
            sheet,
            InboxChatScreen(key: ValueKey((a, layout, width)), network: n, chatId: n.id),
            app,
            size: Size(width.toDouble(), width == 1024 ? 790 : 896),
            theme: a.isCodex ? 'dark' : 'light',
            direction: width == 320 ? TextDirection.rtl : TextDirection.ltr,
          );
          expect(tester.takeException(), isNull);
          expect(find.byKey(const ValueKey('uplink-prompts')), findsOneWidget);
          expect(find.text('Polish the mobile composer'), findsOneWidget);
          if (autoUpdateGoldenFiles && width != 320) {
            await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/assistant-layouts/${layout.name}-${a.name}-$width.png'));
          }
        }
      }
    });
  }
}
