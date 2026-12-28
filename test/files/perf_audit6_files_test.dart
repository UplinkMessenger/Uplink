import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:clock/clock.dart' as time show clock;
import 'package:flutter/rendering.dart' show RenderObject, debugOnProfilePaint;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ui/motion/roll.dart' show RollText;
import 'package:ghost_messaging/app_core.dart' show AppCore;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart' show AppIcon, Lucide;
import 'package:ghost_messaging/desktop/ui/qr.dart' show QrView;
import 'package:ghost_messaging/circles/circles.dart' show Circles;
import 'package:ghost_messaging/files/files_http.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/files/local_thumbs.dart';
import 'package:uplink_crypto/crypto.dart' show NetKeys;
import 'package:uplink_crypto/file_seal.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/ui/command_palette/command_palette.dart' show CommandPalette;
import 'package:ghost_messaging/ui/common/common.dart' show GhostPage;
import 'package:ghost_messaging/files/ui/files_screen.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart' show NavStyle;
import 'package:ghost_messaging/ui/shell/shell.dart' show AppShell, AppShellState;
import 'package:ghost_messaging/ui/spaces/space_chat_files.dart' show autoFetchMost;
import 'package:ghost_messaging/ui/wallet/wallet_home.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart' show HangoutRoom;
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:glacier/glacier.dart';
import 'package:qr/qr.dart';

import '../support/chunk_seal.dart';
import '../support/list_harness.dart';
import '../support/open_space_fakes.dart' show FakeHub, FakeRoute;
import '../support/wallet_harness.dart';
import '../support/space_store.dart';

/// What the Files page costs while a file goes up or comes down, and a QR code on a page that is drawn again (the
/// sixth performance audit, batch "files"). Each number is printed as `PERF|<finding>|<what>|<number>|<unit>`.
void _perf(String finding, String what, num n, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$n|$unit');
}

/// The disk, counting while [counting] how often it is asked, on the thread that draws, whether something under [root]
/// is there.
final class _Disk extends IOOverrides {
  _Disk(this.root);
  final String root;
  bool counting = false;
  int looks = 0;

  bool _counted(String path) => counting && path.startsWith(root);

  @override
  File createFile(String path) {
    final f = super.createFile(path);
    return _counted(path) ? _CountedFile(this, f) : f;
  }

  @override
  Directory createDirectory(String path) {
    final d = super.createDirectory(path);
    return _counted(path) ? _CountedDirectory(this, d) : d;
  }

  /// How often it was asked while [during] ran.
  Future<int> asked(Future<void> Function() during) async {
    looks = 0;
    counting = true;
    try {
      await during();
    } finally {
      counting = false;
    }
    return looks;
  }
}

/// A file or folder of the cache as a build looks at it: anything else asked of one is not looked for here, and throws.
class _CountedFile extends Fake implements File {
  _CountedFile(this.disk, this.file);
  final _Disk disk;
  final File file;
  @override
  String get path => file.path;
  @override
  Directory get parent => file.parent;
  @override
  bool existsSync() {
    disk.looks++;
    return file.existsSync();
  }
}

class _CountedDirectory extends Fake implements Directory {
  _CountedDirectory(this.disk, this.directory);
  final _Disk disk;
  final Directory directory;
  @override
  String get path => directory.path;
  @override
  Directory get parent => directory.parent;
  @override
  bool existsSync() {
    disk.looks++;
    return directory.existsSync();
  }

  @override
  List<FileSystemEntity> listSync({bool recursive = false, bool followLinks = true}) {
    disk.looks++;
    return directory.listSync(recursive: recursive, followLinks: followLinks);
  }
}

/// The files relay, as far as one space needs it: a log that already had [start] entries and takes what is added, a
/// blob read as the test sends its pieces ([blob]), and one put whose pieces wait until the test takes each ([take]).
class _Relay implements FilesHttp {
  _Relay(this.author);
  final String author;
  int start = 0;
  final _ops = <Map<String, Object>>[];
  int get seq => start + _ops.length;
  FilesInfo get info => FilesInfo(seq: seq, used: used, quota: 1 << 30, parts: parts);

  /// Out of reach; how much it says the space holds, and which uploads it has part of; what a new upload waits for
  /// before it is given its place, and what is asked of the log ("GET" what came after an entry, "POST" one more).
  bool down = false;
  int used = 0;
  List<FilesPart> parts = const [];
  Future<void> Function()? place;
  Future<void>? Function(String method, int after)? log;

  final blob = StreamController<List<int>>();
  bool offline = false;
  int failedReads = 0;
  final _waiting = <Completer<void>>[];
  int get waiting => _waiting.length;
  void take() => _waiting.removeAt(0).complete();

  @override
  Future<FilesAnswer> send(String method, Uri url, Map<String, String> headers, List<int>? body) async {
    if (down) throw FilesError(0, 'Out of reach.');
    final path = url.path, q = url.queryParameters;
    if (path.endsWith('/log')) await log?.call(method, int.parse(q['after'] ?? '0'));
    if (method == 'GET' && path.contains('/blobs/')) {
      // Each retry opens a new response, even when every response fails.
      if (offline) {
        failedReads++;
        return (status: 206, body: Stream<List<int>>.error(const SocketException('Out of reach')));
      }
      return (status: 206, body: blob.stream);
    }
    Object said = info.toJson();
    if (path.endsWith('/log')) {
      if (method == 'POST') {
        _ops.add({'s': seq + 1, 'by': author, 'at': 1700000000000, 'o': base64Encode(body!), 'c': 1});
        said = {'seq': seq};
      } else {
        final after = int.parse(q['after'] ?? '0');
        said = {'seq': seq, 'ops': [for (final o in _ops) if ((o['s'] as int) > after) o], 'info': info.toJson()};
      }
    } else if (method == 'POST' && path.endsWith('/blobs')) {
      await place?.call();
      said = {'id': 'b' * 32};
    } else if (method == 'PUT' && path.contains('/blobs/')) {
      final taken = Completer<void>();
      _waiting.add(taken);
      await taken.future;
      said = {'have': int.parse(q['offset']!) + body!.length};
    }
    return (status: 200, body: Stream<List<int>>.value(utf8.encode(jsonEncode(said))));
  }

  @override
  void close({bool force = false}) {}
}

/// A file of [size] zeros picked in a browser, each piece of which is read as the test says so ([step]).
class _Steps implements FileSource {
  _Steps(this.name, this.size);
  @override
  final String name;
  @override
  final int size;
  @override
  String get mime => '';
  @override
  int get modified => 0;

  Completer<void>? waiting;
  bool _ended = false;
  void step() {
    final w = waiting;
    waiting = null;
    w?.complete();
  }

  void end() {
    _ended = true;
    step();
  }

  @override
  Future<Uint8List> read(int from, int length) async {
    if (!_ended) await (waiting = Completer<void>()).future;
    return Uint8List((from + length).clamp(0, size) - from.clamp(0, size));
  }
}

/// What was drawn while something ran: widgets built again, by what they are, and render objects painted.
class _Drawn {
  int widgets = 0, pages = 0, rows = 0, tiles = 0, bars = 0, searches = 0, painted = 0;

  static Future<_Drawn> during(Future<void> Function() run) async {
    final d = _Drawn();
    debugOnRebuildDirtyWidget = (e, _) {
      d.widgets++;
      switch (e.widget) {
        case GhostPage():
          d.pages++;
        case FileRow():
          d.rows++;
        case FileTile():
          d.tiles++;
        case GlacierProgressBar():
          d.bars++;
        case final Widget w when '${w.runtimeType}' == '_CommandPreview':
          d.searches++;
      }
    };
    debugOnProfilePaint = (RenderObject _) => d.painted++;
    try {
      await run();
    } finally {
      debugOnRebuildDirtyWidget = null;
      debugOnProfilePaint = null;
    }
    return d;
  }
}

/// The middle one of [times] timings of [run], each of [each] goes: microseconds a go. Noisy on a busy machine.
double _micros(int times, int each, void Function() run) {
  final took = <double>[];
  for (var i = 0; i < times; i++) {
    final clock = Stopwatch()..start();
    for (var k = 0; k < each; k++) {
      run();
    }
    took.add(clock.elapsedMicroseconds / each);
  }
  took.sort();
  return took[times ~/ 2];
}

void main() {
  const space = VoiceChannel(seed: '6262626262626262626262626262626262626262626262626262626262626262', name: 'Drop box', kind: SpaceKind.files);
  final me = KeysSigner(NetKeys.generate());

  /// What a file whose bytes come down in these tests holds: one sealed chunk.
  const size = 40000;

  /// Added a good while ago, [n] minutes before the first: what goes up in a test is newer, so it is the first of the list.
  SpaceFile file(int n, String name, {int size = size, String by = 'maya'}) => SpaceFile(
      id: n.toRadixString(16).padLeft(32, '0'), name: name, size: size, mime: FileKind.mimeOf(name), sha: '', key: Uint8List(32), prefix: Uint8List(8), by: by, byName: 'Maya', at: 1700000000000 - n * 60000);
  final report = file(1, 'Report 1.pdf');
  final documents = [report, for (var i = 2; i <= 200; i++) file(i, 'Report $i.pdf')];
  // Pictures an old build sent with no small picture in the list, and too big to be brought down by themselves.
  final pictures = [report, for (var i = 2; i <= 200; i++) file(i, 'Photo $i.jpg', size: autoFetchMost + i)];

  late Directory dir;
  late _Disk disk;
  late _Relay relay;
  late FilesStore store;

  setUp(() {
    // Progress in the core and the frames that show it must use the same clock.
    final previousClock = AppCore.clock;
    AppCore.clock = () => time.clock.now();
    addTearDown(() => AppCore.clock = previousClock);
    dir = Directory.systemTemp.createTempSync('uplink-perf-files');
    final cache = Directory('${dir.path}/cache');
    relay = _Relay(me.id);
    final was = FilesStore.instance, had = IOOverrides.current;
    store = FilesStore.instance = FilesStore.forTest(base: Uri.parse('https://files.test/files'), signer: me, data: dir, cache: cache, http: () => relay, piece: 1);
    LocalThumbs.instance.reset();
    IOOverrides.global = disk = _Disk(cache.path);
    addTearDown(() async {
      IOOverrides.global = had;
      FilesStore.instance = was;
      LocalThumbs.instance.reset();
      // What a test that failed left under way ends with nothing: its clock has stopped.
      await store.clear().timeout(const Duration(seconds: 2), onTimeout: () {});
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
  });

  /// Lets the disk, other isolates and the clock run until [so], the clock [step] at a time.
  Future<void> until(WidgetTester tester, bool Function() so, {Duration step = const Duration(milliseconds: 3)}) async {
    for (var i = 0; i < 1000 && !so(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 3)));
      await tester.pump(step);
    }
    expect(so(), isTrue, reason: 'waited three seconds and more');
  }

  /// The Files page of a space holding [files], in a window the size of a laptop's screen.
  Future<void> open(WidgetTester tester, List<SpaceFile> files, {required bool grid}) async {
    relay.start = files.length;
    store.put(space, files, info: relay.info);
    await pumpScreen(tester, await loadSheet(tester), FilesSpaceScreen(channel: space, store: store), AppState()..set('files_view', grid ? 'grid' : 'columns'), size: const Size(1440, 900), platform: 'desktop');
    await until(tester, () => !store.of(space).loading);
    await tester.pump();
    expect(tester.takeException(), isNull);
  }

  Future<void> leave(WidgetTester tester, [FilesStore? page]) async {
    await tester.pumpWidget(const SizedBox());
    // Release pending requests before Flutter checks for live timers.
    var closed = false;
    final closing = (page ?? store).clear().whenComplete(() => closed = true);
    if (relay.blob.hasListener) unawaited(relay.blob.close());
    while (relay.waiting != 0) {
      relay.take();
    }
    await until(tester, () => closed);
    await closing;
    await tester.pump(const Duration(seconds: 5));
  }

  /// The row of a file that just began to go up, open to its whole height: the list under it gives it the room meanwhile.
  Future<void> opened(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 600));
  }

  final sealed = sealRun(key: report.key, prefix: report.prefix, fileId: report.id, size: size, first: 0, plain: Uint8List(size));
  var sent = 0;

  /// The report asked for, and its first byte waited for.
  Future<void> begin(WidgetTester tester) async {
    sent = 0;
    unawaited(store.fetch(space, report));
    await until(tester, () => relay.blob.hasListener);
    await tester.pump(const Duration(milliseconds: 130));
    expect(store.downloading(report)!.state, TransferState.running);
  }

  /// Ten pieces of it, each told of on its own: the store says so once in 120 ms at most.
  Future<void> tenPieces(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      relay.blob.add(Uint8List.sublistView(sealed, sent, sent += 3600));
      await tester.pump(const Duration(milliseconds: 130));
    }
  }

  Future<void> finish(WidgetTester tester) async {
    relay.blob.add(Uint8List.sublistView(sealed, sent));
    await until(tester, () => store.downloading(report) == null);
    await tester.pump();
  }

  Finder within(SpaceFile f, Finder what) => find.descendant(of: find.byWidgetPredicate((w) => w is FileRow && w.file.id == f.id || w is FileTile && w.file.id == f.id), matching: what);
  // Said of the file that is here, to a screen reader.
  Finder kept(SpaceFile f) => within(f, find.byWidgetPredicate((w) => w is GlacierPressable && (w.semanticLabel ?? '').endsWith(', on this device')));
  Finder bar(SpaceFile f) => within(f, find.byType(GlacierProgressBar));

  for (final grid in [false, true]) {
    final view = grid ? 'grid' : 'list';

    testWidgets('a file coming down, in the $view of a space of 200 documents', (tester) async {
      await open(tester, documents, grid: grid);
      final built = find.byType(grid ? FileTile : FileRow).evaluate().length;
      expect(built, inInclusiveRange(12, 80));
      expect(kept(report), findsNothing);
      await begin(tester);
      expect(bar(report), findsOneWidget);
      final from = tester.widget<GlacierProgressBar>(bar(report)).value!;
      late final _Drawn drawn;
      final looks = await disk.asked(() async => drawn = await _Drawn.during(() => tenPieces(tester)));
      expect(tester.widget<GlacierProgressBar>(bar(report)).value!, greaterThan(from + 80), reason: 'the bar goes along with the bytes');
      _perf('spaces21', 'disk asked if a file is here, while drawing 10 steps of a download, $view of 200 documents ($built drawn)', looks, 'looks');
      expect(looks, 0, reason: 'no file has come or gone');
      _perf('spaces22', 'the whole Files page built again in 10 steps of a download, $view', drawn.pages, 'builds');
      _perf('spaces22', 'file ${grid ? 'tiles' : 'rows'} built again in 10 steps of a download, $view of 200 documents ($built drawn)', grid ? drawn.tiles : drawn.rows, 'builds');
      _perf('spaces22', 'widgets built again in 10 steps of a download, $view', drawn.widgets, 'widgets');
      _perf('spaces22', 'render objects painted in 10 steps of a download, $view', drawn.painted, 'paints');
      expect((drawn.pages, drawn.rows, drawn.tiles, drawn.bars), (0, 0, 0, 10), reason: 'the bar alone, once for each step');
      expect(drawn.widgets, lessThan(300));
      // The list lies in a LayoutBuilder, which Flutter lays out and paints again whenever something in it is built.
      expect(drawn.painted, lessThan(grid ? 2000 : 3500));
      expect(kept(report), findsNothing);
      await finish(tester);
      expect(kept(report), findsOneWidget, reason: 'said as the download ends');
      expect(bar(report), findsNothing);

      // With nothing moving, the page is drawn again for whatever a call or a room says.
      final told = await disk.asked(() async {
        for (var i = 0; i < 10; i++) {
          // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
          Voice.instance.notifyListeners();
          await tester.pump(const Duration(milliseconds: 20));
        }
      });
      _perf('spaces21', 'disk asked if a file is here, while calls and rooms say 10 things, $view of 200 documents ($built drawn)', told, 'looks');
      expect(told, 0);
      expect(kept(report), findsOneWidget);
      await leave(tester);
    });

    testWidgets('a file coming down, in the $view of a space of 200 pictures that came without small ones', (tester) async {
      await open(tester, pictures, grid: grid);
      final built = find.byType(grid ? FileTile : FileRow).evaluate().length;
      await begin(tester);
      final looks = await disk.asked(() => tenPieces(tester));
      _perf('spaces21', 'disk asked if a file is here, while drawing 10 steps of a download, $view of 200 pictures without small ones ($built drawn)', looks, 'looks');
      expect(looks, 0);
      await finish(tester);
      expect(kept(report), findsOneWidget);
      await leave(tester);
    });
  }

  testWidgets('a file going up, over the list of a space of 200 documents', (tester) async {
    await open(tester, documents, grid: false);
    final built = find.byType(FileRow).evaluate().length;
    final backup = File('${dir.path}/Backup.zip')..writeAsBytesSync(Uint8List(12 * FileSeal.chunk));
    store.upload(space, [backup.path]);
    await tester.pump();
    await opened(tester);
    final row = find.byKey(ValueKey('transfer-${store.transfers.single.id}'));
    expect(row, findsOneWidget);
    await until(tester, () => relay.waiting == 1);
    await tester.pump(const Duration(milliseconds: 130));
    Finder said(String words) => find.descendant(of: row, matching: find.text(words));

    /// A piece taken by the relay, and the next one sealed and handed to it.
    Future<void> piece() async {
      relay.take();
      await until(tester, () => relay.waiting == 1);
      await tester.pump(const Duration(milliseconds: 130));
    }

    // Counted once it is well under way.
    await piece();
    final drawn = _Drawn();
    for (var i = 1; i <= 10; i++) {
      final d = await _Drawn.during(piece);
      drawn
        ..pages += d.pages
        ..rows += d.rows
        ..widgets += d.widgets;
      expect(said('${fileSize(store.transfers.single.done)} of ${fileSize(backup.lengthSync())}'), findsOneWidget, reason: 'the row says how far it has got');
    }
    _perf('spaces22', 'the whole Files page built again in 10 steps of an upload, list', drawn.pages, 'builds');
    _perf('spaces22', 'file rows built again in 10 steps of an upload, list of 200 documents ($built drawn)', drawn.rows, 'builds');
    _perf('spaces22', 'widgets built again in 10 steps of an upload, list', drawn.widgets, 'widgets');
    expect((drawn.pages, drawn.rows), (0, 0), reason: 'the row of what goes up alone');
    expect(drawn.widgets, lessThan(2000));
    relay.take();
    await until(tester, () => store.transfers.single.state == TransferState.done);
    await tester.pump();
    expect(said('Added'), findsOneWidget);
    final up = store.of(space).files.values.singleWhere((f) => f.name == 'Backup.zip');
    expect(kept(up), findsOneWidget, reason: 'what went up from here is here');
    // The row goes three seconds after the queue on disk is without it.
    await until(tester, () => row.evaluate().isEmpty, step: const Duration(milliseconds: 100));
    await leave(tester);
  });

  testWidgets('the search over everything, open while a file comes down', (tester) async {
    ListPhone([ListPhone.conversation(1, '+15550101', 'Afternoon at the park', name: 'Mina', minutes: 2)]).install();
    final own = Voice.instance.own;
    Voice.instance.own = [space];
    addTearDown(() => Voice.instance.own = own);
    relay.start = 5;
    store.put(space, documents.take(5).toList(), info: relay.info);
    await pumpScreen(tester, await loadSheet(tester), const AppShell(), AppState()..setTheme('dark')..set(NavStyle.pref, NavStyle.rail.name), theme: 'dark', size: const Size(1240, 850), platform: 'desktop');
    AppShellState.live!.quickSwitch();
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('command-filter-files')));
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey('command-preview')), matching: find.byType(EditableText)), 'Report');
    await settle(tester);
    Set<String> found() => {for (final r in CommandPalette.live!.rows) r.command.label};
    expect(found(), {for (var i = 1; i <= 5; i++) 'Report $i.pdf'});
    await begin(tester);
    await tester.pump(const Duration(seconds: 1));
    final drawn = await _Drawn.during(() => tenPieces(tester));
    _perf('spaces22', 'all that the open search looks through read again in 10 steps of a download', drawn.searches, 'times');
    _perf('spaces22', 'widgets built again in 10 steps of a download, the search open', drawn.widgets, 'widgets');
    expect(drawn.searches, 0, reason: 'no file has come or gone');
    await finish(tester);
    // A file that comes is found.
    store.put(space, documents.take(6).toList(), info: relay.info);
    await settle(tester);
    expect(found(), contains('Report 6.pdf'));
    await leave(tester);
  });

  testWidgets('one look for a file that is not here, as a row takes it', (tester) async {
    store.put(space, documents);
    IOOverrides.global = null;
    String? look(SpaceFile f) => store.cachedSeen(f);
    var i = 0;
    final micros = _micros(50, 200, () => look(documents[i++ % documents.length]));
    _perf('spaces21', 'one row\'s look for a file that is not here (noisy timing, median of 50 runs of 200)', double.parse(micros.toStringAsFixed(2)), 'microseconds');
  });

  group('what the page draws besides how far a transfer has got', () {
    /// Another piece of the report, and nothing else for the store to tell of.
    Future<void> step(WidgetTester tester) async {
      relay.blob.add(Uint8List.sublistView(sealed, sent, sent += 3600));
      await tester.pump(const Duration(milliseconds: 130));
    }

    testWidgets('is told of apart from it', (tester) async {
      var all = 0, changes = 0;
      store
        ..put(space, documents)
        ..addListener(() => all++);
      store.changes.addListener(() => changes++);
      await begin(tester);
      expect(changes, greaterThan(0), reason: 'a download has begun');
      all = changes = 0;
      await tenPieces(tester);
      expect((all, changes), (10, 0));
      await finish(tester);
      expect(changes, 1, reason: 'it has ended');
      await leave(tester);
    });

    testWidgets('is left alone while the row of what goes up says each word of it', (tester) async {
      await open(tester, documents, grid: false);
      await begin(tester);
      final up = Transfer.shown(space: space, name: 'Backup.zip', size: 1000000, state: TransferState.queued);
      store.putTransfer(up);
      await tester.pump();
      await opened(tester);
      final row = find.byKey(ValueKey('transfer-${up.id}'));
      Finder said(String words) => find.descendant(of: row, matching: find.text(words));
      final going = find.descendant(of: row, matching: find.byType(GlacierProgressBar));
      final again = find.descendant(of: row, matching: find.byWidgetPredicate((w) => w is AppIcon && w.icon == Lucide.rotateCw));
      expect(said('Waiting its turn'), findsOneWidget);
      for (final (change, words, bar, retry) in <(void Function(), String, bool, bool)>[
        (() => up..state = TransferState.running..status = 'Getting it ready', 'Getting it ready', false, false),
        (() => up.status = 'Getting it ready · 40%', 'Getting it ready · 40%', false, false),
        (() => up..status = null..done = 400000, '${fileSize(400000)} of ${fileSize(1000000)}', true, false),
        (() => up.done = 800000, '${fileSize(800000)} of ${fileSize(1000000)}', true, false),
        (() => up..state = TransferState.waiting..error = 'Waiting for the relay', 'Waiting for the relay', false, false),
        (() => up.error = 'Out of reach.', 'Out of reach.', false, false),
        (() => up..state = TransferState.queued..error = null, 'Waiting its turn', false, false),
        (() => up..state = TransferState.failed..error = 'It didn\'t go up.', 'It didn\'t go up.', false, true),
        (() => up.retryable = false, 'It didn\'t go up.', false, false),
        (() => up.state = TransferState.done, 'Added', false, false),
      ]) {
        final tall = tester.getSize(row).height;
        change();
        final drawn = await _Drawn.during(() => step(tester));
        expect(said(words), findsOneWidget);
        expect(going, bar ? findsOneWidget : findsNothing, reason: words);
        expect(again, retry ? findsOneWidget : findsNothing, reason: words);
        expect(drawn.pages, 0, reason: words);
        // Taller or shorter, it leaves the list below another room, which is then laid out again.
        if (tester.getSize(row).height == tall) expect(drawn.rows, 0, reason: words);
      }
      await leave(tester);
    });

    testWidgets('is drawn with the next step where it changed and nobody was told: what the relay says of the space', (tester) async {
      final other = file(2, 'Report 2.pdf', by: me.id);
      relay.down = true;
      await open(tester, [report, other, ...documents.skip(2)], grid: false);
      final room = find.byKey(const ValueKey('files-quota'));
      expect(tester.widget<RollText>(room).text, '${fileSize(0)} of ${fileSize(1 << 30)}');
      relay
        ..down = false
        ..used = 600 << 20;
      await begin(tester);
      // Before a file is renamed the relay is asked for the space, which it had not answered for yet.
      final answer = Completer<void>();
      var asked = false, told = 0;
      relay.log = (method, _) {
        asked = method == 'POST';
        return answer.future;
      };
      unawaited(store.rename(space, other, 'Minutes.pdf'));
      await until(tester, () => asked);
      store.changes.addListener(() => told++);
      await step(tester);
      expect(told, 1);
      expect(tester.widget<RollText>(room).text, '${fileSize(600 << 20)} of ${fileSize(1 << 30)}');
      await step(tester);
      expect(told, 1, reason: 'it is told of once');
      answer.complete();
      await until(tester, () => find.text('Minutes.pdf').evaluate().isNotEmpty);
      await leave(tester);
    });

    testWidgets('and a list the relay has begun again', (tester) async {
      await open(tester, documents, grid: false);
      await until(tester, () => !store.of(space).loading);
      await begin(tester);
      expect(find.text('Report 2.pdf'), findsOneWidget);
      relay.start = 0;
      final answer = Completer<void>();
      var asked = false, told = 0;
      relay.log = (_, after) {
        if (after > 0) return null;
        asked = true;
        return answer.future;
      };
      unawaited(store.of(space).refresh());
      await until(tester, () => asked);
      store.changes.addListener(() => told++);
      await step(tester);
      expect(told, 1);
      expect(find.text('Report 2.pdf'), findsNothing);
      answer.complete();
      await until(tester, () => !store.of(space).loading);
      await leave(tester);
    });

    testWidgets('and that an upload the relay has part of is this one\'s', (tester) async {
      await open(tester, documents, grid: false);
      // The relay's list of what it has part of comes before its answer to the upload itself.
      final backup = File('${dir.path}/Backup.zip')..writeAsBytesSync(Uint8List(2 * FileSeal.chunk));
      final answer = Completer<void>();
      var asked = false;
      relay
        ..parts = [FilesPart(id: 'b' * 32, by: me.id, size: 2 * FileSeal.chunk, have: 0, at: DateTime.now())]
        ..place = () {
          asked = true;
          return answer.future;
        };
      store.upload(space, [backup.path]);
      await until(tester, () => asked);
      unawaited(store.of(space).refresh());
      await until(tester, () => store.of(space).info!.parts.isNotEmpty);
      await tester.pump();
      final left = find.byKey(ValueKey('part-${'b' * 32}'));
      expect(left, findsOneWidget);
      answer.complete();
      await until(tester, () => relay.waiting == 1);
      var told = 0;
      store.changes.addListener(() => told++);
      relay.take();
      await until(tester, () => relay.waiting == 1);
      await tester.pump(const Duration(milliseconds: 130));
      expect(told, 1);
      expect(left, findsNothing);
      await leave(tester);
    });
  });

  group('what is said elsewhere', () {
    /// Twenty words of a room, as every message, reaction and read mark in any space is told to Voice's own listeners.
    Future<_Drawn> wordsElsewhere(WidgetTester tester) => _Drawn.during(() async {
          for (var i = 0; i < 20; i++) {
            Voice.instance.setVolume('someone', i / 20);
            await tester.pump(const Duration(milliseconds: 20));
          }
        });

    for (final grid in [false, true]) {
      final view = grid ? 'grid' : 'list';
      testWidgets('in twenty words of other spaces, over the $view of a space of 200 documents', (tester) async {
        await open(tester, documents, grid: grid);
        final built = find.byType(grid ? FileTile : FileRow).evaluate().length;
        final drawn = await wordsElsewhere(tester);
        _perf('spaces2-3', 'the whole Files page built again for 20 words said in other spaces, $view', drawn.pages, 'builds');
        _perf('spaces2-3', 'file ${grid ? 'tiles' : 'rows'} built again for them, $view of 200 documents ($built drawn)', grid ? drawn.tiles : drawn.rows, 'builds');
        _perf('spaces2-3', 'widgets built again for them, $view', drawn.widgets, 'widgets');
        expect((drawn.pages, drawn.rows, drawn.tiles), (0, 0, 0));
        // What changes the page still draws it: the calls and spaces themselves, and what a circle allows.
        for (final tell in <void Function()>[
          // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
          () => Voice.instance.notifyListeners(),
          // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
          () => Circles.instance.notifyListeners(),
        ]) {
          final told = await _Drawn.during(() async {
            tell();
            await tester.pump(const Duration(milliseconds: 20));
          });
          expect(told.pages, 1);
        }
        await leave(tester);
      });
    }

    testWidgets('the space\'s own room: put out of it, the page says so at once, and a word written in it draws nothing', (tester) async {
      const own = VoiceChannel(seed: '6363636363636363636363636363636363636363636363636363636363636363', name: 'Drop box', kind: SpaceKind.files);
      final room = HangoutRoom(channel: own, route: FakeRoute(FakeHub(), me.id), name: 'Me', store: MemoryHangoutStore());
      Voice.instance.putHangout(room);
      relay.start = documents.length;
      store.put(own, documents, info: relay.info);
      await pumpScreen(tester, await loadSheet(tester), FilesSpaceScreen(channel: own, store: store), AppState()..set('files_view', 'columns'), size: const Size(1440, 900));
      await until(tester, () => !store.of(own).loading);
      await tester.pump();
      Future<_Drawn> after(void Function() change) => _Drawn.during(() async {
            change();
            await tester.pump(const Duration(milliseconds: 20));
          });
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      expect((await after(room.notifyListeners)).pages, 1);
      await leave(tester);
    });

    testWidgets('each per cent of a big file\'s check is said by its own row alone', (tester) async {
      // As a page in a browser reads a file: a piece of 4 MB at a time, each told of.
      final page = FilesStore.forTest(base: Uri.parse('https://files.test/files'), signer: me, data: dir, browser: true, http: () => relay, piece: 1);
      addTearDown(() => page.clear().timeout(const Duration(seconds: 2), onTimeout: () {}));
      relay.start = documents.length;
      page.put(space, documents, info: relay.info);
      final hold = Completer<void>();
      relay.place = () => hold.future;
      await pumpScreen(tester, await loadSheet(tester), FilesSpaceScreen(channel: space, store: page), AppState()..set('files_view', 'columns'), size: const Size(1440, 900));
      await until(tester, () => !page.of(space).loading);
      await tester.pump();
      final source = _Steps('Backup.zip', 40 << 20);
      page.uploadSources(space, [source]);
      await until(tester, () => source.waiting != null);
      await opened(tester);
      final row = find.byKey(ValueKey('transfer-${page.transfers.single.id}'));
      final words = <String>{};
      final drawn = await _Drawn.during(() async {
        for (var i = 0; i < 9; i++) {
          source.step();
          await until(tester, () => source.waiting != null, step: const Duration(milliseconds: 130));
          await tester.pump(const Duration(milliseconds: 130));
          words.add(tester.widgetList<Text>(find.descendant(of: row, matching: find.byType(Text))).map((t) => t.data ?? '').firstWhere((s) => s.startsWith('Getting it ready'), orElse: () => ''));
        }
      });
      _perf('spaces2-4', 'the whole Files page built again in nine steps of a big file\'s check', drawn.pages, 'builds');
      _perf('spaces2-4', 'file rows built again in them', drawn.rows, 'builds');
      _perf('spaces2-4', 'widgets built again in them', drawn.widgets, 'widgets');
      expect(words.length, greaterThanOrEqualTo(8), reason: 'its own row says each: $words');
      expect((drawn.pages, drawn.rows), (0, 0));
      unawaited(page.cancel(page.transfers.single));
      source.end();
      hold.complete();
      await leave(tester, page);
    });
  });

  group('where a file is, as its row and tile go by it, is looked for again', () {
    // The report, mine to rename and delete.
    final mine = file(1, 'Report 1.pdf', by: me.id);

    testWidgets('as the list is next read, for a copy deleted behind the app\'s back', (tester) async {
      await open(tester, documents, grid: false);
      await begin(tester);
      await finish(tester);
      expect(kept(report), findsOneWidget);
      File(store.cachedPath(report)).deleteSync();
      await tester.pump(store.poll);
      await tester.pump();
      expect(kept(report), findsNothing);
      await leave(tester);
    });

    testWidgets('for a file renamed, whose copy goes by its new name', (tester) async {
      await open(tester, [mine, ...documents.skip(1)], grid: false);
      await begin(tester);
      await finish(tester);
      expect(kept(mine), findsOneWidget);
      unawaited(store.rename(space, mine, 'Minutes.pdf'));
      await until(tester, () => store.of(space).files[mine.id]!.name == 'Minutes.pdf');
      await tester.pump();
      expect(within(mine, find.text('Minutes.pdf')), findsOneWidget);
      expect(kept(mine), findsOneWidget);
      expect(File(store.cachedPath(store.of(space).files[mine.id]!)).existsSync(), isTrue);
      await leave(tester);
    });

    test('for a file being opened or saved, which asks the disk itself', () {
      store.put(space, documents);
      final copy = File(store.cachedPath(report));
      expect(store.cachedSeen(report), isNull);
      copy
        ..createSync(recursive: true)
        ..writeAsStringSync('a copy');
      expect(store.cachedSeen(report), isNull, reason: 'nobody has said a word of it');
      expect(store.cached(report), copy.path);
      expect(store.cachedSeen(report), copy.path);
      copy.deleteSync();
      expect(store.cached(report), isNull);
      expect(store.cachedSeen(report), isNull);
    });

    test('for a file deleted, and once everything kept here is', () async {
      final other = documents[1];
      relay.start = 2;
      store.put(space, [mine, other], info: relay.info);
      for (final f in [mine, other]) {
        File(store.cachedPath(f))
          ..createSync(recursive: true)
          ..writeAsStringSync('a copy');
      }
      // Something on the screen that shows both, and so looks at each word of a change.
      store.addListener(() => [mine, other].forEach(store.cachedSeen));
      expect(store.cachedSeen(mine), store.cachedPath(mine));
      expect(await store.delete(space, mine), isTrue);
      expect(store.cachedSeen(mine), isNull);
      expect(store.cachedSeen(other), store.cachedPath(other));
      await store.wipe();
      expect(store.cachedSeen(other), isNull);
    });

    /// A picture sent without a small one, and what the relay holds of it.
    Future<(SpaceFile, Uint8List)> beach(WidgetTester tester) async {
      final png = (await tester.runAsync(() async {
        final r = ui.PictureRecorder();
        ui.Canvas(r).drawPaint(ui.Paint()..color = const Color(0xFF3366CC));
        return (await (await r.endRecording().toImage(64, 40)).toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      }))!;
      final f = file(1, 'Beach.png', size: png.length);
      return (f, sealRun(key: f.key, prefix: f.prefix, fileId: f.id, size: png.length, first: 0, plain: png));
    }

    testWidgets('for a picture in the list, which shows its own small one once it has come down', (tester) async {
      final (photo, bytes) = await beach(tester);
      await open(tester, [photo, ...documents.skip(1)], grid: false);
      expect(within(photo, find.byType(Image)), findsNothing);
      unawaited(store.fetch(space, photo));
      await until(tester, () => relay.blob.hasListener);
      relay.blob.add(bytes);
      await until(tester, () => within(photo, find.byType(Image)).evaluate().isNotEmpty);
      expect(kept(photo), findsOneWidget);
      await leave(tester);
    });

    testWidgets('for a picture in the grid that didn\'t come by itself, once it has been brought down', (tester) async {
      final (photo, bytes) = await beach(tester);
      final original = find.byKey(ValueKey('tile-original-${photo.id}'));
      relay.offline = true;
      await open(tester, [photo, ...documents.skip(1)], grid: true);
      await until(tester, () => store.downloading(photo) != null);
      await until(tester, () => store.downloading(photo) == null, step: const Duration(milliseconds: 20));
      expect(relay.failedReads, 3);
      await tester.pump();
      expect(original, findsNothing);
      expect(kept(photo), findsNothing);
      relay.offline = false;
      relay.blob.add(bytes);
      unawaited(store.fetch(space, photo));
      await until(tester, () => original.evaluate().isNotEmpty);
      expect(kept(photo), findsOneWidget);
      await leave(tester);
    });
  });

  group('a QR code', () {
    const address = '0x70997970C51812dc3A010C7d01b50e0d17dc79C8';
    const link = 'https://uplinkmessenger.com/c/#7Qm2Vw9dKx4Tn8Rb3Ys6Hj1Lp5Gf0ZcAeUiOxNvBtMkWqSrDhJgPlFyCzE2a4u6w8y0q1s3d5f7g9h2j4k6l8';

    /// The code drawn now, and how often each is painted.
    Object code(WidgetTester tester) => (tester.widget<CustomPaint>(_qrPaint).painter as dynamic).image as Object;

    /// How many codes were made and how often one was painted in [times] goes of [go], each drawn.
    Future<({int made, int painted})> drawing(WidgetTester tester, int times, void Function() go, {Duration frame = const Duration(milliseconds: 20)}) async {
      var made = 0, painted = 0;
      var last = _qrPaint.evaluate().isEmpty ? null : code(tester);
      debugOnProfilePaint = (r) {
        if (_qrPaint.evaluate().firstOrNull?.renderObject == r) painted++;
      };
      try {
        for (var i = 0; i < times; i++) {
          go();
          await tester.pump(frame);
          final now = _qrPaint.evaluate().isEmpty ? null : code(tester);
          if (now != null && !identical(now, last)) made++;
          last = now;
        }
      } finally {
        debugOnProfilePaint = null;
      }
      return (made: made, painted: painted);
    }

    testWidgets('a fractional invite code paints every module and the four-module quiet border', (tester) async {
      const size = 168;
      await tester.pumpWidget(const Directionality(textDirection: TextDirection.ltr, child: Center(child: QrView(data: link, size: 168))));
      final cells = code(tester) as QrImage;
      final recorder = ui.PictureRecorder();
      tester.widget<CustomPaint>(_qrPaint).painter!.paint(Canvas(recorder), const Size.square(168));
      final picture = recorder.endRecording();
      final bytes = await tester.runAsync(() async {
        final frame = await picture.toImage(size, size);
        try {
          return await frame.toByteData();
        } finally {
          frame.dispose();
          picture.dispose();
        }
      });
      final n = cells.moduleCount;
      int sample(int module) => ((module + 4.5) * size / (n + 8)).floor();
      for (var r = -4; r < n + 4; r++) {
        for (var c = -4; c < n + 4; c++) {
          final dark = r >= 0 && r < n && c >= 0 && c < n && cells.isDark(r, c);
          expect(bytes!.getUint8((sample(r) * size + sample(c)) * 4), dark ? 0 : 255, reason: 'module $r, $c');
        }
      }
    });

    testWidgets('on a page built again ten times', (tester) async {
      var data = address;
      late StateSetter again;
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Center(child: StatefulBuilder(builder: (context, set) {
          again = set;
          return QrView(data: data, size: 184);
        })),
      ));
      final same = await drawing(tester, 10, () => again(() {}));
      _perf('spaces25', 'QR codes worked out while the page round one is built again 10 times', same.made, 'codes');
      _perf('spaces25', 'times the QR code is painted while the page round it is built again 10 times', same.painted, 'paints');
      expect(same, (made: 0, painted: 0));
      final dark = _dark(code(tester) as QrImage);
      final other = await drawing(tester, 1, () => again(() => data = link));
      expect((other.made, other.painted), (1, 1), reason: 'another address is another code');
      expect(_dark(code(tester) as QrImage), isNot(dark));
      expect(_dark(code(tester) as QrImage), _dark(QrImage(QrCode(payload: QrPayload.fromString(link), errorCorrectLevel: QrErrorCorrectLevel.medium))));
    });

    testWidgets('is drawn anew at another size, and says what it can\'t hold as it always did', (tester) async {
      Widget page(Widget code) => Directionality(textDirection: TextDirection.ltr, child: Center(child: code));
      var shown = const QrView(data: address, size: 184, label: 'My address');
      late StateSetter again;
      await tester.pumpWidget(page(StatefulBuilder(builder: (context, set) {
        again = set;
        return shown;
      })));
      final first = code(tester);
      final bigger = await drawing(tester, 1, () => again(() => shown = const QrView(data: address, size: 220, label: 'Your address')));
      expect(bigger, (made: 0, painted: 1));
      expect(code(tester), same(first));
      expect(tester.getSize(find.byType(QrView)), const Size.square(220));
      expect(find.bySemanticsLabel('Your address'), findsOneWidget);
      await tester.pumpWidget(page(QrView(data: 'x' * 3000)));
      expect(tester.takeException(), isA<InputTooLongException>());
    });

    testWidgets('on the wallet\'s Deposit page', (tester) async {
      final wallet = Wallet(
        config: testConfig,
        vault: MemoryVault(),
        dial: FakeWcRelay().dial,
        open: (_) async => true,
        post: (url, body) async {
          final j = jsonDecode(body) as Map;
          final result = switch (j['method']) {
            'eth_getBalance' => hexQuantity(BigInt.parse('12345678000000000000000')),
            'eth_call' => hexQuantity(BigInt.parse('42000000000000000000')),
            _ => '0x0',
          };
          return chainSaid({'jsonrpc': '2.0', 'id': 1, 'result': result});
        },
        write: (_, _) async => true,
        words: () async => 'test test test test test test test test test test test junk'.split(' '),
      );
      addTearDown(wallet.shut);
      await tester.runAsync(wallet.load);
      await pumpScreen(tester, await loadSheet(tester), WalletHome(wallet: wallet, place: WalletPlace.deposit, open: (_) async => true), AppState(), size: const Size(1280, 800), platform: 'desktop');
      await settle(tester);
      expect(tester.widget<QrView>(find.byType(QrView)).data, address);
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      final told = await drawing(tester, 10, wallet.notifyListeners);
      _perf('spaces25', 'QR codes worked out on the wallet\'s Deposit page while the wallet tells of 10 things', told.made, 'codes');
      _perf('spaces25', 'times the QR code is painted on the wallet\'s Deposit page while the wallet tells of 10 things', told.painted, 'paints');
      // Painted it still is, with the rest of the layer it lies in.
      expect(told.made, 0);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });

    test('what one costs to work out', () {
      for (final (what, data) in [('a 42-character address', address), ('a ${link.length}-character invite link', link)]) {
        final micros = _micros(50, 5, () => QrImage(QrCode(payload: QrPayload.fromString(data), errorCorrectLevel: QrErrorCorrectLevel.medium)));
        _perf('spaces25', 'one QR code worked out for $what (noisy timing, median of 50 runs of 5)', micros.round(), 'microseconds');
      }
    });
  });
}

final _qrPaint = find.descendant(of: find.byType(QrView), matching: find.byType(CustomPaint));

/// Which squares of [image] are dark.
String _dark(QrImage image) => [
      for (var row = 0; row < image.moduleCount; row++) for (var col = 0; col < image.moduleCount; col++) image.isDark(row, col) ? '1' : '0',
    ].join();
