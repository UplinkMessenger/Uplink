import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app/native_client.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/desktop/linux_dialogs.dart' show linuxPick;
import 'package:ghost_messaging/desktop/profile.dart';
import 'package:ghost_messaging/files/drive.dart';
import 'package:ghost_messaging/files/file_platform.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/files/received_file.dart' show markedForTest;
import 'package:ghost_messaging/files/ui/files_screen.dart';
import 'package:ghost_messaging/kit/settings_kit.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/plugins/bundled.dart' show shippedFor;
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/plugin.dart' show PluginSource;
import 'package:ghost_messaging/torrents/files.dart';
import 'package:ghost_messaging/torrents/transfers.dart';
import 'package:ghost_messaging/ui/plugins_page/plugin_detail.dart';
import 'package:ghost_messaging/ui/plugins_page/torrents.dart';
import 'package:ghost_messaging/ui/plugins_page/torrent_actions.dart';
import 'package:ghost_messaging/ui/chat/media_menu.dart';
import 'package:ghost_messaging/ui/common/menus.dart' show MenuTarget;
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart' show GlacierProgressBar;
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/signer.dart';

import '../../support/chat_saves.dart' show waitForSave;
import '../../support/list_harness.dart';
import '../../support/plugin_modules.dart';
import '../../torrents/fixture.dart';

Finder _key(String label) => find.byKey(ValueKey('torrent-$label'));

class _Account extends Account {
  _Account() : super(relay: HubAccountRelay(), port: SmsAccountPort(), store: MemoryMeStore(), profiles: AppAccountProfiles());

  void signIn(String? address) {
    final memory = MemoryMeStore();
    if (address != null) memory.kept['acct_address'] = address;
    store = memory;
    notifyListeners();
  }
}

class _SavedTargets extends TorrentTargets {
  _SavedTargets(super.workspace);

  final _targets = <String, TorrentDestination>{};

  @override
  Future<void> save(String id, TorrentDestination target) async {
    _targets[id] = target;
  }

  @override
  Future<TorrentDestination?> restore(String id) async => _targets[id];
}

// Hold the handoff to Files at the queue boundary. The real copy, duplicate
// checks and queue contents are exercised by test/torrents/transfers_test.dart.
class _QueueTarget extends TorrentDestination {
  _QueueTarget(super.channel, super.folder);

  final pending = Completer<void>();
  final requests = <({TorrentTransfers session, TorrentJob job, Directory root})>[];

  @override
  Future<void> upload(TorrentTransfers transfers, TorrentJob job, Directory workspace) {
    requests.add((session: transfers, job: job, root: workspace));
    return pending.future;
  }
}

class _UnwritableTargets extends TorrentTargets {
  const _UnwritableTargets(super.workspace);

  @override
  Future<void> save(String id, TorrentDestination target) => throw const FileSystemException('read only');
}

PackPlugin _pack({PluginSource source = PluginSource.reviewed, bool approved = true, bool paused = false, String? digest}) {
  final parsed = parsePack(coreBytes('torrents'), appVersion: '0.17.2', submission: true);
  expect(parsed.errors, isEmpty);
  final pack = parsed.pack!;
  return PackPlugin(pack, source: source, paused: paused, approval: approved ? PackApproval(
    plugin: pack.id, version: pack.version, sha256: digest ?? parsed.sha256!, key: 'test', sig: 'test', at: 0,
  ) : null);
}

void main() {
  late AppState app;
  late FixtureWorker worker;
  late TorrentTransfers transfers;
  late TorrentSession session;

  setUp(() {
    ListPhone(const []).install();
    app = AppState();
    worker = FixtureWorker();
    transfers = TorrentTransfers(worker, allowed: () => true, watch: const []);
    session = TorrentSession(
      transfers, Directory.systemTemp, pickFolder: (_) async => '/picked', pickFile: () async => '/sample.torrent',
    );
  });

  tearDown(() {
    transfers.dispose();
    app.dispose();
  });

  Future<void> draw(WidgetTester tester, Widget screen, {bool rtl = false}) async {
    await pumpScreen(tester, await loadSheet(tester), screen, app, platform: 'desktop',
        size: const Size(840, 1700), direction: rtl ? TextDirection.rtl : TextDirection.ltr, theme: rtl ? 'dark' : 'light');
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, String id) async {
    final row = _key(id);
    await tester.ensureVisible(row);
    await tester.tap(row);
    await settle(tester);
  }

  _Account install(PackPlugin plugin, {String? owner, bool enabled = false}) {
    final before = NativeClient.overrideForTest;
    final previous = PluginRegistry.instance;
    final account = Account.instance;
    final profile = DeskProfile.active;
    final root = Directory.systemTemp.createTempSync('torrent-profile-');
    DeskProfile.activate(DeskProfile(dataDir: root, cacheDir: root, stateDir: root, isolated: true));
    final here = _Account()..signIn(owner);
    Account.instance = here;
    PluginRegistry.instance = PluginRegistry([plugin]);
    NativeClient.overrideForTest = NativeClient.desktop;
    if (enabled) app.setFlag(PluginRegistry.switchKey(plugin), true);
    addTearDown(() {
      here.signIn(null);
      Account.instance = account;
      PluginRegistry.instance.dispose();
      PluginRegistry.instance = previous;
      NativeClient.overrideForTest = before;
      DeskProfile.activate(profile);
      root.deleteSync(recursive: true);
    });
    return here;
  }

  ({Directory root, FilesStore store, VoiceChannel space}) files() {
    final root = Directory.systemTemp.createTempSync('torrent-queue-');
    final previous = FilesStore.instance;
    final store = FilesStore.instance = FilesStore.forTest(base: null, signer: KeysSigner(NetKeys.generate()), data: root);
    final space = VoiceChannel.make('Study room', kind: SpaceKind.files);
    final original = Voice.instance.own;
    Voice.instance.own = [space];
    store.put(space, [], folders: {'Notes', 'Notes/Drafts'});
    addTearDown(() async {
      Voice.instance.own = original;
      FilesStore.instance = previous;
      await store.clear();
      root.deleteSync(recursive: true);
    });
    return (root: root, store: store, space: space);
  }

  testWidgets('opening settings explains platform, review and account requirements', (tester) async {
    install(_pack(approved: false));
    await draw(tester, const TorrentSettingsRow());
    await tap(tester, 'settings');
    expect(find.textContaining('Install the reviewed Torrents plugin'), findsOneWidget);
    NativeClient.overrideForTest = NativeClient.android;
    await openTorrents(tester.element(_key('settings')));
    await settle(tester);
    expect(find.textContaining('Open this on a Mac'), findsOneWidget);
    expect(find.byType(TorrentsPage), findsNothing);
  });

  testWidgets('signing out during switch-on prevents navigation and worker launch', (tester) async {
    final plugin = _pack();
    final account = install(plugin);
    await draw(tester, const TorrentSettingsRow());
    await tap(tester, 'settings');
    expect(find.textContaining('Sign in on this computer'), findsOneWidget);
    account.signIn('alex');
    void leave() {
      if (torrentsEnabled(app)) account.signIn(null);
    }
    app.addListener(leave);
    await tap(tester, 'settings');
    await tester.tap(find.text('Turn on for this computer'));
    await settle(tester);
    app.removeListener(leave);
    expect(torrentsEnabled(app), isTrue);
    expect(account.address, isNull);
    expect(find.byType(TorrentsPage), findsNothing);
  });

  testWidgets('the plugin action and Files open the same queue, which closes at account change', (tester) async {
    final plugin = _pack();
    final account = install(plugin, owner: 'alex', enabled: true);
    worker.jobs = [testJob()];
    final current = TorrentSession.forApp(app, 'alex', createWorker: (owner) {
      expect(owner, 'alex');
      return worker;
    });
    await draw(tester, ListView(children: [
      const TorrentQueue(),
      PluginDetail(plugin: plugin, added: true, onSwitch: (_) {}, here: 'computer', pack: PackPage(kind: PackKind.store, pack: plugin.pack)),
    ]));
    expect(find.text('0 of 1 active'), findsOneWidget);
    await tap(tester, 'summary');
    expect(tester.widget<TorrentsPage>(find.byType(TorrentsPage)).session, same(current));
    Navigator.of(tester.element(find.byType(TorrentsPage))).pop();
    await settle(tester);
    await tester.tap(find.text('Open transfers'));
    await settle(tester);
    expect(_key('control-one'), findsOneWidget);
    expect(worker.calls.every((call) => call.op == 'jobs'), isTrue);
    account.signIn(null);
    await settle(tester);
    expect(worker.closed, isTrue);
    expect(find.textContaining('Torrents stopped.'), findsOneWidget);
    expect(_key('control-one'), findsNothing);
  });

  testWidgets('a replacement app closes the previous private pipe before reviewing a file from Files', (tester) async {
    final plugin = _pack();
    install(plugin, owner: 'alex', enabled: true);
    final old = AppState();
    addTearDown(old.dispose);
    old.setFlag(PluginRegistry.switchKey(plugin), true);
    final previous = FixtureWorker();
    TorrentSession.forApp(old, 'alex', createWorker: (_) => previous);
    TorrentSession.forApp(app, 'alex', createWorker: (_) => worker);
    expect(previous.closed, isTrue);
    final f = files();
    await draw(tester, const TorrentSettingsRow());
    unawaited(openTorrents(tester.element(_key('settings')), torrentPath: '/local.torrent', space: f.space, folder: 'Notes'));
    await settle(tester);
    expect(find.text('Study room › Notes'), findsOneWidget);
    expect(worker.calls.single.args['path'], '/local.torrent');
    app.setFlag(PluginRegistry.switchKey(plugin), false);
    await settle(tester);
    expect(worker.closed, isTrue);
    expect(_key('check'), findsNothing);
  });

  testWidgets('the desktop pickers pass one local file or the selected folder through for review', (tester) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const system = MethodChannel('ghost_desktop/system');
    // The Linux dialog filters out paths that no longer exist.
    final directory = Directory.systemTemp.createTempSync('torrent-picker-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final picked = File.fromUri(directory.uri.resolve('lesson.torrent'))..createSync();
    final extra = File.fromUri(directory.uri.resolve('not-used.torrent'))..createSync();
    final original = FilePlatform.runPicker;
    messenger.setMockMethodCallHandler(system, (call) async {
      expect(call.method, 'pickFiles');
      expect(call.arguments, {'most': 1});
      return [picked.path, extra.path];
    });
    FilePlatform.runPicker = (_, _) async => ProcessResult(1, 0, '${picked.path}\n${extra.path}\n', '');
    addTearDown(() {
      messenger.setMockMethodCallHandler(system, null);
      FilePlatform.runPicker = original;
    });
    // Exercise the Linux chooser on every host with two valid selections.
    expect(await linuxPick(most: 1, run: FilePlatform.runPicker), [picked.path]);
    final chooser = TorrentSession(transfers, Directory.systemTemp, folderHost: (
      system: 'linux',
      run: (tool, args) async {
        expect(args.join(' '), contains('Choose a download folder'));
        return ProcessResult(1, 0, '/picked/Study notes\n', '');
      },
    ));
    await draw(tester, TorrentsPage(session: chooser));
    await tap(tester, 'open');
    expect(worker.calls.where((call) => call.op == 'inspect').single.args['path'], picked.path);
    await tap(tester, 'local');
    await tap(tester, 'check');
    expect(worker.calls.last.args['directory'], '/picked/Study notes');
    expect(worker.calls.where((call) => call.op == 'start'), isEmpty);
  });

  testWidgets('only a matching approved desktop install can run the worker, never a development copy', (tester) async {
    final before = NativeClient.overrideForTest;
    final registry = PluginRegistry.instance;
    NativeClient.overrideForTest = NativeClient.desktop;
    addTearDown(() {
      NativeClient.overrideForTest = before;
      PluginRegistry.instance = registry;
    });
    for (final p in [_pack(source: PluginSource.dev), _pack(approved: false), _pack(paused: true), _pack(digest: 'wrong')]) {
      PluginRegistry.instance = PluginRegistry([p]);
      app.setFlag(PluginRegistry.switchKey(p), true);
      expect(torrentsEnabled(app), isFalse);
      PluginRegistry.instance.dispose();
    }
  });

  testWidgets('the approved plugin starts off, runs only on desktop and never ships in the Store build', (tester) async {
    final before = NativeClient.overrideForTest;
    final registry = PluginRegistry.instance;
    final plugin = _pack();
    PluginRegistry.instance = PluginRegistry([plugin]);
    addTearDown(() {
      NativeClient.overrideForTest = before;
      PluginRegistry.instance.dispose();
      PluginRegistry.instance = registry;
    });
    NativeClient.overrideForTest = NativeClient.desktop;
    expect([...shippedFor(true), ...shippedFor(false)].where((p) => p.id == 'torrents' || p.id == 'xtorrents'), isEmpty);
    expect(plugin.adds, contains('Set upload and download limits'));
    expect(plugin.reaches, hasLength(3));
    expect(plugin.settings.map((s) => s.key), containsAll(['upload', 'download', 'duration']));
    expect(plugin.onByDefault, isFalse);
    expect(torrentsEnabled(app), isFalse);
    await draw(tester, const TorrentQueue());
    expect(find.byType(TorrentQueueSummary), findsNothing);
    final context = tester.element(find.byType(TorrentQueue));
    const link = 'magnet:?xt=urn:btih:1234567890123456789012345678901234567890';
    expect(torrentMessageChoice(context, link), isNull);
    app.setFlag(PluginRegistry.switchKey(plugin), true);
    expect(torrentsEnabled(app), isTrue);
    expect(torrentMessageChoice(context, 'Workshop $link')?.label, 'Add torrent');
    expect(torrentMessageChoice(context, 'https://example.org/notes'), isNull);
    NativeClient.overrideForTest = NativeClient.android;
    expect(torrentsEnabled(app), isFalse);
    await draw(tester, ListView(children: [
      PluginDetail(
        plugin: plugin, added: true, onSwitch: (_) {}, here: 'phone',
        pack: PackPage(kind: PackKind.store, pack: plugin.pack),
      ),
    ]));
    expect(tester.widget<SettingRow>(_key('settings')).disabled, isTrue);
  });

  testWidgets('a received .torrent has an explicit import action without fetching on preview', (tester) async {
    final before = NativeClient.overrideForTest;
    final registry = PluginRegistry.instance;
    final plugin = _pack();
    PluginRegistry.instance = PluginRegistry([plugin]);
    NativeClient.overrideForTest = NativeClient.desktop;
    addTearDown(() {
      NativeClient.overrideForTest = before;
      PluginRegistry.instance.dispose();
      PluginRegistry.instance = registry;
    });
    app.setFlag(PluginRegistry.switchKey(plugin), true);
    var reads = 0;
    await draw(tester, Builder(builder: (context) => GestureDetector(
      onTap: () => mediaMenu(context, name: 'Workshop.TORRENT', received: true, resolve: () async {
        reads++;
        return null;
      }),
      child: const Text('Workshop'),
    )));
    await tester.tap(find.text('Workshop'));
    await settle(tester);
    expect(find.text('Add torrent'), findsOneWidget);
    expect(reads, 0);
    await tester.tap(find.text('Add torrent'));
    await settle(tester);
    expect(reads, 1);
  });

  for (final revoke in [false, true]) {
    testWidgets(revoke ? 'switching off during chat resolution cancels import' : 'chat marks a received torrent before opening review', (tester) async {
      final plugin = _pack();
      install(plugin, owner: 'alex', enabled: true);
      TorrentSession.forApp(app, 'alex', createWorker: (_) => worker);
      final root = Directory.systemTemp.createTempSync('torrent-chat-');
      final file = File('${root.path}/course.torrent')..writeAsStringSync('course');
      final marked = <String>[];
      markedForTest = marked.add;
      addTearDown(() {
        markedForTest = null;
        root.deleteSync(recursive: true);
      });
      final resolving = Completer<String?>();
      var reads = 0;
      await draw(tester, Builder(builder: (context) => GestureDetector(
        onTap: () => mediaMenu(context, name: 'Course.torrent', received: !revoke, resolve: () {
          reads++;
          return resolving.future;
        }),
        child: const Text('Course'),
      )));
      await tester.tap(find.text('Course'));
      await settle(tester);
      expect(reads, 0);
      await tester.tap(find.text('Add torrent'));
      await settle(tester);
      expect(reads, 1);
      expect(worker.calls, isEmpty);
      if (revoke) app.setFlag(PluginRegistry.switchKey(plugin), false);
      resolving.complete(file.path);
      await settle(tester);
      if (revoke) {
        expect(worker.closed, isTrue);
        expect(worker.calls, isEmpty);
        expect(find.byType(TorrentsPage), findsNothing);
      } else {
        await waitForSave(tester, _key('file-7'));
        expect(marked, [file.path]);
        expect(worker.calls.single.op, 'inspect');
        expect(worker.calls.single.args['path'], file.path);
        expect(_key('start'), findsNothing);
      }
    });
  }

  for (final action in ['toolbar', 'background', 'folder import', 'folder export', 'file import', 'file export']) {
    testWidgets('Files opens torrent review from the $action without starting a transfer', (tester) async {
      install(_pack(), owner: 'alex', enabled: true);
      TorrentSession.forApp(app, 'alex', createWorker: (_) => worker);
      final f = files();
      final item = SpaceFile(
        id: 'ab' * 16, name: 'Course.torrent', mime: 'application/x-bittorrent', size: 6,
        key: Uint8List(32), prefix: Uint8List(8), sha: '', by: 'maya', byName: 'Maya', at: 1700000000000, folder: 'Notes',
      );
      f.store.put(f.space, [item], folders: {'Notes'});
      final cached = File(f.store.cachedPath(item))..createSync(recursive: true)..writeAsStringSync('course');
      await draw(tester, FilesSpaceScreen(channel: f.space, store: f.store));
      final folder = find.byKey(const ValueKey('folder-Notes'));
      // Both Files and the review page refresh the local transfer list.
      Iterable<String> commands() => worker.calls.map((call) => call.op).where((op) => op != 'jobs');
      final export = action.endsWith('export');
      final folderMenu = action.startsWith('folder');
      final fileMenu = action.startsWith('file');
      if (folderMenu) {
        await tester.longPress(folder);
      } else {
        await tester.tap(folder);
        await settle(tester);
        if (action == 'toolbar') {
          await tester.tap(find.byKey(const ValueKey('files-torrent')));
        } else if (fileMenu) {
          await tester.longPress(find.text(item.name).first);
        } else {
          final target = find.ancestor(of: find.text(item.name).first, matching: find.byType(MenuTarget)).last;
          tester.widget<MenuTarget>(target).open!();
        }
      }
      await settle(tester);
      if (action != 'toolbar') {
        expect(commands(), isEmpty);
        await tester.tap(find.text(export ? 'Create torrent' : 'Add torrent').last);
        await settle(tester);
      }
      final page = tester.widget<TorrentsPage>(find.byType(TorrentsPage));
      if (!export) {
        expect(page.destination?.channel, f.space);
        expect(page.destination?.folder, 'Notes');
        expect(page.torrentPath, fileMenu ? cached.path : null);
      } else if (folderMenu) {
        expect(page.sourceName, 'Notes');
        expect(page.sourceFiles!.single.path, cached.path);
        expect(page.sourceFiles!.single.components, [item.name]);
      } else {
        expect(page.sourcePath, cached.path);
        expect(page.sourceName, item.name);
      }
      expect(commands(), [if (export) 'export' else if (fileMenu) 'inspect']);
      expect(f.store.transfers, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('the inline Files summary uses one row for a hundred transfers, in a narrow RTL pane', (tester) async {
    var pressed = 0;
    final jobs = List.generate(100, (i) => TorrentJob.from(testJob(id: '$i', state: i.isOdd ? 'downloading' : 'paused')));
    await pumpScreen(tester, await loadSheet(tester), Column(children: [
      TorrentQueueSummary(jobs: jobs, onOpen: () => pressed++),
      const Expanded(child: SizedBox()),
    ]), app, platform: 'desktop', size: const Size(280, 210), direction: TextDirection.rtl);
    await settle(tester);
    expect(find.byType(SettingRow), findsOneWidget);
    expect(find.text('50 of 100 active · 50%'), findsOneWidget);
    await tester.tap(_key('summary'));
    expect(pressed, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a magnet received from chat requires a separate peer lookup and explicit start', (tester) async {
    await draw(tester, TorrentsPage(session: session, magnet: testMagnet), rtl: true);
    expect(worker.calls.every((r) => r.op == 'jobs'), isTrue);
    expect(find.textContaining('Peers can see your IP address'), findsOneWidget);
    await tap(tester, 'lookup');
    expect(worker.calls.last.args, {'magnet': testMagnet, 'consent': true, 'reviewId': 1});
    await tap(tester, 'file-7');
    expect(find.text('1 of 2 files'), findsOneWidget);
    await tap(tester, 'local');
    await tester.enterText(_key('save-as'), 'lesson.txt');
    await tester.pump();
    await tap(tester, 'check');
    expect(worker.calls.last.op, 'preflight');
    expect(worker.calls.last.args, {
      'token': 'local-review', 'selected': [11], 'directory': '/picked', 'saveAs': 'lesson.txt',
    });
    expect(find.text('24 KB free'), findsOneWidget);
    await tester.enterText(_key('save-as'), 'final.txt');
    await tester.pump();
    expect(_key('start'), findsNothing, reason: 'a rename requires a new conflict check');
    await tap(tester, 'check');
    await tap(tester, 'start');
    expect(worker.calls.where((r) => r.op == 'start').single.args, {
      'token': 'local-review', 'selected': [11], 'directory': '/picked', 'saveAs': 'final.txt',
      'uploadLimit': 1048576, 'downloadLimit': 0, 'consent': true, 'seedSeconds': 0,
    });
    expect(tester.widget<GlacierProgressBar>(find.byType(GlacierProgressBar)).value, 50);
    expect(find.textContaining('Upload limit 1 MiB/s'), findsOneWidget);
    await tap(tester, 'control-one');
    expect(transfers.jobs.single.state, TorrentState.paused);
    await tap(tester, 'control-one');
    expect(transfers.jobs.single.state, TorrentState.downloading);
    await tap(tester, 'remove-one');
    expect(worker.calls.where((r) => r.op == 'remove'), isEmpty);
    await tester.tap(find.text('Remove transfer'));
    await settle(tester);
    expect(transfers.jobs, isEmpty);
  });

  testWidgets('a local torrent is inspected offline, and conflicts and bad names prevent start', (tester) async {
    await draw(tester, TorrentsPage(session: session, torrentPath: '/inside.torrent'));
    expect(worker.calls.single.args, {'path': '/inside.torrent', 'reviewId': 1});
    await tap(tester, 'local');
    await tap(tester, 'file-11');
    await tester.enterText(_key('save-as'), '../escape');
    await tap(tester, 'check');
    expect(_key('error'), findsOneWidget);
    expect(worker.calls, hasLength(1));
    await tester.enterText(_key('save-as'), 'new.txt');
    worker.conflicts = ['new.txt'];
    await tap(tester, 'check');
    expect(find.textContaining('already exists'), findsOneWidget);
    expect(_key('start'), findsNothing);
    worker.conflicts = [];
    worker.free = 1;
    await tap(tester, 'check');
    expect(find.textContaining('not enough free space'), findsOneWidget);
    expect(_key('start'), findsNothing);
    expect(worker.calls.where((r) => r.op == 'start'), isEmpty);
  });

  testWidgets('selection persists across file pages and clearing it blocks the destination check', (tester) async {
    final pending = worker.held = Completer();
    await draw(tester, TorrentsPage(session: session, torrentPath: '/many.torrent'));
    worker.held = null;
    pending.complete({
      'token': 'many', 'name': 'Course', 'bytes': 25,
      'files': [for (var i = 0; i < 25; i++) {'index': i, 'path': 'lesson-$i.txt', 'bytes': 1}],
    });
    await settle(tester);
    await tap(tester, 'count');
    expect(find.text('0 of 25 files'), findsOneWidget);
    await tap(tester, 'count');
    expect(find.text('25 of 25 files'), findsOneWidget);
    await tap(tester, 'count');
    await tap(tester, 'file-0');
    await tester.ensureVisible(find.text('Next files'));
    await tester.tap(find.text('Next files'));
    await settle(tester);
    expect(_key('file-0'), findsNothing);
    await tap(tester, 'file-24');
    expect(find.text('2 of 25 files'), findsOneWidget);
    await tester.tap(find.text('Previous files'));
    await settle(tester);
    expect(find.text('2 of 25 files'), findsOneWidget);
    await tap(tester, 'file-0');
    expect(find.text('1 of 25 files'), findsOneWidget);
    await tester.ensureVisible(find.text('Next files'));
    await tester.tap(find.text('Next files'));
    await settle(tester);
    await tap(tester, 'file-24');
    expect(find.text('0 of 25 files'), findsOneWidget);
    await tap(tester, 'local');
    expect(tester.widget<SettingRow>(_key('check')).disabled, isTrue);
    await tap(tester, 'file-24');
    await tap(tester, 'check');
    expect(worker.calls.last.args['selected'], [24]);
  });

  testWidgets('choosing a Files destination uses the current space and clears the local path', (tester) async {
    final f = files();
    await draw(tester, TorrentsPage(session: session, torrentPath: '/shared.torrent'));
    await tap(tester, 'local');
    await tap(tester, 'files');
    await tester.tap(find.text('Study room'));
    await settle(tester);
    await tester.tap(find.text('Drafts'));
    await settle(tester);
    expect(find.text('Study room › Notes › Drafts'), findsOneWidget);
    expect(find.text('/picked'), findsNothing);
    await tap(tester, 'check');
    expect(worker.calls.last.args, {'token': 'local-review', 'selected': [7, 11], 'directory': null});
    expect(f.store.transfers, isEmpty);
  });

  testWidgets('a private drive review explicitly describes its audience and never uploads on preview', (tester) async {
    install(_pack(), owner: 'alex', enabled: true);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const sms = MethodChannel('ghost_messaging/sms');
    messenger.setMockMethodCallHandler(sms, (call) async =>
        call.method == 'secretRead' && call.arguments['name'] == Me.mineSecret ? '2a' * 32 : null);
    addTearDown(() => messenger.setMockMethodCallHandler(sms, null));
    final f = files();
    final drive = Drive.channelOf(List.filled(32, 42));
    f.store.put(drive, []);
    await draw(tester, TorrentsPage(session: session, torrentPath: '/my.torrent'));
    await tap(tester, 'files');
    await tester.tap(find.text('My files'));
    await settle(tester);
    await tester.tap(find.text('The top of the space'));
    await settle(tester);
    expect(find.text('My files'), findsOneWidget);
    expect(find.textContaining('Only your account.'), findsOneWidget);
    expect(f.store.transfers, isEmpty);
    expect(worker.calls.single.op, 'inspect');
  });

  testWidgets('unwritable suggestions keep a running download and explain how to choose again', (tester) async {
    final f = files();
    session = TorrentSession(transfers, f.root, targets: _UnwritableTargets(f.root));
    await draw(tester, TorrentsPage(session: session, torrentPath: '/shared.torrent', destination: TorrentDestination(f.space, null)));
    await tap(tester, 'check');
    await tap(tester, 'start');
    expect(find.textContaining('Choose the Files folder again after a restart.'), findsOneWidget);
    expect(worker.calls.where((r) => r.op == 'start'), hasLength(1));
    await tap(tester, 'control-one');
    expect(f.store.transfers, isEmpty);
  });

  testWidgets('a restored suggestion can be changed once the files are verified, without uploading', (tester) async {
    final f = files();
    final original = File('${f.root.path}/jobs/one/payload/content/note.txt')
      ..createSync(recursive: true)
      ..writeAsStringSync('hello files!');
    final targets = _SavedTargets(f.root);
    await targets.save('one', TorrentDestination(f.space, 'Notes'));
    session = TorrentSession(transfers, f.root, targets: targets);
    worker.jobs = [{...testJob(), 'staged': true}];
    await draw(tester, TorrentsPage(session: session));
    expect(find.text('Study room › Notes'), findsOneWidget);
    expect(find.text('You can upload after verification.'), findsOneWidget);
    expect(_key('upload-one'), findsNothing);
    worker.jobs = [testJob(state: 'complete', done: 12, paths: [original.path])];
    await transfers.refresh();
    await settle(tester);
    await tap(tester, 'target-one');
    await tester.tap(find.text('Study room'));
    await settle(tester);
    await tester.tap(find.text('The top of the space'));
    await settle(tester);
    expect(session.busy, isEmpty);
    expect(session.destinations['one']?.label, 'Study room');
    expect((await targets.restore('one'))?.label, 'Study room');
    expect(f.store.transfers, isEmpty);
    expect(_key('upload-one'), findsOneWidget);
  });

  testWidgets('upload sends one verified job after confirmation and waits for the Files queue', (tester) async {
    final f = files();
    final staged = File('${f.root.path}/note.txt')..writeAsStringSync('hello files!');
    final target = _QueueTarget(f.space, 'Notes');
    session = TorrentSession(transfers, f.root);
    await session.select('one', target);
    worker.jobs = [testJob(state: 'complete', done: 12, paths: [staged.path])];
    await draw(tester, TorrentsPage(session: session));
    expect(target.requests, isEmpty);
    await tap(tester, 'upload-one');
    expect(find.text('Upload to Study room › Notes?'), findsOneWidget);
    expect(find.text('note.txt'), findsOneWidget);
    expect(target.requests, isEmpty);
    await tester.tap(find.text('Upload files'));
    await settle(tester);
    final request = target.requests.single;
    expect(request.session, same(transfers));
    expect(request.job, same(transfers.jobs.single));
    expect(request.job.paths, [staged.path]);
    expect(request.root, f.root);
    expect(tester.widget<SettingRow>(_key('upload-one')).disabled, isTrue);
    expect(find.text('Sent to the Files queue'), findsNothing);
    target.pending.complete();
    await settle(tester);
    expect(find.text('Sent to the Files queue'), findsOneWidget);
    expect(_key('upload-one'), findsNothing);
    expect(target.requests, hasLength(1));
  });

  testWidgets('queue errors explain how to recover and retry never starts an extra job', (tester) async {
    worker.fail = 'worker';
    await draw(tester, TorrentsPage(session: session));
    expect(find.textContaining('Check this Uplink installation.'), findsOneWidget);
    worker.fail = 'storage';
    await tester.tap(find.text('Retry'));
    await settle(tester);
    expect(find.textContaining('Check the folder and free space.'), findsOneWidget);
    worker.fail = 'failed';
    await tester.tap(find.text('Retry'));
    await settle(tester);
    expect(find.text('The transfer failed. Try again.'), findsOneWidget);
    worker.fail = null;
    worker.jobs = [{
      ...testJob(state: 'downloading'), 'uploadLimit': 16384,
      'activity': {'downloadBps': 0, 'uploadBps': 0, 'peers': 0, 'seeders': 0, 'remainingSeconds': 3660},
    }];
    await tester.tap(find.text('Retry'));
    await settle(tester);
    expect(find.textContaining('16384 B/s'), findsOneWidget);
    expect(find.textContaining('1 h 1 min left'), findsOneWidget);
    await tap(tester, 'control-one');
    expect(worker.calls.where((call) => call.op == 'start'), isEmpty);
  });

  testWidgets('a failed seed start releases the snapshot if the user has already left', (tester) async {
    await draw(tester, TorrentsPage(session: session, sourcePath: '/lesson'));
    await tap(tester, 'seeding');
    final pending = worker.held = Completer();
    await tap(tester, 'seed');
    await tester.pumpWidget(const SizedBox());
    expect(worker.calls.where((call) => call.op == 'discard'), isEmpty);
    worker.held = null;
    pending.completeError(const TorrentFailure('storage'));
    await settle(tester);
    expect(worker.calls.last.op, 'discard');
    expect(worker.calls.last.args['token'], 'local-review');
    expect(transfers.jobs, isEmpty);
  });

  testWidgets('saving .torrent and leaving release the snapshot without starting a seed', (tester) async {
    await draw(tester, TorrentsPage(session: session, sourceFiles: [
      (path: '/cached/one', components: ['handout.txt']),
      (path: '/cached/two', components: ['part-2', 'notes.txt']),
    ], sourceName: 'Workshop'));
    expect(find.text('part-2/notes.txt'), findsOneWidget);
    expect(_key('seed'), findsNothing);
    expect(worker.calls.single.args['consent'], isFalse);
    await tap(tester, 'save');
    expect(worker.calls.last.args['path'], '/picked/Workshop.torrent');
    expect(worker.calls.last.args['consent'], isFalse);
    expect(worker.calls.last.args['token'], 'local-review');
    await tester.pumpWidget(const SizedBox());
    expect(worker.calls.last.op, 'discard');
    expect(worker.calls.last.args, {'token': 'local-review'});
  });

  testWidgets('seeding starts only after choosing to offer the snapshot and pressing Start', (tester) async {
    await draw(tester, TorrentsPage(session: session, sourcePath: '/selected', sourceName: 'Workshop'));
    await tap(tester, 'seeding');
    expect(worker.calls, hasLength(1));
    await tap(tester, 'seed');
    final seed = worker.calls.singleWhere((r) => r.args['consent'] == true);
    expect(seed.args['seedSeconds'], 3600);
    expect(seed.args['token'], 'local-review');
    expect(find.text('Pause seeding'), findsOneWidget);
    expect(worker.calls.where((r) => r.op == 'discard'), isEmpty);
    await tap(tester, 'control-one');
    expect(transfers.jobs.single.state, TorrentState.paused);
  });

  testWidgets('failed metadata lookup leaves the link available for a deliberate retry', (tester) async {
    await draw(tester, TorrentsPage(session: session));
    await tester.enterText(_key('magnet'), testMagnet);
    await tester.pump();
    expect(worker.calls.where((r) => r.op == 'inspect'), isEmpty);
    worker.fail = 'network';
    await tap(tester, 'lookup');
    expect(_key('error'), findsOneWidget);
    expect(worker.calls.where((r) => r.op == 'inspect'), hasLength(1));
    worker.fail = null;
    await tap(tester, 'lookup');
    expect(_key('file-7'), findsOneWidget);
    expect(worker.calls.where((r) => r.op == 'inspect'), hasLength(2));
    expect(worker.calls.where((r) => r.op == 'start'), isEmpty);
  });

  testWidgets('cancel targets the pending review and discards a late answer without starting a job', (tester) async {
    await draw(tester, TorrentsPage(session: session, magnet: testMagnet));
    worker.deferReview();
    await tap(tester, 'lookup');
    expect(_key('cancel-review'), findsOneWidget);
    await tap(tester, 'cancel-review');
    expect(worker.calls.last.op, 'cancelReview');
    expect(worker.calls.last.args, {'reviewId': 1});
    worker.finishReview();
    await settle(tester);
    expect(worker.calls.singleWhere((r) => r.op == 'discard').args, {'token': 'local-review'});
    expect(_key('error'), findsNothing);
    expect(_key('file-7'), findsNothing);
    await tap(tester, 'lookup');
    expect(worker.calls.last.args['reviewId'], 2);
    expect(_key('file-7'), findsOneWidget);
    expect(worker.calls.where((r) => r.op == 'start'), isEmpty);
  });

  testWidgets('live rates, peer counts and remaining time go away after pausing', (tester) async {
    worker.jobs = [{
      ...testJob(state: 'downloading'),
      'activity': {'downloadBps': 12000, 'uploadBps': 5000, 'peers': 4, 'seeders': 2, 'remainingSeconds': 125},
    }];
    await draw(tester, TorrentsPage(session: session), rtl: true);
    expect(find.textContaining('12 KB/s down'), findsOneWidget);
    expect(find.textContaining('5 KB/s up'), findsOneWidget);
    expect(find.textContaining('4 peers'), findsOneWidget);
    expect(find.textContaining('2 seeds'), findsOneWidget);
    expect(find.textContaining('3 min left'), findsOneWidget);
    await tap(tester, 'control-one');
    expect(find.textContaining('3 min left'), findsNothing);
    expect(find.textContaining('4 peers'), findsNothing);
    expect(transfers.jobs.single.state, TorrentState.paused);
  });

  testWidgets('a conflict can be moved to a different directory before explicitly resuming', (tester) async {
    worker.jobs = [{
      ...testJob(state: 'failed'),
      'error': 'conflict', 'destination': {'directory': '/original'},
    }];
    await draw(tester, TorrentsPage(session: session));
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('/original'), findsOneWidget);
    await tap(tester, 'relocate-one');
    expect(worker.calls.singleWhere((r) => r.op == 'relocate').args, {'job': 'one', 'directory': '/picked'});
    expect(worker.calls.where((r) => r.op == 'resume' || r.op == 'retry'), isEmpty);
    expect(find.text('/picked'), findsOneWidget);
    expect(find.text('Resume'), findsOneWidget);
  });

  testWidgets('Files staging sends no space details and upload requires a second permission check', (tester) async {
    final directory = Directory.systemTemp.createTempSync('torrent-space-');
    final previous = FilesStore.instance;
    final store = FilesStore.instance = FilesStore.forTest(base: null, signer: KeysSigner(NetKeys.generate()), data: directory);
    final space = VoiceChannel.make('Workshop space', kind: SpaceKind.files);
    final original = Voice.instance.own;
    Voice.instance.own = [space];
    final folder = SpaceFile.joinFolder('Notes', 'Drafts')!;
    store.put(space, [], folders: {'Notes', folder});
    addTearDown(() async {
      Voice.instance.own = original;
      FilesStore.instance = previous;
      await store.clear();
      directory.deleteSync(recursive: true);
    });
    await draw(tester, TorrentsPage(session: session, torrentPath: '/inside.torrent', destination: TorrentDestination(space, folder)));
    expect(find.text('Workshop space › Notes › Drafts'), findsOneWidget);
    await tap(tester, 'file-11');
    await tester.enterText(_key('save-as'), 'verified.txt');
    await tester.pump();
    await tap(tester, 'check');
    await tap(tester, 'start');
    final command = worker.calls.singleWhere((call) => call.op == 'start').args;
    expect(command, {
      'token': 'local-review', 'selected': [7], 'directory': null, 'saveAs': 'verified.txt', 'uploadLimit': 1048576, 'downloadLimit': 0,
      'seedSeconds': 0, 'consent': true,
    });
    expect(_key('upload-one'), findsNothing);
    final staged = File('${directory.path}/verified.txt')..writeAsStringSync('hello files!');
    worker.jobs = [testJob(state: 'complete', done: 12, paths: [staged.path])];
    await transfers.refresh();
    await settle(tester);
    expect(store.transfers, isEmpty);
    await tap(tester, 'upload-one');
    expect(find.text('verified.txt'), findsOneWidget);
    expect(store.transfers, isEmpty);
    Voice.instance.own = [];
    await tester.tap(find.text('Upload files'));
    await settle(tester);
    expect(store.transfers, isEmpty);
    expect(find.textContaining('can no longer add files here'), findsOneWidget);
  });

  testWidgets('per-transfer limits and seeding time apply only when chosen', (tester) async {
    await draw(tester, TorrentsPage(session: session));
    await tap(tester, 'open');
    await tap(tester, 'local');
    await tester.tap(find.text('Upload limit'));
    await settle(tester);
    await tester.tap(find.text('256 KiB/s'));
    await settle(tester);
    await tap(tester, 'seeding');
    await tester.tap(find.text('Seed for'));
    await settle(tester);
    await tester.tap(find.text('15 minutes'));
    await settle(tester);
    await tap(tester, 'check');
    await tap(tester, 'start');
    final start = worker.calls.singleWhere((call) => call.op == 'start');
    expect(start.args['seedSeconds'], 900);
    expect(start.args['uploadLimit'], 262144);
    await tap(tester, 'control-one');
    await tap(tester, 'open');
    expect(find.text('Seed for'), findsNothing);
    expect(find.text('1 MiB/s'), findsOneWidget);
  });
}
