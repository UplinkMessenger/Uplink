// A call recording's timeline, live and played back (lib/ui/calls/recording_ui.dart): seeking, markers, the mixer, stopping
// and saving. Playback and the recorder are stand-ins; the mix that is saved is really built.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/calls/recording_float.dart';
import 'package:ghost_messaging/ui/calls/recording_ui.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:ghost_messaging/voice/recording_playback.dart';

import '../../support/call_crowd.dart';
import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';

final _clip = Recording(
  id: 'test',
  path: 'sample.mp4',
  space: 'Film club',
  at: DateTime(2026),
  seconds: 120,
  people: const ['Maya'],
  markers: const [14, 62],
);
List<double> _peaks() => List.generate(1200, (i) => 0.15 + 0.06 * (i % 10));

class _Playback extends RecordingPlayback {
  _Playback() : super.standing(_clip, levels: {'v1': _peaks()});
  final saves = <Completer<Recording>>[];
  @override
  Future<Recording> save() {
    final result = Completer<Recording>();
    saves.add(result);
    return result.future;
  }
}

class _Live extends CallRecorder {
  _Live() : super.standing(names: {'me': 'Maya'}, since: DateTime.now().subtract(const Duration(minutes: 2))) {
    meter.seed({'me': _peaks()}, clipping: {'me'});
  }
  int stops = 0;
  final result = Completer<Recording?>();
  @override
  Future<Recording?> stop() async {
    stops++;
    final saved = await result.future;
    endForTest();
    return saved;
  }
}

Finder _button(String key) => find.byKey(ValueKey('recording-$key'));

void main() {
  late Directory clips;

  setUp(() {
    clips = Directory.systemTemp.createTempSync('uplink-timeline-');
    CallRecorder.folderForTest = clips;
  });

  tearDown(() {
    final recorder = CallRecorder.instance;
    for (final r in recorder.kept.where((r) => r.path.startsWith(clips.path)).toList()) {
      recorder.delete(r);
    }
    CallRecorder.folderForTest = null;
    clips.deleteSync(recursive: true);
  });

  Future<void> show(WidgetTester t, Widget page) async {
    final h = await SpaceHarness.load(t);
    await pumpScreen(t, h.sheet, page, AppState(), size: const Size(1060, 720));
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.tap(f);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pump(const Duration(seconds: 7));
    await settle(t);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  }

  testWidgets('opening a saved marker seeks to its exact time and playback can be paused and scrubbed', (t) async {
    final playback = _Playback();
    addTearDown(playback.dispose);
    final page = RecordingPlaybackDrawer(recording: _clip, playback: playback, start: const Duration(milliseconds: 12750));
    expect(page.usagePage, 'drawer/recording');
    await show(t, page);
    expect(playback.at, closeTo(12.75, 0.01));
    await tap(t, _button('play'));
    expect(playback.playing, isTrue);
    await tap(t, _button('play'));
    expect(playback.playing, isFalse);
    final lanes = _button('lanes');
    await t.drag(lanes, const Offset(-180, 0));
    await settle(t);
    await t.tapAt(t.getTopLeft(lanes) + const Offset(24, 40));
    await settle(t);
    expect(playback.at, greaterThan(5));
    await tap(t, find.bySemanticsLabel('Zoom out'));
    expect(t.takeException(), isNull);
    await close(t);
  });

  testWidgets('a mix can be saved again after failure without concurrent duplicate exports', (t) async {
    final playback = _Playback();
    addTearDown(playback.dispose);
    await show(t, RecordingPlaybackDrawer(recording: _clip, playback: playback));
    await tap(t, _button('lane-mute-v1'));
    expect(playback.mix.gain('v1'), 0);
    await tap(t, _button('save-mix'));
    expect(find.text('Saving…'), findsOneWidget);
    await tap(t, _button('save-mix'));
    expect(playback.saves, hasLength(1));
    playback.saves.single.completeError('disk full');
    await settle(t);
    expect(find.textContaining('disk full'), findsWidgets);
    expect(find.text('Save mix'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    await tap(t, _button('save-mix'));
    expect(playback.saves, hasLength(2));
    playback.saves.last.complete(_clip);
    await settle(t);
    expect(find.textContaining('Saved as a new recording'), findsWidgets);
    expect(playback.mix.gain('v1'), 0);
    await close(t);
  });

  testWidgets('the live drawer rewinds its view, returns to Live and clears a peak warning', (t) async {
    final live = _Live();
    addTearDown(live.dispose);
    final page = RecordingMixerDrawer(recorder: live);
    expect(page.usagePage, 'drawer/recording-mixer');
    await show(t, page);
    expect(live.meter.clipped, {'me'});
    await tap(t, find.bySemanticsLabel('Clipped. Clear'));
    expect(live.meter.clipped, isEmpty);
    await t.drag(_button('lanes'), const Offset(195, 0));
    await settle(t);
    await tap(t, find.text('Live'));
    expect(find.text('Live'), findsNothing);
    await close(t);
  });

  testWidgets('a marker added in Studio is retained while switching between chat and mixer', (t) async {
    final live = _Live();
    addTearDown(live.dispose);
    await show(t, RecordingStudio(preview: live, onPreviewStop: live.endForTest, chat: const Text('My draft'), child: const Text('Call')));
    await tap(t, _button('mark'));
    expect(live.markers.single, closeTo(120, 6));
    await tap(t, _button('view'));
    expect(_button('mixer'), findsOneWidget);
    await tap(t, find.text('Chat'));
    expect(find.text('My draft'), findsOneWidget);
    await tap(t, find.text('Studio'));
    expect(_button('mixer'), findsOneWidget);
    expect(live.markers, hasLength(1));
    await close(t);
  });

  for (final success in [false, true]) {
    testWidgets('the timeline stops only once and reports ${success ? "a saved take" : "a failed take"}', (t) async {
      final live = _Live();
      addTearDown(live.dispose);
      await show(t, RecordingTimeline(recorder: live, onClose: () {}));
      await tap(t, _button('stop'));
      await tap(t, _button('stop'));
      expect(find.text('Saving…'), findsOneWidget);
      expect(live.stops, 1);
      live.result.complete(success ? _clip : null);
      await settle(t);
      if (success) {
        expect(find.textContaining('Recording saved'), findsWidgets);
        await tap(t, find.text('Open'));
        expect(find.byType(RecordingsScreen), findsOneWidget);
      } else {
        expect(find.textContaining("couldn't be saved"), findsWidgets);
      }
      await close(t);
    });
  }

  testWidgets('the recording banner shows startup, the live meter, a marker and the final save result', (t) async {
    final session = crowdSession(1);
    await session.join();
    Voice.instance.session = session;
    final recorder = CallRecorder.instance;
    const channel = MethodChannel('ghost/recorder');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final start = Completer<void>();
    final stop = Completer<void>();
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'start':
          File((call.arguments as Map)['mic'] as String).writeAsBytesSync(Uint8List(96000));
          await start.future;
          return true;
        case 'stop':
          await stop.future;
          return {'me': 48000};
        case 'encode':
          File('test/fixtures/media/true.m4a').copySync((call.arguments as Map)['out'] as String);
          return true;
        case 'mux':
          final path = (call.arguments as Map)['out'] as String;
          File('test/fixtures/media/true.mp4').copySync(path);
          return path;
        default:
          return null;
      }
    });
    addTearDown(() async {
      if (!start.isCompleted) start.complete();
      if (!stop.isCompleted) stop.complete();
      await recorder.stop();
      Voice.instance.session = null;
      session.dispose();
      messenger.setMockMethodCallHandler(channel, null);
    });
    await show(t, const RecordingBanner(enabled: true, side: true));
    await tap(t, find.text('Record audio'));
    if (!CallRecorder.supported) {
      expect(find.textContaining("can't be recorded"), findsWidgets);
      expect(calls, isEmpty);
      await close(t);
      await session.leave();
      return;
    }
    expect(_button('starting'), findsOneWidget);
    start.complete();
    await settle(t);
    expect(_button('mine'), findsOneWidget);
    expect(session.recording, isNotNull);
    expect(session.recording, recorder.recording);
    expect(find.text('Me'), findsOneWidget);
    expect(find.byType(LevelMeter), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
    await tap(t, find.bySemanticsLabel('Add marker'));
    expect(recorder.markers, hasLength(1));
    expect(find.textContaining('Markers'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    await tap(t, find.text('Stop'));
    for (var i = 0; i < 50 && !calls.contains('stop'); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
    }
    await settle(t);
    expect(_button('saving'), findsOneWidget, reason: '$calls, recording ${recorder.recording}, finishing ${recorder.finishing}');
    stop.complete();
    await settle(t);
    // The real PCM mix is built on a worker isolate.
    for (var i = 0; i < 100 && recorder.finishing; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump();
    }
    await settle(t);
    expect(recorder.finishing, isFalse);
    expect(calls, containsAllInOrder(['start', 'stop', Platform.isWindows ? 'encode' : 'mux']));
    expect(recorder.kept.first.markers, hasLength(1));
    expect(session.recording, isNull);
    await tap(t, find.text('Open'));
    expect(find.byType(RecordingsScreen), findsOneWidget);
    await close(t);
    await session.leave();
  });
}
