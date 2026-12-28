import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app/native_client.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/kit/settings_kit.dart';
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
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart' show GlacierProgressBar;
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/signer.dart';

import '../../support/list_harness.dart';
import '../../support/plugin_modules.dart';
import '../../torrents/fixture.dart';

Finder _key(String label) => find.byKey(ValueKey('torrent-$label'));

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
