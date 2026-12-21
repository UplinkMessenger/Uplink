import 'dart:convert';
import 'dart:io';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/plugins/workspace_collections.dart';
import 'package:ghost_messaging/ui/workspace/workspace_collections.dart';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/workspace_access.dart';
import 'package:ghost_messaging/ui/inbox_ui.dart';
import 'package:ghost_messaging/ui/workspace/workspace_tools.dart';
import 'package:ghost_messaging/ui/workspace/workspace_pages.dart' show DiscordThreadDirectory, WorkspacePluginHost;

import 'inbox_account_helper_test.dart' show FakeHelper, msg, settle;
import 'support/plugin_modules.dart';
import 'support/list_harness.dart' show loadSheet, pumpScreen;

Map<String, dynamic> formPack() => {
  'format': 'ghost-plugin/2',
  'id': 'testform',
  'version': '1.0.0',
  'name': 'Example note',
  'tagline': 'A test of host-owned forms',
  'description': 'Demonstrates an explicit preview before inserting a draft.',
  'symbol': 'pencil',
  'hue': 'mint',
  'shelf': 'tools',
  'labels': ['work'],
  'permissions': ['write'],
  'rules': <String, dynamic>{
    'form': {
      'fields': [
        {'id': 'topic', 'kind': 'text', 'label': 'Topic'},
        {'id': 'count', 'kind': 'number', 'label': 'Count', 'required': false},
      ],
      'template': 'Subject {topic}\nCount {count}',
    },
  },
};
PluginPack checked() {
  final result = parsePackJson(formPack(), appVersion: '0.14.1');
  expect(result.issues.map((i) => i.message), isEmpty);
  return result.pack!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late AppState app;
  late FakeHelper helper;
  late AccountHelper n;
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async => null,
    );
    dir = Directory.systemTemp.createTempSync('uplink-form-test');
    app = AppState();
  });
  tearDown(() => dir.deleteSync(recursive: true));
  Future<void> connect({bool discord = false}) async {
    helper = FakeHelper()..linked = true;
    helper.answer = (r) => switch (r['op']) {
      'workspaces' => [
        {'id': 'T1', 'me': 'aa', 'name': 'One', 'connected': true},
        {'id': 'T2', 'me': 'bb', 'name': 'Two', 'connected': true},
      ],
      'thread_directory' => [
        {'kind': 'forum', 'id': '3', 'name': 'Help', 'can_post': true},
        {'kind': 'thread', 'id': '88', 'name': 'Notes', 'archived': true},
        {'kind': 'thread', 'id': '89', 'name': 'Private', 'locked': true},
        {'kind': 'thread', 'id': 'bad', 'name': 'Malformed'},
      ],
      'chats' => [
        for (final t in ['T1', 'T2'])
          {
            'id': '$t-C',
            'title': '#general',
            'team': t,
            'kind': 'channel',
            'group': true,
            'name': 'general',
            'member': true,
            'can_send': true,
          },
        {'id': 'T1-D', 'title': 'Ann', 'team': 'T1', 'kind': 'dm', 'member': true},
        if (discord)
          {
            'id': 'guild:T1:88',
            'title': 'Post',
            'team': 'T1',
            'kind': 'channel',
            'thread': true,
            'parent': 'guild:T1:3',
            'member': true,
            'can_send': true,
          },
      ],
      _ => null,
    };
    n = AccountHelper(discord ? discordService : slackService, link: () async => helper, folder: dir.path);
    await n.start(app);
    await settle();
  }

  test('forms see no SMS and cannot mix effects, phone rules or variable names', () {
    final p = checked();
    expect(PackPlugin(p, source: PluginSource.reviewed).tuned, isEmpty);
    expect(packReaches(p).first.label, contains('draft'));
    expect(p.form!.render({'topic': '<@everyone>', 'count': '7'}), 'Subject ‹＠everyone›\nCount 7');
    expect(() => p.form!.render({'topic': 'A', 'count': 'no'}), throwsFormatException);
    expect(() => p.form!.render({}), throwsFormatException);
    for (final v in [
      formPack()..['permissions'] = ['write', 'copy'],
      formPack()..['format'] = 'ghost-plugin/1',
      formPack()..['settings'] = [],
      formPack()..['links'] = [],
      formPack()..['rules']['incoming'] = [],
      formPack()..['rules']['form']['template'] = '{topic} {topic} {count}',
      formPack()..['rules']['form']['template'] = '{topic} {history}',
    ]) {
      expect(parsePackJson(v, appVersion: '0.14.1').pack, isNull);
    }
  });

  test('no wrong account or destination, expired or repeated grants, lost membership', () async {
    await connect();
    addTearDown(n.dispose);
    final one = WorkspaceRef.capture(n, 'T1-C')!, two = WorkspaceRef.capture(n, 'T2-C')!;
    expect(one.handle, isNot(two.handle));
    expect(WorkspaceRef.capture(n, 'T1-D'), isNull);
    final g = WorkspaceGrant(plugin: 'p', target: one, effect: WorkspaceEffect.draft, active: () => true);
    var writes = 0;
    WorkspaceResult write(String p, WorkspaceRef target) => g.use(n, p, WorkspaceEffect.draft, target, () {
      writes++;
      return true;
    });
    expect(write('p', two), WorkspaceResult.denied);
    expect(write('q', one), WorkspaceResult.denied);
    expect(g.use(n, 'p', WorkspaceEffect.openSource, one, () => true), WorkspaceResult.denied);
    expect(g.use(n, 'p', WorkspaceEffect.draft, one, () => true, now: g.expires), WorkspaceResult.denied);
    expect(write('p', one), WorkspaceResult.completed);
    expect(write('p', one), WorkspaceResult.denied);
    expect(writes, 1);
    helper.event({'ev': 'left', 'chat': 'T1-C'});
    await settle();
    expect(one.check(n, WorkspaceEffect.draft), WorkspaceResult.denied);
  });

  test('selected edits deduplicate, deletion wins and saved references contain no bodies', () async {
    await connect();
    addTearDown(n.dispose);
    helper.event({...msg('T1-C', 'r', 'private contents'), 'group': true});
    helper.event({
      ...msg('T1-C', 'child', 'newest', ts: 1763200001000),
      'group': true,
      'quote': {'id': 'r'},
    });
    await settle();
    final ref = WorkspaceRef.capture(n, 'T1-C', message: n.messagesOf('T1-C').last)!;
    expect(ref.root, 'r');
    expect(ref.check(n, WorkspaceEffect.openSource), WorkspaceResult.completed);
    n.sources.save('tool', ref, 'Mark', watch: true);
    expect(n.sources.list('tool', n.id, 'bb', 'T1'), isEmpty);
    expect(n.sources.list('other', n.id, 'aa', 'T1'), isEmpty);
    void event(String type, [String words = 'edit']) => helper.event({'ev': type, 'chat': 'T1-C', 'target': 'child', 'text': words});
    event('edited');
    event('edited');
    await settle();
    final entry = n.sources.list('tool', n.id, 'aa', 'T1').single;
    expect(entry.change, SelectedChange.edited);
    expect(n.sources.encode().single['seen'], hasLength(1));
    expect(jsonEncode(n.sources.encode()), isNot(contains('private contents')));
    var now = DateTime.now();
    final vault = WorkspaceVault(() {}, clock: () => now)..restore(jsonDecode(jsonEncode(n.sources.encode())), n.id);
    final reloaded = vault.list('tool', n.id, 'aa', 'T1').single;
    expect(reloaded.ref.handle, ref.handle);
    expect(reloaded.change, SelectedChange.gap);
    now = now.add(const Duration(days: 91));
    expect(vault.list('tool', n.id, 'aa', 'T1'), isEmpty);
    helper.event({'ev': 'reaction', 'chat': 'T1-C', 'target': 'child', 'from': 'somebody', 'emoji': '👍'});
    await settle();
    expect(entry.change, SelectedChange.reaction);
    final root = WorkspaceRef.capture(n, 'T1-C', message: n.messagesOf('T1-C').first)!;
    n.sources.save('tool', root, 'Root', watch: true);
    helper.event({
      ...msg('T1-C', 'second', 'next', ts: 1763200002000),
      'group': true,
      'quote': {'id': 'r'},
    });
    await settle();
    expect(n.sources.list('tool', n.id, 'aa', 'T1').first.change, SelectedChange.reply);
    event('deleted');
    event('edited', 'old');
    await settle();
    expect(entry.change, SelectedChange.deleted);
    expect(ref.check(n, WorkspaceEffect.openSource), WorkspaceResult.stale);
    helper.event({'ev': 'left', 'chat': 'T1-C'});
    await settle();
    expect(n.sources.isEmpty, isTrue);
    expect(helper.asked.where((a) => a['op'] == 'send'), isEmpty);
  });

  for (final discord in [false, true]) {
    test('a saved ${discord ? "forum reply" : "Slack thread reply"} resolves from the disk cache', () async {
      await connect(discord: discord);
      final chat = discord ? 'guild:T1:88' : 'T1-C';
      helper.event({...msg(chat, 'r', 'root'), 'group': true});
      helper.event({
        ...msg(chat, 'child', 'body', ts: 1763200001000),
        'group': true,
        if (!discord) 'quote': {'id': 'r'},
      });
      await settle();
      final ref = WorkspaceRef.capture(n, chat, message: n.messagesOf(chat).last)!;
      expect(n.sources.save('tool', ref, 'Saved', watch: true), WorkspaceResult.completed);
      n.flush();
      n.dispose();
      await connect(discord: discord);
      addTearDown(n.dispose);
      final saved = n.sources.list('tool', n.id, 'aa', 'T1').single;
      expect(saved.ref.handle, ref.handle);
      expect(saved.ref.check(n, WorkspaceEffect.openSource), WorkspaceResult.completed);
      expect(saved.change, SelectedChange.gap);
      await n.signOut();
      expect(n.sources.isEmpty, isTrue);
      expect(saved.ref.check(n, WorkspaceEffect.openSource), isNot(WorkspaceResult.completed));
    });
  }

  test('Discord forum post preserves the parent and hides when sync stops', () async {
    await connect(discord: true);
    addTearDown(n.dispose);
    final post = WorkspaceRef.capture(n, 'guild:T1:88')!;
    expect(post.parent, 'guild:T1:3');
    expect(post.check(n, WorkspaceEffect.draft), WorkspaceResult.completed);
    n.setSynced('T1', false);
    expect(post.check(n, WorkspaceEffect.draft), WorkspaceResult.denied);
  });

  testWidgets('Discord directory shows forum, archived and locked entries and drops malformed links', (tester) async {
    await tester.runAsync(() async {
      await connect(discord: true);
      helper.event({'ev': 'linked', 'connected': true, 'me': 'me-1', 'conversation_v2': true});
      await settle();
    });
    addTearDown(n.dispose);
    final team = n.workspaces.firstWhere((w) => w.id == 'T1');
    await pumpScreen(tester, await loadSheet(tester), DiscordThreadDirectory(network: n, team: team), app);
    await tester.runAsync(settle);
    await tester.pump();
    expect(helper.asked.where((r) => r['op'] == 'thread_directory').single['team'], 'T1');
    expect(find.text('Help · New post in Discord'), findsOneWidget);
    expect(find.text('Notes · Archived'), findsOneWidget);
    expect(find.text('Private · Locked'), findsOneWidget);
    expect(find.textContaining('Malformed'), findsNothing);
    n.setSynced('T1', false);
    await tester.pump();
    expect(find.text('Server unavailable.'), findsOneWidget);
    expect(find.textContaining('Notes'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('saved sources are scoped to the active workspace and removable', (tester) async {
    await tester.runAsync(() async {
      await connect();
      helper.event({...msg('T1-C', 'a', 'confidential body'), 'group': true});
      helper.event({...msg('T2-C', 'b', 'private'), 'group': true});
      await settle();
    });
    addTearDown(n.dispose);
    for (final chat in ['T1-C', 'T2-C']) {
      final ref = WorkspaceRef.capture(n, chat, message: n.messagesOf(chat).last)!;
      expect(n.sources.save('tool', ref, 'Bookmark $chat', watch: true), WorkspaceResult.completed);
    }
    final team = n.workspaces.firstWhere((w) => w.id == 'T1');
    await pumpScreen(tester, await loadSheet(tester), SavedSources(network: n, team: team), app);
    expect(find.text('#general · Bookmark T1-C'), findsOneWidget);
    expect(find.textContaining('confidential body'), findsNothing);
    expect(find.textContaining('Bookmark T2-C'), findsNothing);
    await tester.tap(find.text('Remove'));
    await tester.pump();
    expect(find.text('No saved sources'), findsOneWidget);
    expect(n.sources.list('tool', n.id, 'aa', 'T1'), isEmpty);
    expect(n.sources.list('tool', n.id, 'bb', 'T2'), hasLength(1));
    n.flush();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('compiled action host confirms one selection and refuses a changed composer', (tester) async {
    await tester.runAsync(connect);
    final before = PluginRegistry.instance;
    final plugin = shippedPlugins.firstWhere((p) => p.id == 'actions');
    final registry = PluginRegistry.instance = PluginRegistry([plugin]);
    addTearDown(() {
      PluginRegistry.instance = before;
      n.dispose();
    });
    app.setFlag(PluginRegistry.switchKey(plugin), true);
    final sheet = await loadSheet(tester);
    late BuildContext context;
    await pumpScreen(
      tester,
      sheet,
      Builder(
        builder: (c) {
          context = c;
          return const SizedBox();
        },
      ),
      app,
    );
    var words = 'old';
    final host = WorkspacePluginHost(
      registry,
      plugin,
      context,
      network: n,
      selected: WorkspaceRef.capture(n, 'T1-C'),
      draft: () => words,
      insert: (previous, next) {
        if (words != previous) return false;
        words = next;
        return true;
      },
    );
    final answer = host.previewDraft('new');
    await tester.pumpAndSettle();
    expect(find.text('old\nnew'), findsOneWidget);
    words = 'typed later';
    await tester.tap(find.text('Insert draft'));
    await tester.pumpAndSettle();
    expect(await answer, WorkspaceResult.cancelled);
    expect(words, 'typed later');
    expect(await host.openSource('not-saved'), WorkspaceResult.stale);
    final revoked = host.previewDraft('new');
    await tester.pumpAndSettle();
    app.setFlag(PluginRegistry.switchKey(plugin), false);
    await tester.tap(find.text('Insert draft'));
    await tester.pumpAndSettle();
    expect(await revoked, WorkspaceResult.denied);
    expect(words, 'typed later');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('installed development form previews and appends without sending', (tester) async {
    await tester.runAsync(connect);
    final before = PluginRegistry.instance;
    final plugin = PackPlugin(checked(), source: PluginSource.dev);
    PluginRegistry.instance = PluginRegistry([plugin]);
    addTearDown(() {
      PluginRegistry.instance = before;
      n.dispose();
    });
    app.setFlag(PluginRegistry.switchKey(plugin), true);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, InboxComposer(network: n, chatId: 'T1-C', title: 'General'), app);
    await tester.enterText(find.byType(EditableText).first, 'Existing');
    await tester.tap(find.text('Forms'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Example note').last);
    await tester.pumpAndSettle();
    expect(find.byType(WorkspaceFormPage), findsOneWidget);
    await tester.enterText(find.byType(EditableText).first, 'Review');
    await tester.tap(find.text('Preview draft'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Existing\nSubject Review'), findsOneWidget);
    await tester.tap(find.text('Insert draft'));
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(find.byType(EditableText).first).controller.text, 'Existing\nSubject Review\nCount');
    expect(helper.asked.where((a) => a['op'] == 'send'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('space combines two providers, persists and respects disable', (tester) async {
    await tester.runAsync(connect);
    final slack = n;
    await tester.runAsync(() => connect(discord: true));
    final before = PluginRegistry.instance;
    final plugin = PackPlugin(parsePack(canonicalBytes(collectionModule()), appVersion: '0.14.9').pack!, source: PluginSource.reviewed);
    expect(plugin.tuned, isEmpty);
    PluginRegistry.instance = PluginRegistry([plugin]);
    Inbox.instance = Inbox.of([slack, n]);
    addTearDown(() {
      PluginRegistry.instance = before;
      Inbox.instance = null;
      slack.dispose();
      n.dispose();
    });
    app.setFlag(PluginRegistry.switchKey(plugin), true);
    final sheet = await loadSheet(tester);
    final page = SpacesPage(plugin:plugin, authorized:PluginRegistry.instance.authorize(plugin,AppStore(app)));
    await pumpScreen(tester, sheet, page, app);
    Future<void> tap(String text) async {
      await tester.tap(find.textContaining(text).first);
      await tester.pumpAndSettle();
    }
    await tap('New space');
    await tester.enterText(find.byType(EditableText).first, 'Launch');
    await tap('Save');
    await tap('Add channels');
    await tap('Slack · One');
    await tap('Discord · One');
    await tap('Done');
    await tap('Customise');
    await tap('Silence alerts');
    expect(WorkspaceCollection.read(app, plugin).single.channels, hasLength(2));
    expect(spaceQuiet(app, slack, 'T1-C'), isTrue);
    expect(spaceQuiet(app, n, 'T1-C'), isTrue);
    expect(spaceQuiet(app, n, 'T2-C'), isFalse);
    app.setFlag(PluginRegistry.switchKey(plugin), false);
    await tester.pumpAndSettle();
    expect(spaceQuiet(app, slack, 'T1-C'), isFalse);
    expect(find.textContaining('Enable this plugin'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
