// The two players under the video screen (lib/ui/calls/video_engine.dart): media_kit, and video_player for iPhone and the
// web. Only the decoder is made up, so opening, failing, languages and captions run the app's real code.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ui/calls/video_engine.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart' as mkv;
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import '../../support/fake_video.dart';

const _movie = 'test/fixtures/media/true.mp4';

class _Texture extends Fake implements mkv.VideoController {}

class _WaitingForStream extends Fake implements HttpClient {
  final firstBytes = Completer<HttpClientRequest>();
  Uri? requested;

  @override
  set findProxy(String Function(Uri)? value) {}
  @override
  Future<HttpClientRequest> getUrl(Uri url) {
    requested = url;
    return firstBytes.future;
  }
  @override
  void close({bool force = false}) {}
}

/// Only the native decoder is replaced. The app checks the fixture and opens it
/// through the same player and event subscriptions it uses on the desktop.
class _Decoder extends mk.PlatformPlayer {
  _Decoder() : super(configuration: const mk.PlayerConfiguration());
  final calls = <String>[];
  final opening = Completer<void>();
  final allowOpen = Completer<void>();

  @override
  Future<void> open(mk.Playable playable, {bool play = true}) async {
    calls.add('open ${(playable as mk.Media).uri} play=$play');
    opening.complete();
    await allowOpen.future;
  }

  void frame() {
    state = state.copyWith(width: 800, height: 600);
    widthController.add(800);
    heightController.add(600);
    durationController.add(const Duration(minutes: 2));
    positionController.add(const Duration(seconds: 7));
    bufferingController.add(true);
    bufferController.add(const Duration(seconds: 10));
    playingController.add(true);
  }

  void languages() {
    trackController.add(const mk.Track(audio: mk.AudioTrack('one', 'English', 'en')));
    tracksController.add(
      const mk.Tracks(
        audio: [mk.AudioTrack('auto', null, null), mk.AudioTrack('no', null, null), mk.AudioTrack('one', 'English', 'en')],
        subtitle: [
          mk.SubtitleTrack('no', null, null),
          mk.SubtitleTrack('auto', null, null),
          mk.SubtitleTrack('two', 'French', 'fr', isDefault: true),
          mk.SubtitleTrack('extra', 'Spanish', 'es', uri: true),
        ],
      ),
    );
  }

  void finish() => completedController.add(true);
  void fail() => errorController.add('no matching decoder');

  @override
  Future<void> seek(Duration duration) async => calls.add('seek ${duration.inSeconds}');
  @override
  Future<void> play() async => calls.add('play');
  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> setVolume(double volume) async => calls.add('volume $volume');
  @override
  Future<void> setAudioTrack(mk.AudioTrack track) async => calls.add('audio ${track.id}');
  @override
  Future<void> setSubtitleTrack(mk.SubtitleTrack track) async {
    calls.add('sub ${track.id}');
    trackController.add(mk.Track(subtitle: track));
  }
}

class _Mobile extends FakeVideoPlayer {
  _Mobile({this.failure = false});
  final bool failure;
  final stream = StreamController<VideoEvent>.broadcast();
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    scheduleMicrotask(() {
      if (failure) {
        stream.addError(PlatformException(code: 'decoder', message: 'unsupported video'));
      } else {
        stream.add(VideoEvent(eventType: VideoEventType.initialized, duration: const Duration(minutes: 1), size: const Size(640, 480)));
      }
    });
    return stream.stream;
  }

  @override
  Future<void> selectAudioTrack(int playerId, String trackId) async => throw PlatformException(code: 'no audio');
  @override
  Future<void> dispose(int playerId) async {
    unawaited(stream.close());
    await super.dispose(playerId);
  }
}

void main() {
  test('the desktop default can be created without opening the player', () {
    final engine = VideoEngine.defaultEngine();
    expect(engine, isA<MediaKitEngine>());
    expect(engine.value, const VideoNow());
    engine.dispose();
  });

  group('media kit', () {
    late _Decoder decoder;
    late MediaKitEngine engine;
    setUp(() {
      decoder = _Decoder();
      engine = MediaKitEngine.withFactory(() => mk.Player(platformPlayer: decoder), (_) => _Texture());
    });
    tearDown(() async {
      await engine.release();
      engine.dispose();
    });

    testWidgets('reports decoder failures even if the platform has not finished opening the file', (t) async {
      final loading = engine.open(_movie);
      await t.pump();
      expect(decoder.opening.isCompleted, isTrue);
      decoder.fail();
      await t.pump();
      expect(engine.value.error, 'no matching decoder');
      expect(engine.value.ready, isFalse);
      decoder.allowOpen.complete();
      await loading;
      expect(t.takeException(), isNull);
    });

    testWidgets('an open that never reports a duration expires', (t) async {
      decoder.allowOpen.complete();
      final loading = engine.open(_movie);
      await t.pump();
      await t.pump(const Duration(seconds: 13));
      await loading;
      expect(engine.value.error, 'it did not start');
      expect(engine.value.ready, isFalse);
    });

    testWidgets('a streamed film waits beyond the local limit but stops after twenty seconds without data', (t) async {
      final client = _WaitingForStream();
      const url = 'https://fixture.invalid/film.mp4';
      await HttpOverrides.runZoned(() async {
        final loading = engine.open(url);
        await t.pump();
        expect(client.requested, Uri.parse(url));
        await t.pump(const Duration(seconds: 19));
        expect(engine.value.error, isNull);
        await t.pump(const Duration(seconds: 1));
        await loading;
        expect(engine.value.error, 'it did not start');
        expect(decoder.opening.isCompleted, isFalse);
        client.firstBytes.completeError(const HttpException('Stream closed'));
        await t.pump();
        expect(engine.value.error, 'it did not start');
      }, createHttpClient: (_) => client);
    });

    testWidgets('release during startup stops waiting for the first frame', (t) async {
      final loading = engine.open(_movie);
      await t.pump();
      expect(decoder.opening.isCompleted, isTrue);
      var done = false;
      unawaited(loading.then((_) => done = true));
      await engine.release();
      await t.pump();
      expect(done, isTrue);
      decoder.allowOpen.complete();
      await t.pump();
      expect(engine.value, const VideoNow());
    });

    test('reads tracks and buffer events, switches languages and restarts from the end', () async {
      expect(engine.view(), isA<SizedBox>());
      final loading = engine.open(_movie);
      await decoder.opening.future;
      expect(decoder.calls.single, endsWith('true.mp4 play=false'));
      decoder.frame();
      decoder.languages();
      decoder.allowOpen.complete();
      await loading;
      await Future<void>.delayed(Duration.zero);
      expect(engine.view(), isA<mkv.Video>());
      final now = engine.value;
      expect(now.ready, isTrue);
      expect(now.playing, isTrue);
      expect(now.buffering, isTrue);
      expect(now.buffered.inSeconds, 10);
      expect(now.position.inSeconds, 7);
      expect(now.aspect, 4 / 3);
      expect({now, now.copyWith()}, hasLength(1));
      expect(now.tracks.audio.single.language, 'en');
      expect(now.tracks.audioOn, 'one');
      expect(now.tracks.subtitles.map((s) => s.id), ['two', 'extra']);
      expect(now.tracks.subtitles.last.external, isTrue);
      expect(now.tracks.subtitleOn, 'two');
      await engine.chooseAudio('missing');
      await engine.chooseSubtitle('missing');
      await engine.chooseAudio('one');
      await engine.chooseSubtitle('extra');
      await Future<void>.delayed(Duration.zero);
      expect(engine.value.tracks.subtitleOn, 'extra');
      await engine.chooseSubtitle(null);
      await engine.setVolume(0.4);
      await engine.pause();
      await engine.seek(const Duration(seconds: 11));
      decoder.fail();
      decoder.finish();
      await Future<void>.delayed(Duration.zero);
      expect(engine.value.error, isNull);
      expect(engine.value.tracks.subtitleOn, isNull);
      expect(engine.value.ended, isTrue);
      await engine.play();
      expect(decoder.calls.skip(1), ['audio one', 'sub extra', 'sub no', 'volume 40.0', 'pause', 'seek 11', 'seek 0', 'play']);
      await engine.release();
      expect(engine.view(), isA<SizedBox>());
      await engine.play();
      expect(decoder.calls.where((c) => c == 'play'), hasLength(1));
    });
  });

  group('mobile', () {
    late VideoPlayerEngine engine;
    late VideoPlayerPlatform old;
    setUp(() {
      old = VideoPlayerPlatform.instance;
      engine = VideoPlayerEngine();
    });
    tearDown(() async {
      await engine.release();
      engine.dispose();
      VideoPlayerPlatform.instance = old;
    });

    test('a missing file never reaches the decoder', () async {
      final mobile = _Mobile();
      VideoPlayerPlatform.instance = mobile;
      await engine.open('test/fixtures/media/missing.mp4');
      expect(engine.value.error, contains('missing.mp4'));
      expect(engine.value.ready, isFalse);
      expect(mobile.stream.hasListener, isFalse);
      await mobile.stream.close();
    });

    test('an initialization error leaves no playable video', () async {
      VideoPlayerPlatform.instance = _Mobile(failure: true);
      await engine.open(_movie);
      expect(engine.value.error, contains('unsupported video'));
      expect(engine.value.ready, isFalse);
    });

    testWidgets('seeks within the current buffer and displays local SRT and VTT captions', (t) async {
      final mobile = _Mobile();
      VideoPlayerPlatform.instance = mobile;
      final folder = Directory.systemTemp.createTempSync('uplink-video-');
      addTearDown(() => folder.deleteSync(recursive: true));
      final srt = File('${folder.path}/movie.en.srt')..writeAsStringSync('1\n00:00:01,000 --> 00:00:05,000\nWelcome\n\n');
      final vtt = File('${folder.path}/movie.fr.vtt')..writeAsStringSync('WEBVTT\n\n00:00:01.000 --> 00:00:05.000\nBonjour\n\n');
      await t.runAsync(() async {
        final discovered = Completer<void>();
        void tracksRead() {
          if (!engine.value.tracks.innerSubtitles && !discovered.isCompleted) discovered.complete();
        }

        engine.addListener(tracksRead);
        await engine.open(_movie);
        await discovered.future.timeout(const Duration(seconds: 5));
        engine.removeListener(tracksRead);
      });
      await engine.seek(const Duration(seconds: 3));
      mobile.stream.add(
        VideoEvent(
          eventType: VideoEventType.bufferingUpdate,
          buffered: [
            DurationRange(Duration.zero, const Duration(seconds: 1)),
            DurationRange(const Duration(seconds: 2), const Duration(seconds: 7)),
            DurationRange(const Duration(seconds: 11), const Duration(seconds: 18)),
          ],
        ),
      );
      await t.pump();
      expect(engine.value.buffered.inSeconds, 7);
      await engine.chooseAudio('missing');
      expect(engine.value.tracks.audioOn, isNull);
      await t.runAsync(() => engine.chooseSubtitle(srt.path));
      await t.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: engine.view()));
      expect(find.text('Welcome'), findsOneWidget);
      await t.runAsync(() => engine.chooseSubtitle(vtt.path));
      await t.pump();
      expect(find.text('Bonjour'), findsOneWidget);
      await t.runAsync(() => engine.chooseSubtitle('${folder.path}/absent.srt'));
      expect(engine.value.tracks.subtitleOn, vtt.path);
      await engine.seek(const Duration(seconds: 10));
      await t.pump();
      expect(find.text('Bonjour'), findsNothing);
      await engine.chooseSubtitle(null);
      expect(engine.value.tracks.subtitleOn, isNull);
      await t.pumpWidget(const SizedBox());
      await t.runAsync(engine.release);
    });
  });
}
