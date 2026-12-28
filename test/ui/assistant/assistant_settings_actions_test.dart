// Settings of the AI assistants (lib/ui/assistant/claude_settings.dart and lib/ui/assistant/claude_ui.dart): keys, folders, limits and
// models, on a computer and in a circle. A key refused or a role lost must leave what was saved as it was.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/claude.dart';
import 'package:ghost_messaging/circles/claude_fix.dart';
import 'package:ghost_messaging/claude/assistant.dart';
import 'package:ghost_messaging/claude/claude_agent.dart';
import 'package:ghost_messaging/claude/claude_network.dart';
import 'package:ghost_messaging/claude/claude_runner.dart';
import 'package:ghost_messaging/claude/local_models.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/threads.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/stores.dart' show MemoryFsStore;
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/ui/assistant/assistant_tasks.dart';
import 'package:ghost_messaging/ui/assistant/claude_settings.dart';
import 'package:ghost_messaging/ui/assistant/claude_ui.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart';

import '../../support/circle_records.dart';
import '../../support/list_harness.dart';

class _Local extends Ollama {
  @override
  Future<Set<String>> installed() async => {};
}

class _Store extends MemoryFsStore {
  bool locked = false;
  bool readLocked = false;

  @override
  Future<String?> read(String name) async {
    if (readLocked) throw StateError('confidential keychain detail');
    return super.read(name);
  }

  @override
  Future<void> write(String name, String value) async {
    if (locked) throw StateError('keychain locked');
    await super.write(name, value);
  }
}

void main() {
  const key = 'sk-ant-test-0123456789abcdefWXYZ';
  final owner = NetKeys.generate();
  final space = CircleSpace(seed: 'e1' * 32, name: 'general', kind: SpaceKind.text, section: 'Chat');
  final seed = 'c8' * 32;
  final originalFixer = ClaudeFixer.instance;
  late _Store store;
  late AppState app;
  late int status;
  late int requests;

  setUp(() {
    ListPhone(const []).install();
    Inbox.instance = Inbox.of(const []);
    app = AppState()..set('plugin_claude', 'on');
    status = 200;
    requests = 0;
    store = _Store();
    ClaudeHost.instance = ClaudeHost.forTest(
      secrets: store,
      send: (method, uri, headers, body) async {
        requests++;
        expect(method, 'GET');
        expect(uri.path, endsWith('/models'));
        return (status: status, body: '{}');
      },
    );
    ClaudeFixer.instance = ClaudeFixer.forTest(
      store: store,
      read: (path) async => path == '/project/pubspec.yaml' ? 'name: ghost_messaging' : null,
      run: (exe, args, dir, {env}) {
        expect(exe, 'git');
        expect(args, contains('rev-parse'));
        return (done: Future.value((code: 0, out: 'true', err: '')), kill: () {});
      },
    );
    ClaudeNetwork.debugReset();
    ClaudeNetwork.localApiForTest = _Local();
    ClaudeNetwork.forTest = (
      send: (method, url, headers, body) async => throw StateError('unexpected task'),
      log: ClaudeTaskMemory(),
      shell: (dir) => FakeClaudeShell((c) async => (code: 0, out: 'ok')),
      key: null,
    );
    ClaudeNetwork.codexForTest = ClaudeNetwork.forTest;
    ClaudeNetwork.startApp(app);
    addClaudeSettings();
  });
  tearDown(() async {
    SettingsSources.remove(claudeSettingsSections);
    ClaudeNetwork.debugReset();
    ClaudeNetwork.forTest = null;
    ClaudeNetwork.codexForTest = null;
    Inbox.instance = null;
    Circles.instance.signerOverride = null;
    ClaudeHost.instance = ClaudeHost.forTest(
      secrets: MemoryFsStore(),
      send: (_, _, _, _) async => (status: 500, body: ''),
    );
    ClaudeFixer.instance = originalFixer;
    await Circles.instance.clear();
  });

  Finder by(String id) => find.byKey(ValueKey(id));
  Finder toggle(String id) => find.descendant(of: by(id), matching: find.byType(GlacierSwitch));
  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pump();
    await t.tap(f);
    await settle(t);
  }

  Future<void> submit(WidgetTester t, String v) async {
    await t.enterText(find.byType(EditableText), v);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  Future<void> screen(WidgetTester t, Widget w) async {
    await pumpScreen(t, await loadSheet(t), w, app, size: const Size(520, 1580));
  }

  testWidgets('Local AI settings enable the inbox entry and open the offline model library', (t) async {
    final m = SettingsModel(app);
    addTearDown(m.dispose);
    expect(claudeSettingsSections().firstWhere((s) => s.id == 'local').summary!(m), contains('models'));
    await screen(t, const SettingsSectionScreen('local'));
    expect(find.text('Local models'), findsNothing);
    await tap(t, find.byType(GlacierSwitch).first);
    expect(ClaudeNetwork.visible, contains(ClaudeNetwork.local));
    await tap(t, find.text('Local models'));
    expect(find.text('Close'), findsWidgets);
    await close(t);
  });

  testWidgets('A folder chosen asynchronously preserves changes to the assistant permissions', (t) async {
    final picker = Completer<String?>();
    final network = ClaudeNetwork.instance;
    network.setup = network.setup.copyWith(push: true);
    await screen(
      t,
      ListView(
        children: [
          ClaudeSettingsPane(
            canRun: true,
            pickFolder: (name, prompt) async {
              expect(name, 'Claude');
              return picker.future;
            },
          ),
        ],
      ),
    );
    await tap(t, by('claude-folder'));
    network.setup = network.setup.copyWith(push: false);
    await settle(t);
    picker.complete('/workspace/');
    await settle(t);
    expect(network.setup.folder, '/workspace');
    expect(network.setup.push, isFalse);
    await close(t);
  });

  testWidgets('Clearing the chat asks before anything goes', (t) async {
    final dm = ClaudeNetwork.instance.dm;
    await dm.write('Draft the release notes');
    await pumpScreen(t, await loadSheet(t), const SettingsSectionScreen('claude'), app, size: const Size(412, 1800));
    await tap(t, by('claude-clear'));
    expect(find.textContaining('Your other devices keep theirs'), findsOneWidget);
    expect(dm.tasks, hasLength(1));
    await t.tap(find.text('Clear'));
    await settle(t);
    expect(dm.tasks, isEmpty);
  });

  testWidgets('A remote task client shows where tasks run and hides local controls', (t) async {
    await screen(t, ListView(children: const [ClaudeSettingsPane(assistant: Assistant.codex, canRun: false)]));
    expect(find.text('Computers'), findsOneWidget);
    expect(find.text('None heard yet'), findsOneWidget);
    expect(by('codex-folder'), findsNothing);
    expect(by('codex-api-key'), findsNothing);
    await close(t);
  });

  testWidgets('An empty Codex inbox links directly to its own settings', (t) async {
    app.setFlag('plugin_codex', true);
    await screen(
      t,
      AssistantTasks(
        network: ClaudeNetwork.codex,
        threads: InboxThreads.of([]),
        open: (_) {},
        menu: (_) {},
      ),
    );
    expect(find.text('Give Codex a task'), findsOneWidget);
    expect(find.textContaining('OpenAI API key'), findsOneWidget);
    await tap(t, find.text('Open settings'));
    expect(by('codex-api-key'), findsOneWidget);
    await close(t);
  });

  testWidgets('Task attachments identify the latest response and long press addresses the root', (t) async {
    const first = InboxMedia(kind: 'file', fileId: 1, name: 'questions.txt');
    const second = InboxMedia(kind: 'file', fileId: 2, name: 'report.txt');
    final root = InboxMessage(id: 'root', text: '', date: DateTime.now(), mine: true, media: const [first]);
    final unnamed = InboxMessage(id: 'unnamed', text: '', date: DateTime.now(), mine: true, media: const [InboxMedia(kind: 'photo', fileId: 3)]);
    final reply = InboxMessage(
      id: 'reply',
      thread: root.id,
      text: '',
      date: DateTime.now(),
      mine: false,
      media: const [second],
    );
    InboxMessage? chosen;
    final network = ClaudeNetwork.instance..layout = TaskLayout.timeline.name;
    await screen(
      t,
      AssistantTasks(
        network: network,
        threads: InboxThreads.of([root, reply, unnamed]),
        open: (_) {},
        menu: (m) => chosen = m,
      ),
    );
    expect(find.text('questions.txt'), findsOneWidget);
    expect(find.descendant(of: by('task-unnamed'), matching: find.text('Attachment')), findsOneWidget);
    expect(find.text('report.txt'), findsOneWidget);
    expect(find.descendant(of: by('task-root'), matching: find.text('1')), findsNWidgets(2));
    await t.longPress(by('task-root'));
    await settle(t);
    expect(chosen, same(root));
    await close(t);
  });

  testWidgets('Task layout and per-task limits from settings persist in the assistant setup', (t) async {
    final m = SettingsModel(app);
    addTearDown(m.dispose);
    final summary = claudeSettingsSections().firstWhere((s) => s.id == 'claude').summary!;
    expect(summary(m), 'Runs tasks on this computer');
    await screen(t, const SettingsSectionScreen('claude'));
    final n = ClaudeNetwork.instance;
    await tap(t, find.text(ClaudeNetwork.effortShort('low')));
    expect(n.setup.effort, 'low');
    await tap(t, find.text('8'));
    expect(n.setup.most, 8);
    await tap(t, find.text(r'$50'));
    expect(n.setup.budget, 50);
    await tap(t, by('claude-layout'));
    await tap(t, find.text('Board').last);
    expect(TaskLayout.of(n), TaskLayout.board);
    await close(t);
  });

  testWidgets('Desk key validation, server refusal and a locked store keep the form open until saved', (t) async {
    await screen(t, const SettingsSectionScreen('claude'));
    await tap(t, by('claude-api-key'));
    await submit(t, 'invalid');
    expect(by('claude-desk-key-problem'), findsOneWidget);
    expect(requests, 0);
    status = 401;
    await submit(t, key);
    expect(find.textContaining('refused'), findsOneWidget);
    expect(store.kept['claude_key_desk'], isNull);
    status = 200;
    store.locked = true;
    await tap(t, by('claude-desk-key-save'));
    expect(find.textContaining('keychain'), findsWidgets);
    expect(by('claude-desk-key-problem'), findsOneWidget);
    store.locked = false;
    await tap(t, by('claude-desk-key-save'));
    expect(store.kept['claude_key_desk'], key);
    expect(by('claude-desk-key-field'), findsNothing);
    expect(requests, 3);
    await close(t);
  });

  testWidgets('A locked keychain is distinguishable from an empty one and never reveals raw errors', (t) async {
    ClaudeNetwork.forTest = null;
    store.kept['claude_key_desk'] = key;
    store.readLocked = true;
    await screen(t, const ClaudeDeskKeyScreen());
    expect(find.textContaining('Couldn’t read the saved key'), findsOneWidget);
    expect(find.textContaining('confidential keychain'), findsNothing);
    expect(by('claude-desk-key-forget'), findsNothing);
    expect(store.kept['claude_key_desk'], key);
    expect(requests, 0);
    await close(t);
    store.readLocked = false;
    await screen(t, const ClaudeDeskKeyScreen());
    expect(by('claude-desk-key-forget'), findsOneWidget);
    expect(by('claude-desk-key-problem'), findsNothing);
    await close(t);
  });

  testWidgets('Forgetting the current desk key clears only that entry and does not call the API', (t) async {
    store.kept['claude_key_desk'] = key;
    store.kept['claude_key_$seed'] = key;
    ClaudeNetwork.forTest = null;
    ClaudeNetwork.codexForTest = null;
    await screen(t, const ClaudeDeskKeyScreen());
    store.locked = true;
    await tap(t, by('claude-desk-key-forget'));
    expect(by('claude-desk-key-problem'), findsOneWidget);
    expect(store.kept['claude_key_desk'], key);
    store.locked = false;
    await tap(t, by('claude-desk-key-forget'));
    expect(by('claude-desk-key-problem'), findsNothing);
    expect(store.kept['claude_key_desk'], '');
    expect(store.kept['claude_key_$seed'], key);
    expect(by('claude-desk-key-forget'), findsNothing);
    expect(requests, 0);
    await close(t);
  });

  Future<Circle> join(WidgetTester t, {String? id}) async {
    final m = (await t.runAsync(() async {
      var m = CircleManifest(
        owner: NetCrypto.hex(owner.public),
        version: 1,
        name: 'Night Owls',
        hue: 'indigo',
        spaces: [space],
      );
      m = m.next(
        extra: m.withPlugin(
          ClaudeCircle.pluginId,
          on: true,
          choices: {'h': owner.id, 'hn': 'Ava’s Mac', 'm': ClaudeCircle.models.first.id},
        ),
      );
      m = m.next(extra: m.withPlugin('notion', on: true, choices: {'tok': 'test'}));
      return m.signedBy(owner.id, owner.public, (b) async => NetCrypto.sign(owner, b));
    }))!;
    Circles.instance.signerOverride = KeysSigner(owner);
    await Circles.instance.join(Circle(seed: id ?? seed, owner: m.owner, manifest: m));
    return Circles.instance.bySeed(id ?? seed)!;
  }

  Future<void> flush(WidgetTester t, bool Function() done) async {
    for (var i = 0; i < 30 && !done(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await settle(t);
    }
    expect(done(), isTrue);
  }

  Future<void> circles(WidgetTester t) async {
    store.kept['claude_key_$seed'] = key;
    final c = await join(t);
    await screen(
      t,
      SingleChildScrollView(
        child: ListenableBuilder(
          listenable: Circles.instance,
          builder: (_, _) => ClaudeCircleSection(circle: c, edit: true),
        ),
      ),
    );
  }

  Circle getCircle() => Circles.instance.bySeed(seed)!;
  final assistant = AssistantCircle(Assistant.claude);

  testWidgets('Circle assistant rechecks the correct key when switching circles', (t) async {
    store.kept['claude_key_$seed'] = key;
    final first = await join(t);
    final second = await join(t, id: 'a6' * 32);
    final selected = ValueNotifier(first);
    addTearDown(selected.dispose);
    await screen(
      t,
      SingleChildScrollView(
        child: ValueListenableBuilder(
          valueListenable: selected,
          builder: (_, c, _) => ClaudeCircleSection(circle: c, edit: true),
        ),
      ),
    );
    expect(find.text('Ends in WXYZ'), findsOneWidget);
    selected.value = second;
    await settle(t);
    expect(find.text('Ends in WXYZ'), findsNothing);
    expect(find.text('Elsewhere'), findsOneWidget);
    await close(t);
  });

  testWidgets('An empty Claude inbox explains where to set up a computer without submitting a task', (t) async {
    final network = ClaudeNetwork.instance;
    await screen(
      t,
      AssistantTasks(
        network: network,
        threads: InboxThreads.of([]),
        open: (_) => fail('no tasks'),
        menu: (_) => fail('no tasks'),
      ),
    );
    expect(find.text('Give Claude a task'), findsOneWidget);
    expect(find.textContaining('an Anthropic API key'), findsOneWidget);
    expect(find.textContaining('OpenAI API key'), findsNothing);
    expect(requests, 0);
    await close(t);
  });

  testWidgets('Revoking the identity behind an open model menu leaves the current choice unchanged', (t) async {
    await circles(t);
    final before = assistant.modelOf(getCircle()).id;
    await tap(t, by('circle-claude-model'));
    Circles.instance.signerOverride = KeysSigner(NetKeys.generate());
    await tap(t, find.text(ClaudeCircle.models.last.name).last);
    expect(find.text("Couldn't change the model"), findsOneWidget);
    expect(assistant.modelOf(getCircle()).id, before);
    expect(requests, 0);
    await close(t);
  });

  testWidgets('Losing the role before saving assistant access reports the failure and keeps the people unchanged', (
    t,
  ) async {
    await circles(t);
    final before = getCircle().manifest.everyone;
    Circles.instance.signerOverride = KeysSigner(NetKeys.generate());
    await t.tap(toggle('circle-claude-everyone'));
    await settle(t);
    expect(find.text("Couldn't change who can ask Claude"), findsOneWidget);
    expect(getCircle().manifest.everyone, before);
    expect(requests, 0);
    await close(t);
  });

  testWidgets('Codex fixes stay off on a new circle and show their separate channel without changing Claude', (
    t,
  ) async {
    await join(t);
    final original = ClaudeHost.codex;
    ClaudeHost.codex = ClaudeHost.forTest(
      assistant: Assistant.codex,
      secrets: store,
      send: (_, _, _, _) async => fail('No requests expected'),
    );
    addTearDown(() => ClaudeHost.codex = original);
    await screen(t, ClaudeFixScreen(seed: seed, assistant: Assistant.codex));
    expect(find.textContaining('Use @Codex fix in Night Owls'), findsOneWidget);
    expect(t.widget<GlacierSwitch>(toggle('codex-fix-on')).checked, isFalse);
    await tap(t, by('codex-fix-space'));
    await tap(t, find.text('#general').last);
    expect(find.textContaining('Use @Codex fix in #general'), findsOneWidget);
    expect((await ClaudeFixer.codex.setupFor(seed)).space, space.seed);
    expect((await ClaudeFixer.instance.setupFor(seed)).space, isEmpty);
    expect(requests, 0);
    await close(t);
  });

  testWidgets('Owner changes model, toggles who may ask, then takes the assistant out', (t) async {
    await circles(t);
    await tap(t, by('circle-claude-model'));
    final model = ClaudeCircle.models.last;
    await tap(t, find.text(model.name).last);
    await flush(t, () => assistant.modelOf(getCircle()).id == model.id);
    final before = getCircle().manifest.everyone.contains(assistant.permission);
    await tap(t, toggle('circle-claude-everyone'));
    await flush(t, () => getCircle().manifest.everyone.contains(assistant.permission) != before);
    await tap(t, by('circle-claude-remove'));
    await tap(t, find.text('Take Claude out').last);
    await flush(t, () => !assistant.on(getCircle()));
    expect(await ClaudeHost.instance.keyFor(seed), isNull);
    await close(t);
  });

  testWidgets('Owner validates an assistant key before replacing the answering device', (t) async {
    await circles(t);
    await tap(t, by('circle-claude-key'));
    expect(ClaudeKeyScreen(seed: seed).usagePage, 'claude/key');
    await submit(t, 'bad');
    expect(by('claude-key-problem'), findsOneWidget);
    expect(requests, 0);
    status = 401;
    await submit(t, key);
    expect(find.textContaining('refused'), findsOneWidget);
    status = 200;
    await tap(t, by('claude-key-save'));
    await flush(t, () => assistant.deviceOf(getCircle()) != null);
    expect(store.kept['claude_key_$seed'], key);
    expect(requests, 2);
    await close(t);
  });

  testWidgets('Feedback settings reject malformed links, save a database and clear it again', (t) async {
    await circles(t);
    await tap(t, by('circle-claude-board'));
    expect(ClaudeBoardScreen(seed: seed).usagePage, 'claude/board');
    await submit(t, 'not a link');
    expect(by('claude-board-problem'), findsOneWidget);
    expect(assistant.boardOf(getCircle()), isNull);
    final id = 'ab' * 16;
    await submit(t, 'https://www.notion.so/$id');
    await flush(t, () => assistant.boardOf(getCircle()) != null);
    expect(assistant.boardOf(getCircle())!.replaceAll('-', ''), id);
    await tap(t, by('circle-claude-board'));
    await tap(t, by('claude-board-clear'));
    await flush(t, () => assistant.boardOf(getCircle()) == null);
    await close(t);
  });

  testWidgets('An outstanding checkout check cannot save a different folder or undo a permission change', (t) async {
    final check = Completer<String?>();
    ClaudeFixer.instance.readFile = (path) => check.future;
    await circles(t);
    await tap(t, by('circle-claude-fixes'));
    await submit(t, '/project');
    await t.enterText(find.byType(EditableText), '/different');
    await tap(t, toggle('claude-fix-on'));
    check.complete('name: ghost_messaging');
    await settle(t);
    final saved = await ClaudeFixer.instance.setupFor(seed);
    expect(saved.repo, isEmpty);
    expect(saved.on, isFalse);
    await close(t);
  });

  testWidgets('Retry loads the saved chat settings before editing', (t) async {
    await join(t);
    final saved = jsonEncode(ClaudeFixSetup(on: false, space: space.seed, budget: 25).toJson());
    store.kept['claude_fix_$seed'] = saved;
    store.readLocked = true;
    await screen(t, ClaudeFixScreen(seed: seed));
    expect(by('claude-fix-on'), findsNothing);
    expect(find.text('Try again'), findsOneWidget);
    store.readLocked = false;
    await tap(t, find.text('Try again'));
    expect(t.widget<GlacierSwitch>(toggle('claude-fix-on')).checked, isFalse);
    expect(find.text('#general'), findsOneWidget);
    expect(store.kept['claude_fix_$seed'], saved);
    expect(requests, 0);
    await close(t);
  });

  testWidgets('Chat fixes honor selected channel, budget, device access and checkout validation', (t) async {
    final id = 'd7' * 16;
    store.kept['claude_fix_$seed'] = jsonEncode(ClaudeFixSetup(on: true, asked: {id: 'Studio Mac'}).toJson());
    await circles(t);
    await tap(t, by('circle-claude-fixes'));
    expect(ClaudeFixScreen(seed: seed).usagePage, 'claude/fix');
    Future<ClaudeFixSetup> saved() => ClaudeFixer.instance.setupFor(seed);
    await tap(t, by('claude-fix-space'));
    await tap(t, find.text('#general').last);
    expect((await saved()).space, space.seed);
    await tap(t, by('claude-fix-space'));
    await tap(t, find.text('Any space').last);
    expect((await saved()).space, isEmpty);
    await tap(t, by('claude-fix-budget'));
    await tap(t, find.text(r'$50').last);
    expect((await saved()).budget, 50);
    await tap(t, toggle('claude-fix-device-$id'));
    expect((await saved()).allowed, contains(id));
    await submit(t, '/missing');
    expect(by('claude-fix-problem'), findsOneWidget);
    await submit(t, '/project');
    expect((await saved()).repo, '/project');
    expect(by('claude-fix-problem'), findsNothing);
    await close(t);
  });
}
