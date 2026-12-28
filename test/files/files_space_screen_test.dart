// The Files space screen. Apart from test/files/files_space_test.dart: a widget test's binding answers every HTTP request
// with a 400, and those tests talk to a real relay.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/looks.dart' show ghostAttrs;
import 'package:ghost_messaging/files/file_platform.dart';
import 'package:ghost_messaging/files/files_api.dart' show FilesApi;
import 'package:ghost_messaging/files/media_inside.dart' show NotPlayable;
import 'package:ghost_messaging/files/files_http.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/ui/circles/circle_screen.dart' show circleSpacePage;
import 'package:ghost_messaging/ui/common/common.dart' show GhostPage, HeaderEnd, IconTap;
import 'package:ghost_messaging/files/ui/file_preview.dart' show FilePreviewScreen, InspectorPicture;
import 'package:ghost_messaging/files/ui/file_actions.dart';
import 'package:ghost_messaging/files/ui/files_screen.dart';
import 'package:ghost_messaging/files/ui/held_picture.dart';
import 'package:ghost_messaging/files/ui/tile_picture.dart';
import 'package:ghost_messaging/ui/spaces/space_chat_files.dart' show autoFetchMost;
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart';

import 'package:ghost_messaging/ui/calls/video_engine.dart';

import '../support/fake_video.dart';
import '../support/list_harness.dart';
import 'file_turns.dart';

/// Echo the store's own file operations after the single file seeded by put().
/// This keeps the real list, permission checks and folder reconciliation in the widget tests.
class _FolderTransport implements FilesHttp {
  _FolderTransport(this.author);
  final String author;
  final entries = <Map<String, Object>>[];
  int get seq => entries.length + 1;

  @override
  Future<FilesAnswer> send(String method, Uri url, Map<String, String> headers, List<int>? body) async {
    final log = url.path.endsWith('/log');
    final after = int.tryParse(url.queryParameters['after'] ?? '') ?? 0;
    if (log && method == 'POST') {
      expect(after, seq);
      entries.add({'s': seq + 1, 'by': author, 'at': 100, 'o': base64Encode(body!), 'c': 1});
    }
    final info = FilesInfo(seq: seq, quota: 1 << 30).toJson();
    final result = log
        ? {'seq': seq, 'ops': entries.where((e) => (e['s'] as int) > after).toList(), 'info': info}
        : info;
    return (status: 200, body: Stream<List<int>>.value(utf8.encode(jsonEncode(result))));
  }

  @override
  void close({bool force = false}) {}
}

class _PictureStore extends Fake implements FilesStore {
  @override
  bool browser = false;

  final requests = <String, Completer<String>>{};

  @override
  String? cached(SpaceFile f) => null;
  @override
  String? cachedSeen(SpaceFile f) => cached(f);

  @override
  Future<String> fetch(VoiceChannel c, SpaceFile f) => (requests[f.id] = Completer<String>()).future;
}

/// A store that counts what the grid asks of it and answers when the test says.
class _TileStore extends _PictureStore {
  final here = <String, String>{};
  final asked = <String>[];

  @override
  String? cached(SpaceFile f) => here[f.id];

  @override
  Transfer? downloading(SpaceFile f) => null;

  @override
  Future<String> fetch(VoiceChannel c, SpaceFile f) {
    asked.add(f.id);
    return super.fetch(c, f);
  }
}

class _PreviewStream extends Fake implements FileStream {
  final start = Completer<String>();
  @override
  final ValueNotifier<String?> changes = ValueNotifier<String?>(null);
  @override
  String? get failure => changes.value;
  int closes = 0;
  @override
  Future<String> open() => start.future;
  @override
  void close() => closes++;
}

class _AudioStore extends _PictureStore {
  final audio = _PreviewStream();
  @override
  Transfer? downloading(SpaceFile f) => null;
  final _updates = ChangeNotifier();
  @override
  void addListener(VoidCallback listener) => _updates.addListener(listener);
  @override
  void removeListener(VoidCallback listener) => _updates.removeListener(listener);
  @override
  FileStream stream(VoiceChannel c, SpaceFile f) => audio;
}

void main() {
  testWidgets('relay replies finish on the widget clock, enforce the byte limit and cancel idle reads', (tester) async {
    Future<Uint8List> read(Stream<List<int>> body) => FilesApi.readBody((status: 200, body: body), 2);
    Uint8List? received;
    unawaited(read(Stream<List<int>>.value([1, 2])).then<void>((bytes) => received = bytes));
    await tester.pump();
    expect(received, [1, 2]);
    Object? overflow;
    unawaited(read(Stream<List<int>>.fromIterable([[1], [2, 3]])).then<void>(
      (_) => fail('An overlong response was accepted'),
      onError: (Object error) => overflow = error,
    ));
    await tester.pump();
    expect(overflow, isA<FilesError>());

    final silent = StreamController<List<int>>();
    Object? timeout;
    unawaited(read(silent.stream).then<void>(
      (_) => fail('An idle response was accepted'),
      onError: (Object error) => timeout = error,
    ));
    await tester.pump();
    expect(silent.hasListener, isTrue);
    await tester.pump(filesIdle);
    expect(timeout, isA<TimeoutException>());
    expect(silent.hasListener, isFalse);
    unawaited(silent.close());
    await tester.pump();
  });

  group('the Files space screen', () {
    const space = VoiceChannel(seed: '9191919191919191919191919191919191919191919191919191919191919191', name: 'Drop box', kind: SpaceKind.files);
    late Directory dir;
    late FilesStore store;
    final me = KeysSigner(NetKeys.generate());
    SpaceFile file(int n, String name, int size, int at, {String? folder, String by = 'maya'}) =>
        SpaceFile(id: n.toRadixString(16).padLeft(32, '0'), name: name, size: size, mime: FileKind.mimeOf(name), sha: '', key: Uint8List(32), prefix: Uint8List(8), by: by, byName: 'Maya', at: at, folder: folder);

    setUp(() {
      dir = Directory.systemTemp.createTempSync('ghost-files-screen');
      store = FilesStore.forTest(base: null, signer: me, data: dir);
      store.put(space, [file(1, 'b.png', 300, 3), file(2, 'A.pdf', 900, 1, folder: 'Work'), file(3, 'notes.md', 20, 2)], folders: {'Work'}, info: const FilesInfo(used: 1220, quota: 1 << 30));
    });
    tearDown(() async {
      await store.clear();
      dir.deleteSync(recursive: true);
    });

    test('reopening a kept page reuses the projection only until the query or the log changes', () async {
      final here = store.of(space);
      page(String words) => here.page((
        folder: null, kind: null, words: words, view: 'columns', sort: 'name',
        calendar: const [], allowed: true, transfers: false,
      ));
      final first = await page('');
      expect(first!.order, hasLength(2));
      expect(await page(''), same(first));
      expect((await page('notes'))!.order, [first.order.last]);
      store.put(space, [file(8, 'New notes', 10, 10)]);
      expect((await page('notes'))!.order, [store.of(space).files.keys.single]);
    });

    List<String> rows() => [for (final e in find.byType(FileRow).evaluate()) (e.widget as FileRow).file.name];

    Future<void> choose(WidgetTester tester, String label) async {
      await tester.tap(find.text(label).last);
      await settle(tester);
    }

    Future<void> submit(WidgetTester tester, String name) async {
      await tester.enterText(find.byType(EditableText).last, name);
      await tester.tap(find.byKey(const ValueKey('file-words-save')));
      await settle(tester);
    }

    Future<void> withFolders(WidgetTester tester, SpaceFile owned) async {
      final transport = _FolderTransport(me.id);
      await finishFileTurns(tester, store.clear());
      store = FilesStore.forTest(
        base: Uri.parse('https://files.test/files'),
        signer: me,
        data: dir,
        http: () => transport,
        browser: true,
      );
      store.put(space, [owned]);
      await pumpScreen(
        tester,
        await loadSheet(tester),
        FilesSpaceScreen(channel: space, store: store),
        AppState(),
        size: const Size(1160, 810),
      );
      await settle(tester);
    }

    testWidgets('a nested folder moves to the top and deleting the folder can keep the files inside it', (t) async {
      final owned = file(8, 'agenda.txt', 42, 9, by: me.id, folder: 'Projects/Summer');
      await withFolders(t, owned);
      for (final path in ['Projects', 'Projects/Summer']) {
        await t.tap(find.byKey(ValueKey('folder-$path')));
        await settle(t);
      }
      expect(rows(), ['agenda.txt']);
      await t.tap(find.bySemanticsLabel('Folder options'));
      await settle(t);
      await choose(t, 'Move to folder');
      await choose(t, 'The top of the space');
      expect(store.of(space).error, isNull);
      expect(store.of(space).seq, 2);
      expect(store.of(space).files[owned.id]!.folder, 'Summer');
      expect(find.byKey(const ValueKey('crumb-Summer')), findsOneWidget);
      await t.tap(find.bySemanticsLabel('Folder options'));
      await settle(t);
      await choose(t, 'Delete');
      await choose(t, "Delete the folder, keep what's in it");
      expect(store.of(space).error, isNull);
      expect(store.of(space).seq, 3);
      expect(store.of(space).files[owned.id]!.folder, isNull);
      expect(rows(), ['agenda.txt']);
      expect(find.byKey(const ValueKey('crumb-Summer')), findsNothing);
    });

    testWidgets('a stale destination menu does not undo a newer move', (t) async {
      final owned = file(8, 'agenda.txt', 42, 9, by: me.id);
      await withFolders(t, owned);
      expect(await store.newFolder(space, 'Projects'), isTrue);
      expect(await store.newFolder(space, 'Archive'), isTrue);
      await settle(t);
      await t.longPress(find.text('agenda.txt').first);
      await settle(t);
      await choose(t, 'Move to folder');
      expect(await store.move(space, owned, 'Archive'), isTrue);
      await settle(t);
      await choose(t, 'Projects');
      expect(store.of(space).files[owned.id]!.folder, 'Archive');
      expect(find.textContaining("Couldn't move that file"), findsOneWidget);
    });

    testWidgets('sharing a file and viewing shared links while offline both explain the missing connection', (t) async {
      await pumpScreen(
        t,
        await loadSheet(t),
        FilesSpaceScreen(channel: space, store: store),
        AppState(),
        size: const Size(700, 1120),
      );
      await t.longPress(find.text('notes.md').first);
      await settle(t);
      await choose(t, 'Share as a link');
      expect(find.byKey(const ValueKey('deal-share')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('deal-make')));
      await settle(t);
      expect(find.textContaining('Not connected to the relay yet'), findsOneWidget);
      expect(find.byKey(const ValueKey('deal-url')), findsNothing);
      await t.binding.handlePopRoute();
      await t.pump(const Duration(seconds: 7));
      await settle(t);
      await t.tap(find.byKey(const ValueKey('files-deal-links')));
      await settle(t);
      expect(find.byKey(const ValueKey('deal-links')), findsOneWidget);
      expect(find.textContaining('Not connected to the relay yet'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    });

    testWidgets('an empty folder cannot issue a link with no files', (t) async {
      store.put(space, [], folders: {'Empty project'});
      await pumpScreen(t, await loadSheet(t), FilesSpaceScreen(channel: space, store: store), AppState());
      await t.longPress(find.byKey(const ValueKey('folder-Empty project')));
      await settle(t);
      await choose(t, 'Share as a link');
      expect(find.textContaining('There are no files here'), findsOneWidget);
      expect(find.byKey(const ValueKey('deal-share')), findsNothing);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    });

    testWidgets('new folders open, follow their renamed path and return to the parent on deletion', (tester) async {
      await withFolders(tester, file(8, 'agenda.txt', 42, 9, by: me.id));
      await tester.tap(find.byKey(const ValueKey('folder-new')));
      await settle(tester);
      await submit(tester, 'Projects');
      expect(store.of(space).folders, contains('Projects'));
      expect(find.byKey(const ValueKey('crumb-Projects')), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Folder options'));
      await settle(tester);
      await choose(tester, 'Rename');
      await submit(tester, 'Archive');
      expect(store.of(space).folders, ['Archive']);
      expect(find.byKey(const ValueKey('crumb-Archive')), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Folder options'));
      await settle(tester);
      await choose(tester, 'Delete');
      await choose(tester, 'Delete folder');
      expect(store.of(space).folders, isEmpty);
      expect(rows(), ['agenda.txt']);
    });

    testWidgets('moving to a new folder refuses a name collision without moving the file', (tester) async {
      final owned = file(8, 'agenda.txt', 42, 9, by: me.id);
      await withFolders(tester, owned);
      expect(await store.newFolder(space, 'Work'), isTrue);
      await settle(tester);
      await tester.longPress(find.text('agenda.txt').first);
      await settle(tester);
      await choose(tester, 'Move to folder');
      await choose(tester, 'New folder');
      await submit(tester, 'Work');
      expect(store.of(space).files[owned.id]!.folder, isNull);
      expect(find.text("Couldn't make that folder."), findsOneWidget);
    });

    testWidgets('a file can go into a newly made folder, back to the top and then into an existing folder', (
      tester,
    ) async {
      final owned = file(8, 'agenda.txt', 42, 9, by: me.id);
      await withFolders(tester, owned);
      Future<void> move(String destination) async {
        await tester.longPress(find.text('agenda.txt').first);
        await settle(tester);
        await choose(tester, 'Move to folder');
        await choose(tester, destination);
      }

      await move('New folder');
      await submit(tester, 'Work');
      expect(store.of(space).files[owned.id]!.folder, 'Work');
      await tester.tap(find.byKey(const ValueKey('folder-Work')));
      await settle(tester);
      await move('The top of the space');
      expect(store.of(space).files[owned.id]!.folder, isNull);
      await tester.binding.handlePopRoute();
      await settle(tester);
      await move('Work');
      expect(store.of(space).files[owned.id]!.folder, 'Work');
      await tester.tap(find.byKey(const ValueKey('folder-Work')));
      await settle(tester);
      await tester.longPress(find.text('agenda.txt').first);
      await settle(tester);
      await choose(tester, 'Delete');
      expect(store.of(space).files, contains(owned.id));
      await choose(tester, 'Delete');
      expect(store.of(space).files, isEmpty);
    });

    for (final action in ['New folder in it', 'Rename', 'Move to folder', 'Delete']) {
      testWidgets('an offline $action leaves the original folder and its file intact', (tester) async {
        final owned = file(8, 'schedule.txt', 42, 9, folder: 'Work', by: me.id);
        store.put(space, [owned], folders: {'Work', 'Elsewhere'});
        await pumpScreen(tester, await loadSheet(tester), FilesSpaceScreen(channel: space, store: store), AppState());
        final work = find.byKey(const ValueKey('folder-Work'));
        await tester.longPress(work);
        await settle(tester);
        Future<void> choose(String text) async {
          await tester.tap(find.text(text).last);
          await settle(tester);
        }
        await choose(action);
        if (action == 'Delete') {
          await choose('Delete it and everything in it');
          expect(find.textContaining('Delete Work and 1 file in it?'), findsOneWidget);
          expect(store.of(space).files[owned.id], isNotNull);
          await choose('Delete everything');
          expect(find.text("Couldn't delete Work."), findsOneWidget);
        } else if (action == 'Move to folder') {
          expect(find.text('Move Work to'), findsOneWidget);
          await choose('Elsewhere');
        } else {
          final save = find.byKey(const ValueKey('file-words-save'));
          await tester.enterText(find.byType(EditableText).last, '  ');
          await tester.tap(save);
          await settle(tester);
          expect(save, findsOneWidget, reason: 'blank names keep the editor open');
          await tester.enterText(find.byType(EditableText).last, 'Schedule');
          await tester.tap(save);
          await settle(tester);
          expect(save, findsNothing);
          if (action == 'New folder in it') expect(find.text("Couldn't make that folder."), findsOneWidget);
        }
        expect(store.of(space).error?.offline, isTrue);
        expect(store.of(space).folders, unorderedEquals(['Work', 'Elsewhere']));
        expect(store.of(space).files[owned.id]!.folder, 'Work');
        await tester.tap(work);
        await settle(tester);
        expect(rows(), ['schedule.txt']);
        await tester.pumpWidget(const SizedBox());
      });
    }

    for (final result in ['success', 'removed', 'cancelled', 'save failure']) {
      testWidgets('file actions wait for the download and report $result correctly', (tester) async {
        final downloads = _PictureStore();
        final f = file(1, 'recording.wav', 4800, 3);
        final paths = <String>[];
        await pumpScreen(tester, await loadSheet(tester), const Text('Recording'), AppState());
        final pending = fileAction(tester.element(find.text('Recording')), space, f, downloads, (path) async {
          paths.add(path);
          if (result == 'save failure') throw const FileSystemException('Read-only folder');
          return 'Saved recording';
        }, doneWords: true);
        await settle(tester);
        expect(paths, isEmpty);
        expect(find.text('Getting recording.wav…'), findsOneWidget);
        final request = downloads.requests[f.id]!;
        if (result == 'cancelled' || result == 'removed') {
          request.completeError(result == 'removed' ? FilesError(404, 'No such recording') : FilesError(-1, 'Cancelled'));
        } else {
          request.complete('cache/recording.wav');
        }
        await pending;
        await settle(tester);
        expect(paths, result == 'success' || result == 'save failure' ? ['cache/recording.wav'] : isEmpty);
        expect(find.text('Saved recording'), result == 'success' ? findsOneWidget : findsNothing);
        expect(find.text('No such recording'), result == 'removed' ? findsOneWidget : findsNothing);
        expect(find.textContaining('Read-only folder'), result == 'save failure' ? findsOneWidget : findsNothing);
        expect(find.text('Cancelled'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('dragging over a Files space marks the destination until the pointer leaves', (tester) async {
      addTearDown(() => FilePlatform.over.value = false);
      await pumpScreen(tester, await loadSheet(tester), FilesSpaceScreen(channel: space, store: store), AppState(), size: const Size(1230, 810), platform: 'desktop');
      const label = 'Drop to add them here';
      expect(find.text(label), findsNothing);
      FilePlatform.over.value = true;
      // Hosts without drop events still render the same state on a listing update.
      if (!FilePlatform.canDrop) store.put(space, [file(5, 'during.md', 11, 5)]);
      await tester.pump();
      expect(find.text(label), findsOneWidget);
      FilePlatform.over.value = false;
      if (!FilePlatform.canDrop) store.put(space, [file(6, 'after.md', 11, 6)]);
      await tester.pump();
      expect(find.text(label), findsNothing);
    });

    for (final outcome in ['play', 'timeout', 'stream error', 'playlist', 'close']) {
      testWidgets('an uncached audio attachment releases the stream once after $outcome', (t) async {
        final files = _AudioStore();
        final engine = FakeVideoEngine(fails: outcome == 'playlist', why: NotPlayable.leads);
        final original = VideoEngine.make;
        VideoEngine.make = () => engine;
        addTearDown(() => VideoEngine.make = original);
        final preview = FilePreviewScreen(channel: space, file: file(4, 'notes.mp3', 800, 1), store: files, chat: true);
        expect(preview.usagePage, 'files/preview');
        await pumpScreen(t, await loadSheet(t), preview, AppState());
        expect(engine.opened, isNull);
        final stream = files.audio;
        switch (outcome) {
          case 'close':
            await t.pumpWidget(const SizedBox());
            stream.start.complete('sample');
            await t.pump();
            expect(engine.opened, isNull);
          case 'timeout':
            await t.pump(const Duration(minutes: 1));
            await t.pump();
            expect(find.textContaining("can't be played here"), findsOneWidget);
            stream.start.complete('too late');
            await t.pump();
            expect(engine.opened, isNull);
          case 'stream error':
            stream.changes.value = 'Connection interrupted';
            stream.start.completeError(StateError('offline'));
            await t.pump();
            expect(find.text('Connection interrupted'), findsOneWidget);
          case 'playlist':
            stream.start.complete('playlist');
            await t.pump();
            expect(find.textContaining('leads to other files'), findsOneWidget);
          case 'play':
            stream.start.complete('sample');
            await t.pump();
            expect(engine.opened, 'sample');
            final bar = find.byType(GlacierProgressBar);
            final rect = t.getRect(bar);
            await t.tapAt(rect.center);
            await t.pump();
            expect(engine.value.position.inSeconds, closeTo(80, 1));
            await t.dragFrom(rect.center, Offset(rect.width * .35, 0));
            await t.pump();
            expect(engine.value.position, greaterThan(const Duration(seconds: 80)));
        }
        await t.pumpWidget(const SizedBox());
        await t.pump();
        expect(stream.closes, 1);
        expect(files.requests, isEmpty);
        stream.changes.value = 'late status';
        await t.pump();
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('cached audio preview shows duration and plays and pauses through the engine', (tester) async {
      final clip = file(4, 'preview.mp3', 2048, 40);
      final engine = FakeVideoEngine();
      final original = VideoEngine.make;
      VideoEngine.make = () => engine;
      addTearDown(() => VideoEngine.make = original);
      final local = File(store.cachedPath(clip))..parent.createSync(recursive: true);
      local.writeAsBytesSync(Uint8List(clip.size));
      store.put(space, [clip]);
      await pumpScreen(tester, await loadSheet(tester), FilePreviewScreen(channel: space, file: clip, store: store), AppState());
      expect(find.text(clip.name), findsWidgets);
      expect(engine.opened, local.path);
      expect(find.text('2:40'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Play'));
      await tester.pump();
      expect(engine.value.playing, isTrue);
      await tester.tap(find.bySemanticsLabel('Pause'));
      await tester.pump();
      expect(engine.value.playing, isFalse);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a standalone Files pane keeps local view choices without an app preference store', (t) async {
      await pumpScreen(t, await loadSheet(t), FilesSpaceScreen(channel: space, store: store), AppState());
      final app = t.widget<WidgetsApp>(find.byType(WidgetsApp));
      await t.pumpWidget(app);
      await settle(t);
      expect(find.byType(FileRow), findsWidgets);
      await t.tap(find.bySemanticsLabel('Grid'));
      await settle(t);
      expect(find.byType(FileTile), findsWidgets);
      expect(find.byType(FileRow), findsNothing);
    });

    testWidgets('hovering reveals file actions without moving or resizing any row', (tester) async {
      await pumpScreen(tester, await loadSheet(tester), FilesSpaceScreen(channel: space, store: store), AppState(), size: const Size(1230, 810), platform: 'desktop');
      final first = find.byType(FileRow).first, second = find.byType(FileRow).last;
      final rows = [first, second, find.byType(FolderRow)];
      final bounds = rows.map(tester.getRect).toList();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      for (final target in rows) {
        await mouse.moveTo(tester.getCenter(target));
        await settle(tester);
        final action = find.descendant(of: target, matching: find.byType(IconTap));
        expect(action, findsOneWidget);
        final slot = tester.getRect(action);
        await mouse.moveTo(slot.center);
        await settle(tester);
        expect(tester.getRect(action), slot);
        expect(action.hitTestable(), findsOneWidget);
        final mark = find.descendant(of: action, matching: find.byType(GlacierFocusRing));
        final focus = Focus.of(tester.element(mark));
        focus.requestFocus();
        await settle(tester);
        await mouse.moveTo(Offset.zero);
        await settle(tester);
        expect(focus.hasFocus, isTrue);
        expect(action.hitTestable(), findsOneWidget, reason: 'focus keeps the menu button visible after hover ends');
        focus.unfocus();
        await settle(tester);
        expect(rows.map(tester.getRect).toList(), bounds);
      }
      await mouse.moveTo(Offset.zero);
      await settle(tester);
      expect(rows.map(tester.getRect).toList(), bounds);
    });

    testWidgets('changing the file in a browser preview discards the earlier download', (t) async {
      final files = _AudioStore()..browser = true;
      final old = file(14, 'earlier.png', 500, 1);
      final latest = file(15, 'current.png', 600, 2);
      final current = ValueNotifier(old);
      addTearDown(current.dispose);
      final held = <String>[];
      String hold(String path) {
        final sink = HeldFiles.sink()..add(File(path).readAsBytesSync());
        final url = sink.finish('image/png');
        held.add(url);
        return url;
      }

      addTearDown(() => held.forEach(HeldFiles.release));
      await pumpScreen(
        t,
        await loadSheet(t),
        ValueListenableBuilder(
          valueListenable: current,
          builder: (_, f, _) => FilePreviewScreen(channel: space, file: f, chat: true, store: files),
        ),
        AppState(),
      );
      expect(files.requests.keys, [old.id]);
      current.value = latest;
      await settle(t);
      files.requests[old.id]!.complete(hold('assets/art/profile-panorama.webp'));
      await settle(t);
      expect(find.text('Getting it…'), findsOneWidget);
      expect(files.requests.keys, [old.id, latest.id]);
      final path = hold('assets/art/ghost-mark.png');
      files.requests[latest.id]!.complete(path);
      await settle(t);
      expect(find.text('current.png'), findsWidgets);
      expect(find.text('earlier.png'), findsNothing);
      final image = t.widget<Image>(find.descendant(of: find.byType(InteractiveViewer), matching: find.byType(Image)));
      final provider = (image.image as ResizeImage).imageProvider;
      expect((provider as MemoryImage).bytes, await HeldFiles.bytes(path));
    });

    testWidgets('the inspector uses the original cached picture and fits it inside a short pane', (tester) async {
      final photo = store.of(space).files.values.firstWhere((f) => f.name == 'b.png');
      final original = File(store.cachedPath(photo))..parent.createSync(recursive: true);
      original.writeAsBytesSync(File('assets/art/ghost-mark.png').readAsBytesSync());
      await pumpScreen(tester, await loadSheet(tester), FilesSpaceScreen(channel: space, store: store), AppState(), size: const Size(710, 620));
      final image = find.byKey(ValueKey('original-${photo.id}'));
      final picture = tester.widget<Image>(image);
      expect(picture.fit, BoxFit.contain);
      expect(((picture.image as ResizeImage).imageProvider as FileImage).file.path, original.path);
      expect(tester.getRect(image).bottom, lessThanOrEqualTo(tester.getRect(find.byKey(const ValueKey('files-inspector'))).bottom));
      expect(store.transfers, isEmpty);
      await tester.tap(find.byKey(ValueKey('file-${file(3, '', 0, 0).id}')));
      await settle(tester);
      expect(image, findsNothing);
    });

    testWidgets('the selected image fetch ignores old responses and respects browser preview sizes', (tester) async {
      final sheet = await loadSheet(tester);
      final images = _PictureStore();
      final older = file(1, 'older.png', 1200, 1), latest = file(2, 'latest.png', 1000, 2);
      final state = AppState();
      Future<void> select(SpaceFile f) => pumpScreen(tester, sheet,
          InspectorPicture(key: ValueKey(f.id), channel: space, file: f, store: images), state);
      await select(older);
      await select(latest);
      expect(images.requests.keys, [older.id, latest.id]);
      images.requests[latest.id]!.complete('assets/art/ghost-mark.png');
      await settle(tester);
      images.requests[older.id]!.complete('assets/art/profile-panorama.webp');
      await settle(tester);
      expect(find.byKey(ValueKey('original-${latest.id}')), findsOneWidget);
      expect(find.byKey(ValueKey('original-${older.id}')), findsNothing);
      images.browser = true;
      await select(file(3, 'large.png', 9 << 20, 3));
      expect(images.requests.length, 2);
    });

    group('a grid\'s picture tile', () {
      const picture = 'assets/art/ghost-mark.png';
      final small = File(picture).readAsBytesSync();
      late _TileStore images;
      setUp(() => images = _TileStore());
      var made = 100;
      // An id of its own each time: what the relay no longer has is remembered for as long as the app runs.
      SpaceFile photo({String name = 'photo.png', int size = 300000, int width = 0, int height = 0}) => SpaceFile(
          id: (made++).toRadixString(16).padLeft(32, '0'), name: name, size: size, mime: FileKind.mimeOf(name), sha: '', key: Uint8List(32), prefix: Uint8List(8), by: 'maya', byName: 'Maya', at: 1, thumb: small, width: width, height: height);
      Widget tiles(List<SpaceFile> files) => Wrap(children: [
            for (final f in files) SizedBox(key: ValueKey('box-${f.id}'), width: 160, height: 140, child: FileTile(channel: space, file: f, store: images, onPressed: () {}, onMenu: () {})),
          ]);
      Finder original(SpaceFile f) => find.byKey(ValueKey('tile-original-${f.id}'));
      final preview = find.byWidgetPredicate((w) => w is Image && w.image is ResizeImage && (w.image as ResizeImage).imageProvider is MemoryImage);

      for (final inspector in [true, false]) {
        testWidgets(
          'a reused ${inspector ? "inspector" : "grid tile"} drops the old store’s pending image, even for the same ID',
          (t) async {
            final current = ValueNotifier(images);
            addTearDown(current.dispose);
            final f = photo();
            final second = _TileStore()..browser = true;
            final sink = HeldFiles.sink()..add(small);
            final path = sink.finish('image/png');
            addTearDown(() => HeldFiles.release(path));
            await pumpScreen(
              t,
              await loadSheet(t),
              Center(
                child: SizedBox(
                  width: 160,
                  height: 140,
                  child: ValueListenableBuilder(
                    valueListenable: current,
                    builder: (_, s, _) => inspector
                        ? InspectorPicture(store: s, file: f, channel: space)
                        : TilePicture(store: s, file: f, channel: space),
                  ),
                ),
              ),
              AppState(),
            );
            await t.pump(const Duration(milliseconds: 250));
            expect(images.asked, [f.id]);
            current.value = second;
            await t.pump();
            await t.pump(const Duration(milliseconds: 250));
            images.requests[f.id]!.complete(picture);
            await settle(t);
            final image = inspector ? find.byKey(ValueKey('original-${f.id}')) : original(f);
            expect(image, findsNothing);
            expect(second.asked, [f.id]);
            second.requests[f.id]!.complete(path);
            await settle(t);
            final provider = (t.widget<Image>(image).image as ResizeImage).imageProvider;
            expect(provider, HeldPicture(path));
            expect(await HeldFiles.bytes(path), small);
          },
        );
      }

      testWidgets('when a tile changes file the earlier response cannot overwrite the new original', (t) async {
        final f = photo(), g = photo();
        final current = ValueNotifier(f);
        addTearDown(current.dispose);
        await pumpScreen(
          t,
          await loadSheet(t),
          Center(
            child: SizedBox(
              width: 160,
              height: 140,
              child: ValueListenableBuilder(
                valueListenable: current,
                builder: (_, file, _) => TilePicture(store: images, file: file, channel: space),
              ),
            ),
          ),
          AppState(),
        );
        current.value = g;
        await settle(t);
        expect(images.asked, [f.id, g.id]);
        images.requests[g.id]!.complete(picture);
        await settle(t);
        images.requests[f.id]!.complete('assets/art/profile-panorama.webp');
        await settle(t);
        expect(original(f), findsNothing);
        final provider = (t.widget<Image>(original(g)).image as ResizeImage).imageProvider;
        expect((provider as FileImage).file.path, picture);
      });

      testWidgets('shows its small picture, then the original decoded at the tile\'s size in the same place, asked for once', (tester) async {
        final sheet = await loadSheet(tester);
        final state = AppState();
        final f = photo(width: 400, height: 100);
        Future<void> draw() => pumpScreen(tester, sheet, tiles([f]), state);
        await draw();
        expect(images.asked, [f.id]);
        expect(preview, findsOneWidget);
        expect(original(f), findsNothing);
        final before = tester.getRect(preview);
        await draw();
        expect(images.asked, [f.id], reason: 'a rebuild asks for nothing');
        images.requests[f.id]!.complete(picture);
        await settle(tester);
        final image = tester.widget<Image>(original(f));
        final sized = image.image as ResizeImage;
        expect((sized.imageProvider as FileImage).file.path, picture);
        expect(tester.getRect(original(f)), before);
        // Four times as wide as it is high: wide enough to cover the tile, and no larger than a step over it.
        final ratio = tester.view.devicePixelRatio;
        expect(sized.height, inInclusiveRange(before.height * ratio, before.height * ratio + 128));
        expect(sized.width, inInclusiveRange(before.height * ratio * 4, before.height * ratio * 4 + 128));
        // Until it is decoded the small one stands in, then it alone is there.
        expect(preview, findsOneWidget);
        for (var i = 0; i < 100 && preview.evaluate().isNotEmpty; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump();
        }
        expect(preview, findsNothing);
        expect(tester.widget<RawImage>(find.descendant(of: original(f), matching: find.byType(RawImage))).image, isNotNull);
        await draw();
        expect(images.asked, [f.id]);
        expect(tester.takeException(), isNull);
      });

      testWidgets('uses the copy on this device at once, whatever its size, and asks for nothing', (tester) async {
        final f = photo(size: autoFetchMost * 2);
        images.here[f.id] = picture;
        await pumpScreen(tester, await loadSheet(tester), tiles([f]), AppState());
        expect(original(f), findsOneWidget);
        expect(images.asked, isEmpty);
      });

      testWidgets('keeps its small picture where the original can\'t be had, and asks for a removed one once', (tester) async {
        final sheet = await loadSheet(tester);
        final state = AppState();
        final gone = photo(), offline = photo();
        await pumpScreen(tester, sheet, tiles([gone, offline]), state);
        images.requests[gone.id]!.completeError(FilesError(404, 'No such file.'));
        images.requests[offline.id]!.completeError(FilesError(0, 'Not connected.'));
        await settle(tester);
        expect(preview, findsNWidgets(2));
        expect(tester.takeException(), isNull);
        await pumpScreen(tester, sheet, tiles([gone, offline]), state);
        expect(images.asked, [gone.id, offline.id]);
        // Scrolled away and back: only the one that was out of reach.
        await pumpScreen(tester, sheet, const SizedBox(), state);
        await pumpScreen(tester, sheet, tiles([gone, offline]), state);
        expect(images.asked, [gone.id, offline.id, offline.id]);
        images.requests[offline.id]!.completeError(FilesError(0, 'Not connected.'));
        await settle(tester);
      });

      testWidgets('brings two down at a time, none for a tile gone before its turn, and no large or other file', (tester) async {
        final sheet = await loadSheet(tester);
        final state = AppState();
        final files = [for (var i = 0; i < 4; i++) photo()];
        final others = [photo(size: autoFetchMost + 1), photo(name: 'clip.mp4'), photo(name: 'mark.svg'), photo(name: 'paper.pdf')];
        await pumpScreen(tester, sheet, tiles([...others, ...files]), state);
        expect(images.asked, [files[0].id, files[1].id]);
        await pumpScreen(tester, sheet, tiles([...others, files[0], files[1], files[3]]), state);
        images.requests[files[0].id]!.complete(picture);
        await settle(tester);
        expect(images.asked, [files[0].id, files[1].id, files[3].id]);
        // One that comes after its tile has gone is let be.
        await pumpScreen(tester, sheet, const SizedBox(), state);
        images.requests[files[1].id]!.complete(picture);
        images.requests[files[3].id]!.complete(picture);
        await settle(tester);
        expect(tester.takeException(), isNull);
        expect(images.asked, hasLength(3));
      });

      testWidgets('in the space\'s own grid, on a phone and a computer', (tester) async {
        final sheet = await loadSheet(tester);
        final f = store.of(space).files.values.firstWhere((f) => f.name == 'b.png');
        File(store.cachedPath(f))
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync(small);
        for (final (size, platform) in [(const Size(390, 844), 'android'), (const Size(1230, 810), 'desktop')]) {
          await pumpScreen(tester, sheet, FilesSpaceScreen(key: ValueKey(platform), channel: space, store: store), AppState()..set('files_view', 'grid'), size: size, platform: platform);
          expect(find.byType(TilePicture), findsOneWidget, reason: platform);
          expect(original(f), findsOneWidget, reason: platform);
        }
        expect(store.transfers, isEmpty);
      });
    });

    testWidgets('large folders keep the list lazy and count all descendants', (tester) async {
      store.put(space, [
        for (var i = 0; i < 5000; i++) file(i + 1, 'photo$i.png', 20, i, folder: 'Photos/D${i % 100}'),
      ]);
      final snapshot = store.of(space);
      expect(snapshot.countsUnder('Photos'), (5000, 100));
      expect(snapshot.countsUnder('Photos/D1'), (50, 0));
      await pumpScreen(tester, await loadSheet(tester), FilesSpaceScreen(channel: space, store: store), AppState());
      await tester.tap(find.byKey(const ValueKey('folder-Photos')));
      await settle(tester);
      final list = tester.widget<ListView>(find.byKey(const ValueKey('files-list')));
      expect(list.childrenDelegate, isA<SliverChildBuilderDelegate>());
      expect(find.byType(FolderRow).evaluate().length, inInclusiveRange(1, 40));
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('lists, searches, opens a folder, sorts, turns to a grid, and stops an upload', (tester) async {
      final sheet = await loadSheet(tester);
      final state = AppState();
      await pumpScreen(tester, sheet, FilesSpaceScreen(channel: space, store: store), state);
      // The top: its folder first, then its own files, newest first.
      expect(find.byType(FolderRow), findsOneWidget);
      expect(rows(), ['b.png', 'notes.md'], reason: 'newest first, A.pdf in Work');
      expect(find.text('3 files'), findsWidgets);
      expect(find.byKey(const ValueKey('folder-all')), findsNothing, reason: 'nothing to go back to');
      expect(find.byKey(const ValueKey('files-quota')), findsOneWidget);
      // Search: on a phone a magnifier in the controls' row, the field once it is pressed. It looks in every folder.
      expect(find.byType(EditableText), findsNothing);
      await tester.tap(find.byKey(const ValueKey('files-search-open')));
      await settle(tester);
      await tester.enterText(find.byType(EditableText).first, 'pdf');
      await settle(tester);
      expect(rows(), ['A.pdf']);
      await tester.enterText(find.byType(EditableText).first, 'maya');
      await settle(tester);
      expect(rows(), ['b.png', 'notes.md', 'A.pdf']);
      // Sorted by name, kept as the person's choice.
      await tester.tap(find.byKey(const ValueKey('files-sort')));
      await settle(tester);
      await tester.tap(find.text('Name'));
      await settle(tester);
      expect(rows(), ['A.pdf', 'b.png', 'notes.md']);
      expect(state.choice('files_sort', ''), 'name');
      await tester.enterText(find.byType(EditableText).first, '');
      await settle(tester);
      // A folder's row opens it; the path's top chip goes back.
      await tester.tap(find.byKey(const ValueKey('folder-Work')));
      await settle(tester);
      expect(rows(), ['A.pdf']);
      expect(find.byKey(const ValueKey('crumb-Work')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('folder-all')));
      await settle(tester);
      expect(rows(), ['b.png', 'notes.md']);
      expect(find.byKey(const ValueKey('crumb-Work')), findsNothing);
      // All files puts folders in the tab strip and includes previews from those folders.
      await tester.tap(find.bySemanticsLabel('Grid'));
      await settle(tester);
      expect(find.byKey(const ValueKey('folder-tile-Work')), findsOneWidget);
      expect(find.byType(FileTile), findsNWidgets(3), reason: 'All files includes the nested PDF');
      expect(state.choice('files_view', ''), 'grid');
      // A file going up shows with its progress, and its X stops it.
      final t = Transfer.shown(space: space, name: 'clip.mov', size: 1000, done: 400);
      store.putTransfer(t);
      await settle(tester);
      expect(find.text('400 B of 1 KB'), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('cancel-${t.id}')));
      await settle(tester);
      expect(store.transfers, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('nested folders: rows before files, a path of chips to go back up, back goes up, and a folder\'s menu', (tester) async {
      const nested = VoiceChannel(seed: '9494949494949494949494949494949494949494949494949494949494949494', name: 'Shelves', kind: SpaceKind.files);
      store.put(nested, [file(1, 'plan.pdf', 300, 3, folder: 'Work', by: me.id), file(2, 'q1.xlsx', 900, 1, folder: 'Work/2027/Q1', by: me.id)], folders: {'Empty', 'Work/2027/Q2'});
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, FilesSpaceScreen(channel: nested, store: store), AppState());
      List<String> folders() => [for (final e in find.byType(FolderRow).evaluate()) (e.widget as FolderRow).name];
      expect(folders(), ['Empty', 'Work']);
      expect(rows(), isEmpty);
      expect(find.text('2 files · 3 folders'), findsOneWidget, reason: 'what Work holds, at any depth');
      expect(find.text('Empty'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('folder-Work')));
      await settle(tester);
      expect(folders(), ['Empty', 'Work', '2027'], reason: 'siblings on the left, children on the right');
      expect(rows(), ['plan.pdf']);
      await tester.tap(find.byKey(const ValueKey('folder-Work/2027')));
      await settle(tester);
      expect(folders(), ['2027', 'Q1', 'Q2']);
      expect(find.byKey(const ValueKey('crumb-Work')), findsOneWidget);
      expect(find.byKey(const ValueKey('crumb-Work/2027')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('folder-Work/2027/Q2')));
      await settle(tester);
      expect(find.text('This folder is empty. Add files or folders while it is open and they go in it.'), findsOneWidget);
      // The path's chip for Work goes straight there.
      await tester.tap(find.byKey(const ValueKey('crumb-Work')));
      await settle(tester);
      expect(rows(), ['plan.pdf']);
      // Back goes up a folder before it leaves the space.
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(folders(), ['Empty', 'Work']);
      expect(find.byType(FilesSpaceScreen), findsOneWidget);
      // A folder's menu: open, a folder in it, rename, move and delete.
      await tester.longPress(find.byKey(const ValueKey('folder-Work')));
      await settle(tester);
      for (final w in ['Open', 'New folder in it', 'Rename', 'Move to folder', 'Delete']) {
        expect(find.text(w), findsOneWidget, reason: w);
      }
      await tester.tap(find.text('Delete'));
      await settle(tester);
      expect(find.text('Delete the folder, keep what\'s in it'), findsOneWidget);
      expect(find.text('Delete it and everything in it'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an empty space says how to add files, with one Upload and nothing to sort or search', (tester) async {
      const empty = VoiceChannel(seed: '9292929292929292929292929292929292929292929292929292929292929292', name: 'Hand-ins', kind: SpaceKind.files);
      store.put(empty, const []);
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, FilesSpaceScreen(channel: empty, store: store), AppState());
      expect(find.text('No files yet'), findsWidgets);
      expect(find.byKey(const ValueKey('files-upload')), findsOneWidget);
      expect(find.byKey(const ValueKey('files-sort')), findsNothing);
      expect(find.byKey(const ValueKey('folder-all')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an upload under way when the space opens is simply there, and one that starts after opens its row', (tester) async {
      final before = Transfer.shown(space: space, name: 'before.mov', size: 1000, done: 400);
      final after = Transfer.shown(space: space, name: 'after.mov', size: 1000, done: 400);
      store.putTransfer(before);
      addTearDown(() => store.transfers.removeWhere((x) => x.id == before.id || x.id == after.id));
      final state = AppState();
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const SizedBox(), state);
      double tall(Transfer x) => tester.getSize(find.byKey(ValueKey('transfer-${x.id}'))).height;
      await tester.pumpWidget(AppScope(
        state: state,
        child: WidgetsApp(
          color: const Color(0xFF4F5BD5),
          pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => b(c)),
          builder: (context, child) => GlacierTheme(sheet: sheet, attrs: ghostAttrs(state, 'mobile'), child: GlacierToastProvider(child: child!)),
          home: FilesSpaceScreen(channel: space, store: store),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 16));
      final first = tall(before);
      await settle(tester);
      expect(tall(before), first, reason: 'opening the page moves nothing that was already going');
      store.putTransfer(after);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      expect(tall(after), lessThan(first));
      expect(tall(before), first);
      await settle(tester);
      expect(tall(after), first);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Dial-Up shows upload progress and a retryable failure has a desktop cancel menu', (tester) async {
      final failed = Transfer.shown(space: space, name: 'interrupted.txt', size: 1100, state: TransferState.failed);
      store.putTransfer(failed);
      store.putTransfer(Transfer.shown(space: space, name: 'ready.txt', size: 1200, state: TransferState.done));
      final partial = FilesPart(
        id: '4' * 32,
        by: me.id,
        size: 2048,
        have: 1024,
        at: DateTime.now().subtract(const Duration(days: 2)),
      );
      store.put(space, [file(7, 'sample.txt', 10, 1)], info: FilesInfo(used: 2048, quota: 16384, parts: [partial]));
      final sheet = await loadSheet(tester);
      final bevel = TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]);
      await pumpScreen(
        tester,
        bevel,
        FilesSpaceScreen(channel: space, store: store),
        AppState()
          ..set('look', 'dialup')
          ..set('files_view', 'grid'),
        size: const Size(1240, 980),
        platform: 'desktop',
      );
      await settle(tester);
      expect(find.text('Added'), findsOneWidget);
      expect(find.textContaining('2 days ago'), findsOneWidget);
      expect(find.byType(FileTile), findsOneWidget);
      await tester.tap(find.text('interrupted.txt'), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
      await settle(tester);
      expect(find.text('Retry'), findsOneWidget);
      await choose(tester, 'Cancel upload');
      expect(store.transfers, isNot(contains(failed)));
      expect(find.text('interrupted.txt'), findsNothing);
      expect(find.text('ready.txt'), findsOneWidget);
    });

    testWidgets('the last allowed folder depth hides the new folder command until navigating back', (tester) async {
      final segments = List.generate(SpaceFile.maxDepth, (i) => 'Dir$i');
      store.put(space, const [], folders: {segments.join('/')});
      await pumpScreen(tester, await loadSheet(tester), FilesSpaceScreen(channel: space, store: store), AppState());
      for (var depth = 1; depth <= segments.length; depth++) {
        await tester.tap(find.byKey(ValueKey('folder-${segments.take(depth).join('/')}')));
        await settle(tester);
      }
      expect(find.byKey(const ValueKey('folder-new')), findsNothing);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.byKey(const ValueKey('folder-new')), findsOneWidget);
    });

    testWidgets('a folder rename and move cannot silently merge an existing destination', (tester) async {
      final owned = file(8, 'agenda.txt', 42, 9, folder: 'Work', by: me.id);
      store.put(space, [owned], folders: {'Home/Work', 'Work'});
      await pumpScreen(tester, await loadSheet(tester), FilesSpaceScreen(channel: space, store: store), AppState());
      final folder = find.byKey(const ValueKey('folder-Work'));
      await tester.longPress(folder);
      await settle(tester);
      await choose(tester, 'Rename');
      await submit(tester, 'Home');
      expect(find.textContaining('already a folder called Home'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      await settle(tester);
      await tester.longPress(folder);
      await settle(tester);
      await choose(tester, 'Move to folder');
      await choose(tester, 'Home');
      expect(find.textContaining('already a folder called Work'), findsOneWidget);
      expect(store.of(space).files[owned.id]?.folder, 'Work');
      expect(store.of(space).error, isNull);
    });

    testWidgets('a file over the limit offers no Try again; one that may go again does', (tester) async {
      final sheet = await loadSheet(tester);
      store.putTransfer(Transfer.shown(space: space, name: 'huge.zip', size: 9000, state: TransferState.failed, error: 'Too big: files can be up to 2.1 GB each.', retryable: false));
      store.putTransfer(Transfer.shown(space: space, name: 'cut.mov', size: 9000, state: TransferState.failed, error: 'The connection dropped.'));
      await pumpScreen(tester, sheet, FilesSpaceScreen(channel: space, store: store), AppState());
      expect(find.text('Too big: files can be up to 2.1 GB each.'), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is IconTap && w.label == 'Try again'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('unfinished uploads show how far they got, and only one this device may let go has Remove', (tester) async {
      final sheet = await loadSheet(tester);
      final at = DateTime.now().subtract(const Duration(hours: 3));
      store.put(space, [file(1, 'b.png', 300, 3)], info: FilesInfo(used: 26000000300, quota: 50000000000, parts: [
        FilesPart(id: 'a' * 32, by: me.id, size: 26000000000, have: 12300000000, at: at),
        FilesPart(id: 'b' * 32, by: 'someone-else', size: 4000000000, have: 1000000000, at: at),
      ]));
      await pumpScreen(tester, sheet, FilesSpaceScreen(channel: space, store: store), AppState());
      expect(find.text('Unfinished upload'), findsNWidgets(2));
      expect(find.textContaining('of 26'), findsOneWidget);
      expect(find.textContaining('stopped 3 hours ago · yours'), findsOneWidget);
      expect(find.byKey(ValueKey('remove-part-${'a' * 32}')), findsOneWidget);
      expect(find.byKey(ValueKey('remove-part-${'b' * 32}')), findsNothing, reason: 'not theirs to remove: not the owner, not who started it');
      await tester.tap(find.byKey(ValueKey('remove-part-${'a' * 32}')));
      await settle(tester);
      expect(find.text('Remove it'), findsOneWidget);
      expect(find.textContaining('It can\'t go on from here'), findsOneWidget);
      await choose(tester, 'Remove it');
      expect(find.text("It couldn't be removed just now. Try again in a moment."), findsOneWidget);
      expect(store.unfinished(space), hasLength(2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a folder-only activity feed opens the right nested folder from the rail', (t) async {
      store.put(space, [], folders: {'Work', 'Work/Research', 'Work/Research/Notes', 'Work/Travel'});
      await pumpScreen(
        t,
        await loadSheet(t),
        FilesSpaceScreen(channel: space, store: store),
        AppState()..set('files_view', 'activity'),
        size: const Size(1240, 810),
      );
      expect(find.text('No uploads yet'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('folder-Work')));
      await settle(t);
      await t.tap(find.byKey(const ValueKey('folder-tile-Work/Research')));
      await settle(t);
      expect(find.byKey(const ValueKey('crumb-Work/Research')), findsOneWidget);
      expect(find.byKey(const ValueKey('folder-Work/Travel')), findsOneWidget);
      await t.longPress(find.byKey(const ValueKey('folder-tile-Work/Research/Notes')));
      await settle(t);
      expect(find.text('New folder in it'), findsOneWidget);
    });

    testWidgets('a matching nested folder in a column search exposes its menu', (t) async {
      store.put(space, [], folders: {'Work', 'Work/Research'});
      await pumpScreen(
        t,
        await loadSheet(t),
        FilesSpaceScreen(channel: space, store: store),
        AppState(),
        size: const Size(1240, 810),
      );
      await t.enterText(find.byType(EditableText), 'Research');
      await settle(t);
      expect(find.text('Research'), findsWidgets);
      await t.longPress(find.byKey(const ValueKey('folder-Work/Research')));
      await settle(t);
      expect(find.text('New folder in it'), findsOneWidget);
    });

    testWidgets('Dial-Up keeps folder navigation and opens the file inspector with its preview action', (t) async {
      final sheet = await loadSheet(t);
      final bevel = TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]);
      final doc = file(8, 'report.pdf', 20, 3, folder: 'Work');
      store.put(space, [doc], folders: {'Work', 'Work/Research'});
      final app = AppState()..set('look', 'dialup')..set('files_view', 'activity');
      await pumpScreen(t, bevel, FilesSpaceScreen(channel: space, store: store), app, size: const Size(1240, 810));
      await t.tap(find.byKey(const ValueKey('folder-Work')));
      await settle(t);
      expect(find.byKey(const ValueKey('folder-tile-Work/Research')), findsOneWidget);
      app.set('files_view', 'columns');
      await settle(t);
      expect(find.byKey(ValueKey('preview-${doc.id}')), findsOneWidget);
      const dialog = FileDialog(title: 'Private folder name 57', action: SizedBox());
      expect(dialog.usagePage, 'files', reason: 'a user-supplied title is never part of the page name');
    });

    for (final action in ['menu', 'open', 'share', 'location']) {
      testWidgets('the inspector applies $action to the selected search result', (t) async {
        final doc = file(8, 'report.pdf', 20, 3, folder: 'Work');
        store.put(space, [doc, file(9, 'unrelated.pdf', 40, 1)], folders: {'Work'});
        await pumpScreen(
          t,
          await loadSheet(t),
          FilesSpaceScreen(channel: space, store: store),
          AppState()..set('files_view', 'columns'),
          size: const Size(1240, 810),
        );
        await t.enterText(find.byType(EditableText), 'report');
        await settle(t);
        final inspector = find.byKey(const ValueKey('files-inspector'));
        final preview = find.byKey(ValueKey('preview-${doc.id}'));
        expect(find.descendant(of: inspector, matching: find.text('report.pdf')), findsOneWidget);
        switch (action) {
          case 'menu':
            await t.longPress(preview);
            await settle(t);
            expect(find.text('Share as a link'), findsOneWidget);
          case 'open':
            await t.tap(preview);
            await settle(t);
            expect(find.byType(FilePreviewScreen), findsOneWidget);
          case 'share':
            await t.tap(find.descendant(of: inspector, matching: find.text('Share')));
            await settle(t);
            expect(find.byKey(const ValueKey('deal-share')), findsOneWidget);
            expect(find.textContaining('report.pdf · '), findsOneWidget);
          case 'location':
            await t.tap(find.descendant(of: inspector, matching: find.text('Work')));
            await settle(t);
            expect(find.byKey(const ValueKey('crumb-Work')), findsOneWidget);
            expect(rows(), ['report.pdf']);
        }
      });
    }

    for (final action in ['menu', 'open', 'location']) {
      testWidgets('a file in the activity feed supports $action on its original folder', (t) async {
        final doc = file(8, 'report.pdf', 20, 3, folder: 'Work');
        store.put(space, [doc], folders: {'Work'});
        await pumpScreen(
          t,
          await loadSheet(t),
          FilesSpaceScreen(channel: space, store: store),
          AppState()..set('files_view', 'activity'),
          size: const Size(1240, 810),
        );
        final row = find.byKey(ValueKey('file-${doc.id}'));
        switch (action) {
          case 'menu':
            await t.longPress(row);
            await settle(t);
            expect(find.text('Share as a link'), findsOneWidget);
          case 'open':
            await t.tap(row);
            await settle(t);
            expect(find.byType(FilePreviewScreen), findsOneWidget);
          case 'location':
            await t.tap(find.text('Maya added 1 file to Work', findRichText: true));
            await settle(t);
            expect(find.byKey(const ValueKey('crumb-Work')), findsOneWidget);
            expect(rows(), ['report.pdf']);
        }
      });
    }

    testWidgets('columns select a document without downloading it, search and selection survive view changes', (tester) async {
      final state = AppState()..set('files_view', 'list');
      await pumpScreen(tester, await loadSheet(tester), FilesSpaceScreen(channel: space, store: store), state, size: const Size(1280, 800));
      final inspector = find.byKey(const ValueKey('files-inspector'));
      expect(find.descendant(of: inspector, matching: find.text('b.png')), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('file-${file(3, '', 0, 0).id}')));
      await settle(tester);
      expect(find.descendant(of: inspector, matching: find.text('notes.md')), findsOneWidget);
      expect(store.transfers, isEmpty);
      await tester.enterText(find.byType(EditableText), 'notes');
      await settle(tester);
      for (final mode in ['Grid', 'Activity', 'Column']) {
        await tester.tap(find.bySemanticsLabel(mode));
        await settle(tester);
        expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, 'notes');
        expect(find.text('notes.md'), findsWidgets);
        expect(find.text('b.png'), findsNothing);
      }
      await tester.enterText(find.byType(EditableText), '');
      await settle(tester);
      expect(find.descendant(of: inspector, matching: find.text('notes.md')), findsOneWidget);
      expect(state.choice('files_view', ''), 'columns');
      expect(tester.takeException(), isNull);
    });

    for (final (platform, size) in [('desktop', const Size(1230, 810)), ('mobile', const Size(412, 892))]) {
      for (final theme in ['light', 'dark']) {
        testWidgets('the header is the plain one, with no picture, in all three views: $platform $theme', (tester) async {
          final state = AppState()..set('files_view', 'columns');
          await pumpScreen(tester, await loadSheet(tester), FilesSpaceScreen(channel: space, store: store), state, size: size, platform: platform, theme: theme);
          final page = find.byType(GhostPage), line = find.byKey(const ValueKey('files-line'));
          final t = tester.element(page).tokens;
          Color? ink(Finder text) => tester.renderObject<RenderParagraph>(find.descendant(of: text, matching: find.byType(RichText))).text.style?.color;
          for (final mode in ['Grid', 'Activity', 'Column']) {
            await tester.tap(find.bySemanticsLabel(mode));
            await settle(tester);
            final end = tester.getTopLeft(find.byType(HeaderEnd)).dy;
            final pictures = find.byType(Image).evaluate().where((e) => tester.getRect(find.byWidget(e.widget)).top < end);
            expect(pictures, isEmpty, reason: '$mode: nothing behind the header');
            expect(end, GhostPage.barOf(t), reason: '$mode: as tall as any page\'s header');
            expect(ink(find.descendant(of: page, matching: find.text(space.name)).first), t.color('app-ink'), reason: mode);
            expect(ink(line), t.color('app-ink-3'), reason: mode);
          }
          expect(tester.takeException(), isNull);
        });
      }
    }

    testWidgets('activity groups recent uploads and keeps the active folder and sort preference', (tester) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day, 12).millisecondsSinceEpoch;
      store.put(space, [
        file(1, 'one.pdf', 24, today, folder: 'Work'),
        file(2, 'two.pdf', 24, today + 1, folder: 'Work'),
        file(3, 'three.pdf', 24, today - 86400000, folder: 'Work/Q1'),
        file(4, 'personal.pdf', 24, today + 2),
      ]);
      final state = AppState()..set('files_view', 'grid')..set('files_sort', 'name');
      await pumpScreen(tester, await loadSheet(tester), FilesSpaceScreen(channel: space, store: store), state, size: const Size(1100, 900));
      await tester.tap(find.byKey(const ValueKey('folder-tile-Work')));
      await settle(tester);
      await tester.tap(find.bySemanticsLabel('Activity'));
      await settle(tester);
      expect(state.choice('files_view', ''), 'activity');
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.text('Maya added 2 files to Work', findRichText: true), findsOneWidget);
      expect(rows(), ['two.pdf', 'one.pdf', 'three.pdf']);
      expect(find.byKey(const ValueKey('files-sort')), findsNothing);
      await tester.tap(find.bySemanticsLabel('Column'));
      await settle(tester);
      expect(rows(), ['one.pdf', 'two.pdf']);
      expect(find.byKey(const ValueKey('crumb-Work')), findsOneWidget);
      expect(state.choice('files_sort', ''), 'name');
      expect(tester.takeException(), isNull);
    });

    testWidgets('keyboard navigation follows the switcher and keeps the folder', (tester) async {
      final state = AppState();
      await pumpScreen(tester, await loadSheet(tester), FilesSpaceScreen(channel: space, store: store), state, size: const Size(1024, 768));
      await tester.tap(find.byKey(const ValueKey('folder-Work')));
      await settle(tester);
      Focus.of(tester.element(find.text('Column'))).requestFocus();
      await settle(tester);
      for (final view in ['grid', 'activity', 'columns']) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await settle(tester);
        expect(state.choice('files_view', ''), view);
        expect(find.byKey(const ValueKey('crumb-Work')), findsOneWidget);
        expect(find.text('A.pdf'), findsWidgets);
        expect(find.text('b.png'), findsNothing);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('small screens handle nested folders, searches with no hits and RTL in all views', (tester) async {
      final state = AppState();
      await pumpScreen(tester, await loadSheet(tester), FilesSpaceScreen(channel: space, store: store), state,
          size: const Size(320, 568), direction: TextDirection.rtl);
      await tester.tap(find.byKey(const ValueKey('folder-Work')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('files-search-open')));
      await settle(tester);
      await tester.enterText(find.byType(EditableText), 'zzz');
      await settle(tester);
      for (final mode in ['Grid', 'Activity', 'Column']) {
        await tester.tap(find.bySemanticsLabel(mode));
        await settle(tester);
        expect(find.textContaining('Nothing here matches'), findsOneWidget);
        expect(find.byKey(const ValueKey('crumb-Work')), findsOneWidget);
      }
      await tester.tap(find.byKey(const ValueKey('files-search-close')));
      await settle(tester);
      expect(rows(), ['A.pdf']);
      await tester.tap(find.bySemanticsLabel('Activity'));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('folder-all')));
      await settle(tester);
      expect(rows(), ['b.png', 'notes.md', 'A.pdf']);
      expect(tester.takeException(), isNull);
    });

    test('a name is one every system can keep, and a program is never opened', () {
      expect(SpaceFile.cleanName('invoice\u202Efdp.exe'), 'invoicefdp.exe');
      expect(SpaceFile.cleanName('..'), 'file');
      expect(SpaceFile.cleanName('a/b:c?.txt'), 'a_b_c_.txt');
      expect(SpaceFile.cleanName('CON.txt'), '_CON.txt');
      expect(SpaceFile.cleanName('notes. . '), 'notes');
      expect(FilePlatform.runsCode('setup.command'), isTrue);
      expect(FilePlatform.runsCode('Uplink.APK'), isTrue);
      expect(FilePlatform.runsCode('report.pdf'), isFalse);
    });

    test('a circle\'s Files space opens its files', () {
      expect(circleSpacePage(space), isA<FilesSpaceScreen>());
      expect(circleSpacePage(const VoiceChannel(seed: '9393939393939393939393939393939393939393939393939393939393939393', name: 'Chat', kind: SpaceKind.text)), isNot(isA<FilesSpaceScreen>()));
    });
  });
}
