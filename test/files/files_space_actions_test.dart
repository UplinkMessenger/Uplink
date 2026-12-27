// A space's Files page and its previews (lib/files/ui/files_screen.dart, lib/files/ui/file_preview.dart): folders,
// search, saving and opening, with broken, missing, large and risky files. CI runs it on a Mac too
// (tool/ci/optional_tests.dart).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/app/native_client.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/files/ui/file_badge.dart';
import 'package:ghost_messaging/files/ui/file_preview.dart';
import 'package:ghost_messaging/files/ui/file_actions.dart';
import 'package:ghost_messaging/files/ui/files_screen.dart';
import 'package:ghost_messaging/files/ui/tile_picture.dart';
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/calls/hangout_screen.dart' show HangoutChat, RolesScreen;
import 'package:ghost_messaging/ui/calls/video_engine.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/recording_playback.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart' show GlacierProgressBar, TokenSheet;

import '../support/list_harness.dart';
import '../support/open_space_fakes.dart' show FakeHub, FakeRoute;
import '../support/space_store.dart';
import 'file_turns.dart';

class _Downloads extends Fake with ChangeNotifier implements FilesStore {
  _Downloads(this.current);
  Transfer? current;
  @override
  Transfer? downloading(SpaceFile f) => current;

  @override
  String? cached(SpaceFile f) => current == null ? 'cache/${f.name}' : null;

  @override
  String? cachedSeen(SpaceFile f) => cached(f);
}

/// A store whose files are always still coming down, as far as [transfer] has got.
class _Coming extends Fake with ChangeNotifier implements FilesStore {
  _Coming(this.transfer);
  final Transfer transfer;

  @override
  bool get browser => false;

  @override
  String? cached(SpaceFile f) => null;

  @override
  Transfer? downloading(SpaceFile f) => transfer;

  @override
  Future<String> fetch(VoiceChannel c, SpaceFile f) => Completer<String>().future;
}

class _LostCache extends ChangeNotifier implements FilesStore {
  _LostCache(this.path);
  final String path;

  @override
  String cached(SpaceFile f) => path;

  @override
  bool get browser => false;

  @override
  dynamic noSuchMethod(Invocation call) => super.noSuchMethod(call);
}

class _Roles extends OwnerRules {
  _Roles() : super(null);
  bool canAdd = true;
  @override
  bool mayAdd(String by) => canAdd;
}

void main() {
  late Directory root;
  late FilesStore store;
  late AppState state;
  late ValueNotifier<VoiceChannel> current;
  final team = VoiceChannel(seed: 'ab' * 32, name: 'Team', kind: SpaceKind.files);
  final other = VoiceChannel(seed: 'cd' * 32, name: 'Other', kind: SpaceKind.files);
  final me = KeysSigner(NetKeys.generate());
  SpaceFile file(int n, String name, {String? folder, String byName = 'Tester'}) => SpaceFile(
    id: n.toString().padLeft(32, '0'),
    name: name,
    size: 52,
    mime: FileKind.mimeOf(name),
    sha: '',
    key: Uint8List(32),
    prefix: Uint8List(8),
    by: me.id,
    byName: byName,
    at: 1700000000000,
    folder: folder,
  );
  final notes = file(1, 'notes.txt');
  final proposal = file(2, 'proposal.pdf', folder: 'Work');
  final agenda = file(3, 'agenda.txt');

  var storeClosed = false;
  setUp(() {
    storeClosed = false;
    root = Directory.systemTemp.createTempSync('files-pane-');
    store = FilesStore.forTest(base: null, signer: me, data: root);
    store.put(team, [notes, proposal], folders: {'Work', 'Empty'});
    store.put(other, [agenda], folders: {'Work'});
    current = ValueNotifier(team);
    state = AppState();
    ListPhone(const []).install();
  });
  tearDown(() async {
    current.dispose();
    if (!storeClosed) await store.clear();
    root.deleteSync(recursive: true);
  });

  // Uploads wait for disk writes and then tell the core on the widget clock.
  // End their store while that clock is still running.
  Future<void> closeUploads(WidgetTester tester) async {
    await finishFileTurns(tester, store.clear());
    storeClosed = true;
  }

  Future<void> show(WidgetTester t) async {
    await pumpScreen(
      t,
      await loadSheet(t),
      ValueListenableBuilder(
        valueListenable: current,
        builder: (context, channel, _) => FilesSpaceScreen(channel: channel, store: store),
      ),
      state,
      size: const Size(390, 850),
    );
  }

  Future<void> press(WidgetTester t, String key) async {
    await t.tap(find.byKey(ValueKey(key)).first);
    await settle(t);
  }

  Future<void> choose(WidgetTester t, String label) async {
    await t.tap(find.text(label).last);
    await settle(t);
  }

  Future<void> preview(WidgetTester t, SpaceFile f, String contents, {bool chat = false}) async {
    store.put(team, [f]);
    File(store.cachedPath(f))
      ..createSync(recursive: true)
      ..writeAsStringSync(contents);
    final sheet = await loadSheet(t);
    await t.runAsync(() async {
      await pumpScreen(t, sheet, FilePreviewScreen(channel: team, file: f, store: store, chat: chat), state);
      if (f.kind != FileKind.text && f.kind != FileKind.code) return;
      // File reads finish outside the fake widget clock.
      for (var attempt = 0; attempt < 200; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await t.pump();
        if (find.textContaining('Preview contents').evaluate().isNotEmpty) break;
      }
    });
    await settle(t);
  }

  for (final chat in [true, false]) {
    testWidgets('cached text has only the actions available in its context (chat $chat)', (t) async {
      await preview(t, notes, 'Preview contents', chat: chat);
      final words = find.text('Preview contents');
      expect(words, findsOneWidget);
      await t.tap(words, buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
      await settle(t);
      if (chat) {
        expect(find.text('Copy file name'), findsOneWidget);
        expect(find.text('Rename'), findsNothing);
        expect(find.text('Delete'), findsNothing);
      } else {
        expect(find.text('Rename'), findsWidgets);
      }
      expect(store.transfers, isEmpty);
      await t.pumpWidget(const SizedBox());
    });
  }

  Future<void> pumpUntil(WidgetTester t, Finder target) async {
    for (var n = 0; n < 200 && target.evaluate().isEmpty; n++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump();
    }
    expect(target, findsWidgets);
  }

  testWidgets('corrupt pictures use the file tile in both browsers and keep actions in the preview', (t) async {
    final f = file(82, 'broken.png');
    File(store.cachedPath(f))
      ..createSync(recursive: true)
      ..writeAsStringSync('incomplete');
    final sheet = await loadSheet(t);
    await pumpScreen(
      t,
      sheet,
      Column(
        children: [
          Expanded(
            child: InspectorPicture(channel: team, file: f, store: store),
          ),
          Expanded(
            child: TilePicture(channel: team, file: f, store: store),
          ),
        ],
      ),
      state,
    );
    for (final parent in [InspectorPicture, TilePicture]) {
      await pumpUntil(t, find.descendant(of: find.byType(parent), matching: find.byType(FileTilePicture)));
    }
    await pumpScreen(t, sheet, FilePreviewScreen(channel: team, file: f, store: store, chat: true), state);
    await pumpUntil(t, find.byType(FileFace));
    expect(find.textContaining('broken.png'), findsOneWidget, reason: 'its name is the page\'s title, said once');
    expect(t.takeException(), isNull);
  });

  testWidgets('a picture on its way shows its small copy where it will stand, with the bar over its foot', (t) async {
    final f = file(83, 'lake.png');
    final small = SpaceFile(id: f.id, name: f.name, size: f.size, mime: f.mime, sha: '', key: f.key, prefix: f.prefix, by: f.by, byName: f.byName, at: f.at, thumb: base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII='));
    final downloads = _Coming(Transfer.shown(space: team, name: f.name, size: 100, done: 40, up: false));
    addTearDown(downloads.dispose);
    await pumpScreen(t, await loadSheet(t), FilePreviewScreen(channel: team, file: small, store: downloads, chat: true), state);
    final page = find.byKey(const ValueKey('picture-coming'));
    expect(page, findsOneWidget);
    expect(find.byType(FileFace), findsNothing);
    final picture = t.getRect(find.descendant(of: page, matching: find.byType(FileTilePicture)));
    expect(picture, t.getRect(page));
    final bar = find.descendant(of: page, matching: find.byType(GlacierProgressBar));
    expect(t.widget<GlacierProgressBar>(bar).value, 40);
    expect(t.getRect(bar).bottom, inInclusiveRange(picture.bottom - 40, picture.bottom));
    // Any other file, or a picture with no small copy, has its mark in the middle.
    await pumpScreen(t, await loadSheet(t), FilePreviewScreen(key: const ValueKey('plain'), channel: team, file: f, store: downloads, chat: true), state);
    expect(page, findsNothing);
    expect(find.byType(FileFace), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('an evicted text cache gives a readable error and recovers on store replacement', (t) async {
    final lost = _LostCache('${root.path}/evicted.txt');
    addTearDown(lost.dispose);
    final sheet = await loadSheet(t);
    Widget page(FilesStore s) => FilePreviewScreen(channel: team, file: notes, store: s, chat: true);
    await pumpScreen(t, sheet, page(lost), state);
    await pumpUntil(t, find.textContaining("Couldn't open the file"));
    File(store.cachedPath(notes))
      ..createSync(recursive: true)
      ..writeAsStringSync('Restored notes');
    await pumpScreen(t, sheet, page(store), state);
    await pumpUntil(t, find.textContaining('Restored notes'));
    expect(find.textContaining("Couldn't open the file"), findsNothing);
  });

  testWidgets('an unavailable audio backend falls back to opening the file externally', (t) async {
    final original = VideoEngine.make;
    addTearDown(() => VideoEngine.make = original);
    VideoEngine.make = () => throw StateError('Audio unavailable');
    await preview(t, file(89, 'audio.mp3'), 'audio');
    expect(find.text('Open it to play it.'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
    expect(t.takeException(), isNull);
  });

  testWidgets('a missing call recording offers a download before opening the mixer', (t) async {
    final before = RecordingPlayback.opensHereForTest;
    addTearDown(() => RecordingPlayback.opensHereForTest = before);
    RecordingPlayback.opensHereForTest = true;
    final f = file(88, 'recab12.mp4');
    store.put(team, [f]);
    await pumpScreen(t, await loadSheet(t), const SizedBox(key: ValueKey('opener')), state);
    final previous = FilesStore.instance;
    FilesStore.instance = store;
    addTearDown(() => FilesStore.instance = previous);
    openSpaceFile(t.element(find.byKey(const ValueKey('opener'))), team, f);
    await settle(t);
    expect(t.widget<FilePreviewScreen>(find.byType(FilePreviewScreen)).mixer, isTrue);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.byKey(const ValueKey('recording-playback')), findsNothing);
  });

  testWidgets('a large cached file previews only its first 256 KiB', (t) async {
    await preview(t, notes, 'Preview contents${' ' * (256 * 1024)}private tail');
    final words = t.widget<Text>(find.textContaining('Preview contents'));
    expect(words.data!.length, 256 * 1024);
    expect(find.textContaining('private tail'), findsNothing);
    expect(find.textContaining('Only the start is shown'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a file with a program extension shows a warning and no Open action', (t) async {
    await preview(t, file(47, 'sample.exe'), 'plain text fixture');
    expect(find.textContaining('This is a .exe file'), findsOneWidget);
    expect(find.text('Open'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Files follows room membership across chat, settings and removal', (t) async {
    final voice = Voice.instance;
    final previous = voice.route;
    final route = FakeRoute(FakeHub(), me.id);
    // Somebody else's, who can put this person out of it.
    final theirs = VoiceChannel(seed: team.seed, name: team.name, kind: team.kind, owner: NetCrypto.hex(NetKeys.generate().public));
    final local = MemoryHangoutStore()..keepRoster(team.chatRoom, Roster.first(theirs.owner, kind: SpaceKind.files));
    final room = HangoutRoom(channel: theirs, route: route, name: 'Me', signer: me, store: local);
    voice.testRoute = route;
    voice.putHangout(room);
    addTearDown(() {
      voice.clearHangouts();
      voice.testRoute = previous;
    });
    expect(fileWho(notes), 'You');
    await show(t);
    await press(t, 'files-chat');
    expect(t.widget<HangoutChat>(find.byType(HangoutChat)).room, same(room));
    await press(t, 'files-chat');
    final settings = find.byWidgetPredicate((w) => w is IconTap && w.label == 'Space settings');
    await t.tap(settings);
    await settle(t);
    expect(find.byType(RolesScreen), findsOneWidget);
    Navigator.of(t.element(find.byType(RolesScreen))).pop();
    await settle(t);
    await room.putsOut();
    store.put(team, [notes]);
    await settle(t);
    expect(find.text(room.putOut!), findsOneWidget);
    expect(find.byKey(const ValueKey('files-upload')), findsNothing);
    expect(find.text(notes.name), findsNothing);
    await t.pumpWidget(const SizedBox());
    await settle(t);
    expect(room.opened, isFalse);
    expect(t.takeException(), isNull);
  });

  testWidgets('a file without a display name has a fallback author and can show its chat while waiting for a room', (
    t,
  ) async {
    final unnamed = file(52, 'memo.txt', byName: '');
    expect(fileWho(unnamed), 'Someone');
    store.put(team, [unnamed]);
    await show(t);
    await press(t, 'files-chat');
    expect(find.byType(HangoutChat), findsNothing);
    expect(find.text('memo.txt'), findsNothing);
    await press(t, 'files-chat');
    expect(find.text('memo.txt'), findsWidgets);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('switching Files spaces resets the open folder and search', (t) async {
    await show(t);
    await press(t, 'folder-Work');
    expect(find.text('proposal.pdf'), findsWidgets);
    await press(t, 'files-search-open');
    await t.enterText(find.byType(EditableText).first, 'proposal');
    await settle(t);
    current.value = other;
    await settle(t);
    expect(find.text('agenda.txt'), findsWidgets);
    expect(find.text('proposal.pdf'), findsNothing);
    expect(find.byType(EditableText), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Save in the file inspector passes the selected cached file to the native exporter', (t) async {
    NativeClient.overrideForTest = NativeClient.android;
    addTearDown(() => NativeClient.overrideForTest = null);
    final saved = <Map>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method != 'saveFile') return null;
      saved.add(call.arguments as Map);
      return true;
    });
    final path = store.cachedPath(notes);
    File(path)..createSync(recursive: true)..writeAsBytesSync(List.filled(notes.size, 65));
    await pumpScreen(t, await loadSheet(t), FilesSpaceScreen(channel: team, store: store), state,
      size: const Size(1230, 820), platform: 'desktop');
    final inspector = find.byKey(const ValueKey('files-inspector'));
    expect(find.descendant(of: inspector, matching: find.text(notes.name)), findsWidgets);
    final save = find.descendant(of: inspector, matching: find.text('Save'));
    expect(save, findsOneWidget);
    await t.ensureVisible(save);
    await t.tap(save);
    await settle(t);
    expect(saved.single['name'], notes.name);
    expect(saved.single['path'], path);
    expect(File(path).existsSync(), isTrue);
    await t.pump(const Duration(seconds: 6));
  });

  if (Platform.isMacOS) {
    testWidgets('a native drop cannot add files after permission was lost', (t) async {
      await t.runAsync(store.clear);
      final roles = _Roles();
      store = FilesStore.forTest(base: null, signer: me, data: root, rules: (_) => roles);
      store.put(team, [notes]);
      final original = File('${root.path}/source.txt')..writeAsStringSync('original');
      await show(t);
      roles.canAdd = false;
      final event = const StandardMethodCodec().encodeMethodCall(MethodCall('dropped', {'paths': [original.path]}));
      await t.binding.defaultBinaryMessenger.handlePlatformMessage('ghost_desktop/drop', event, (_) {});
      await settle(t);
      expect(find.text("Your role here can't add files."), findsOneWidget);
      expect(store.transfers, isEmpty);
      expect(original.readAsStringSync(), 'original');
      await t.pump(const Duration(seconds: 6));
    });
  }

  if (Platform.isMacOS) {
    for (final target in ['same folder', 'different folder', 'another space', 'closed pane', 'deleted folder']) {
      testWidgets('a pending desktop file selection can only upload into the intended folder ($target)', (t) async {
        final fixture = File('${root.path}/selected.txt')..writeAsStringSync('selected fixture');
        final picked = Completer<List<String>>();
        var requests = 0;
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_desktop/system'), (
          call,
        ) async {
          if (call.method != 'pickFiles') return null;
          requests++;
          return picked.future;
        });
        await show(t);
        await press(t, 'folder-Work');
        await press(t, 'files-upload');
        expect(requests, 1);
        switch (target) {
          case 'another space':
            current.value = other;
          case 'different folder':
            await press(t, 'folder-all');
          case 'closed pane':
            await t.pumpWidget(const SizedBox());
          case 'deleted folder':
            store.put(team, [notes]);
        }
        await settle(t);
        picked.complete([fixture.path]);
        await settle(t);
        if (target == 'same folder') {
          final transfer = store.transfers.single;
          expect(transfer.space.seed, team.seed);
          expect(transfer.folder, 'Work');
          expect(transfer.name, 'selected.txt');
          await finishFileTurns(t, store.cancel(transfer));
          await t.pump(const Duration(seconds: 6));
        } else {
          expect(store.transfers, isEmpty);
        }
        expect(fixture.existsSync(), isTrue);
        await t.pumpWidget(const SizedBox());
        if (target == 'same folder') await closeUploads(t);
      });
    }
  }

  for (final outcome in ['accepted', 'denied', 'lost permission', 'folder changed', 'cancelled', 'failure']) {
    testWidgets('the browser picker handles $outcome without uploading to another destination', (t) async {
      await t.runAsync(store.clear);
      final roles = _Roles();
      store = FilesStore.forTest(base: null, signer: me, data: root, browser: true, rules: (_) => roles);
      store.put(team, [notes, proposal], folders: {'Work'});
      final pending = Completer<List<FileSource>>();
      var picks = 0;
      await pumpScreen(
        t,
        await loadSheet(t),
        FilesSpaceScreen(
          channel: team,
          store: store,
          pickSources: () {
            picks++;
            return pending.future;
          },
        ),
        state,
        size: const Size(410, 850),
      );
      await press(t, 'folder-Work');
      if (outcome == 'denied') roles.canAdd = false;
      final button = find.byKey(const ValueKey('files-upload')).first;
      await t.tap(button);
      if (outcome == 'accepted') await t.tap(button);
      await settle(t);
      if (outcome == 'denied') {
        expect(picks, 0);
        expect(find.textContaining("can't add files"), findsOneWidget);
        expect(store.transfers, isEmpty);
        await t.pumpWidget(const SizedBox());
        return;
      }
      expect(picks, 1);
      if (outcome == 'lost permission') roles.canAdd = false;
      if (outcome == 'folder changed') await press(t, 'folder-all');
      if (outcome == 'failure') {
        pending.completeError(StateError('No file chooser'));
      } else {
        pending.complete([
          if (outcome != 'cancelled') BytesSource('selected.txt', Uint8List.fromList([1, 2, 3])),
        ]);
      }
      await settle(t);
      switch (outcome) {
        case 'accepted':
          final transfer = store.transfers.single;
          expect(transfer.folder, 'Work');
          expect(transfer.name, 'selected.txt');
          expect(transfer.space.seed, team.seed);
          await finishFileTurns(t, store.cancel(transfer));
        case 'lost permission':
          expect(find.textContaining('You can no longer add files'), findsOneWidget);
        case 'folder changed':
          expect(find.textContaining('Upload cancelled'), findsOneWidget);
        case 'failure':
          expect(find.textContaining('No file chooser'), findsOneWidget);
      }
      if (outcome != 'accepted') expect(store.transfers, isEmpty);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
      if (outcome == 'accepted') await closeUploads(t);
    });
  }

  testWidgets('a file opens its own preview and a failed fetch offers recovery', (t) async {
    await show(t);
    await press(t, 'file-${notes.id}');
    expect(find.byType(FilePreviewScreen), findsOneWidget);
    expect(find.text('notes.txt'), findsWidgets);
    expect(find.text('Try again'), findsOneWidget);
    await choose(t, 'Try again');
    expect(find.text('Try again'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('an empty folder asks before deletion and a failed delete leaves it listed', (t) async {
    await show(t);
    await t.longPress(find.byKey(const ValueKey('folder-Empty')));
    await settle(t);
    await choose(t, 'Delete');
    expect(find.text('Delete the folder Empty? It holds nothing.'), findsOneWidget);
    await choose(t, 'Delete folder');
    expect(store.of(team).folders, contains('Empty'));
    expect(find.textContaining("Couldn't delete Empty"), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('download progress stays in sync in the grid and the list, then changes to cached', (t) async {
    final transfer = Transfer.shown(space: team, name: notes.name, size: 100, done: 25, up: false);
    final downloads = _Downloads(transfer);
    final base = await loadSheet(t);
    final bevel = TokenSheet.parse(':root { --app-chrome-style: bevel; }');
    final sheet = TokenSheet.kept([...base.rules, ...bevel.rules]);
    final progress = ValueNotifier(25);
    addTearDown(progress.dispose);
    await pumpScreen(
      t,
      sheet,
      ValueListenableBuilder(
        valueListenable: progress,
        builder: (_, n, _) {
          transfer.done = n;
          if (n == 100) downloads.current = null;
          return Column(
            children: [
              FileRow(file: notes, store: downloads, onPressed: () {}, onMenu: () {}),
              SizedBox(
                width: 180,
                height: 180,
                child: FileTile(file: notes, store: downloads, onPressed: () {}, onMenu: () {}),
              ),
            ],
          );
        },
      ),
      state,
    );
    final bars = find.byType(GlacierProgressBar);
    expect(t.widgetList<GlacierProgressBar>(bars).map((b) => b.value), [25, 25]);
    progress.value = 60;
    await settle(t);
    expect(t.widgetList<GlacierProgressBar>(bars).map((b) => b.value), [60, 60]);
    progress.value = 100;
    await settle(t);
    expect(bars, findsNothing);
    expect(find.bySemanticsLabel(RegExp('on this device', caseSensitive: false)), findsWidgets);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('deleting a nested folder offers to move files to the immediate parent', (t) async {
    final nested = file(44, 'minutes.txt', folder: 'Work/Review');
    store.put(team, [nested], folders: {'Work', 'Work/Review'});
    await show(t);
    await press(t, 'folder-Work');
    await press(t, 'folder-Work/Review');
    await t.longPress(find.byKey(const ValueKey('crumb-Work/Review')));
    await settle(t);
    await choose(t, 'Delete');
    expect(find.text('It all moves up to Work'), findsOneWidget);
    expect(store.of(team).files[nested.id]?.folder, 'Work/Review');
  });

  testWidgets('the upload button explains unavailable device pickers', (t) async {
    NativeClient.overrideForTest = NativeClient.iphone;
    addTearDown(() => NativeClient.overrideForTest = null);
    await show(t);
    await press(t, 'files-upload');
    expect(find.text("Files can't be chosen on this device yet."), findsOneWidget);
    expect(store.transfers, isEmpty);
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('closing a pane during an Android import removes its temporary copy', (t) async {
    NativeClient.overrideForTest = NativeClient.android;
    addTearDown(() => NativeClient.overrideForTest = null);
    final copy = File('${root.path}/picked.txt')..writeAsStringSync('copy');
    final kept = Completer<Map<String, Object>>();
    var copies = 0;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'pickFiles') return ['content://provider/item'];
      if (call.method == 'keepFile') {
        copies++;
        return kept.future;
      }
      return null;
    });
    await show(t);
    await press(t, 'files-upload');
    expect(copies, 1);
    await t.pumpWidget(const SizedBox());
    kept.complete({'path': copy.path, 'name': 'picked.txt', 'size': 4});
    await settle(t);
    await t.runAsync(() async {
      for (var i = 0; i < 100 && copy.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    expect(copy.existsSync(), isFalse);
    expect(store.transfers, isEmpty);
  });

  testWidgets('a populated folder warns before moving its files up or removing its contents', (t) async {
    await show(t);
    await press(t, 'folder-Work');
    await t.longPress(find.byKey(const ValueKey('crumb-Work')));
    await settle(t);
    await choose(t, 'Delete');
    expect(find.textContaining('It all moves up to the top of the space'), findsOneWidget);
    await choose(t, 'Delete it and everything in it');
    expect(find.textContaining('Delete Work and 1 file in it?'), findsOneWidget);
    expect(store.of(team).files[proposal.id], isNotNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the deepest folder refuses another level and keeps its contents visible', (t) async {
    var path = '';
    final paths = <String>{};
    for (var i = 1; i <= SpaceFile.maxDepth; i++) {
      path = path.isEmpty ? 'D$i' : '$path/D$i';
      paths.add(path);
    }
    final deepest = file(6, 'bottom.txt', folder: path);
    store.put(team, [deepest], folders: paths);
    await show(t);
    final newFolder = t.widget<IconTap>(find.byKey(const ValueKey('folder-new'))).onPressed!;
    for (final folder in paths) {
      await press(t, 'folder-$folder');
    }
    expect(find.byKey(const ValueKey('folder-new')), findsNothing);
    // A command captured before entering the last folder must still enforce the limit.
    newFolder();
    await settle(t);
    expect(find.text('Folders go at most ${SpaceFile.maxDepth} deep.'), findsOneWidget);
    expect(store.of(team).folders, hasLength(SpaceFile.maxDepth));
    await t.pump(const Duration(seconds: 6));
    expect(find.byKey(ValueKey('file-${deepest.id}')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a failed file removal leaves its row and reports the error', (t) async {
    await show(t);
    final row = find.byKey(ValueKey('file-${notes.id}'));
    await t.longPress(row);
    await settle(t);
    await choose(t, 'Delete');
    expect(find.textContaining('Delete notes.txt?'), findsOneWidget);
    await choose(t, 'Delete');
    expect(row, findsOneWidget);
    expect(find.text("Couldn't delete it."), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the blank area menu controls sorting and layout', (t) async {
    await show(t);
    Future<void> menu() async {
      final list = find.byKey(const ValueKey('files-list'));
      await t.tapAt(
        t.getBottomRight(list) - const Offset(30, 60),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await settle(t);
    }

    await menu();
    await choose(t, 'Sort by');
    await choose(t, 'Name');
    expect(state.choice('files_sort', ''), 'name');
    await menu();
    await choose(t, 'View');
    await choose(t, 'Grid');
    expect(state.choice('files_view', ''), 'grid');
    expect(find.byType(FileTile), findsWidgets);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the grid loading state exposes no live files or upload controls', (t) async {
    await pumpScreen(t, await loadSheet(t), FilesBones(store: store, grid: true), state);
    expect(find.byKey(const ValueKey('skeleton-files')), findsOneWidget);
    expect(find.byType(FileTile), findsWidgets);
    expect(find.text(notes.name), findsNothing);
    expect(find.byKey(const ValueKey('files-upload')), findsNothing);
    expect(store.transfers, isEmpty);
    await t.pumpWidget(const SizedBox());
  });
}
