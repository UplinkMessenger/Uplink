import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:ghost_messaging/net/hub_carrier.dart' show RoomEvent;
import 'package:ghost_messaging/ui/calls/recording_float.dart';
import 'package:ghost_messaging/ui/calls/recording_ui.dart' show RecordingBanner, RecordingStudio, RecordingsScreen, TranscriptScreen;
import 'package:ghost_messaging/ui/calls/video_engine.dart';
import 'package:ghost_messaging/ui/calls/video_screen.dart';
import 'package:ghost_messaging/ui/space_designs/space_design.dart' show CallBanners;
import 'package:ghost_messaging/ui/space_designs/telegram.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:ghost_messaging/voice/recording_playback.dart';
import 'package:ghost_messaging/voice/scribe.dart' show SaidLine, Transcript;
import 'package:ghost_messaging/voice/voice.dart';

import '../../support/fake_video.dart';
import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';
import '../../support/spotify_stand_ins.dart' show FakeHub, FakeRoute, FakeMedia;
import '../../support/voice_files.dart';

/// The recording over the app (lib/ui/calls/recording_float.dart). Pictures in build/themes/recording.
void main() {
  test('the meter reads each voice\'s file a tenth of a second at a time, the loudest sample of each', () async {
    final dir = Directory.systemTemp.createTempSync('ghost-meter');
    addTearDown(() => dir.deleteSync(recursive: true));
    final f = File('${dir.path}/me.pcm');
    // Two and a half steps: silence, a step peaking at half, and half a step not yet whole.
    final d = ByteData(RecordingMeter.step * 2 * 2 + RecordingMeter.step);
    d.setInt16((RecordingMeter.step + 10) * 2, 16384, Endian.little);
    d.setInt16((RecordingMeter.step + 20) * 2, -8000, Endian.little);
    f.writeAsBytesSync(d.buffer.asUint8List());
    final m = RecordingMeter();
    await m.readAsync({'me': f.path});
    expect(m.levels['me'], [0.0, 0.5]);
    // The rest of the third step comes: it is read, and only it.
    f.writeAsBytesSync(Uint8List(RecordingMeter.step), mode: FileMode.append);
    await m.readAsync({'me': f.path, 'gone': '${dir.path}/none.pcm'});
    expect(m.levels['me'], [0.0, 0.5, 0.0]);
    expect(m.levels.containsKey('gone'), isFalse);
  });

  test('the meter says each voice now: its peak and its average power, silence once it stops, and a clip that stays', () async {
    final dir = Directory.systemTemp.createTempSync('ghost-meter-now');
    addTearDown(() => dir.deleteSync(recursive: true));
    final f = File('${dir.path}/me.pcm');
    // A window of a square wave at half scale: its peak and its RMS are both a half.
    final d = ByteData(RecordingMeter.window * 2);
    for (var i = 0; i < RecordingMeter.window; i++) {
      d.setInt16(i * 2, i.isEven ? 16384 : -16384, Endian.little);
    }
    f.writeAsBytesSync(d.buffer.asUint8List());
    final m = RecordingMeter();
    await m.readAsync({'me': f.path});
    expect(m.now['me']!.peak, closeTo(0.5, 0.001));
    expect(m.now['me']!.rms, closeTo(0.5, 0.001));
    expect(m.clipped, isEmpty);
    // Nothing more written: the voice has stopped, and its meter falls to nothing.
    await m.readAsync({'me': f.path});
    expect(m.now['me'], (peak: 0.0, rms: 0.0));
    // A sample at the top: clipped, and still so after quieter sound, until cleared.
    final loud = ByteData(RecordingMeter.window * 2)..setInt16(100, 32767, Endian.little);
    f.writeAsBytesSync(loud.buffer.asUint8List(), mode: FileMode.append);
    await m.readAsync({'me': f.path});
    expect(m.clipped, {'me'});
    f.writeAsBytesSync(Uint8List(RecordingMeter.window * 2), mode: FileMode.append);
    await m.readAsync({'me': f.path});
    expect(m.now['me']!.peak, 0);
    expect(m.clipped, {'me'});
    m.clearClip('me');
    expect(m.clipped, isEmpty);
  });

  test('the mixer keeps each change with its moment: a fader, a mute, and a solo that takes the others out', () {
    final mix = RecordingMix();
    expect(mix.gain('a'), 1);
    expect(mix.points('a'), isEmpty);
    mix.setFader('a', 0.5, 48000);
    // Dragged on in the same moment: one point, the last value.
    mix.setFader('a', 0.25, 48000);
    expect(mix.points('a'), [(sample: 48000, gain: 0.25)]);
    mix.setFader('a', 9, 96000);
    expect(mix.fader('a'), RecordingMix.most, reason: 'held to +6 dB');
    mix.setMuted('a', true, 144000);
    expect(mix.gain('a'), 0);
    expect(mix.fader('a'), RecordingMix.most, reason: 'the fader stays where it was under the mute');
    mix.setMuted('a', false, 192000);
    expect(mix.points('a').map((p) => p.gain), [0.25, 2.0, 0.0, 2.0]);
    // A solo moves the others: b and c leave the mix, and come back when it ends.
    mix.setSolo('b', true, 240000, among: ['a', 'b', 'c']);
    expect([mix.gain('a'), mix.gain('b'), mix.gain('c')], [0.0, 1.0, 0.0]);
    expect(mix.points('b'), isEmpty, reason: 'b itself is as it was');
    expect(mix.points('c'), [(sample: 240000, gain: 0.0)]);
    mix.setSolo('b', false, 288000, among: ['a', 'b', 'c']);
    expect(mix.points('c'), [(sample: 240000, gain: 0.0), (sample: 288000, gain: 1.0)]);
    expect(mix.gainAt('c', 250000), 0);
    expect(mix.gainAt('c', 300000), 1);
    expect(mix.gainAt('a', 0), 1, reason: 'as recorded before its first change');
  });

  test('the mix follows the faders as they were moved, with no click at a change; each voice\'s own file is untouched', () async {
    final dir = Directory.systemTemp.createTempSync('ghost-mix-gain');
    addTearDown(() => dir.deleteSync(recursive: true));
    // Two voices, three seconds each, steady at 8000 and 4000.
    File steady(String name, int value) {
      final d = ByteData(48000 * 3 * 2);
      for (var i = 0; i < 48000 * 3; i++) {
        d.setInt16(i * 2, value, Endian.little);
      }
      return File('${dir.path}/$name.pcm')..writeAsBytesSync(d.buffer.asUint8List());
    }

    final a = steady('a', 8000), b = steady('b', 4000);
    final before = a.readAsBytesSync();
    // a: halved from the first second, muted from the second (across a block's edge). b: as recorded.
    await core.mixVoices(voices: [
      (path: a.path, gains: const [(sample: 48000, gain: 0.5), (sample: 96000, gain: 0.0)], alone: null),
      (path: b.path, gains: const [], alone: null),
    ], header: 0, out: '${dir.path}/mix.pcm');
    final d = ByteData.sublistView(File('${dir.path}/mix.pcm').readAsBytesSync());
    int at(int sample) => d.getInt16(sample * 2, Endian.little);
    expect(d.lengthInBytes, 48000 * 3 * 2);
    expect(at(100), 12000, reason: 'both as recorded');
    expect(at(47999), 12000);
    expect(at(48000 + 2000), 8000, reason: 'a at half, b whole');
    expect(at(96000 + 2000), 4000, reason: 'a out of the mix');
    expect(at(48000 * 3 - 1), 4000);
    // Reached over a hundredth of a second, never a step: no two samples differ by more than a few.
    var jump = 0;
    for (var i = 1; i < 48000 * 3; i++) {
      jump = math.max(jump, (at(i) - at(i - 1)).abs());
    }
    expect(jump, lessThan(64));
    expect(a.readAsBytesSync(), before);
    // With no gains it is the plain sum.
    await core.mixVoices(voices: [for (final f in [a, b]) (path: f.path, gains: const [], alone: null)], header: 0, out: '${dir.path}/plain.pcm');
    expect(ByteData.sublistView(File('${dir.path}/plain.pcm').readAsBytesSync()).getInt16(100000 * 2, Endian.little), 12000);
  });

  for (final (size, at) in [('phone', const Size(412, 892)), ('wide', const Size(1100, 760))]) {
    for (final dark in [false, true]) {
      testWidgets('Mixer opens the tracks as a timeline in a drawer filling the window ($size, ${dark ? 'dark' : 'light'})', (tester) async {
        final rec = CallRecorder.standing(
          names: {'me': 'Matt', 'a1b2c3d4': 'Maya Chen', 'e5f6a7b8': 'Theo', 'c9d0e1f2': 'Sam Ortiz'},
          since: DateTime.now().subtract(const Duration(seconds: 47)),
          left: {'c9d0e1f2'},
          markers: [21.5],
        );
        rec.meter.seed({
          'me': _speech(470, seed: 1),
          'a1b2c3d4': _speech(470, seed: 2, from: 40),
          'e5f6a7b8': _speech(470, seed: 3, quiet: true),
          'c9d0e1f2': _speech(230, seed: 4),
        }, live: {
          'me': (peak: 0.62, rms: 0.31),
          'a1b2c3d4': (peak: 0.34, rms: 0.16),
          'e5f6a7b8': (peak: 0.99, rms: 0.5),
          'c9d0e1f2': (peak: 0, rms: 0),
        }, clipping: {'e5f6a7b8'});
        final sheet = await loadSheet(tester);
        await pumpScreen(
          tester,
          sheet,
          Builder(builder: (context) => GestureDetector(key: const ValueKey('open-mixer'), behavior: HitTestBehavior.opaque, onTap: () => showRecordingMixer(context, recorder: rec), child: const SizedBox.expand())),
          AppState()..set('theme', dark ? 'dark' : 'light'),
          size: at,
        );
        // Nothing floats over the app while recording: the banner's Mixer opens the drawer (recording_ui.dart).
        expect(find.byKey(const ValueKey('recording-float')), findsNothing);
        await tester.tap(find.byKey(const ValueKey('open-mixer')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        final drawer = find.byKey(const ValueKey('recording-drawer'));
        expect(drawer, findsOneWidget);
        expect(tester.getSize(drawer), at, reason: 'the whole window');
        // The timeline: a header per track (the mix first) and the lanes.
        expect(find.byKey(const ValueKey('recording-timeline')), findsOneWidget);
        for (final k in ['*mix', 'me', 'a1b2c3d4', 'e5f6a7b8', 'c9d0e1f2']) {
          expect(find.byKey(ValueKey('recording-track-$k')), findsOneWidget, reason: k);
        }
        expect(find.text('Left'), findsOneWidget, reason: 'Sam left: their track keeps what it has');
        expect(find.text('A1'), findsOneWidget);
        // Every track has its meter; a voice has mute and solo, the mix has neither.
        for (final k in ['*mix', 'me', 'a1b2c3d4']) {
          expect(find.byKey(ValueKey('recording-lane-meter-$k')), findsOneWidget, reason: k);
        }
        expect(find.byKey(const ValueKey('recording-lane-mute-*mix')), findsNothing);
        // Maya muted in the mix: said to the recorder, and her lane's M is lit (the picture).
        await tester.tap(find.byKey(const ValueKey('recording-lane-mute-a1b2c3d4')));
        await tester.pump(const Duration(milliseconds: 100));
        expect(rec.mix.muted('a1b2c3d4'), isTrue);
        expect(rec.mix.gain('a1b2c3d4'), 0);
        expect(rec.mix.points('a1b2c3d4').single.gain, 0);
        // A moment marked: a flag on the ruler, kept by the recorder.
        // The recorder uses wall time, including the time spent loading assets and drawing the mixer.
        double elapsed() => DateTime.now().difference(rec.since!).inMilliseconds / 1000;
        final beforeTap = elapsed();
        await tester.tap(find.byKey(const ValueKey('recording-mark')));
        await tester.pump(const Duration(milliseconds: 100));
        expect(rec.markers, hasLength(2));
        expect(rec.markers.last, inInclusiveRange(beforeTap, elapsed()));
        await _keep(tester, '$size-timeline-${dark ? 'dark' : 'light'}');
        // The mixer: a strip per track, a fader per voice.
        await tester.tap(find.byKey(const ValueKey('recording-view')));
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byKey(const ValueKey('recording-mixer')), findsOneWidget);
        expect(find.byKey(const ValueKey('recording-lanes')), findsNothing);
        expect(find.byKey(const ValueKey('recording-strip-*mix')), findsOneWidget);
        expect(find.byKey(const ValueKey('recording-fader-*mix')), findsNothing, reason: 'the mix is what the faders make');
        final fader = find.byKey(const ValueKey('recording-fader-me'));
        expect(fader, findsOneWidget);
        expect(tester.widget<Text>(find.byKey(const ValueKey('recording-gain-me'))).data, '0.0');
        // Dragged down, Matt is quieter in the mix; up past the notch, louder; pressed twice, as recorded again.
        await tester.drag(fader, const Offset(0, 60));
        await tester.pump(const Duration(milliseconds: 100));
        expect(rec.mix.fader('me'), lessThan(1));
        expect(rec.mix.points('me'), isNotEmpty);
        final quiet = rec.mix.fader('me');
        // Far enough to reach the head of a fader of any height (the drawer fills the window).
        await tester.drag(fader, const Offset(0, -1200));
        await tester.pump(const Duration(milliseconds: 100));
        expect(rec.mix.fader('me'), greaterThan(quiet));
        expect(tester.widget<Text>(find.byKey(const ValueKey('recording-gain-me'))).data, '+6.0', reason: 'the strip says what the fader is at');
        // The "Marked" toast gone first: in the drawer the strips reach the window's foot, where it shows.
        await tester.pump(const Duration(seconds: 8));
        await tester.pump(const Duration(milliseconds: 600));
        await tester.tap(find.byKey(const ValueKey('recording-solo-e5f6a7b8')));
        await tester.pump(const Duration(milliseconds: 100));
        expect(rec.mix.gain('me'), 0, reason: 'Theo soloed: the others are out of the mix');
        expect(rec.mix.gain('e5f6a7b8'), 1);
        await _keep(tester, '$size-mixer-${dark ? 'dark' : 'light'}');
        await tester.tap(find.byKey(const ValueKey('recording-solo-e5f6a7b8')));
        await tester.pump(const Duration(milliseconds: 100));
        expect(rec.mix.gain('me'), greaterThan(0));
        // Back to the timeline.
        await tester.tap(find.byKey(const ValueKey('recording-view')));
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byKey(const ValueKey('recording-lanes')), findsOneWidget);
        // Closed, the app as it was.
        await tester.tap(find.byKey(const ValueKey('recording-collapse')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byKey(const ValueKey('recording-drawer')), findsNothing);
        expect(find.byKey(const ValueKey('open-mixer')), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  // The pictures on gogho.st/docs/record-call: a call of eight on a computer, in both themes, kept in
  // build/themes/recording/docs-*.png, made into website/public/shots/record-*.webp. The drawer is drawn dark in either theme.
  for (final dark in [true]) {
    testWidgets('the docs\' pictures: the timeline and the mixer of a call of eight (${dark ? 'dark' : 'light'})', (tester) async {
      await tester.runAsync(_fonts);
      const people = {
        'me': 'Matt', 'a1b2c3d4': 'Maya Chen', 'e5f6a7b8': 'Theo', 'c9d0e1f2': 'Sam Ortiz',
        'b3c4d5e6': 'Priya', 'f7a8b9c0': 'Jonah Reyes', 'd1e2f3a4': 'Lena', 'a5b6c7d8': 'Kofi Mensah',
      };
      final rec = CallRecorder.standing(
        names: people,
        since: DateTime.now().subtract(const Duration(minutes: 3, seconds: 12)),
        markers: [38.0, 121.5],
      );
      final ids = people.keys.toList();
      rec.meter.seed({
        for (var i = 0; i < ids.length; i++)
          ids[i]: _speech(1920, seed: 11 + i, from: i == 5 ? 260 : (i == 7 ? 90 : 0), quiet: i == 2 || i == 6),
      }, live: {
        'me': (peak: 0.58, rms: 0.29),
        'a1b2c3d4': (peak: 0.41, rms: 0.2),
        'e5f6a7b8': (peak: 0.12, rms: 0.05),
        'c9d0e1f2': (peak: 0.72, rms: 0.37),
        'b3c4d5e6': (peak: 0.05, rms: 0.02),
        'f7a8b9c0': (peak: 0.33, rms: 0.15),
        'd1e2f3a4': (peak: 0.27, rms: 0.12),
        'a5b6c7d8': (peak: 0.49, rms: 0.24),
      });
      // A mix being set: Sam brought down, Theo and Lena up, Kofi muted.
      rec.mix.setFader('c9d0e1f2', 0.6, 48000 * 60);
      rec.mix.setFader('e5f6a7b8', 0.88, 48000 * 70);
      rec.mix.setFader('d1e2f3a4', 0.82, 48000 * 80);
      rec.mix.setMuted('a5b6c7d8', true, 48000 * 150);
      final sheet = await loadSheet(tester);
      await pumpScreen(
        tester,
        sheet,
        Builder(builder: (context) => GestureDetector(key: const ValueKey('open-mixer'), behavior: HitTestBehavior.opaque, onTap: () => showRecordingMixer(context, recorder: rec), child: const SizedBox.expand())),
        AppState()..set('theme', dark ? 'dark' : 'light'),
        size: const Size(1280, 624),
      );
      await tester.tap(find.byKey(const ValueKey('open-mixer')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      for (final k in ids) {
        expect(find.byKey(ValueKey('recording-track-$k')), findsOneWidget, reason: k);
      }
      await _keep(tester, 'docs-timeline-${dark ? 'dark' : 'light'}');
      await tester.tap(find.byKey(const ValueKey('recording-view')));
      await tester.pump(const Duration(milliseconds: 200));
      for (final k in ids) {
        expect(find.byKey(ValueKey('recording-strip-$k')), findsOneWidget, reason: k);
      }
      await _keep(tester, 'docs-mixer-${dark ? 'dark' : 'light'}');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  test('a saved recording\'s track decoded at another rate or in stereo becomes 48 kHz mono; its waveform and level read from it', () async {
    final dir = Directory.systemTemp.createTempSync('ghost-playback');
    addTearDown(() => dir.deleteSync(recursive: true));
    // A second of stereo at 24 kHz: left at 0.5, right at 0.25.
    final raw = ByteData(24000 * 2 * 2);
    for (var i = 0; i < 24000; i++) {
      raw.setInt16(i * 4, 16384, Endian.little);
      raw.setInt16(i * 4 + 2, 8192, Endian.little);
    }
    File('${dir.path}/t.raw').writeAsBytesSync(raw.buffer.asUint8List());
    final wave = await core.voiceWav(raw: '${dir.path}/t.raw', rate: 24000, channels: 2, wav: '${dir.path}/t.wav');
    expect(wave.peaks, List.filled(10, 0.375));
    // A second at 48 kHz, one channel, the two averaged.
    final voice = Uint8List.sublistView(Int16List(48000)..fillRange(0, 48000, 12288));
    expect(File('${dir.path}/t.wav').readAsBytesSync(), wavOf(voice));
    final f = File('${dir.path}/t.wav').openSync();
    addTearDown(f.closeSync);
    expect(levelAt(f, 24000, header: 44), (peak: 0.375, rms: 0.375));
    expect(levelAt(f, 96000, header: 44), (peak: 0.0, rms: 0.0), reason: 'past its end');
  });

  test('a recording mixed again in the mixer is kept with the one it came from', () {
    final r = Recording(id: 'rec2', path: '/x.mp4', space: 'general', at: DateTime(2026, 11, 21), seconds: 60, people: const ['Matt', 'Maya'], mixedFrom: 'rec1');
    final back = Recording.fromJson(r.toJson())!;
    expect(back.mixedFrom, 'rec1');
    expect(Recording.fromJson({...r.toJson()}..remove('from'))!.mixedFrom, isNull);
  });

  for (final (size, at) in [('phone', const Size(412, 892)), ('wide', const Size(1100, 760))]) {
    testWidgets('a saved recording opens in the timeline and the mixer, to play and mix again ($size)', (tester) async {
      final r = Recording(id: 'rec-saved', path: '/none.mp4', space: 'general', at: DateTime(2026, 11, 21, 14, 5), seconds: 47, people: const ['Matt', 'Maya Chen', 'Theo'], markers: const [21.5]);
      final p = RecordingPlayback.standing(r, levels: {
        'v1': _speech(470, seed: 1),
        'v2': _speech(470, seed: 2, from: 40),
        'v3': _speech(470, seed: 3, quiet: true),
      }, atSecond: 12.4, now: {'v1': (peak: 0.5, rms: 0.25), 'v2': (peak: 0.3, rms: 0.12), 'v3': (peak: 0.05, rms: 0.02)});
      addTearDown(p.dispose);
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, RecordingPlaybackDrawer(recording: r, playback: p), AppState()..set('theme', 'dark'), size: at);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('recording-timeline')), findsOneWidget);
      for (final k in ['*mix', 'v1', 'v2', 'v3']) {
        expect(find.byKey(ValueKey('recording-track-$k')), findsOneWidget, reason: k);
      }
      // Played, not recorded: Play and Save mix in place of the red dot and Stop; nothing to mark.
      expect(find.byKey(const ValueKey('recording-play')), findsOneWidget);
      expect(find.byKey(const ValueKey('recording-save-mix')), findsOneWidget);
      expect(find.byKey(const ValueKey('recording-stop')), findsNothing);
      expect(find.byKey(const ValueKey('recording-mark')), findsNothing);
      expect(tester.widget<Text>(find.byKey(const ValueKey('recording-timecode'))).data, contains('12'), reason: 'the time is the playhead\'s');
      // Pressed on the lanes: the playhead goes there.
      final lanes = find.byKey(const ValueKey('recording-lanes'));
      await tester.tapAt(tester.getTopLeft(lanes) + const Offset(48, 60));
      await tester.pump(const Duration(milliseconds: 100));
      expect(p.at, closeTo(2, 0.2), reason: 'two seconds in at 24 points a second');
      // Maya muted in the mix.
      await tester.tap(find.byKey(const ValueKey('recording-lane-mute-v2')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(p.mix.gain('v2'), 0);
      await _keep(tester, 'saved-$size-timeline');
      // The mixer: a fader per voice moves that voice in what is heard.
      await tester.tap(find.byKey(const ValueKey('recording-view')));
      await tester.pump(const Duration(milliseconds: 200));
      final fader = find.byKey(const ValueKey('recording-fader-v1'));
      expect(fader, findsOneWidget);
      await tester.drag(fader, const Offset(0, 60));
      await tester.pump(const Duration(milliseconds: 100));
      expect(p.mix.fader('v1'), lessThan(1));
      await _keep(tester, 'saved-$size-mixer');
      await tester.tap(find.byKey(const ValueKey('recording-view')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('the drawer closes by itself a moment after the recording ends', (tester) async {
    final rec = CallRecorder.standing(names: {'me': 'Matt'}, since: DateTime.now().subtract(const Duration(seconds: 5)));
    final sheet = await loadSheet(tester);
    await pumpScreen(
      tester,
      sheet,
      Builder(builder: (context) => GestureDetector(key: const ValueKey('open-mixer'), behavior: HitTestBehavior.opaque, onTap: () => showRecordingMixer(context, recorder: rec), child: const SizedBox.expand())),
      AppState(),
    );
    await tester.tap(find.byKey(const ValueKey('open-mixer')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('recording-drawer')), findsOneWidget);
    rec.endForTest();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey('recording-drawer')), findsOneWidget, reason: 'still there while the saved toast shows');
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('recording-drawer')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Chat and Studio share a pane while video and the recording stay mounted', (tester) async {
    addTearDown(tester.view.reset);
    final h = await SpaceHarness.load(tester);
    final rec = CallRecorder.standing(names: {'me': 'Jordan', 'a': 'Maya'}, since: DateTime.now().subtract(const Duration(seconds: 46)));
    rec.meter.seed({'me': _speech(460, seed: 1), 'a': _speech(460, seed: 2)});
    final call = h.call(chatBelow: true);
    final page = RecordingStudio(preview: rec, onPreviewStop: rec.endForTest,
        chat: const Text('Messages here'), child: TelegramCall(call: call));
    for (final size in [SpaceHarness.computer, const Size(360, 700), const Size(840, 510)]) {
      await h.shoot(tester, page, 'studio-${size.width}', size: size, dark: true, dir: '../build/themes/recording');
      final video = find.byType(TelegramCall);
      final original = tester.getRect(video);
      final panel = tester.getRect(find.byKey(const ValueKey('recording-studio')));
      expect(panel.overlaps(original), isFalse);
      expect(panel.top, greaterThanOrEqualTo(original.bottom));
      expect(panel.width, original.width);
      expect(find.byKey(const ValueKey('recording-lanes')), findsOneWidget);
      expect(find.text('Messages here'), findsNothing);
      await tester.tap(find.text('Chat').first);
      await tester.pump();
      expect(find.text('Messages here'), findsOneWidget);
      expect(find.byKey(const ValueKey('recording-lanes')), findsNothing);
      expect(tester.getRect(video), original);
      await tester.tap(find.text('Studio'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('recording-view')));
      await tester.pump();
      expect(find.byType(MixerView), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('recording-view')));
      await tester.pump();
      expect(rec.recording, isNotNull);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the live studio has Mixer beside Stop, and Mixer opens the drawer', (tester) async {
    final v = Voice.instance;
    v.session = VoiceSession(channel: VoiceChannel.make('Lounge'), route: _NoRoute(), media: _NoMedia(), name: 'Matt')..recording = 'rec-1';
    addTearDown(() => v.session = null);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const Align(alignment: Alignment.topCenter, child: RecordingBanner()), AppState());
    expect(find.byKey(const ValueKey('recording-mine')), findsOneWidget);
    expect(find.text('Mixer'), findsOneWidget);
    expect(find.text('Stop'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Mixer')).dx, lessThan(tester.getTopLeft(find.text('Stop')).dx), reason: 'Mixer first, Stop at the end');
    await tester.tap(find.text('Mixer'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('recording-drawer')), findsOneWidget);
    // Nothing is recorded on this device here, so it closes again by itself.
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('recording-drawer')), findsNothing);
  });
  // GMFB-42: a recording that takes cameras and shared screens asks for both, in the same one answer.
  testWidgets('someone else\'s recording asks for the voice, or for voice and video where it takes pictures', (tester) async {
    final v = Voice.instance;
    final hub = FakeHub(), room = VoiceChannel.make('Lounge');
    final s = v.session = VoiceSession(channel: room, route: FakeRoute(hub, 'me'), media: FakeMedia(), name: 'Matt');
    final recorder = VoiceSession(channel: room, route: FakeRoute(hub, 'kev'), media: FakeMedia(), name: 'Kevin');
    addTearDown(() => v.session = null);
    await s.join();
    await recorder.join();
    await recorder.setRecording('rec-1');
    await tester.pump();
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const Align(alignment: Alignment.topCenter, child: RecordingBanner()), AppState());
    expect(find.textContaining('Include your voice?'), findsOneWidget);
    expect(find.textContaining('recorder’s device only'), findsOneWidget);
    await tester.tap(find.text('Include me'));
    await tester.pump();
    expect(find.textContaining('your voice is in it'), findsOneWidget);
    expect(s.pictured, isEmpty, reason: 'a yes to the voice is not one to the picture');

    await recorder.setRecording('rec-2', video: true, destination: 'Band › Takes › Recordings');
    // The sender's turn ends before the recipient's packet and watch turn.
    // First deliver the new question, then draw the frame it scheduled.
    await tester.pump();
    expect(s.unanswered, ['rec-2']);
    expect(s.takesVideo('rec-2'), isTrue);
    expect(s.pictured, isEmpty);
    await tester.pump();
    expect(find.textContaining('Include your voice and video?'), findsOneWidget);
    expect(find.textContaining('current and future circle members in Band › Takes › Recordings'), findsOneWidget);
    await tester.tap(find.text('Include me'));
    await tester.pump();
    expect(find.textContaining('your voice and video are in it'), findsOneWidget);
    expect(s.pictured, {'rec-2'});
    await tester.tap(find.text('Leave me out'));
    await tester.pump();
    expect(find.textContaining('your voice and video aren\'t in it'), findsOneWidget);
    expect(find.textContaining('Band › Takes › Recordings'), findsOneWidget, reason: 'the audience stays visible before opting back in');
    expect(find.text('Include me'), findsOneWidget);
    expect(s.pictured, isEmpty);
    await recorder.leave();
    await s.leave();
  });

  // GMFB-16 (@kevin, Android 0.11.5: "Audio recording banner covers ui elements in a way that makes them unusable and
  // cannot be moved").
  testWidgets('the lines over a call move when dragged, and fold to a chip that unfolds them', (tester) async {
    final v = Voice.instance;
    v.session = VoiceSession(channel: VoiceChannel.make('Lounge'), route: _NoRoute(), media: _NoMedia(), name: 'Matt')..recording = 'rec-1';
    CallBanners.moved = null;
    CallBanners.folded = false;
    addTearDown(() {
      v.session = null;
      CallBanners.moved = null;
      CallBanners.folded = false;
    });
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const Stack(children: [SizedBox.expand(), CallBanners(top: 110, children: [RecordingBanner()])]), AppState());
    final line = find.byKey(const ValueKey('recording-mine'));
    final before = tester.getTopLeft(line).dy;
    await tester.drag(find.byKey(const ValueKey('call-banners-grip')), const Offset(0, 300));
    await tester.pump();
    expect(tester.getTopLeft(line).dy, closeTo(before + 300, 30), reason: 'dragged down, out of the way');

    await tester.tap(find.byKey(const ValueKey('call-banners-grip')));
    await tester.pump();
    expect(line, findsNothing, reason: 'folded away');
    expect(find.byKey(const ValueKey('call-banners-folded')), findsOneWidget);
    final chip = tester.getRect(find.byKey(const ValueKey('call-banners-folded')));
    expect(chip.width, lessThan(80), reason: 'a small chip at the side, not a line across the call');

    await tester.tap(find.byKey(const ValueKey('call-banners-folded')));
    await tester.pump();
    expect(line, findsOneWidget, reason: 'unfolded again, where it was left');
    expect(tester.getTopLeft(line).dy, closeTo(before + 300, 30));
    expect(tester.takeException(), isNull);
  });
  // A plugin's line (the
  // soundboard's, the voice changer's) is listed while the plugin is on and draws nothing until it has something to
  // say; the grip and the folded chip stayed over the call after the recording had stopped.
  testWidgets('with nothing drawn in the lines over a call, neither the grip nor the chip shows', (tester) async {
    final v = Voice.instance;
    final s = VoiceSession(channel: VoiceChannel.make('Lounge'), route: _NoRoute(), media: _NoMedia(), name: 'Matt')..recording = 'rec-1';
    v.session = s;
    CallBanners.moved = null;
    CallBanners.folded = false;
    addTearDown(() {
      v.session = null;
      CallBanners.moved = null;
      CallBanners.folded = false;
    });
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const Stack(children: [SizedBox.expand(), CallBanners(top: 110, children: [RecordingBanner(), SizedBox.shrink()])]), AppState());
    await tester.pump();
    expect(find.byKey(const ValueKey('call-banners-grip')), findsOneWidget, reason: 'recording: the line and its grip');

    s.recording = null;
    s.notifyListeners();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('recording-mine')), findsNothing);
    expect(find.byKey(const ValueKey('call-banners-grip')), findsNothing, reason: 'stopped: no grip left over the call');

    s.recording = 'rec-2';
    s.notifyListeners();
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('call-banners-grip')));
    await tester.pump();
    expect(find.byKey(const ValueKey('call-banners-folded')), findsOneWidget);
    s.recording = null;
    s.notifyListeners();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('call-banners-folded')), findsNothing, reason: 'stopped while folded: the chip goes too');
    expect(tester.takeException(), isNull);
  });

  group('recording controls', () {
    final voice = Voice.instance;
    final recorder = CallRecorder.instance;
    late Directory clips;

    setUp(() {
      clips = Directory.systemTemp.createTempSync('space-recording-');
      CallRecorder.folderForTest = clips;
      voice.session = VoiceSession(channel: VoiceChannel.make('Lounge'), route: _NoRoute(), media: _NoMedia(), name: 'Maya');
    });

    tearDown(() {
      for (final r in recorder.kept.where((r) => r.path.startsWith(clips.path)).toList()) {
        recorder.delete(r);
      }
      voice.session = null;
      CallRecorder.folderForTest = null;
      clips.deleteSync(recursive: true);
    });

    Future<void> tap(WidgetTester tester, String label) async {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await settle(tester);
    }

    testWidgets('an ended preview offers a new recording while the chat stays accessible', (tester) async {
      final rec = CallRecorder.standing(names: {'me': 'Maya'}, since: DateTime.now())..endForTest();
      var started = 0;
      await pumpScreen(
        tester,
        await loadSheet(tester),
        RecordingStudio(
          preview: rec,
          onPreviewStart: () => started++,
          chat: const Text('Messages here'),
          child: const Center(child: Text('Call here')),
        ),
        AppState(),
        size: const Size(950, 840),
      );
      await tap(tester, 'Start demo recording');
      expect(started, 1);
      await tap(tester, 'Chat');
      expect(find.text('Messages here'), findsOneWidget);
      expect(find.text('Call here'), findsOneWidget);
    });

    testWidgets('a recording that could not be finalized never reports success', (tester) async {
      final session = voice.session!;
      expect(RecordingBanner.shows(session), isFalse);
      session.recording = 'lost';
      expect(RecordingBanner.shows(session), isTrue);
      await pumpScreen(tester, await loadSheet(tester), const RecordingBanner(side: true, enabled: true), AppState());
      expect(find.text('Recording Studio'), findsOneWidget);
      expect(find.text('Recording voice only'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Add marker'));
      await settle(tester);
      expect(recorder.markers, isEmpty);
      await tap(tester, 'Stop');
      expect(find.text("The recording couldn't be saved"), findsOneWidget);
      expect(find.text('Recording saved'), findsNothing);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('the studio names the destination and opens an empty recordings library', (tester) async {
      await pumpScreen(tester, await loadSheet(tester), const RecordingBanner(side: true, enabled: true), AppState());
      expect(find.text('Record audio'), findsOneWidget);
      expect(find.text('Saved on this device'), findsOneWidget);
      await tap(tester, 'Saved recordings');
      expect(tester.widget<RecordingsScreen>(find.byType(RecordingsScreen)).usagePage, 'recordings');
      expect(find.text('No recordings yet'), findsOneWidget);
    });

    testWidgets('a recording with a picture puts Play first and opens its video instead of the mixer', (tester) async {
      final engine = FakeVideoEngine();
      final previous = VideoEngine.make;
      VideoEngine.make = () => engine;
      addTearDown(() => VideoEngine.make = previous);
      final clip = File('${clips.path}/demo.mp4')..writeAsBytesSync([1, 2, 3]);
      recorder.keep(Recording(
        id: 'demo', path: clip.path, space: 'Review', at: DateTime(2026, 10, 22), seconds: 80, people: const ['Maya'], video: true,
      ));
      ListPhone(const []).install();
      await pumpScreen(tester, await loadSheet(tester), const RecordingsScreen(), AppState());
      await tester.tap(find.byKey(const ValueKey('recording-demo')));
      await settle(tester);
      expect(tester.getTopLeft(find.text('Play')).dy, lessThan(tester.getTopLeft(find.text('Open in the mixer')).dy));
      await tap(tester, 'Play');
      expect(tester.widget<VideoScreen>(find.byType(VideoScreen)).title, 'Review');
      expect(engine.opened, clip.path);
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
    });

    testWidgets('a saved recording offers its transcript and deletes both files after confirmation', (tester) async {
      final clip = File('${clips.path}/meeting.mp4')..writeAsBytesSync([1, 2, 3]);
      final text = File('${clips.path}/meeting.transcript.json');
      const transcript = Transcript(
        summary: 'Plans for Friday',
        lines: [SaidLine(who: 'Maya', start: Duration(seconds: 2), end: Duration(seconds: 3), text: 'See you there')],
      );
      text.writeAsStringSync(jsonEncode(transcript.toJson()));
      final r = Recording(
        id: 'meeting',
        path: clip.path,
        space: 'Planning',
        at: DateTime(2026, 10, 22, 13, 14),
        seconds: 80,
        people: const ['Maya'],
        markers: const [45.1],
      );
      recorder.keep(r);
      final phone = ListPhone(const [])..install();
      await pumpScreen(tester, await loadSheet(tester), const RecordingBanner(enabled: true), AppState());
      await tester.tap(find.bySemanticsLabel('Saved recordings'));
      await settle(tester);
      final row = find.byKey(const ValueKey('recording-meeting'));
      await tester.tap(row);
      await settle(tester);
      expect(find.text('Open in the mixer'), findsOneWidget);
      await tap(tester, 'Read the words');
      expect(tester.widget<TranscriptScreen>(find.byType(TranscriptScreen)).usagePage, 'recordings/transcript');
      expect(find.text('Plans for Friday'), findsOneWidget);
      expect(find.text('Maya · 0:02'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Copy the words'));
      await settle(tester);
      expect(phone.copied.single, transcript.text);
      await tester.pump(const Duration(seconds: 6));
      await settle(tester);
      Navigator.of(tester.element(find.byType(TranscriptScreen))).pop();
      await settle(tester);
      await tester.tap(row);
      await settle(tester);
      await tap(tester, 'Delete');
      expect(clip.existsSync(), isTrue);
      await tap(tester, 'Delete recording');
      expect(clip.existsSync(), isFalse);
      expect(text.existsSync(), isFalse);
      expect(find.text('No recordings yet'), findsOneWidget);
    });

    testWidgets('absent and empty transcripts have different messages', (tester) async {
      final sheet = await loadSheet(tester);
      final r = Recording(id: 'empty', path: '${clips.path}/empty.mp4', space: 'Notes', at: DateTime(2026), seconds: 1, people: const []);
      await pumpScreen(tester, sheet, TranscriptScreen(recording: r), AppState());
      expect(find.text('No words written out yet.'), findsOneWidget);
      File('${clips.path}/empty.transcript.json').writeAsStringSync(jsonEncode(const Transcript(lines: []).toJson()));
      await pumpScreen(tester, sheet, TranscriptScreen(recording: r), AppState());
      expect(find.text("Nobody's words could be made out."), findsOneWidget);
    });
  });
}

class _NoRoute implements VoiceRoute {
  @override
  String get me => 'me-id';
  @override
  Future<List<String>> join(String room, String token) async => const [];
  @override
  void leave(String room) {}
  @override
  void send(String room, Uint8List bytes) {}
  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => const Stream.empty();
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => const Stream.empty();
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
}

class _NoMedia implements VoiceMedia {
  @override
  final ValueNotifier<Map<String, double>> levels = ValueNotifier(const {});
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
  @override
  set muted(bool on) {}
  @override
  set deafened(bool on) {}
  @override
  Future<void> setVideo(bool on) async {}
  @override
  VoicePeer peer(String id, {required void Function(Map<String, dynamic> candidate) onCandidate}) => throw UnimplementedError();
  @override
  void setPeerVolume(String id, double volume) {}
  @override
  void setPeerMuted(String id, bool muted) {}
}

/// Speech's loudness by step: phrases and pauses, made up but the same each run.
List<double> _speech(int steps, {required int seed, int from = 0, bool quiet = false}) {
  final r = math.Random(seed);
  final out = <double>[];
  var talking = false;
  var left = 0;
  for (var i = 0; i < steps; i++) {
    if (left-- <= 0) {
      talking = !talking;
      left = talking ? 8 + r.nextInt(30) : 4 + r.nextInt(25);
    }
    final base = i < from ? 0.0 : (talking ? (quiet ? 0.08 : 0.25) + r.nextDouble() * (quiet ? 0.12 : 0.55) : r.nextDouble() * 0.01);
    out.add(base);
  }
  return out;
}

Future<void> _keep(WidgetTester tester, String name) async {
  final element = find.byType(WidgetsApp).evaluate().single;
  await tester.runAsync(() async {
    final image = await captureImage(element);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final file = File('build/themes/recording/$name.png');
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(png!.buffer.asUint8List());
  });
}

/// The app's fonts (as test/themes_test.dart loads them), so the docs' pictures show words.
Future<void> _fonts() async {
  Future<void> family(String name, String file) async {
    final loader = FontLoader(name)..addFont(File(file).readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
    await loader.load();
  }

  await family('Inter Variable', 'assets/fonts/InterVariable-latin.ttf');
  await family('JetBrains Mono Variable', 'assets/fonts/JetBrainsMonoVariable-latin.ttf');
  await family('Arimo', 'assets/fonts/ArimoVariable.ttf');
}
