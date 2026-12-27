// Saved messages and plugin forms in a workspace (lib/ui/workspace/workspace_tools.dart).
// Follow, remove and Open act on the chosen message alone, and a form that could not be inserted stays open to edit.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/workspace_access.dart';
import 'package:ghost_messaging/ui/common/common.dart' show Choice;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/workspace/workspace_collections.dart';
import 'package:ghost_messaging/ui/workspace/workspace_tools.dart';

import '../../inbox/inbox_account_helper_test.dart' as local show FakeHelper, msg, settle;
import '../../support/list_harness.dart';
import '../../support/plugin_modules.dart';
import 'workspace_capabilities_test.dart' show formPack;
import '../../inbox/map_helper.dart';

void main() {
  late AppState app;
  late AccountHelper network;
  late local.FakeHelper helper;
  final original = PluginRegistry.instance;
  const channel = 'T1-C';

  setUp(() {
    ListPhone(const []).install();
    app = AppState();
  });
  tearDown(() {
    Inbox.instance = null;
    PluginRegistry.instance = original;
  });
  Future<BuildContext> connect(WidgetTester t) async {
    final data = Directory.systemTemp.createTempSync('work-tools');
    addTearDown(() => data.deleteSync(recursive: true));
    helper = local.FakeHelper()..linked = true;
    helper.answer = (r) => switch (r['op']) {
      'workspaces' => [
        {'id': 'T1', 'me': 'aa', 'name': 'Studio', 'connected': true},
      ],
      'chats' => [
        {
          'id': channel,
          'title': '#general',
          'team': 'T1',
          'kind': 'channel',
          'group': true,
          'name': 'general',
          'member': true,
          'can_send': true,
        },
      ],
      _ => null,
    };
    network = AccountHelper(slackService, link: () async => helper.lines, folder: data.path);
    addTearDown(network.dispose);
    await t.runAsync(() async {
      await network.start(app);
      await local.settle();
      helper.event({...local.msg(channel, 'one', 'Confidential body'), 'group': true});
      await local.settle();
    });
    Inbox.instance = Inbox.of([network]);
    final plugin = PackPlugin(
      parsePack(canonicalBytes(collectionModule()), appVersion: '0.14.9').pack!,
      source: PluginSource.reviewed,
    );
    PluginRegistry.instance = PluginRegistry([plugin]);
    app.setFlag(PluginRegistry.switchKey(plugin), true);
    await pumpScreen(t, await loadSheet(t), const Text('Channel'), app, size: const Size(560, 1120));
    return t.element(find.text('Channel'));
  }

  List<Choice> actions(BuildContext context) =>
      sourceChoices(context, network, channel, network.messagesOf(channel).last);
  List<SavedSource> saved() => network.sources.list(WorkspaceVault.personal, network.id, 'aa', 'T1');
  Future<void> choose(WidgetTester t, BuildContext context, String label) async {
    actions(context).singleWhere((c) => c.label == label).onPress();
    await settle(t);
  }

  Future<void> tap(WidgetTester t, String words) async {
    final f = find.text(words).last;
    await t.ensureVisible(f);
    await t.pump();
    await t.tap(f);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  }

  testWidgets('Personal source actions can follow, stop following and remove only the selected message', (t) async {
    final context = await connect(t);
    await choose(t, context, 'Save message');
    expect(saved().single.watching, isFalse);
    expect(saved().single.ref.message, 'one');
    expect(saved().single.label, isNot(contains('Confidential')));
    await choose(t, context, 'Follow replies and edits');
    expect(saved().single.watching, isTrue);
    await choose(t, context, 'Stop following');
    expect(saved().single.watching, isFalse);
    await choose(t, context, 'Remove from saved');
    expect(saved(), isEmpty);
    final pin = actions(context).singleWhere((c) => c.label.startsWith('Pin to '));
    pin.onPress();
    await settle(t);
    expect(find.byType(SpacesPage), findsOneWidget);
    expect(t.widget<SpacesPage>(find.byType(SpacesPage)).pending!.$2.message, 'one');
    expect(helper.ops, isNot(contains('send')));
    await network.flush();
    await close(t);
  });

  testWidgets('Saved source status follows changes and deletion prevents opening the original', (t) async {
    final context = await connect(t);
    await choose(t, context, 'Follow replies and edits');
    final sheet = await loadSheet(t);
    final team = network.workspaces.single;
    for (final pair in const [
      (SelectedChange.reaction, 'Reaction changed'),
      (SelectedChange.reply, 'New thread reply'),
      (SelectedChange.edited, 'Edited'),
      (SelectedChange.gap, 'Updates may be missing'),
      (SelectedChange.deleted, 'Deleted'),
    ]) {
      final (change, words) = pair;
      network.sources.observe(
        channel,
        'one',
        account: team.me,
        team: team.id,
        allowed: change != SelectedChange.gap,
        revision: words,
        change: change,
        deleted: change == SelectedChange.deleted,
      );
      await pumpScreen(t, sheet, SavedSources(key: ValueKey(change), network: network, team: team), app);
      expect(find.text(words), findsOneWidget);
      expect(find.textContaining('Confidential'), findsNothing);
      expect(find.text('Open'), change == SelectedChange.deleted ? findsNothing : findsOneWidget);
    }
    await network.flush();
    await close(t);
  });

  testWidgets('Saved source Open routes to the exact workspace and message', (t) async {
    final context = await connect(t);
    await choose(t, context, 'Save message');
    await pumpScreen(t, await loadSheet(t), SavedSources(network: network, team: network.workspaces.single), app);
    await tap(t, 'Open');
    final chat = t.widget<InboxChatScreen>(find.byType(InboxChatScreen));
    expect(chat.source!.message, 'one');
    expect(chat.chatId, channel);
    await network.flush();
    await close(t);
  });

  PluginPack choiceForm() {
    final source = formPack();
    source['rules']['form']['fields'][1] = {
      'id': 'count',
      'kind': 'choice',
      'choices': ['One', 'Two'],
      'label': 'Count',
      'required': false,
    };
    final result = parsePackJson(source, appVersion: '0.14.1');
    expect(result.issues.map((i) => i.message), isEmpty);
    return result.pack!;
  }

  testWidgets('A standalone preview validates fields and Edit can clear an optional choice', (t) async {
    await pumpScreen(t, await loadSheet(t), WorkspaceFormPage(pack: choiceForm(), destination: '#general'), app);
    expect(find.textContaining('Preview only'), findsOneWidget);
    await tap(t, 'Preview draft');
    expect(find.text('Preview draft'), findsOneWidget);
    await t.enterText(find.byType(EditableText), 'Travel');
    await tap(t, 'Choose');
    await tap(t, 'Two');
    await tap(t, 'Preview draft');
    expect(find.textContaining('Count Two'), findsOneWidget);
    expect(find.text('Insert draft'), findsNothing);
    await tap(t, 'Edit');
    await tap(t, 'Two');
    await tap(t, 'Clear');
    expect(find.text('Choose'), findsOneWidget);
    await close(t);
  });

  for (final entry in const {
    WorkspaceResult.denied: 'Access changed',
    WorkspaceResult.stale: 'original message',
    WorkspaceResult.unavailable: 'Check the connection',
    WorkspaceResult.full: 'Remove a saved message',
    WorkspaceResult.cancelled: 'composer changed',
  }.entries) {
    testWidgets('Host ${entry.key.name} keeps the form editable and explains the failed insertion', (t) async {
      String? proposed;
      await pumpScreen(
        t,
        await loadSheet(t),
        WorkspaceFormPage(
          pack: choiceForm(),
          destination: '#general',
          existing: 'Original',
          insert: (text) {
            proposed = text;
            return entry.key;
          },
        ),
        app,
      );
      await t.enterText(find.byType(EditableText), 'Update');
      await tap(t, 'Preview draft');
      await tap(t, 'Insert draft');
      expect(proposed, startsWith('Original\nSubject Update'));
      expect(find.textContaining(entry.value), findsOneWidget);
      await tap(t, 'Edit');
      expect(t.widget<EditableText>(find.byType(EditableText)).controller.text, 'Update');
      expect(find.textContaining(entry.value), findsNothing);
      await close(t);
    });
  }
}
