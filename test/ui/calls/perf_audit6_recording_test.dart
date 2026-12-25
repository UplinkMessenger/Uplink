import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/calls/recording_float.dart';
import 'package:ghost_messaging/ui/calls/recording_ui.dart' show RecordingStudio;
import 'package:ghost_messaging/ui/calls/voice.dart' show VoiceRecorder;
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:ghost_messaging/voice/recording_playback.dart';

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';

// The front-end performance audit of 2026-12-21, batch "recording": what a call's recording costs while it is made
// and while a kept one plays, counted (widgets built, paintings, text painters, calls to the disk). Each measurement
// prints `PERF|<finding>|<what>|<number>|<unit>`; the few that are timings say so.

void _perf(String id, String what, Object n, String unit) {
  // ignore: avoid_print
  print('PERF|$id|$what|$n|$unit');
}

/// Frames really drawn: a pump draws one only where something asked for it.
int _frames = 0;
bool _countingFrames = false;
void _countFrames(WidgetTester t) {
  if (_countingFrames) return;
  _countingFrames = true;
  t.binding.addPersistentFrameCallback((_) => _frames++);
}

const _people = {'me': 'Matt', 'a1b2c3d4': 'Maya Chen', 'e5f6a7b8': 'Theo', 'c9d0e1f2': 'Sam Ortiz'};

/// How loud voice [i] is in step [s] of the waveform: up and down, the same every run.
double _loud(int s, int i) => 0.08 + 0.7 * ((s * 37 + i * 53) % 97) / 97;

/// A recording's meter, counting who starts to listen to it.
class _Meter extends RecordingMeter {
  int listened = 0;
  bool get heard => hasListeners;

  @override
  void addListener(VoidCallback listener) {
    listened++;
    super.addListener(listener);
  }
}

/// A call of four being recorded for two minutes already, with no call.
class _Desk extends CallRecorder {
  /// [steps] of every voice's waveform there already, but for those in [left], who have none yet.
  _Desk({int steps = 1200, Set<String> left = const {}}) : super.standing(names: _people, since: DateTime.now(), left: left) {
    for (final (i, k) in _people.keys.indexed) {
      if (!left.contains(k)) waves[k] = [for (var s = 0; s < steps; s++) _loud(s, i)];
    }
    meter.seed(waves);
  }

  final _meter = _Meter();
  @override
  _Meter get meter => _meter;

  /// How long it has recorded: a twentieth of a second more at every look, however fast the test itself runs.
  Duration ran = const Duration(seconds: 120);
  @override
  DateTime? get since => DateTime.now().subtract(ran);
  final waves = <String, List<double>>{};
  int looks = 0;

  /// What the recorder's timer does twenty times a second (CallRecorder's `_metering`): every voice's level has moved,
  /// and at every other look a tenth of a second more is in the waveforms, added to the same lists.
  void look() {
    looks++;
    ran += const Duration(milliseconds: 50);
    if (looks.isEven) {
      for (final (i, w) in waves.values.indexed) {
        w.add(_loud(w.length, i));
      }
    }
    say({for (final (i, k) in _people.keys.indexed) k: 0.1 + 0.8 * ((looks * 29 + i * 17) % 41) / 41});
  }

  /// What someone is called now, where it is not what they were called when it began.
  final called = <String, String>{};
  @override
  List<({String key, String name, bool live})> get tracks => [for (final tr in super.tracks) (key: tr.key, name: called[tr.key] ?? tr.name, live: tr.live)];

  /// Every voice as loud as [peaks] has it, with nothing more written; those in [clipping] too loud.
  void say(Map<String, double> peaks, {Set<String> clipping = const {}}) =>
      meter.seed(waves, live: {for (final e in peaks.entries) e.key: (peak: e.value, rms: e.value / 2)}, clipping: {...meter.clipped, ...clipping});
}

/// A kept recording being played, with no player: [follow] does what its clock does twenty-five times a second.
class _Played extends RecordingPlayback {
  _Played()
      : super.standing(
          Recording(id: 'rec-saved', path: '/none.mp4', space: 'general', at: DateTime(2026, 12, 21), seconds: 120, people: const ['Matt', 'Maya Chen', 'Theo', 'Sam Ortiz']),
          levels: {for (var i = 0; i < 4; i++) 'v${i + 1}': [for (var s = 0; s < 1200; s++) _loud(s, i)]},
          atSecond: 10,
        );
  int follows = 0;

  void follow() {
    follows++;
    position += RecordingPlayback.rate ~/ 25;
    meter.at({for (var i = 0; i < 4; i++) keys[i]: (peak: _loud(follows, i), rms: _loud(follows, i) / 2)});
    notifyListeners();
  }
}

/// What was built under the timeline and painted on the whole page while [_count] ran.
class _Counts {
  int built = 0, painted = 0;
  final builtBy = <String, int>{}, paintedBy = <String, int>{};

  /// Builds of the widget named [type], paintings by the painter named so (both are the library's own, so by name).
  int builds(String type) => builtBy[type] ?? 0;
  int paints(String painter) => paintedBy[painter] ?? 0;
}

Future<_Counts> _count(Type under, Future<void> Function() during) async {
  final c = _Counts();
  debugOnRebuildDirtyWidget = (e, _) {
    var inside = e.widget.runtimeType == under;
    if (!inside) {
      e.visitAncestorElements((a) {
        inside = a.widget.runtimeType == under;
        return !inside;
      });
    }
    if (!inside) return;
    c.built++;
    c.builtBy.update('${e.widget.runtimeType}', (n) => n + 1, ifAbsent: () => 1);
  };
  debugOnProfilePaint = (r) {
    c.painted++;
    if (r is RenderCustomPaint && r.painter != null) c.paintedBy.update('${r.painter.runtimeType}', (n) => n + 1, ifAbsent: () => 1);
  };
  try {
    await during();
  } finally {
    debugOnRebuildDirtyWidget = null;
    debugOnProfilePaint = null;
  }
  return c;
}

Finder _part(String name) => find.byKey(ValueKey('recording-$name'));

/// The time as the panel says it, what the lanes' painter was last given, and an M or S (both the library's own, so
/// asked by name).
String _time(WidgetTester t) => t.widget<Text>(_part('timecode')).data!;
dynamic _lanes(WidgetTester t) => t.widget<CustomPaint>(_part('lanes')).painter;
dynamic _button(WidgetTester t, String name) => t.widget(_part(name));

/// Text painters made while it listens, and how many of those are let go of again.
class _Painters {
  int made = 0, gone = 0;
  final _kept = <Object>{};

  void listen() => FlutterMemoryAllocations.instance.addListener(_heard);
  void stop() => FlutterMemoryAllocations.instance.removeListener(_heard);

  void _heard(ObjectEvent e) {
    if (e.object is! TextPainter) return;
    if (e is ObjectCreated && _kept.add(e.object)) made++;
    if (e is ObjectDisposed && _kept.remove(e.object)) gone++;
  }
}

/// The disk as the meter uses it, every call counted.
base class _Disk extends IOOverrides {
  int asked = 0, measured = 0, opened = 0, sought = 0, reads = 0, closed = 0;
  int get calls => asked + measured + opened + sought + reads + closed;

  @override
  File createFile(String path) => _File(super.createFile(path), this);
}

class _File implements File {
  _File(this._file, this._disk);
  final File _file;
  final _Disk _disk;

  @override
  String get path => _file.path;

  @override
  bool existsSync() {
    _disk.asked++;
    return _file.existsSync();
  }

  @override
  int lengthSync() {
    _disk.measured++;
    return _file.lengthSync();
  }

  @override
  RandomAccessFile openSync({FileMode mode = FileMode.read}) {
    _disk.opened++;
    return _Open(_file.openSync(mode: mode), _disk);
  }

  @override
  Object? noSuchMethod(Invocation i) => throw UnsupportedError('${i.memberName}');
}

class _Open implements RandomAccessFile {
  _Open(this._file, this._disk);
  final RandomAccessFile _file;
  final _Disk _disk;

  @override
  String get path => _file.path;

  @override
  int lengthSync() {
    _disk.measured++;
    return _file.lengthSync();
  }

  @override
  void setPositionSync(int position) {
    _disk.sought++;
    _file.setPositionSync(position);
  }

  @override
  Uint8List readSync(int count) {
    _disk.reads++;
    return _file.readSync(count);
  }

  @override
  int readIntoSync(List<int> buffer, [int start = 0, int? end]) {
    _disk.reads++;
    return _file.readIntoSync(buffer, start, end);
  }

  @override
  void closeSync() {
    _disk.closed++;
    _file.closeSync();
  }

  @override
  Object? noSuchMethod(Invocation i) => throw UnsupportedError('${i.memberName}');
}

/// A look at the voices' files as [RecordingMeter.read] was before it kept them open, to hold it to: every file looked
/// for, opened and closed each time.
class _Looks {
  final levels = <String, List<double>>{};
  final now = <String, ({double peak, double rms})>{};
  final clipped = <String>{};
  final _read = <String, int>{}, _length = <String, int>{};

  /// Whether there was anything to tell.
  bool read(Map<String, String> files) {
    var any = false;
    for (final e in files.entries) {
      final f = File(e.value);
      if (!f.existsSync()) continue;
      final bytes = f.readAsBytesSync(), length = bytes.length, from = _read[e.key] ?? 0;
      final grew = length != (_length[e.key] ?? -1);
      _length[e.key] = length;
      int at(int i) => ByteData.sublistView(bytes).getInt16(i, Endian.little);
      final was = now[e.key];
      if (grew && length >= 2) {
        final take = math.min(length, RecordingMeter.window * 2) & ~1, start = (length - take) & ~1;
        var peak = 0, sum = 0.0;
        for (var i = start; i < start + take; i += 2) {
          peak = math.max(peak, at(i).abs());
          sum += at(i) * at(i);
        }
        final level = (peak: peak / 32768, rms: math.sqrt(sum / (take ~/ 2)) / 32768);
        now[e.key] = level;
        if (level.peak >= RecordingMeter.clipAt && clipped.add(e.key)) any = true;
        if (was != level) any = true;
      } else if (was != null && was != (peak: 0.0, rms: 0.0)) {
        now[e.key] = (peak: 0, rms: 0);
        any = true;
      }
      const step = RecordingMeter.step * 2;
      final whole = ((length - from) ~/ step) * step;
      if (whole <= 0) continue;
      for (var s = from; s < from + whole; s += step) {
        var peak = 0;
        for (var i = s; i < s + step; i += 2) {
          peak = math.max(peak, at(i).abs());
        }
        levels.putIfAbsent(e.key, () => []).add(peak / 32768);
      }
      _read[e.key] = from + whole;
      any = true;
    }
    return any;
  }
}

/// The files a call of [voices] writes, in a folder of the test's own.
class _Voices {
  _Voices(int voices) {
    for (var i = 0; i < voices; i++) {
      files['v$i'] = '${_dir.path}/v$i.pcm';
      _out.add(File(files['v$i']!).openSync(mode: FileMode.write));
    }
  }
  final _dir = Directory.systemTemp.createTempSync('uplink-perf-recording');
  final files = <String, String>{};
  final _out = <RandomAccessFile>[];
  int _n = 0;

  /// A twentieth of a second more of every voice, as the native half writes it between two looks.
  void write() {
    _n++;
    for (final (i, f) in _out.indexed) {
      final d = Int16List(RecordingMeter.window);
      for (var s = 0; s < d.length; s++) {
        d[s] = (math.sin((s + _n * 7 + i) / 9) * 20000 * _loud(_n, i)).round();
      }
      f.writeFromSync(d.buffer.asUint8List());
    }
  }

  void close() {
    for (final f in _out) {
      f.closeSync();
    }
    _dir.deleteSync(recursive: true);
  }
}

void main() {
  const frame = Duration(microseconds: 16667);

  /// The call's page with the recording's tabs, its Studio in front.
  Future<_Desk> studio(WidgetTester t, {_Desk? recording}) async {
    final desk = recording ?? _Desk();
    addTearDown(desk.dispose);
    final h = await SpaceHarness.load(t);
    await pumpScreen(t, h.sheet, RecordingStudio(preview: desk, chat: const Text('Messages here'), child: const Text('Call')), AppState(), size: const Size(1060, 720));
    return desk;
  }

  /// A second of the recording on a screen of 60 frames: a look at the voices every third.
  Future<void> aSecond(WidgetTester t, _Desk desk) async {
    for (var f = 0; f < 60; f++) {
      if (f % 3 == 0) desk.look();
      await t.pump(frame);
    }
  }

  /// How long the frame after a look takes, in microseconds: the median of a hundred.
  Future<int> aFrame(WidgetTester t, _Desk desk) async {
    final took = <int>[];
    for (var i = 0; i < 100; i++) {
      desk.look();
      final w = Stopwatch()..start();
      await t.pump(frame);
      took.add(w.elapsedMicroseconds);
    }
    took.sort();
    return took[took.length ~/ 2];
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  }

  group('calls2: a level that moves is drawn by the parts that show it', () {
    testWidgets('a second of a recording under the Chat tab', (t) async {
      _countFrames(t);
      final desk = await studio(t);
      await t.tap(find.text('Chat'));
      await settle(t);
      expect(find.text('Messages here'), findsOneWidget);
      final frames = _frames;
      final c = await _count(RecordingTimeline, () => aSecond(t, desk));
      _perf('calls2', 'the call\'s Chat tab shown, a second of a recording of four voices: widgets of the hidden Studio built', c.built, 'widgets');
      _perf('calls2', 'the call\'s Chat tab shown, a second of a recording of four voices: frames the hidden Studio asked for', _frames - frames, 'frames');
      expect(c.built, 0, reason: 'nobody sees the Studio');
      expect(_frames - frames, 0, reason: 'nobody sees the Studio');
      _perf('calls2', 'the call\'s Chat tab shown: the frame after a look at the voices, the median of 100 in a debug build (a noisy timing)', await aFrame(t, desk), 'microseconds');
      await close(t);
    });

    testWidgets('a second of a recording in the Studio', (t) async {
      final desk = await studio(t);
      expect(find.byKey(const ValueKey('recording-lanes')), findsOneWidget);
      final listened = desk.meter.listened;
      final c = await _count(RecordingTimeline, () => aSecond(t, desk));
      const where = 'the Studio shown, a second of a recording of four voices';
      _perf('calls2', '$where: widgets built', c.built, 'widgets');
      _perf('calls2', '$where: track headers built', c.builds('_TrackHeader'), 'widgets');
      _perf('calls2', '$where: level meters built', c.builds('LevelMeter'), 'widgets');
      _perf('calls2', '$where: listeners added to the meter', desk.meter.listened - listened, 'listeners');
      _perf('calls2', '$where: render objects painted', c.painted, 'paintings');
      _perf('calls2', '$where: paintings of the lanes', c.paints('_TimelinePainter'), 'paintings');
      _perf('calls2', '$where: paintings of the meters\' bars', c.paints('_MeterPainter'), 'paintings');
      expect(_time(t), '00:02:01.0');
      expect((c.builds('_TrackHeader'), c.builds('LevelMeter'), desk.meter.listened - listened), (0, 0, 0), reason: 'no track came, went or was moved in the mix');
      expect(c.paints('_TimelinePainter'), 10, reason: 'once a step of the waveforms');
      // At every frame of the screen, 300 of them, until 2026-12-22.
      expect(c.paints('_MeterPainter'), inInclusiveRange(100, 160), reason: 'the five bars move at the clock\'s thirty a second');
      expect(c.built, lessThan(100));
      expect(c.painted, lessThan(1500));
      _perf('calls2', 'the Studio shown: the frame after a look at the voices, the median of 100 in a debug build (a noisy timing)', await aFrame(t, desk), 'microseconds');
      await close(t);
    });

    testWidgets('a second of a recording in the Studio\'s mixer', (t) async {
      final desk = await studio(t);
      await t.tap(find.byKey(const ValueKey('recording-view')));
      await settle(t);
      expect(find.byKey(const ValueKey('recording-mixer')), findsOneWidget);
      final c = await _count(RecordingTimeline, () => aSecond(t, desk));
      _perf('calls2', 'the Studio\'s mixer shown, a second of a recording of four voices: widgets built', c.built, 'widgets');
      _perf('calls2', 'the Studio\'s mixer shown, a second of a recording of four voices: render objects painted', c.painted, 'paintings');
      expect(c.built, lessThan(100));
      expect(c.painted, lessThan(1500));
      await close(t);
    });

    testWidgets('the voices fall silent: a second of the meters alone moving', (t) async {
      final desk = await studio(t);
      desk.say({for (final k in _people.keys) k: 0.9});
      await settle(t);
      desk.say({for (final k in _people.keys) k: 0});
      await t.pump(frame);
      final c = await _count(RecordingTimeline, () async {
        for (var f = 0; f < 60; f++) {
          await t.pump(frame);
        }
      });
      const where = 'the Studio shown, the second after everyone falls silent';
      _perf('calls2', '$where: widgets built', c.built, 'widgets');
      _perf('calls2', '$where: render objects painted', c.painted, 'paintings');
      _perf('calls2', '$where: paintings of the lanes', c.paints('_TimelinePainter'), 'paintings');
      expect((c.built, c.paints('_TimelinePainter')), (0, 0));
      expect(c.painted, c.paints('_MeterPainter'), reason: 'nothing but the bars');
      await close(t);
    });

    testWidgets('one level meter while its bar falls', (t) async {
      final meter = RecordingMeter()..seed({'me': [0.9]});
      addTearDown(meter.dispose);
      final h = await SpaceHarness.load(t);
      await pumpScreen(t, h.sheet, Center(child: SizedBox(height: 300, child: LevelMeter(read: () => meter.now['me']!, listenable: meter, scale: true))), AppState());
      meter.seed({'me': [0]});
      final c = await _count(LevelMeter, () async {
        for (var f = 0; f < 60; f++) {
          await t.pump(frame);
        }
      });
      _perf('calls2', 'one level meter, the second after its voice falls silent: widgets built', c.built, 'widgets');
      _perf('calls2', 'one level meter, the second after its voice falls silent: paintings of its bar', c.paints('_MeterPainter'), 'paintings');
      _perf('calls2', 'one level meter, the second after its voice falls silent: render objects painted', c.painted, 'paintings');
      expect((c.built, c.painted), (0, c.paints('_MeterPainter')), reason: 'its bar, and nothing else');
      expect(c.painted, inInclusiveRange(28, 32), reason: 'at the clock\'s thirty a second');
      await close(t);
    });

    testWidgets('a second of a kept recording played', (t) async {
      final played = _Played();
      addTearDown(played.dispose);
      final h = await SpaceHarness.load(t);
      await pumpScreen(t, h.sheet, RecordingPlaybackDrawer(recording: played.recording, playback: played), AppState(), size: const Size(1060, 720));
      expect(find.byKey(const ValueKey('recording-lanes')), findsOneWidget);
      played.playing = true;
      played.follow();
      await t.pump();
      final c = await _count(RecordingTimeline, () async {
        for (var f = 0; f < 25; f++) {
          played.follow();
          await t.pump(const Duration(milliseconds: 40));
        }
      });
      _perf('calls2', 'a kept recording of four voices played for a second: widgets built', c.built, 'widgets');
      _perf('calls2', 'a kept recording of four voices played for a second: track headers built', c.builds('_TrackHeader'), 'widgets');
      expect(c.builds('_TrackHeader'), 0);
      expect(c.built, lessThan(200));
      expect((_time(t), _lanes(t).total), ('00:00:11.0', played.at));
      await close(t);
    });

    testWidgets('under the Chat tab and back: the Studio shows the recording as it is by then', (t) async {
      final desk = await studio(t);
      await t.tap(find.text('Chat'));
      await settle(t);
      for (var i = 0; i < 42; i++) {
        desk.look();
        await t.pump(frame);
      }
      desk.setFader('a1b2c3d4', 0.5);
      desk.setMuted('e5f6a7b8', true);
      desk.mark();
      await t.pump(frame);
      await t.tap(find.text('Studio'));
      await t.pump();
      expect(_time(t), '00:02:02.1');
      expect((_lanes(t).total, _lanes(t).markers.length), (122.1, 1));
      expect(find.descendant(of: _part('track-a1b2c3d4'), matching: find.text('-6.0')), findsOneWidget);
      expect(_button(t, 'lane-mute-e5f6a7b8').on, isTrue);
      await close(t);
      expect(desk.meter.heard, isFalse, reason: 'nothing listens once it is closed');
    });

    testWidgets('the time and the lanes move on by themselves', (t) async {
      final desk = await studio(t);
      for (var i = 0; i < 40; i++) {
        desk.look();
        await t.pump(frame);
        final tenths = desk.ran.inMilliseconds ~/ 100;
        expect(_time(t), '00:02:${(tenths ~/ 10 - 120).toString().padLeft(2, '0')}.${tenths % 10}');
        expect(_lanes(t).total, tenths / 10);
      }
      await close(t);
    });

    testWidgets('a recording longer than the page can be looked back over', (t) async {
      final desk = await studio(t, recording: _Desk(steps: 100));
      await t.drag(_part('lanes'), const Offset(200, 0));
      await t.pump(frame);
      expect((_lanes(t).start, find.bySemanticsLabel('Live').evaluate().length), (0.0, 0), reason: 'all of it is on the page');
      for (var i = 0; i < 1200; i++) {
        desk.look();
      }
      await t.pump(frame);
      final double end = _lanes(t).start;
      expect(end, greaterThan(20), reason: 'the end is followed');
      await t.drag(_part('lanes'), const Offset(200, 0));
      await t.pump(frame);
      expect(_lanes(t).start, inInclusiveRange(end - 200 / 24, end - 5));
      desk
        ..look()
        ..look();
      await t.pump(frame);
      expect(_lanes(t).start, greaterThan(end - 200 / 24), reason: 'as far back from the end as it was put');
      await t.tap(find.bySemanticsLabel('Live'));
      await t.pump(frame);
      expect(_lanes(t).start, closeTo(end + 0.1, 1e-6));
      await close(t);
    });

    testWidgets('a voice\'s track comes with its first sound, and its lamp lights and goes out', (t) async {
      final desk = await studio(t, recording: _Desk(left: {'c9d0e1f2'}));
      expect(_part('track-c9d0e1f2'), findsNothing);
      expect(_lanes(t).tracks.length, 4);
      desk.waves['c9d0e1f2'] = [0.5];
      desk.look();
      await t.pump(frame);
      expect(find.descendant(of: _part('track-c9d0e1f2'), matching: find.text('Left')), findsOneWidget);
      expect(_lanes(t).tracks.length, 5);
      expect(find.bySemanticsLabel('Clipped. Clear'), findsNothing);
      desk.say({'me': 1}, clipping: {'me'});
      await t.pump(frame);
      await t.tap(find.descendant(of: _part('track-me'), matching: find.bySemanticsLabel('Clipped. Clear')));
      await t.pump(frame);
      expect(find.bySemanticsLabel('Clipped. Clear'), findsNothing);
      await close(t);
    });

    testWidgets('a mute, a solo, a fader and a mark are drawn in the lanes, and the mix\'s decibels in the mixer', (t) async {
      final desk = await studio(t);
      List<bool> out() => [for (final tr in _lanes(t).tracks) tr.out as bool];
      await t.tap(_part('lane-mute-a1b2c3d4'));
      await t.pump(frame);
      expect(out(), [false, false, true, false, false]);
      await t.tap(_part('lane-solo-me'));
      await t.pump(frame);
      expect(out(), [false, false, true, true, true]);
      await t.tap(_part('mark'));
      await t.pump(frame);
      expect(_lanes(t).markers.length, 1);
      await t.tap(_part('view'));
      await t.pump(frame);
      Finder said(String decibels) => find.descendant(of: _part('strip-*mix'), matching: find.text(decibels));
      desk.say({'me': 0.5, 'a1b2c3d4': 0.9});
      await t.pump(frame);
      expect(said('-6'), findsOneWidget, reason: 'soloed, and no other in it');
      desk.say({'me': 0.25});
      await t.pump(frame);
      expect(said('-12'), findsOneWidget);
      desk.setFader('me', 2);
      await t.pump(frame);
      expect(said('-6'), findsOneWidget);
      desk.say({});
      await t.pump(frame);
      expect(said('-∞'), findsOneWidget);
      await close(t);
    });

    testWidgets('a kept one played: the page turns with the playhead, and the button is what a press does', (t) async {
      final played = _Played();
      addTearDown(played.dispose);
      final h = await SpaceHarness.load(t);
      await pumpScreen(t, h.sheet, RecordingPlaybackDrawer(recording: played.recording, playback: played), AppState(), size: const Size(1060, 720));
      expect(find.bySemanticsLabel('Play'), findsOneWidget);
      await t.tap(_part('play'));
      await t.pump();
      expect(find.bySemanticsLabel('Pause'), findsOneWidget);
      final double from = _lanes(t).start;
      for (var i = 0; i < 25 * 60 && _lanes(t).start == from; i++) {
        played.follow();
        await t.pump(const Duration(milliseconds: 40));
      }
      expect(_lanes(t).start, greaterThan(from));
      expect(_lanes(t).total, inInclusiveRange(_lanes(t).start, _lanes(t).start + 10), reason: 'the playhead is near the new page\'s start');
      await t.tap(_part('play'));
      await t.pump();
      expect(find.bySemanticsLabel('Play'), findsOneWidget);
      await close(t);
    });

    testWidgets('given another recording, the panel follows that one', (t) async {
      final one = _Desk(), other = _Desk(steps: 300)..ran = const Duration(seconds: 30);
      addTearDown(one.dispose);
      addTearDown(other.dispose);
      final h = await SpaceHarness.load(t);
      Future<void> show(_Desk desk) => pumpScreen(t, h.sheet, RecordingTimeline(recorder: desk, fullScreen: true, onClose: () {}), AppState(), size: const Size(900, 600));
      await show(one);
      expect(_time(t), '00:02:00.0');
      await show(other);
      expect((_time(t), _lanes(t).total), ('00:00:30.0', 30.0));
      expect(one.meter.heard, isFalse);
      other
        ..look()
        ..look();
      await t.pump(frame);
      expect((_time(t), _lanes(t).total), ('00:00:30.1', 30.1));
      await close(t);
      expect(other.meter.heard, isFalse);
    });
  });

  group('calls3: the meter\'s looks at the voices\' files', () {
    test('a second of three voices being written', () {
      final voices = _Voices(3);
      addTearDown(voices.close);
      final disk = _Disk();
      final meter = RecordingMeter();
      IOOverrides.runWithIOOverrides(() {
        for (var i = 0; i < 20; i++) {
          voices.write();
          meter.read(voices.files);
        }
      }, disk);
      expect(meter.levels.values.map((l) => l.length), [10, 10, 10]);
      const where = 'three voices written for a second, twenty looks at them';
      _perf('calls3', '$where: files opened', disk.opened, 'opens');
      _perf('calls3', '$where: files asked whether they are there', disk.asked, 'calls');
      _perf('calls3', '$where: files closed', disk.closed, 'closes');
      _perf('calls3', '$where: calls to the disk in all', disk.calls, 'calls');
      expect((disk.asked, disk.opened, disk.closed), (3, 3, 0), reason: 'each file looked for and opened once, and kept');
      meter.clear();
      expect(disk.closed, 3, reason: 'let go of before they are mixed and deleted');
      IOOverrides.runWithIOOverrides(() => meter.read(voices.files), disk);
      expect(meter.levels.values.map((l) => l.length), [10, 10, 10], reason: 'read again from the start');
      meter.dispose();
      expect((disk.opened, disk.closed), (6, 6));
    });

    test('files late, odd, silent, too loud, long, cut short and changed for another: as a look at each anew has them', () {
      final dir = Directory.systemTemp.createTempSync('uplink-perf-recording');
      addTearDown(() => dir.deleteSync(recursive: true));
      final files = {for (final k in ['a', 'b', 'c']) k: '${dir.path}/$k.pcm'};
      final meter = RecordingMeter(), was = _Looks(), chance = math.Random(6);
      var told = 0;
      meter.addListener(() => told++);
      void look(String when) {
        final before = told;
        meter.read(files);
        expect(told - before, was.read(files) ? 1 : 0, reason: when);
        expect((meter.levels.toString(), meter.now.toString(), meter.clipped.toString()), (was.levels.toString(), was.now.toString(), was.clipped.toString()), reason: when);
      }

      void write(String key, int bytes, double loud) {
        final d = Uint8List(bytes);
        for (var i = 0; i + 1 < bytes; i += 2) {
          ByteData.sublistView(d).setInt16(i, ((chance.nextDouble() * 2 - 1) * loud * 32767).round(), Endian.little);
        }
        File(files[key]!).writeAsBytesSync(d, mode: FileMode.append);
      }

      look('none there yet');
      write('a', 0, 0);
      look('one there and empty');
      for (final (bytes, loud) in [(1, 0.5), (4799, 0.5), (4801, 1.0), (0, 0.0), (48000, 0.3), (9600, 0.0), (3, 0.2)]) {
        write('a', bytes, loud);
        look('$bytes bytes more');
      }
      expect(meter.clipped, {'a'});
      meter.clearClip('a');
      was.clipped.remove('a');
      for (var i = 0; i < 60; i++) {
        for (final k in ['a', if (i > 5) 'b', if (i > 20) 'c']) {
          write(k, chance.nextInt(12000), chance.nextInt(4) / 3);
        }
        look('look $i');
      }
      (File(files['a']!).openSync(mode: FileMode.append)..truncateSync(10001)).closeSync();
      look('cut short');
      for (var i = 0; i < 80; i++) {
        write('a', 9000, 0.4);
        look('written on after it, $i');
      }
      files['b'] = '${dir.path}/other.pcm';
      look('another file, not there yet');
      write('b', 700000, 0.6);
      look('another file');
      expect(meter.levels.values.every((l) => l.length > 20), isTrue);
      meter.dispose();
    });

    test('how long a look at five voices takes (a noisy timing)', () {
      final voices = _Voices(5);
      addTearDown(voices.close);
      final meter = RecordingMeter();
      final took = <int>[];
      for (var i = 0; i < 1200; i++) {
        voices.write();
        final w = Stopwatch()..start();
        meter.read(voices.files);
        w.stop();
        if (i >= 200) took.add(w.elapsedMicroseconds);
      }
      took.sort();
      _perf('calls3', 'one look at five voices, the median of 1,000 in a debug build (a noisy timing)', took[took.length ~/ 2], 'microseconds');
    });
  });

  group('calls6: the lanes\' words', () {
    testWidgets('a second of a recording, then the page closed', (t) async {
      final desk = await studio(t);
      final p = _Painters()..listen();
      addTearDown(p.stop);
      await aSecond(t, desk);
      _perf('calls6', 'the Studio shown, a second of a recording of four voices: text painters made', p.made, 'text painters');
      expect(p.made, lessThan(4), reason: 'a time that comes into the ruler, and nothing that was there already');
      await close(t);
      p.stop();
    });

    testWidgets('a page opened, a second of a recording, and the page closed', (t) async {
      final p = _Painters()..listen();
      addTearDown(p.stop);
      final desk = await studio(t);
      await aSecond(t, desk);
      await close(t);
      p.stop();
      _perf('calls6', 'the Studio opened for a second of a recording of four voices and closed: text painters never let go of', p.made - p.gone, 'text painters');
      expect(p.made - p.gone, 0);
    });

    /// The lanes as they are drawn, on a layer of their own.
    Future<Uint8List> picture(WidgetTester t) async => (await t.runAsync(() async {
          final image = await captureImage(t.element(_part('lanes')));
          final bytes = (await image.toByteData())!.buffer.asUint8List();
          image.dispose();
          return bytes;
        }))!;

    testWidgets('names that find room, are changed and are zoomed, and times that pass, are drawn as they would be anew', (t) async {
      final h = await SpaceHarness.load(t);
      Future<void> open(_Desk desk) => pumpScreen(t, h.sheet, RecordingTimeline(key: UniqueKey(), recorder: desk, fullScreen: true, onClose: () {}), AppState(), size: const Size(700, 500));
      for (final looks in const [6, 20, 34, 60, 500]) {
        final desk = _Desk(steps: 0);
        addTearDown(desk.dispose);
        await open(desk);
        for (var i = 0; i < looks; i++) {
          desk.look();
          await t.pump(frame);
        }
        final grown = await picture(t);
        await open(desk);
        expect(await picture(t), grown, reason: 'after $looks looks');
        desk
          ..called['a1b2c3d4'] = 'Maya Chen-Whittington'
          ..called['me'] = 'M'
          ..look()
          ..look();
        await t.pump(frame);
        await t.tap(find.bySemanticsLabel('Zoom in'));
        await t.pump(frame);
        final changed = await picture(t);
        await open(desk);
        await t.tap(find.bySemanticsLabel('Zoom in'));
        await t.pump(frame);
        expect(await picture(t), changed, reason: 'changed after $looks looks');
        expect(changed, isNot(grown));
      }
      await close(t);
    });

    testWidgets('a font that arrives: the words are laid out again', (t) async {
      final p = _Painters()..listen();
      addTearDown(p.stop);
      await studio(t);
      final made = p.made, gone = p.gone;
      final c = await _count(RecordingTimeline, () async {
        await t.binding.defaultBinaryMessenger.handlePlatformMessage('flutter/system', SystemChannels.system.codec.encodeMessage(const {'type': 'fontsChange'}), (_) {});
        await t.pump(frame);
      });
      expect(c.paints('_TimelinePainter'), greaterThan(0));
      expect(p.made - made, greaterThan(5), reason: 'five names and the ruler\'s times');
      expect(p.gone - gone, p.made - made, reason: 'and as many let go of');
      await close(t);
    });
  });

  group('calls8: a voice message being recorded', () {
    testWidgets('a second of it', (t) async {
      final messenger = t.binding.defaultBinaryMessenger;
      final h = await SpaceHarness.load(t);
      var n = 0;
      messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => call.method == 'voiceLevel' ? _loud(n++, 0) : null);
      await pumpScreen(t, h.sheet, Column(children: [const Spacer(), VoiceRecorder(limit: 300, onDiscard: () {}, onSend: () {}, carrier: false)]), AppState());
      final asked = n;
      final c = await _count(VoiceRecorder, () async {
        for (var i = 0; i < 10; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }
      });
      expect(n - asked, 10, reason: 'ten readings a second');
      _perf('calls8', 'a voice message recorded for a second: widgets built', c.built, 'widgets');
      _perf('calls8', 'a voice message recorded for a second: paintings of its bars', c.paints('_LevelsPainter'), 'paintings');
      _perf('calls8', 'a voice message recorded for a second: render objects painted', c.painted, 'paintings');
      expect(c.paints('_LevelsPainter'), 10, reason: 'the bars, at every reading');
      expect(c.built, lessThan(240), reason: 'the row round them when the second changes, not at every reading');
      expect(c.painted, lessThan(260));
      await close(t);
    });

    testWidgets('its clock, its bars and the end of the time it may run', (t) async {
      final h = await SpaceHarness.load(t);
      var n = 0;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => call.method == 'voiceLevel' ? _loud(n++, 0) : null);
      await pumpScreen(t, h.sheet, Column(children: [const Spacer(), VoiceRecorder(limit: 9, onDiscard: () {}, onSend: () {}, carrier: false)]), AppState());
      Finder says(String words) => find.byWidgetPredicate((w) => w is Semantics && w.properties.label == words);
      List<double> bars() => [
            for (final w in t.widgetList<CustomPaint>(find.descendant(of: find.byType(VoiceRecorder), matching: find.byType(CustomPaint))))
              if ('${w.painter.runtimeType}' == '_LevelsPainter') ...((w.painter as dynamic).readings.all as List<double>),
          ];
      // At least what the beats have counted (a slow machine's own clock may be ahead of them).
      for (var i = n + 1; i <= 80; i++) {
        await t.pump(const Duration(milliseconds: 100));
        final said = t.widgetList<Text>(find.descendant(of: find.byType(VoiceRecorder), matching: find.byType(Text))).first.data!;
        expect(int.parse(said.split(':').last), greaterThanOrEqualTo(i ~/ 10));
        if (n < i) break;
        expect(says('Recording, $said'), findsOneWidget);
        expect(bars(), [for (var r = math.max(0, n - 64); r < n; r++) _loud(r, 0)]);
      }
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      final asked = n;
      expect(says('Recording stopped at 0:09'), findsOneWidget);
      expect(find.text('That\'s as long as a voice message can be.'), findsOneWidget);
      await t.pump(const Duration(seconds: 1));
      expect(n, asked);
      await close(t);
    });
  });
}
