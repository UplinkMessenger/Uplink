// Plugins and saved collections in Slack and Discord workspaces: each may touch only the one message or channel picked.
// The rules are in lib/plugins/workspace_access.dart. Other tests take formPack from here.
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
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/workspace/workspace_tools.dart';
import 'package:ghost_messaging/ui/workspace/workspace_screen.dart' show WorkspaceChatTile, WorkspaceScreen, showWorkspaceMenu;
import 'package:ghost_messaging/ui/workspace/workspace_pages.dart' show DiscordThreadDirectory, WorkspacePluginHost, workspaceMessageChoices;

import '../../inbox/inbox_account_helper_test.dart' show FakeHelper, msg, settle;
import '../../support/plugin_modules.dart';
import '../../support/list_harness.dart' show loadSheet, pumpScreen;
import '../../inbox/map_helper.dart';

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
    n = AccountHelper(discord ? discordService : slackService, link: () async => helper.lines, folder: dir.path);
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
      await n.flush();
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
    for (final (name, line) in [('Help', 'New post in Discord'), ('Notes', 'Archived'), ('Private', 'Locked')]) {
      expect(find.descendant(of: find.ancestor(of: find.text(name), matching: find.byType(WorkspaceChatTile)), matching: find.text(line)), findsOneWidget);
    }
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
    await pumpScreen(tester, await loadSheet(tester), WorkspaceScreen(network: n, workspace: 'T1'), app);
    await tester.runAsync(settle);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Saved messages'));
    await tester.pumpAndSettle();
    expect(find.byType(SavedSources), findsOneWidget);
    expect(find.text('#general · Bookmark T1-C'), findsOneWidget);
    expect(find.textContaining('confidential body'), findsNothing);
    expect(find.textContaining('Bookmark T2-C'), findsNothing);
    await tester.tap(find.text('Remove'));
    await tester.pump();
    expect(find.text('No saved messages'), findsOneWidget);
    expect(n.sources.list('tool', n.id, 'aa', 'T1'), isEmpty);
    expect(n.sources.list('tool', n.id, 'bb', 'T2'), hasLength(1));
    await n.flush();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('workspace sign-out is scoped to the requested team and leaves it visible on refusal', (tester) async {
    await tester.runAsync(connect);
    addTearDown(n.dispose);
    final team = n.workspaces.firstWhere((w) => w.id == 'T1');
    var denied = true;
    helper.answer = (r) {
      if (denied && r['op'] == 'unlink') throw StateError('Sign-out refused');
      return null;
    };
    await pumpScreen(tester, await loadSheet(tester), const Text('Workspace menu'), app, size: const Size(520, 1300));
    Future<void> signOut() async {
      showWorkspaceMenu(tester.element(find.text('Workspace menu')), n, team);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign out of One'));
      await tester.runAsync(settle);
      await tester.pumpAndSettle();
    }

    await signOut();
    expect(find.textContaining('Sign-out refused'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(n.workspaces.map((w) => w.id), ['T1', 'T2']);
    denied = false;
    await signOut();
    expect(n.workspaces.map((w) => w.id), ['T2']);
    expect(helper.asked.where((r) => r['op'] == 'unlink').map((r) => r['team']), ['T1', 'T1']);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  Future<WorkspacePluginHost> hostForMessage(WidgetTester tester) async {
    await tester.runAsync(() async {
      await connect();
      helper.event({...msg('T1-C', 'a', 'first body'), 'group': true});
      await settle();
    });
    final before = PluginRegistry.instance;
    final plugin = shippedPlugins.firstWhere((p) => p.id == 'actions');
    final registry = PluginRegistry.instance = PluginRegistry([plugin]);
    addTearDown(() {
      PluginRegistry.instance = before;
      n.dispose();
    });
    app.setFlag(PluginRegistry.switchKey(plugin), true);
    late BuildContext source;
    await pumpScreen(
      tester,
      await loadSheet(tester),
      Builder(
        builder: (c) {
          source = c;
          return const Text('Channel');
        },
      ),
      app,
    );
    return WorkspacePluginHost(
      registry,
      plugin,
      source,
      network: n,
      selected: WorkspaceRef.capture(n, 'T1-C', message: n.messagesOf('T1-C').last),
    );
  }

  testWidgets('a saved message is confirmed before following and removed only from its workspace', (tester) async {
    final host = await hostForMessage(tester);
    expect(await host.saveSelected('  '), WorkspaceResult.denied);
    expect(await host.saveSelected('x' * 81), WorkspaceResult.denied);
    final saving = host.saveSelected('Bookmark', follow: true);
    await tester.pumpAndSettle();
    expect(host.savedSources, isEmpty);
    expect(find.text('Bookmark'), findsOneWidget);
    expect(find.text('first body'), findsNothing);
    await tester.tap(find.text('Save and follow changes on this device'));
    await tester.pumpAndSettle();
    expect(await saving, WorkspaceResult.completed);
    final item = host.savedSources.single;
    expect(item.label, 'Bookmark');
    expect(item.change, SelectedChange.following);
    expect(item.handle, host.selectedHandle);
    expect(host.removeSource('wrong handle'), WorkspaceResult.denied);
    final opening = host.openSource(item.handle);
    await tester.pumpAndSettle();
    expect(host.removeSource(item.handle), WorkspaceResult.completed);
    await tester.tap(find.text('Open original'));
    await tester.pumpAndSettle();
    expect(await opening, WorkspaceResult.cancelled);
    expect(find.byType(InboxChatScreen), findsNothing);
    expect(host.savedSources, isEmpty);
    await n.flush();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('open source uses the original message after confirming a bookmark', (tester) async {
    final host = await hostForMessage(tester);
    final saving = host.saveSelected('Review later');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save on this device'));
    await tester.pumpAndSettle();
    expect(await saving, WorkspaceResult.completed);
    final item = host.savedSources.single;
    expect(item.change, SelectedChange.saved);
    final opening = host.openSource(item.handle);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open original'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(await opening, WorkspaceResult.completed);
    final chat = tester.widget<InboxChatScreen>(find.byType(InboxChatScreen));
    expect(chat.chatId, 'T1-C');
    expect(chat.source?.message, host.selected?.message);
    expect(helper.ops, isNot(contains('send')));
    await n.flush();
    await tester.pumpWidget(const SizedBox());
  });

  for (final outcome in ['allowed', 'declined', 'left']) {
    testWidgets('pinning a workspace message reports the actual result ($outcome)', (tester) async {
      final host = await hostForMessage(tester);
      final message = n.messagesOf('T1-C').last;
      final choices = workspaceMessageChoices(host.context, n, 'T1-C', message);
      final pin = choices.singleWhere((c) => c.label == 'Pin to the channel');
      if (outcome == 'declined') {
        helper.answer = (r) {
          if (r['op'] == 'pin') throw StateError('Pins disabled');
          return null;
        };
      }
      if (outcome == 'left') {
        await tester.runAsync(() async {
          helper.event({'ev': 'left', 'chat': 'T1-C'});
          await settle();
        });
      }
      pin.onPress();
      await tester.runAsync(settle);
      await tester.pumpAndSettle();
      final sent = helper.asked.where((m) => m['op'] == 'pin');
      if (outcome == 'left') {
        expect(sent, isEmpty);
        expect(find.text('Source unavailable.'), findsOneWidget);
      } else {
        expect(sent.single['target'], message.id);
        expect(sent.single['to'], 'T1-C');
        expect(find.text(outcome == 'declined' ? 'Pins disabled' : 'Pinned'), findsOneWidget);
      }
      if (outcome != 'allowed') expect(find.text('Pinned'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('legacy phone actions cannot alter a workspace or send without its composer', (tester) async {
    final host = await hostForMessage(tester);
    final before = n.messagesOf('T1-C').map((message) => message.id).toList();
    final requests = helper.asked.length;
    host.open(123);
    await tester.pumpAndSettle();
    expect(find.text('Select a workspace source to open it.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    host.write('draft only');
    await host.markRead(123);
    host.move(123, 'later');
    await host.deleteThread(123);
    await host.reload();
    await tester.pumpAndSettle();
    expect(find.text('Open the channel composer to prepare a draft.'), findsOneWidget);
    expect(n.messagesOf('T1-C').map((message) => message.id), before);
    expect(helper.asked.skip(requests), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('disabled workspace tools cannot continue copying or presenting pages', (tester) async {
    final host = await hostForMessage(tester);
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add(call.arguments['text']);
      return null;
    });
    host.copy('selected', say: 'Copied');
    await tester.pumpAndSettle();
    expect(copied, ['selected']);
    expect(find.text('Copied'), findsOneWidget);
    host.prefs.setFlag('sample', true);
    expect(host.prefs.flag('sample', fallback: false), isTrue);
    host.present((_) => const Text('Workspace details'));
    await tester.pumpAndSettle();
    expect(find.text('Workspace details'), findsOneWidget);
    Navigator.of(host.context).pop();
    await tester.pumpAndSettle();
    app.setFlag(PluginRegistry.switchKey(host.plugin), false);
    expect(host.selectedHandle, isNull);
    host.copy('delayed');
    host.present((_) => const Text('Obsolete page'));
    await tester.pumpAndSettle();
    expect(copied, ['selected']);
    expect(find.text('Obsolete page'), findsNothing);
    expect(host.prefs, same(PluginPrefs.none));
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
  Future<PackPlugin> showCollections(WidgetTester tester, {bool pending = false, bool connected = true}) async {
    await tester.runAsync(() async {
      await connect();
      helper.event({...msg('T1-C', 'sample', 'test content'), 'group': true});
      await settle();
    });
    final before = PluginRegistry.instance;
    final plugin = PackPlugin(
      parsePack(canonicalBytes(collectionModule()), appVersion: '0.14.9').pack!,
      source: PluginSource.reviewed,
    );
    PluginRegistry.instance = PluginRegistry([plugin]);
    Inbox.instance = Inbox.of([if (connected) n]);
    addTearDown(() {
      PluginRegistry.instance = before;
      Inbox.instance = null;
      n.dispose();
    });
    app.setFlag(PluginRegistry.switchKey(plugin), true);
    final selected = WorkspaceRef.capture(n, 'T1-C', message: n.messagesOf('T1-C').last)!;
    final page = SpacesPage(
      plugin: plugin,
      authorized: PluginRegistry.instance.authorize(plugin, AppStore(app)),
      pending: pending ? (n, selected, 'Launch update') : null,
    );
    await pumpScreen(tester, await loadSheet(tester), page, app, size: const Size(490, 1350));
    return plugin;
  }

  Future<void> click(WidgetTester t, String words, {int index = 0}) async {
    final row = find.textContaining(words).at(index);
    await t.ensureVisible(row);
    await t.pump();
    await t.tap(row);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> edit(WidgetTester t, String action, String words) async {
    await click(t, action);
    await t.enterText(find.byType(EditableText).last, words);
    await click(t, 'Save');
  }

  testWidgets('the workspace sidebar opens its enabled collection plugin with the current account', (tester) async {
    final plugin = await showCollections(tester);
    await pumpScreen(tester, await loadSheet(tester), WorkspaceScreen(network: n, workspace: 'T1'), app);
    await tester.runAsync(settle);
    await tester.pumpAndSettle();
    await click(tester, plugin.name);
    final page = tester.widget<SpacesPage>(find.byType(SpacesPage));
    expect(page.plugin, same(plugin));
    expect(page.authorized(), isTrue);
    app.setFlag(PluginRegistry.switchKey(plugin), false);
    await tester.pump();
    expect(page.authorized(), isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('space details, order, tasks and notes survive navigation and can be removed', (tester) async {
    final plugin = await showCollections(tester);
    List<WorkspaceCollection> list() => WorkspaceCollection.read(app, plugin);
    Future<void> tap(String label) => click(tester, label);
    await edit(tester, 'New space', 'Planning');
    await tap('All spaces');
    await edit(tester, 'New space', 'Release');
    await tap('Customise');
    await tap('★');
    await click(tester, '●', index: 2);
    await tap('Move up');
    await edit(tester, 'Rename', 'Launch');
    expect(list().map((s) => s.name), ['Launch', 'Planning']);
    expect(list().first.icon, '★');
    expect(list().first.colour, 2);
    await edit(tester, 'New note', 'Contact design');
    await edit(tester, 'New task', 'Write announcement');
    expect(list().first.tasks.single, ('Write announcement', false));
    await tap('Write announcement');
    expect(list().first.tasks.single, ('Write announcement', true));
    await tap('All spaces');
    await tap('Launch');
    expect(find.textContaining('Contact design'), findsOneWidget);
    expect(find.textContaining('✓  Write announcement'), findsOneWidget);
    await tap('Remove');
    await tap('Remove');
    expect(list().first.tasks, isEmpty);
    expect(list().first.notes, isEmpty);
    await tap('Customise');
    await tap('Delete space');
    await tap('Cancel');
    expect(list(), hasLength(2));
    await tap('Customise');
    await tap('Delete space');
    await tap('Confirm delete');
    expect(list().single.name, 'Planning');
    expect(n.channelOf('T1-C')!.member, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('filter and toggle connected channels without altering membership', (tester) async {
    final plugin = await showCollections(tester);
    WorkspaceCollection saved() => WorkspaceCollection.read(app, plugin).single;
    Future<void> tap(String label) => click(tester, label);
    await edit(tester, 'New space', 'Plan');
    await tap('Add channels');
    await tester.enterText(find.byType(EditableText), 'one');
    await tester.pumpAndSettle();
    expect(find.textContaining('Slack · Two'), findsNothing);
    await tap('Slack · One');
    expect(saved().channels, hasLength(1));
    await tap('Slack · One');
    expect(saved().channels, isEmpty);
    await tap('Slack · One');
    await tap('Done');
    await tap('Remove');
    expect(saved().channels, isEmpty);
    expect(n.channelOf('T1-C')!.member, isTrue);
    expect(helper.ops, isNot(contains('leave')));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a full collection explains the limit and preserves every saved message until one is removed', (tester) async {
    final plugin = await showCollections(tester, pending: true);
    await edit(tester, 'New space', 'Desk');
    final owner = WorkspaceCollection.key(plugin);
    for (var i = 0; i < 50; i++) {
      final message = InboxMessage(id: 'm$i', text: 'Earlier $i', date: DateTime(2026), mine: false);
      final ref = WorkspaceRef.capture(n, 'T1-C', message: message)!;
      expect(n.sources.save(owner, ref, 'Earlier $i'), WorkspaceResult.completed);
    }
    final before = n.sources.list(owner, n.id, 'aa', 'T1');
    expect(before, hasLength(50));
    await click(tester, 'Pin here');
    expect(find.text('Remove a saved message first. You can keep up to 50.'), findsOneWidget);
    expect(WorkspaceCollection.read(app, plugin).single.pins, isEmpty);
    expect(n.sources.list(owner, n.id, 'aa', 'T1').map((s) => s.ref.handle), before.map((s) => s.ref.handle));
    n.sources.remove(before.first);
    await click(tester, 'Pin here');
    expect(WorkspaceCollection.read(app, plugin).single.pins, hasLength(1));
    expect(n.sources.list(owner, n.id, 'aa', 'T1'), hasLength(50));
    expect(find.text('Pin here'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a space cannot pin a selection after leaving the original channel', (tester) async {
    final plugin = await showCollections(tester, pending: true);
    await edit(tester, 'New space', 'Project');
    await tester.runAsync(() async {
      helper.event({'ev': 'left', 'chat': 'T1-C'});
      await settle();
    });
    await click(tester, 'Pin here');
    expect(find.text('The original message is unavailable.'), findsOneWidget);
    expect(WorkspaceCollection.read(app, plugin).single.pins, isEmpty);
    expect(n.sources.list(WorkspaceCollection.key(plugin), n.id, 'aa', 'T1'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  for (final left in [true, false]) {
    testWidgets('saved channels validate membership before navigation (left $left)', (tester) async {
      final plugin = await showCollections(tester);
      await edit(tester, 'New space', 'Project');
      await click(tester, 'Add channels');
      await click(tester, 'Slack · One');
      await click(tester, 'Done');
      // Change access between drawing the channel row and handling the tap.
      if (left) {
        await tester.runAsync(() async {
          helper.event({'ev': 'left', 'chat': 'T1-C'});
          await settle();
        });
        expect(n.channelOf('T1-C')!.member, isFalse);
      }
      await tester.tap(find.textContaining('Slack · One').first);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      if (left) {
        expect(find.byType(InboxChatScreen), findsNothing);
        expect(find.text('This chat is unavailable'), findsOneWidget);
        expect(find.text('Unavailable channel'), findsOneWidget);
        await click(tester, 'Remove');
        expect(WorkspaceCollection.read(app, plugin).single.channels, isEmpty);
      } else {
        final chat = tester.widget<InboxChatScreen>(find.byType(InboxChatScreen));
        expect(chat.chatId, 'T1-C');
        expect(chat.source, isNull);
      }
      await n.flush();
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a pending pin opens its message, removing the pin preserves the saved source', (tester) async {
    final plugin = await showCollections(tester, pending: true);
    WorkspaceCollection saved() => WorkspaceCollection.read(app, plugin).single;
    expect(find.textContaining('Choose a space below'), findsOneWidget);
    await edit(tester, 'New space', 'Desk');
    await click(tester, 'Pin here');
    expect(saved().pins, hasLength(1));
    expect(find.text('Pin here'), findsNothing);
    await click(tester, 'Launch update');
    final chat = tester.widget<InboxChatScreen>(find.byType(InboxChatScreen));
    expect(chat.chatId, 'T1-C');
    expect(chat.source?.message, n.messagesOf('T1-C').last.id);
    Navigator.of(tester.element(find.byType(InboxChatScreen))).pop();
    await tester.pumpAndSettle();
    await click(tester, 'Remove');
    expect(saved().pins, isEmpty);
    expect(n.sources.list(WorkspaceCollection.key(plugin), n.id, 'aa', 'T1'), hasLength(1));
    await n.flush();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('space creation validates a name and supports disconnected providers', (tester) async {
    final plugin = await showCollections(tester, connected: false);
    await edit(tester, 'New space', '   ');
    expect(find.text('Enter 1–40 characters.'), findsOneWidget);
    expect(WorkspaceCollection.read(app, plugin), isEmpty);
    await tester.enterText(find.byType(EditableText), 'Backlog');
    await click(tester, 'Save');
    await click(tester, 'Add channels');
    expect(find.text('Connect a workspace and sync its channels first.'), findsOneWidget);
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
