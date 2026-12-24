// The video player's page around the picture (lib/ui/calls/video_screen.dart): waiting for a file, handing it to another app,
// clearing up temporary copies, subtitles, and watching in step with a call.
import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/file_platform.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/plugins/live_captions.dart';
import 'package:ghost_messaging/plugins/watch_together.dart';
import 'package:ghost_messaging/ui/dialup/title_bar.dart';
import 'package:ghost_messaging/ui/calls/video_engine.dart';
import 'package:ghost_messaging/ui/calls/video_screen.dart';
import 'package:ghost_messaging/ui/calls/video_tracks.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_messaging/voice/watch_together.dart';
import 'package:glacier/glacier.dart';

import '../../support/call_crowd.dart';
import '../../support/fake_video.dart';
import '../../support/list_harness.dart';
import 'video_stream_screen_test.dart' show FakeStream;

class _LocalStream extends Fake implements FileStream {
  @override
  final ChangeNotifier changes = ChangeNotifier();
  @override
  bool closed = false;
  @override
  String? get failure => null;
  @override
  Future<String> open() async => 'local-film';
  @override
  List<(double, double)> held() => const [(0, 1)];
  @override
  void close() {
    closed = true;
    changes.dispose();
  }
}

class _Store extends Fake implements FilesStore {
  final movie = _LocalStream();
  final requests = <(String, String)>[];
  @override
  FileStream stream(VoiceChannel space, SpaceFile file) {
    requests.add((space.seed, file.id));
    return movie;
  }
}

class _Watch implements VideoSync {
  VideoEngine? attached;
  final updates = <(bool, int)>[];
  @override
  void attach(VideoEngine engine) => attached = engine;
  @override
  void detach(VideoEngine engine) {
    expect(attached, same(engine));
    attached = null;
  }

  @override
  void user({required bool playing, required Duration position}) => updates.add((playing, position.inSeconds));
}

void main() {
  const channel = MethodChannel('com.alexmercerind/media_kit_video');
  final opened = <String>[];
  late FakeVideoEngine engine;

  setUp(() {
    engine = FakeVideoEngine();
    VideoEngine.make = () => engine;
    opened.clear();
    FilePlatform.run = (program, args) async {
      opened.addAll(args);
      return 0;
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async => null);
  });
  tearDown(() {
    VideoEngine.make = VideoEngine.defaultEngine;
    FilePlatform.run = FilePlatform.started;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  Future<void> open(WidgetTester t, VideoScreen screen) async {
    final sheet = await loadSheet(t);
    final bevel = TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]);
    await pumpScreen(t, bevel, const Text('Library'), AppState(), size: const Size(980, 700), platform: 'desktop');
    unawaited(Navigator.of(t.element(find.text('Library'))).push(videoRoute(screen)));
    await settle(t);
    await settle(t);
    expect(screen.usagePage, 'video');
  }

  Future<void> close(WidgetTester t) async {
    await t.tap(find.byType(TitleBarButton));
    await settle(t);
    await settle(t);
    expect(find.text('Library'), findsOneWidget);
  }

  File copy() {
    final dir = Directory.systemTemp.createTempSync('uplink-movie-');
    addTearDown(() => dir.deleteSync(recursive: true));
    return File('test/fixtures/media/true.mp4').copySync(dir.uri.resolve('film.mp4').toFilePath());
  }

  testWidgets('the desktop player sends local changes to Watch together and detaches on Escape', (t) async {
    final watch = _Watch(), stream = FakeStream();
    await open(t, VideoScreen.stream(stream: stream, title: 'Film night', desk: true, sync: watch));
    expect(watch.attached, same(engine));
    expect(engine.calls, isNot(contains('play')));
    expect(find.byType(TitleBar), findsOneWidget);
    stream.fail('connection lost after playback started');
    await t.pump();
    expect(find.textContaining('connection lost'), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.sendKeyEvent(LogicalKeyboardKey.keyM);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.pump();
    expect(engine.calls, containsAllInOrder(['play', 'seek 52', 'volume 0.0', 'volume 0.1']));
    expect(watch.updates, [(true, 42), (true, 52)]);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(400, 300));
    await mouse.moveTo(t.getCenter(find.bySemanticsLabel('Where the video is')));
    await t.pump();
    await mouse.moveTo(t.getCenter(find.bySemanticsLabel('Pause')));
    await t.pump();
    await mouse.removePointer();
    await t.pump();
    await t.tap(find.bySemanticsLabel('Full screen'));
    await settle(t);
    expect(find.bySemanticsLabel('Leave full screen'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    await settle(t);
    expect(watch.attached, isNull);
    expect(stream.closed, isTrue);
    expect(find.text('Library'), findsOneWidget);
  });

  testWidgets('temporary video stays while playing and is removed after release', (t) async {
    final movie = copy();
    await open(t, VideoScreen(path: movie.path, desk: true, dropFile: true));
    expect(movie.existsSync(), isTrue);
    await t.tapAt(const Offset(400, 300));
    await settle(t);
    expect(find.bySemanticsLabel('Pause').hitTestable(), findsNothing);
    await t.tapAt(const Offset(400, 300));
    await settle(t);
    expect(find.bySemanticsLabel('Pause').hitTestable(), findsOneWidget);
    await close(t);
    expect(engine.calls.last, 'release');
    expect(movie.existsSync(), isFalse);
  });

  testWidgets('closing a pending transfer also removes a temporary copy arriving later', (t) async {
    final file = Completer<String?>();
    await open(t, VideoScreen.coming(file: file.future, dropFile: true, poster: File('test/fixtures/circle-face.png').readAsBytesSync()));
    expect(find.byType(Image), findsOneWidget);
    await close(t);
    final movie = copy();
    file.complete(movie.path);
    await t.pump();
    expect(engine.opened, isNull);
    expect(movie.existsSync(), isFalse);
  });

  testWidgets('a failed transfer ends the spinner and allows going back', (t) async {
    final file = Completer<String?>();
    await open(t, VideoScreen.coming(file: file.future));
    file.completeError(const FileSystemException('storage unavailable'));
    await settle(t);
    expect(find.text("This video couldn't be opened."), findsOneWidget);
    expect(find.text('Open with another app'), findsNothing);
    expect(engine.opened, isNull);
    await close(t);
  });

  testWidgets('a file handed to another player is retained on close', (t) async {
    engine = FakeVideoEngine(fails: true);
    final movie = copy();
    await open(t, VideoScreen(path: movie.path, desk: true, dropFile: true));
    await t.tap(find.text('Open with another app'));
    await settle(t);
    expect(opened, contains(movie.path));
    await close(t);
    expect(movie.existsSync(), isTrue);
  });

  testWidgets('a failed full download explains why the external player cannot open it', (t) async {
    engine = FakeVideoEngine(fails: true);
    final stream = FakeStream();
    await open(t, VideoScreen.stream(stream: stream, title: 'clip.mkv', desk: true));
    await t.tap(find.text('Open with another app'));
    await settle(t);
    stream.wholeDone.completeError('The relay went away');
    await settle(t);
    expect(find.text('The relay went away'), findsOneWidget);
    expect(find.text('Open with another app'), findsOneWidget);
    expect(opened, isEmpty);
    await close(t);
  });

  testWidgets('a complete download is handed to the external player exactly once', (t) async {
    engine = FakeVideoEngine(fails: true);
    final stream = FakeStream();
    await open(t, VideoScreen.stream(stream: stream, title: 'clip.mp4', desk: true));
    await t.tap(find.text('Open with another app'));
    await settle(t);
    stream.wholeAsked.single(2, 4);
    await t.pump();
    expect(find.textContaining('50%'), findsOneWidget);
    final movie = copy();
    stream.wholeDone.complete(movie.path);
    await settle(t);
    expect(opened.where((s) => s == movie.path), hasLength(1));
    await close(t);
    expect(stream.closed, isTrue);
  });
  testWidgets('the beveled language menu supports pointer selection and closes after switching subtitles', (t) async {
    engine = FakeVideoEngine(
      tracks: const VideoTracks(
        subtitles: [MediaTrack(id: 'fr', kind: TrackKind.subtitle, language: 'fr')],
      ),
    );
    await open(t, const VideoScreen(path: 'clip', desk: true));
    await t.tap(find.bySemanticsLabel('Audio and subtitles'));
    await settle(t);
    final french = find.bySemanticsLabel('French');
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(400, 300));
    await mouse.moveTo(t.getCenter(french));
    await t.pump();
    await mouse.removePointer();
    await t.tap(french);
    await settle(t);
    expect(engine.calls, contains('subtitle fr'));
    expect(find.text('French'), findsNothing);
    await close(t);
  });

  testWidgets('Watch opens the requested file in step with a paused call, then releases its stream', (t) async {
    expect(const WatchTogetherPlugin().description, contains('Files'));
    expect(const LiveCaptionsPlugin().description, contains('speaker'));
    expect(const WatchTogetherPlugin().pitch, contains('call'));
    expect(const LiveCaptionsPlugin().pitch, contains('device'));
    final voice = Voice.instance;
    final session = crowdSession(2);
    final watch = WatchTogether.instance..followSession(session);
    final store = _Store(), previous = FilesStore.instance;
    final channels = voice.own;
    final room = VoiceChannel(seed: 'af' * 32, name: 'Videos', kind: SpaceKind.files);
    final file = SpaceFile(
      id: 'ab' * 16,
      name: 'Club.mkv',
      size: 2000,
      mime: 'video/x-matroska',
      sha: '',
      key: Uint8List(32),
      prefix: Uint8List(8),
      by: 'p0',
      byName: 'Maya',
      at: 5,
    );
    FilesStore.instance = store;
    voice.own = [room];
    addTearDown(() {
      FilesStore.instance = previous;
      voice.own = channels;
      watch.followSession(null);
      session.dispose();
    });
    final event = Watching(file: file, space: room.seed, by: 'p0', position: const Duration(seconds: 8), playing: false, at: DateTime.now());
    session.onWatch!('p0', event.toWire());
    await pumpScreen(t, await loadSheet(t), const Center(child: WatchingLine()), AppState(), size: const Size(980, 700));
    expect(find.textContaining('Club.mkv'), findsOneWidget);
    await t.tap(find.text('Watch'));
    await settle(t);
    await settle(t);
    expect(store.requests, [(room.seed, file.id)]);
    expect(watch.here, isTrue);
    expect(engine.opened, 'local-film');
    expect(engine.value.playing, isFalse);
    expect(engine.value.position.inSeconds, 8);
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    expect(watch.watching!.playing, isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    await settle(t);
    expect(watch.here, isFalse);
    expect(store.movie.closed, isTrue);
    await t.tap(find.text('Stop'));
    await settle(t);
    expect(watch.watching, isNull);
    expect(find.text('Watch'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
}
