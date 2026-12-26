import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/kit/semantic_colors.dart';
import 'package:ghost_messaging/packs/resource_pack.dart';
import 'package:ghost_messaging/ui/calls/call_layouts.dart' show CallLayout, VoiceLevelBuilder;
import 'package:ghost_messaging/ui/circles/circle_list.dart' show CircleList;
import 'package:ghost_messaging/ui/circles/circle_view.dart';
import 'package:ghost_messaging/ui/dialup/parts.dart' show VoiceFace;
import 'package:ghost_messaging/ui/calls/hangout_screen.dart' show HangoutChat;
import 'package:ghost_messaging/ui/look/ion_name.dart' show IonClock;
import 'package:ghost_messaging/ui/name_tags/name_tags.dart' show NameTag;
import 'package:ghost_messaging/ui/calls/recording_float.dart' show LevelMeter;
import 'package:ghost_messaging/ui/calls/recording_ui.dart' show RecordingStudio;
import 'package:ghost_messaging/ui/look/ripple_avatar.dart';
import 'package:ghost_messaging/ui/space_designs/space_design.dart' show SpaceCall, SpaceCallPage;
import 'package:ghost_messaging/ui/inbox/spotify_panel.dart' show MusicLine, SongCover;
import 'package:ghost_messaging/ui/calls/voice_screen.dart' show CallBanner;
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:ghost_messaging/voice/recording_playback.dart';
import 'package:ghost_messaging/voice/spotify.dart';
import 'package:ghost_messaging/voice/spotify_queue.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart';

import '../support/circle_sample.dart' show sampleCircle, sampleCircleView;
import '../support/list_harness.dart';
import '../support/space_call_harness.dart';
import '../support/voice_files.dart';
import '../support/spotify_stand_ins.dart' hide settle;
import '../support/spotify_stand_ins.dart' as spotify show settle;

// The front-end performance audit of 2026-12-22, batch "calls2": calls, recordings and music on the merged code. What
// each costs is counted (frames drawn, widgets built, rectangles drawn, bytes and files on the disk, whole readings of a
// call), never timed. Each measurement prints `PERF|<finding>|<what>|<number>|<unit>`.

void _perf(String id, String what, Object n, String unit) => debugPrint('PERF|$id|$what|$n|$unit');

// --- counting --------------------------------------------------------------------------------------------------------

/// Frames really drawn: a pump draws one only where something asked for it.
int _frames = 0;
bool _countingFrames = false;
void _countFrames(WidgetTester t) {
  if (_countingFrames) return;
  _countingFrames = true;
  t.binding.addPersistentFrameCallback((_) => _frames++);
}

/// The screen says it refreshes [hz] times a second, as a real one does (the test's own always says 60).
void _screenSays(WidgetTester t, int hz) {
  t.view.display.refreshRate = hz.toDouble();
  addTearDown(t.view.display.resetRefreshRate);
}

Duration _refresh(int hz) => Duration(microseconds: (1e6 / hz).ceil());

/// A second of a screen of [hz]: how many frames were drawn in it. [again] is done every 150 ms of it.
Future<int> _aSecond(WidgetTester t, int hz, {VoidCallback? again}) async {
  final before = _frames;
  for (var f = 0; f < hz; f++) {
    if (f % (hz * 3 ~/ 20) == 0) again?.call();
    await t.pump(_refresh(hz));
  }
  return _frames - before;
}

/// The widgets built again under one of [under] while [during] ran, by their type.
Future<Map<String, int>> _built(Finder under, Future<void> Function() during) async {
  final tops = under.evaluate().toSet(), out = <String, int>{};
  debugOnRebuildDirtyWidget = (e, _) {
    var inside = tops.contains(e);
    if (!inside) {
      e.visitAncestorElements((a) {
        inside = tops.contains(a);
        return !inside;
      });
    }
    if (inside) out.update('${e.widget.runtimeType}', (n) => n + 1, ifAbsent: () => 1);
  };
  try {
    await during();
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  return out;
}

int _sum(Map<String, int> counts) => counts.values.fold(0, (n, c) => n + c);

/// How many render objects were painted outside [apart] while [during] ran.
Future<int> _paintedOutside(RenderObject apart, Future<void> Function() during) async {
  var out = 0;
  debugOnProfilePaint = (r) {
    for (RenderObject? at = r; at != null; at = at.parent) {
      if (identical(at, apart)) return;
    }
    out++;
  };
  try {
    await during();
  } finally {
    debugOnProfilePaint = null;
  }
  return out;
}

/// Sixty frames as a 60 Hz screen draws them.
Future<void> _sixty(WidgetTester t) async {
  for (var f = 0; f < 60; f++) {
    await t.pump(const Duration(microseconds: 16667));
  }
}

/// The painter called [type] (the libraries' own, so asked for by name), under [under] where that is given.
dynamic _painter(WidgetTester t, String type, {Finder? under}) {
  final all = find.byWidgetPredicate((w) => w is CustomPaint && '${w.painter.runtimeType}' == type);
  return t.widget<CustomPaint>((under == null ? all : find.descendant(of: under, matching: all)).first).painter;
}

/// The most any pixel's red, green, blue or alpha is apart in two pictures, of 255.
int _apart(Uint8List a, Uint8List b) {
  expect(a.length, b.length);
  var most = 0;
  for (var i = 0; i < a.length; i++) {
    most = math.max(most, (a[i] - b[i]).abs());
  }
  return most;
}

// --- the call and the recording made up for the count -----------------------------------------------------------------

const _people = {'me': 'Matt', 'a1b2c3d4': 'Maya Chen', 'e5f6a7b8': 'Theo', 'c9d0e1f2': 'Sam Ortiz'};

/// [voice] at 48 kHz and in one channel: its channels averaged, and of its samples the one before each moment.
Uint8List _oneOf48(Uint8List voice, {required int rate, required int channels}) {
  final from = ByteData.sublistView(voice), frames = voice.length ~/ (2 * channels), out = ByteData(frames * 48000 ~/ rate * 2);
  for (var i = 0; i < out.lengthInBytes ~/ 2; i++) {
    final frame = math.min(frames - 1, i * rate ~/ 48000);
    var sum = 0;
    for (var c = 0; c < channels; c++) {
      sum += from.getInt16((frame * channels + c) * 2, Endian.little);
    }
    out.setInt16(i * 2, sum ~/ channels, Endian.little);
  }
  return out.buffer.asUint8List();
}

/// How loud voice [i] is in step [s] of its waveform: up and down, the same every run.
double _loud(int s, int i) => 0.08 + 0.7 * ((s * 37 + i * 53) % 97) / 97;

/// A call of four recorded for two minutes so far, with no call: nothing more is written and nobody is heard until [say].
class _Desk extends CallRecorder {
  _Desk({Map<String, List<double>> waves = const {}}) : super.standing(names: _people, since: DateTime.now()) {
    for (final (i, k) in _people.keys.indexed) {
      _waves[k] = waves[k] ?? [for (var s = 0; s < 1200; s++) _loud(s, i)];
    }
    say(0);
  }

  final _waves = <String, List<double>>{};
  @override
  DateTime? get since => DateTime.now().subtract(const Duration(seconds: 120));

  void say(double loud) => meter.seed(_waves, live: {for (final k in _people.keys) k: (peak: loud, rms: loud / 2)});
}

Widget _studio(_Desk desk) => RecordingStudio(preview: desk, chat: const Text('Messages here'), child: const Text('Call'));

/// This device in a call that nothing holds up: no relay, no microphone, its levels as they are set.
FakeMedia _joined({VoiceChannel? channel, String me = 'me-id'}) {
  final media = FakeMedia();
  Voice.instance.session = VoiceSession(channel: channel ?? VoiceChannel.make('Lounge'), route: FakeRoute(FakeHub(), me), media: media, name: 'Me');
  addTearDown(() => Voice.instance.session = null);
  return media;
}

/// An animation that goes there and back for ever by itself, as each beat ran until 2026-12-22.
class _ByItself extends StatefulWidget {
  const _ByItself({super.key, required this.way, this.from = 0, this.going = true});
  final Duration way;
  final double from;
  final bool going;

  @override
  State<_ByItself> createState() => _ByItselfState();
}

class _ByItselfState extends State<_ByItself> with SingleTickerProviderStateMixin {
  late final AnimationController beat = AnimationController(vsync: this, duration: widget.way, value: widget.from);

  void go() => beat.repeat(reverse: true);

  @override
  void initState() {
    super.initState();
    if (widget.going) go();
  }

  @override
  void dispose() {
    beat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    ListPhone(const []).install();
    for (final name in ['ghost/voicefx', 'ghost/sound']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(name), (call) async => null);
    }
  });

  /// The app's styles with Dial-Up's chrome, which nobody has now but through their own CSS: square faces, or with a
  /// resource pack's [sprites] squircles.
  TokenSheet bevelled(TokenSheet sheet, {bool sprites = false}) =>
      TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; --app-chrome-sprites: ${sprites ? 'pack' : 'none'}; }').rules]);

  group('calls21: what moves in a call, on the clock the names move by', () {
    for (final hz in [60, 120]) {
      testWidgets('the frames of a second, of each alone and of all of them with a moving name, on a $hz Hz screen', (t) async {
        _countFrames(t);
        _screenSays(t, hz);
        final sheet = await loadSheet(t);
        final media = _joined();
        final desk = _Desk(), meter = RecordingMeter()..seed({'me': [0.9]});
        addTearDown(desk.dispose);
        addTearDown(meter.dispose);
        const name = NameTag('Matt Wisniewski', id: 'galaxy-5-prismatic-uplink', style: TextStyle(fontSize: 15));
        const face = RippleAvatar(name: 'Maya', level: 0.6, size: 56, isolate: true);
        final banner = SizedBox(width: 320, child: CallBanner(onOpen: () {}));
        final bar = SizedBox(height: 120, child: LevelMeter(read: () => meter.now['me']!, listenable: meter));
        final studio = _studio(desk);
        // Heard all along and no louder or quieter, told again as a call tells its levels.
        void heard() => media.levels.value = {'me': 0.3};
        // From its top, for the three seconds it takes the bars and their held peak to come down.
        void fall() => meter.seed({'me': [0]});
        final counts = <String, int>{};
        for (final (what, page, begin, again) in <(String, Widget, VoidCallback?, VoidCallback?)>[
          ('the rings round one talking face', const Center(child: face), null, null),
          ('the beat of the call\'s banner while someone is heard', Center(child: banner), null, heard),
          ('the dot of a recording in the Studio, nobody heard', studio, null, null),
          ('the bar of one level meter as it falls', Center(child: bar), fall, null),
          ('all four together with a moving name', Column(children: [Row(children: [name, face, banner, bar]), Expanded(child: studio)]), fall, heard),
        ]) {
          meter.seed({'me': [0.9]});
          await pumpScreen(t, sheet, page, AppState(), size: const Size(1060, 860), platform: 'desktop');
          if (what.contains('name')) expect(IonClock.instance.users, 1, reason: 'the name moves');
          begin?.call();
          await _aSecond(t, hz, again: again);
          counts[what] = await _aSecond(t, hz, again: again);
          _perf('calls21', 'frames drawn in a second of a $hz Hz screen for $what', counts[what]!, 'frames');
          await t.pumpWidget(const SizedBox());
          expect(t.binding.transientCallbackCount, 0, reason: 'nothing left running after $what');
          expect(IonClock.instance.running, isFalse, reason: what);
        }

        final level = ValueNotifier(0.6);
        final talking = ValueListenableBuilder(valueListenable: level, builder: (_, level, _) => RippleAvatar(name: 'Maya', level: level, size: 56, isolate: true));
        await pumpScreen(t, sheet, Center(child: talking), AppState(), platform: 'desktop');
        void louder() => level.value = level.value == 0.6 ? 0.4 : 0.6;
        await _aSecond(t, hz, again: louder);
        final before = _frames;
        _perf('calls21', 'frames drawn in a second of a $hz Hz screen for one talking face, a new level every 150 ms', await _aSecond(t, hz, again: louder), 'frames');
        counts['a level every 150 ms'] = _frames - before;
        level.value = 0;
        await _aSecond(t, hz);
        final still = await _aSecond(t, hz);
        _perf('calls21', 'frames drawn in a second of a $hz Hz screen for a face that has gone quiet', still, 'frames');
        expect(still, 0);

        final shown = ValueNotifier(true);
        meter.seed({'me': [0.9]});
        await pumpScreen(t, sheet, ValueListenableBuilder(valueListenable: shown, builder: (_, on, child) => TickerMode(enabled: on, child: child!), child: Column(children: [face, bar, Expanded(child: studio)])), AppState(), size: const Size(1060, 860), platform: 'desktop');
        fall();
        await _aSecond(t, hz);
        shown.value = false;
        await t.pump();
        final covered = await _aSecond(t, hz);
        _perf('calls21', 'frames drawn in a second of a $hz Hz screen for a talking face, the dot and a falling bar under another page', covered, 'frames');
        expect(covered, lessThanOrEqualTo(1), reason: 'at most the frame they had asked for as they were covered');
        shown.value = true;
        await t.pump();
        expect(IonClock.instance.running, isTrue, reason: 'on as the page over them goes');
        await t.pumpWidget(const SizedBox());
        expect(t.binding.transientCallbackCount, 0);
        expect(IonClock.instance.running, isFalse);
        // The clock's thirty a second, whatever and however many move: 60 or 120, one or all of them, until 2026-12-22.
        expect(counts.remove('a level every 150 ms'), inInclusiveRange(25, 40), reason: 'and a frame for a level that comes between two');
        expect(counts.values, everyElement(inInclusiveRange(25, 32)), reason: '$counts');
      });
    }

    testWidgets('behind another window what moves in a call goes on, and the names stand where they were', (t) async {
      _countFrames(t);
      addTearDown(() => t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      final sheet = await loadSheet(t);
      const name = NameTag('Matt Wisniewski', id: 'galaxy-5-prismatic-uplink', style: TextStyle(fontSize: 15));
      await pumpScreen(t, sheet, const Column(children: [name, RippleAvatar(name: 'Maya', level: 0.6, size: 56, isolate: true)]), AppState(), platform: 'desktop');
      final clock = IonClock.instance, round = _painter(t, '_Ripples').time as ValueListenable<double>;
      // The ticks the names are told of, each by the number a picture of a name is kept under.
      final told = <int>[];
      void tell() => told.add((clock.seconds * IonClock.fps).round());
      clock.addListener(tell);
      addTearDown(() => clock.removeListener(tell));
      await _aSecond(t, 60);
      told.clear();
      await _aSecond(t, 60);
      expect(clock.users, 1);
      expect(told, [for (var i = 0; i < told.length; i++) told.first + i]);
      expect(told, hasLength(inInclusiveRange(29, 31)));

      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      final stood = clock.seconds, went = round.value;
      told.clear();
      for (var i = 0; i < 3; i++) {
        expect(await _aSecond(t, 60), inInclusiveRange(25, 32));
      }
      expect(told, isEmpty, reason: 'no name moves');
      expect(clock.seconds, stood);
      expect((round.value - went) % 1, closeTo(3 / 1.8 % 1, 0.03), reason: 'the rings went on for three seconds');
      expect(clock.running, isTrue);

      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(clock.seconds, closeTo(stood, 1 / 60 + 1e-6), reason: 'from where they stood');
      await _aSecond(t, 60);
      expect(told, [for (var i = 0; i < told.length; i++) told.first + i], reason: 'a picture of its own at every tick, as before');
      expect(told, hasLength(inInclusiveRange(29, 31)));
      expect(clock.seconds - stood, closeTo(1, 0.05));

      // Where the system asks for less motion a name does not move, and what says that someone is heard does.
      await t.pumpWidget(const SizedBox());
      await pumpScreen(t, sheet, const MediaQuery(data: MediaQueryData(disableAnimations: true), child: Column(children: [name, RippleAvatar(name: 'Maya', level: 0.6, size: 56, isolate: true)])), AppState(), platform: 'desktop');
      expect((clock.users, clock.running), (0, true));
      await t.pumpWidget(const SizedBox());
      expect(clock.running, isFalse);
    });

    testWidgets('put away as someone talks and brought back ten minutes later, the names go on from where they stood', (t) async {
      _countFrames(t);
      addTearDown(() => t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      const name = NameTag('Matt Wisniewski', id: 'galaxy-5-prismatic-uplink', style: TextStyle(fontSize: 15));
      await pumpScreen(t, await loadSheet(t), const Column(children: [name, RippleAvatar(name: 'Maya', level: 0.6, size: 56, isolate: true)]), AppState(), platform: 'desktop');
      final clock = IonClock.instance;
      final told = <int>[];
      void tell() => told.add((clock.seconds * IonClock.fps).round());
      clock.addListener(tell);
      addTearDown(() => clock.removeListener(tell));
      await _aSecond(t, 60);
      for (final away in const [[AppLifecycleState.inactive, AppLifecycleState.hidden], [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]]) {
        final stood = clock.seconds;
        told.clear();
        away.forEach(t.binding.handleAppLifecycleStateChanged);
        expect(await _aSecond(t, 60), lessThan(3), reason: 'nothing is drawn of a window nobody sees');
        await t.pump(const Duration(minutes: 10));
        expect(told, isEmpty);
        [...away.reversed.skip(1), AppLifecycleState.resumed].forEach(t.binding.handleAppLifecycleStateChanged);
        expect(await _aSecond(t, 60), inInclusiveRange(25, 32), reason: 'the rings go on too');
        expect(told, [for (var i = 0; i < told.length; i++) (stood * IonClock.fps).round() + i]);
        expect(clock.seconds - stood, closeTo(1, 0.05));
      }
    });

    testWidgets('a talking face put on another page moves as that page does', (t) async {
      final sheet = await loadSheet(t), key = GlobalKey();
      Widget pages({required bool behind}) => Column(children: [
        for (final covered in [false, true]) TickerMode(enabled: !covered, child: covered == behind ? RippleAvatar(key: key, name: 'Maya', level: 0.6, size: 56) : const SizedBox()),
      ]);
      final at = ValueNotifier(true);
      await pumpScreen(t, sheet, ValueListenableBuilder(valueListenable: at, builder: (_, behind, _) => pages(behind: behind)), AppState());
      final state = t.state(find.byType(VoiceRipples));
      for (final behind in [true, false, true]) {
        at.value = behind;
        await t.pump();
        await t.pump();
        expect(IonClock.instance.running, !behind);
        expect(t.state(find.byType(VoiceRipples)), same(state));
      }
      await t.pumpWidget(const SizedBox());
      expect(IonClock.instance.running, isFalse);
    });

    testWidgets('the rings come and go as fast on every screen as they did on one of 60 Hz', (t) async {
      final sheet = await loadSheet(t);
      for (final hz in [60, 120]) {
        _screenSays(t, hz);
        final level = ValueNotifier(0.0);
        await pumpScreen(t, sheet, Center(child: ValueListenableBuilder(valueListenable: level, builder: (_, level, _) => RippleAvatar(name: 'Maya', level: level, size: 56))), AppState());
        final strength = _painter(t, '_Ripples').strength as ValueListenable<double>;
        expect(strength.value, 0);
        // The frames since the one that brought the level, and the last of them the rings were moved in.
        var frame = 0, moved = 0, most = 0.0;
        strength.addListener(() => moved = frame);
        // A step at every frame of a 60 Hz screen, the frame that brings the level the first: 0.75 is how strong this level is.
        double after(double seconds, {required double from, required double to, required double by}) => to + (from - to) * math.pow(1 - by, 1 + seconds * 60);
        for (final (says, from, to, by) in [(0.25, 0.0, 0.75, 0.35), (0.0, 0.75, 0.0, 0.08)]) {
          level.value = says;
          frame = 0;
          await t.pump(_refresh(hz));
          expect(moved, 0);
          expect(strength.value, closeTo(after(0, from: from, to: to, by: by), 1e-6), reason: 'the first step, in the frame that brings the level');
          for (final ms in [100, 300, 1000]) {
            while (frame < ms * hz ~/ 1000) {
              frame++;
              await t.pump(_refresh(hz));
            }
            most = math.max(most, (strength.value - after(moved / hz, from: from, to: to, by: by)).abs());
          }
        }
        _perf('calls21', 'the most the rings of a voice that comes and goes were off from how strong a 60 Hz screen showed them until now, 100, 300 and 1000 ms after, on a $hz Hz screen', most.toStringAsFixed(3), 'of a whole');
        expect(most, lessThan(0.01));
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a meter\'s highest mark after a voice that had been heard for five seconds', (t) async {
      final sheet = await loadSheet(t);
      final meter = RecordingMeter()..seed({'me': [0.2]});
      addTearDown(meter.dispose);
      await pumpScreen(t, sheet, Center(child: SizedBox(height: 300, child: LevelMeter(read: () => meter.now['me']!, listenable: meter))), AppState());
      final drawn = _painter(t, '_MeterPainter').drawn as ValueListenable<({double peak, double rms, double hold})>;
      const frame = Duration(microseconds: 16667);
      // Twenty readings a second, the bars always on their way somewhere: as the one rises, the other falls.
      for (var i = 0; i < 300; i++) {
        if (i % 3 == 0) meter.seed({'me': [0.5]}, live: {'me': i % 2 == 0 ? (peak: 0.5, rms: 0.1) : (peak: 0.3, rms: 0.28)});
        await t.pump(frame);
      }
      // The loudest yet, and the bars are there; then not a sound.
      meter.seed({'me': [0.9]});
      for (var f = 0; f < 6; f++) {
        await t.pump(frame);
      }
      final top = drawn.value.hold;
      expect(drawn.value.peak, top);
      meter.seed({'me': [0]});
      var frames = 0;
      while (drawn.value.hold == top && frames < 600) {
        await t.pump(frame);
        frames++;
      }
      _perf('calls21', 'how long a meter\'s highest mark stood still once a voice heard for five seconds went quiet (made to be 1.5)', (frames / 60).toStringAsFixed(2), 'seconds');
      expect(frames / 60, closeTo(1.5, 0.1), reason: 'until 2026-12-22 as much longer as the bars had been moving');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('the banner\'s beat and the recording\'s dot are where they were at every step they are drawn in', (t) async {
      final sheet = await loadSheet(t);
      final media = _joined();
      final desk = _Desk();
      addTearDown(desk.dispose);
      final beat = GlobalKey<_ByItselfState>(), breath = GlobalKey<_ByItselfState>();
      await pumpScreen(
        t,
        sheet,
        Column(children: [
          _ByItself(key: beat, way: const Duration(milliseconds: 1400), from: 0.5, going: false),
          _ByItself(key: breath, way: const Duration(milliseconds: 1100)),
          SizedBox(width: 320, child: CallBanner(onOpen: () {})),
          Expanded(child: _studio(desk)),
        ]),
        AppState(),
        size: const Size(1060, 860),
        platform: 'desktop',
      );
      double of(String type, {required double size}) => t
          .widget<FadeTransition>(find.descendant(of: find.byWidgetPredicate((w) => '${w.runtimeType}' == type), matching: find.byWidgetPredicate((w) => w is FadeTransition && w.child is Container && (w.child! as Container).constraints?.maxWidth == size)))
          .opacity
          .value;
      double dot() => of('_RecDot', size: 10);
      double pulse() => of('CallBanner', size: 9);
      expect(pulse(), closeTo(0.35 + 0.65 * 0.5, 1e-9), reason: 'at its middle while nobody is heard');
      var (lastDot, lastPulse, dots, pulses) = (dot(), pulse(), 0, 0);
      // Heard first as a frame is made, so that both begin with that one.
      t.binding.scheduleFrameCallback((_) {
        media.levels.value = {'me': 0.3};
        beat.currentState!.go();
      });
      for (var f = 0; f < 240; f++) {
        if (f % 9 == 8) media.levels.value = {'me': 0.3};
        await t.pump(const Duration(microseconds: 16667));
        if (dot() != lastDot) {
          lastDot = dot();
          dots++;
          expect(lastDot, closeTo(0.45 + 0.55 * breath.currentState!.beat.value, 1e-6), reason: 'the dot in frame $f');
        }
        if (pulse() != lastPulse) {
          lastPulse = pulse();
          pulses++;
          expect(lastPulse, closeTo(0.35 + 0.65 * beat.currentState!.beat.value, 1e-6), reason: 'the beat in frame $f');
        }
      }
      expect(dots, greaterThan(110));
      expect(pulses, greaterThan(110));
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a meter\'s bars fall as fast as they did', (t) async {
      final sheet = await loadSheet(t);
      final meter = RecordingMeter()..seed({'me': [0.9]});
      addTearDown(meter.dispose);
      await pumpScreen(t, sheet, Center(child: SizedBox(height: 300, child: LevelMeter(read: () => meter.now['me']!, listenable: meter))), AppState());
      final drawn = _painter(t, '_MeterPainter').drawn as ValueListenable<({double peak, double rms, double hold})>;
      final from = drawn.value;
      expect(from.hold, from.peak);
      meter.seed({'me': [0]});
      // 26 and 16 dB a second on a scale of 54, from a first step of 16 ms; the highest mark for 1.5 s where it was, then
      // 0.6 of the scale a second: where it is by the frame may be a step of the clock's from here.
      double? first;
      var steps = 0, last = drawn.value;
      for (var f = 0; f < 220; f++) {
        await t.pump(const Duration(microseconds: 16667));
        if (drawn.value == last) continue;
        last = drawn.value;
        final now = f * 16667 / 1e6, s = now - (first ??= now);
        steps++;
        expect(last.peak, closeTo(math.max(0, from.peak - 26 / 54 * (s + 0.016)), 0.01), reason: 'the peak in frame $f');
        expect(last.rms, closeTo(math.max(0, from.rms - 16 / 54 * (s + 0.016)), 0.01), reason: 'the average in frame $f');
        expect(last.hold, closeTo(math.max(0, s <= 1.5 ? from.hold : from.hold - 0.6 * (s - 1.5)), 0.025), reason: 'the mark in frame $f');
      }
      expect(steps, greaterThan(90));
      expect(drawn.value, (peak: 0.0, rms: 0.0, hold: 0.0));
      await t.pumpWidget(const SizedBox());
    });
  });

  group('calls22: the waveforms in a recording\'s lanes', () {
    testWidgets('are the same columns in the same places, however many calls draw them', (t) async {
      // Theo came in late, and is out of the mix; Sam left before the end.
      final desk = _Desk(waves: {
        'e5f6a7b8': [for (var s = 0; s < 1200; s++) s < 1000 ? 0 : _loud(s, 2)],
        'c9d0e1f2': [for (var s = 0; s < 1100; s++) _loud(s, 3)],
      });
      addTearDown(desk.dispose);
      desk.setMuted('e5f6a7b8', true);
      final h = await SpaceHarness.load(t);
      await pumpScreen(t, h.sheet, _studio(desk), AppState(), size: const Size(1069, 720));
      const lanes = ValueKey('recording-lanes');
      for (final (where, zoom) in [('as the Studio opens', null), ('zoomed out a step', 'Zoom out')]) {
        if (zoom != null) {
          await t.tap(find.bySemanticsLabel(zoom));
          await t.pump(const Duration(milliseconds: 100));
        }
        final dynamic painter = t.widget<CustomPaint>(find.byKey(lanes)).painter;
        final size = t.getSize(find.byKey(lanes));
        final tracks = painter.tracks.length as int;
        expect((tracks, size.width), (5, 868.0));
        final inks = [for (var i = 0; i < tracks; i++) (painter.tracks[i].colour as Color).withValues(alpha: painter.tracks[i].out as bool ? 0.4 : 1.0).toARGB32()];
        final before = [for (var i = 0; i < tracks; i++) _columns(painter, i, size)];
        expect([for (final c in before) c.length], everyElement(greaterThan(200)), reason: 'every voice is on the page');
        final kept = _Kept();
        painter.paint(kept, size);
        final rects = [for (final r in kept.rects) if (inks.contains(r.ink)) r.rect], paths = [for (final p in kept.paths) if (inks.contains(p.ink)) p.path];
        _perf('calls22', 'rectangles drawn one by one for the waveforms of four voices and their mix at one painting of the lanes $where', rects.length, 'calls');
        _perf('calls22', 'paths drawn for those waveforms at one painting of the lanes $where', paths.length, 'calls');
        _perf('calls22', 'columns there are in those waveforms $where', before.fold<int>(0, (n, c) => n + c.length), 'columns');
        expect((rects.length, paths.length), (0, tracks), reason: 'each voice\'s columns in one go: one by one until 2026-12-22');
        expect(paths.toSet(), hasLength(paths.length), reason: 'one of its own for each voice');
        final now = [...rects, for (final p in paths) for (final m in p.computeMetrics()) m.extractPath(0, m.length).getBounds()], was = [for (final c in before) ...c];
        expect(now, hasLength(was.length));
        for (final (i, r) in now.indexed) {
          for (final (a, b) in [(r.left, was[i].left), (r.top, was[i].top), (r.right, was[i].right), (r.bottom, was[i].bottom)]) {
            if ((a - b).abs() > 0.001) fail('column $i $where is $r and was ${was[i]}');
          }
        }
        for (final scale in [1.0, 2.0]) {
          Future<Uint8List> picture(void Function(Canvas canvas) draw) async {
            final r = ui.PictureRecorder();
            draw(Canvas(r)..scale(scale));
            final p = r.endRecording(), image = await p.toImage((size.width * scale).ceil(), (size.height * scale).ceil());
            final bytes = (await image.toByteData())!.buffer.asUint8List();
            image.dispose();
            p.dispose();
            return bytes;
          }

          // The tests' renderer puts the edges of a path of so many corners at the nearest quarter of a pixel, an eighth
          // of one off at the most, and those of a rectangle where they are. Where the lanes are shown (Impeller: a Mac, a
          // phone, Windows) both are smoothed by the same four samples.
          await t.runAsync(() async {
            final a = await picture((c) => painter.paint(c, size)), b = await picture((c) => painter.paint(_OneByOne(c, inks, before), size));
            expect(_apart(a, b), lessThanOrEqualTo(256 ~/ 8), reason: 'the same picture at $scale, $where');
          });
        }
      }
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  });

  group('calls23: the voices of an opened recording on the disk', () {
    const seconds = 180, whole = seconds * RecordingPlayback.rate * 2;
    late Directory dir;
    late List<Uint8List> said;

    /// What the decoder was asked for, by track, and where to; every file as long as a voice that was there as a player
    /// opened; and what the making of a new recording was handed.
    final decoded = <({int track, String out})>[], there = <String>{}, handed = <Uint8List>[];
    late Recording recording;
    late List<_Player> players;

    /// What the decoder says it wrote; what it and the making of a recording wait for; and whether that fails.
    late ({int rate, int channels}) wrote;
    Future<void>? decoding, making;
    var fails = false;

    /// Voice [i] as it was said: [bytes] long, the second one half a second less.
    Uint8List voice(int i, [int bytes = whole]) {
      final d = Int16List(bytes ~/ 2 - i * RecordingPlayback.rate ~/ 2);
      for (var s = 0; s < d.length; s++) {
        d[s] = ((s * (37 + i)) % 1201 - 600) * ((s ~/ RecordingMeter.step * 37 + i * 53) % 97) ~/ 4;
      }
      return d.buffer.asUint8List();
    }

    setUpAll(() => said = [voice(0), voice(1)]);
    setUp(() {
      wrote = (rate: RecordingPlayback.rate, channels: 1);
      decoding = making = null;
      fails = false;
      dir = Directory.systemTemp.createTempSync('uplink-perf-opened');
      CallRecorder.folderForTest = Directory('${dir.path}/recordings')..createSync();
      decoded.clear();
      there.clear();
      handed.clear();
      players = [];
      final mp4 = File('${dir.path}/recordings/rec1.mp4')..writeAsBytesSync(_mp4(3));
      mp4.setLastModifiedSync(DateTime.now().subtract(const Duration(minutes: 5)));
      recording = Recording(id: 'rec1', path: mp4.path, space: 'general', at: DateTime(2026, 12, 22), seconds: seconds, people: const ['Maya', 'Theo']);
      RecordingPlayback.playerForTest = () {
        final p = _Player((path) {
          for (final f in RecordingPlayback.folderFor(recording).listSync().whereType<File>()) {
            if (f.lengthSync() >= said.last.length) there.add(f.path);
          }
        });
        players.add(p);
        return p;
      };
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(const MethodChannel('ghost/scribe'), (call) async {
        final a = call.arguments as Map;
        decoded.add((track: a['track'] as int, out: a['out'] as String));
        final sound = said[(a['track'] as int) - 1], out = File(a['out'] as String);
        out.writeAsBytesSync(Uint8List.sublistView(sound, 0, sound.length ~/ 2));
        await decoding;
        if (fails) throw PlatformException(code: 'decode', message: 'no such track');
        out.writeAsBytesSync(sound);
        return {'rate': wrote.rate, 'channels': wrote.channels, 'samples': sound.length ~/ 2};
      });
      messenger.setMockMethodCallHandler(const MethodChannel('ghost/recorder'), (call) async {
        if (call.method != 'mux') return null;
        final a = call.arguments as Map;
        handed.addAll([for (final p in a['inputs'] as List) File(p as String).readAsBytesSync()]);
        await making;
        if (fails) throw PlatformException(code: 'mux', message: 'no room');
        File(a['out'] as String).writeAsBytesSync(_mp4(3));
        return a['out'];
      });
    });
    tearDown(() {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(const MethodChannel('ghost/scribe'), null);
      messenger.setMockMethodCallHandler(const MethodChannel('ghost/recorder'), null);
      RecordingPlayback.playerForTest = null;
      CallRecorder.folderForTest = null;
      dir.deleteSync(recursive: true);
    });

    /// What is kept of the recording's voices, by name.
    Map<String, int> kept() => {for (final f in RecordingPlayback.folderFor(recording).listSync(recursive: true).whereType<File>()) f.path.split('/').last: f.lengthSync()};

    Future<RecordingPlayback> open() async {
      final p = RecordingPlayback(recording);
      await p.open();
      expect(p.error, isNull);
      expect(p.ready, isTrue);
      return p;
    }

    test('two voices of three minutes, opened, looked over, mixed again and opened again', () async {
      // As they were said, each in a file of its own: what is seen and heard of them is worked out from these.
      final plain = [for (final (i, bytes) in said.indexed) (File('${dir.path}/plain$i.pcm')..writeAsBytesSync(bytes)).path];
      final p = await open();
      expect([for (final d in decoded) d.track], [1, 2]);
      final bytes = kept().values.fold<int>(0, (n, b) => n + b);
      _perf('calls23', 'bytes kept on the disk for two opened voices of a three-minute recording (what was said in them is ${said[0].length + said[1].length})', bytes, 'bytes');
      _perf('calls23', 'files as big as a voice written for one voice as a recording is first opened, the decoder\'s own among them', (there.length + decoded.length) / 2, 'files');
      expect(kept(), {'v1.wav': said[0].length + 44, 'v2.wav': said[1].length + 44}, reason: 'each once: twice until 2026-12-22, with a WAV\'s header and without');
      expect(there.length + decoded.length, 4);

      expect(p.length, said[0].length ~/ 2);
      for (final (i, k) in p.keys.indexed) {
        expect(p.meter.levels[k], peaksOf(said[i]), reason: 'the waveform of voice ${i + 1}');
      }
      final files = [for (final f in plain) File(f).openSync()];
      for (final at in [for (var i = 0; i < 48; i++) p.seconds * i / 48, (p.length - 1) / RecordingPlayback.rate, p.seconds]) {
        await p.seek(at);
        for (final (i, k) in p.keys.indexed) {
          expect(p.meter.now[k], levelAt(files[i], p.position), reason: 'the level of voice ${i + 1} at $at s');
        }
      }
      for (final f in files) {
        f.closeSync();
      }

      p.setFader('v1', 0.5);
      final made = await p.save();
      expect(handed, hasLength(3));
      // The first voice at half, the second as it was said: known by its SHA-256.
      expect('${sha256.convert(handed[0])}', 'a9bbeea1df30c37811ab2dc5bc63ed77713a8a1fe1240d87d31df7c192eec4c7', reason: 'the mix, byte for byte');
      for (final i in [0, 1]) {
        expect(listEquals(handed[i + 1], said[i]), isTrue, reason: 'voice ${i + 1} as it was said, and nothing before it');
      }
      expect(made.mixedFrom, 'rec1');
      expect(File(made.path).existsSync(), isTrue);
      expect(kept().values.fold<int>(0, (n, b) => n + b), bytes, reason: 'saving leaves nothing behind');
      p.dispose();

      // Open once, it opens at once.
      decoded.clear();
      final again = await open();
      expect(decoded, isEmpty);
      expect([for (final x in players.skip(2)) x.path], [for (final x in players.take(2)) x.path]);
      again.dispose();
    });

    group('whatever was left of them', () {
      late List<Uint8List> long;
      setUpAll(() {
        long = said;
        said = [for (final i in [0, 1]) voice(i, 3 * RecordingPlayback.rate * 2)];
      });
      tearDownAll(() => said = long);

      late String folder;
      setUp(() => folder = (RecordingPlayback.folderFor(recording)..createSync(recursive: true)).path);

      /// Each voice there once, whole, as it was [said], and nothing else; and what is seen of it.
      void onceEach([RecordingPlayback? p]) {
        expect(kept(), {for (final i in [0, 1]) 'v${i + 1}.wav': said[i].length + 44});
        for (final i in [0, 1]) {
          expect(listEquals(File('$folder/v${i + 1}.wav').readAsBytesSync(), wavOf(said[i])), isTrue, reason: 'voice ${i + 1}');
          if (p != null) expect(p.meter.levels['v${i + 1}'], peaksOf(said[i]));
        }
      }

      void write(String path, Uint8List bytes, [double part = 1]) => File(path).writeAsBytesSync(Uint8List.sublistView(bytes, 0, (bytes.length * part).round()));
      void cut(String path, int by) => File(path).openSync(mode: FileMode.append)
        ..truncateSync(File(path).lengthSync() - by)
        ..closeSync();
      void twice(String voice, Uint8List bytes) {
        write('$voice.pcm', bytes);
        write('$voice.wav', wavOf(bytes));
      }

      // Until 2026-12-22 the decoder's file (.raw) was copied to .pcm and deleted, and the .wav made of that, for each voice
      // in turn; since then the .wav is made of the .raw, under the name .part.wav until it is whole.
      for (final (what, leave, anew) in <(String, void Function(String voice, Uint8List said), bool)>[
        ('both files of an earlier version', twice, false),
        ('an earlier version ended before it made the WAV', (v, s) => write('$v.pcm', s), false),
        ('an earlier version ended while it made the WAV', (v, s) {
          twice(v, s);
          cut('$v.wav', 5000);
        }, false),
        ('an earlier version ended while it copied the samples', (v, s) {
          write('$v.raw', s);
          write('$v.pcm', s, 0.5);
        }, true),
        ('an earlier version ended while it copied them again, beside a whole WAV', (v, s) {
          twice(v, s);
          write('$v.raw', s);
          write('$v.pcm', s, 0.5);
        }, true),
        ('an earlier version ended while it copied the samples, and made a WAV of those there were the next time', (v, s) {
          twice(v, Uint8List.sublistView(s, 0, s.length ~/ 2));
          write('$v.raw', s);
        }, true),
        ('an earlier version could not decode it', (v, s) => write('$v.pcm', s, 0), true),
        ('ended while it was decoded', (v, s) => write('$v.raw', s, 0.3), true),
        ('ended while its WAV was written', (v, s) {
          write('$v.raw', s);
          write('$v.part.wav', s, 0.6);
        }, true),
        ('ended before its WAV had its name', (v, s) {
          write('$v.part.wav', wavOf(s));
        }, true),
        ('ended while it was brought to 48 kHz', (v, s) {
          write('$v.raw', s);
          write('$v.part.wav.pcm', s, 0.6);
        }, true),
        ('a WAV that lost its end', (v, s) {
          twice(v, s);
          File('$v.pcm').deleteSync();
          cut('$v.wav', 2);
        }, true),
        ('a WAV of nothing', (v, s) {
          twice(v, Uint8List(0));
          File('$v.pcm').deleteSync();
        }, true),
        ('a WAV with not even its header', (v, s) => write('$v.wav', s, 0.00001), true),
        ('both files of a recording that was there before under the same name', (v, s) {
          twice(v, Uint8List.sublistView(s, 0, s.length ~/ 2));
          for (final end in ['pcm', 'wav']) {
            File('$v.$end').setLastModifiedSync(DateTime.now().subtract(const Duration(minutes: 10)));
          }
        }, true),
      ]) {
        test('$what: it opens, whole', () async {
          for (final i in [0, 1]) {
            leave('$folder/v${i + 1}', said[i]);
          }
          final p = await open();
          expect([for (final d in decoded) d.track], anew ? [1, 2] : isEmpty);
          onceEach(p);
          p.dispose();
          decoded.clear();
          (await open()).dispose();
          expect(decoded, isEmpty, reason: 'and at once from then on');
          onceEach();
        });
      }

      test('two channels of another rate become one of 48 kHz, as they did', () async {
        wrote = (rate: 44100, channels: 2);
        final plain = [
          for (final voice in said) _oneOf48(voice, rate: 44100, channels: 2),
        ];
        final p = await open(), had = said;
        addTearDown(() => said = had);
        said = plain;
        onceEach(p);
        p.dispose();
      });

      test('a voice that can\'t be decoded is said to be, leaves nothing half made, and is decoded the next time', () async {
        fails = true;
        final p = RecordingPlayback(recording);
        await p.open();
        expect(p.error, contains('no such track'));
        expect(kept(), isEmpty);
        p.dispose();
        fails = false;
        (await open()).dispose();
        onceEach();
      });

      test('a voice that can\'t be decoded leaves what an earlier version ended at in the next one as it was', () async {
        // Of both the samples were only half copied: with the decoder's file still beside them, nobody takes them for whole.
        for (final i in [0, 1]) {
          write('$folder/v${i + 1}.raw', said[i]);
          write('$folder/v${i + 1}.pcm', said[i], 0.5);
        }
        fails = true;
        final p = RecordingPlayback(recording);
        await p.open();
        expect(p.error, contains('no such track'));
        p.dispose();
        fails = false;
        decoded.clear();
        final again = await open();
        expect([for (final d in decoded) d.track], [1, 2]);
        onceEach(again);
        again.dispose();
      });

      test('closed and opened again while its voices are being decoded, it is decoded once', () async {
        final held = Completer<void>();
        decoding = held.future;
        final first = RecordingPlayback(recording), opening = first.open();
        while (decoded.isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        first.dispose();
        final second = RecordingPlayback(recording), far = <double?>[], again = (second..addListener(() => far.add(second.opening))).open();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(decoded, hasLength(1), reason: 'the one waits for the other');
        held.complete();
        await opening;
        expect(decoded, hasLength(1), reason: 'the one that was closed stops at the voice it is at');
        await again;
        expect((first.ready, second.ready), (false, true));
        expect([for (final d in decoded) d.track], [1, 2]);
        expect(far, [0.4, 0.8, null], reason: 'how far it has come, voice by voice as ever');
        expect(players, hasLength(2), reason: 'none for the one that was closed');
        onceEach(second);
        second.dispose();
      });

      test('opened twice at once, or closed however often, it is decoded once and nothing waits for ever', () async {
        final held = Completer<void>();
        decoding = held.future;
        final all = [for (var i = 0; i < 4; i++) RecordingPlayback(recording)], opens = [for (final p in all) p.open()];
        all[2].dispose();
        all[3].dispose();
        held.complete();
        await Future.wait(opens);
        expect([for (final p in all) p.ready], [true, true, false, false]);
        expect([for (final d in decoded) d.track], [1, 2]);
        onceEach(all[1]);
        all[0].dispose();
        all[1].dispose();

        // Closed before it came to anything, with none after it: its voices are decoded all the same, as they were.
        RecordingPlayback.folderFor(recording).deleteSync(recursive: true);
        decoded.clear();
        final p = RecordingPlayback(recording), opening = p.open();
        p.dispose();
        await opening;
        expect([for (final d in decoded) d.track], [1, 2]);
        onceEach();
      });

      test('a saving leaves nothing behind: made, failed, or cut off as the app ended', () async {
        // Cut off in an earlier run of the app.
        final left = Directory('$folder/save-rec1f')..createSync();
        write('${left.path}/mix.pcm', said[0]);
        final p = await open();
        expect(left.existsSync(), isFalse);
        fails = true;
        await expectLater(p.save(), throwsA(isA<PlatformException>()));
        expect(p.saving, isFalse);
        onceEach();
        fails = false;
        handed.clear();

        // One that goes on is let be, however often the recording is opened.
        final held = Completer<void>();
        making = held.future;
        p.setMuted('v2', true);
        final saving = p.save();
        while (handed.isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(kept(), hasLength(5), reason: 'the two voices; and for the encoders the mix and the voices plain');
        final again = await open();
        expect(kept(), hasLength(5));
        again.dispose();
        held.complete();
        final made = await saving;
        expect(File(made.path).existsSync(), isTrue);
        expect(listEquals(handed[1], said[0]) && listEquals(handed[2], said[1]), isTrue, reason: 'each as it was said, muted in the mix or not');
        onceEach();
        p.dispose();
      });

      test('one opened from a file that is in no list leaves nothing once it is closed, while it is saved too', () async {
        final p = RecordingPlayback(recording)..passing = true;
        await p.open();
        onceEach(p);
        p.dispose();
        await pumpEventQueue();
        expect(Directory(folder).existsSync(), isFalse);

        final again = RecordingPlayback(recording)..passing = true;
        await again.open();
        final held = Completer<void>();
        making = held.future;
        final saving = again.save();
        while (handed.isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        again.dispose();
        await pumpEventQueue();
        expect(kept(), hasLength(5), reason: 'what is saved is let finish');
        held.complete();
        expect(File((await saving).path).existsSync(), isTrue);
        expect(Directory(folder).existsSync(), isFalse);
      });
    });
  });

  group('calls24: music played to a call', () {
    const never = Song(track: '4cOdK2wGLETKBW3PvgPWqT', title: 'Never Gonna Give You Up', artist: 'Rick Astley', length: Duration(seconds: 213));
    var now = DateTime(2026, 11, 25, 20);

    /// This device in a call with Maya, on a computer with Spotify, the call's page and the line over it on the screen (as
    /// test/ui/inbox/spotify_panel_test.dart sets the app's own music up).
    Future<({VoiceSession maya, FakeSpotify spotify})> page(WidgetTester t) async {
      final m = SpotifyMusic.instance, hub = FakeHub(), channel = VoiceChannel.make('Friday');
      final me = VoiceSession(channel: channel, route: FakeRoute(hub, 'me-id'), media: FakeMedia(), name: 'Me');
      final maya = VoiceSession(channel: channel, route: FakeRoute(hub, 'maya'), media: FakeMedia(), name: 'Maya');
      final app = FakeSpotify(), source = FakeSource();
      now = DateTime(2026, 11, 25, 20);
      m
        ..isOn = (() => true)
        ..maySpeak = ((_) => true)
        ..app = (() => app)
        ..source = (() => source)
        ..clock = (() => now)
        ..lookUp = ((id) async => Song(track: id))
        ..ways = (() => (servers: const [], relay: false))
        ..player = (() => null)
        ..store = AppState()
        ..speaker = (() => null)
        ..makeEar = ({required servers, required relayOnly, required onCandidate, required onState, required onLossless}) => FakeEar(servers, relayOnly, onCandidate, onState, onLossless);
      SongCover.image = (_) => MemoryImage(base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='));
      await t.runAsync(() async {
        await maya.join();
        await me.join();
        await spotify.settle();
        m.followSession(me);
      });
      Voice.instance.session = me;
      addTearDown(() {
        Voice.instance.session = null;
        m
          ..followSession(null)
          ..store = null;
        SongCover.image = (url) => NetworkImage(url);
      });
      final sheet = await loadSheet(t);
      await pumpScreen(t, sheet, const Column(children: [MusicLine(), Expanded(child: SpaceCallPage(inline: true))]), AppState()..set(CallLayout.pref, CallLayout.list.name), size: const Size(1280, 800), platform: 'desktop');
      return (maya: maya, spotify: app);
    }

    Finder onPage(String words) => find.descendant(of: find.byType(SpaceCallPage), matching: find.text(words));

    /// [what] done, and the frame after it: how many times the call was read whole for it, and the widgets of its page built.
    Future<({int reads, int built})> after(WidgetTester t, Future<void> Function() what) async {
      SpaceCall.reads = 0;
      final built = await _built(find.byType(SpaceCallPage), () async {
        await t.runAsync(() async {
          await what();
          await spotify.settle();
        });
        await t.pump();
      });
      return (reads: SpaceCall.reads, built: _sum(built));
    }

    testWidgets('the call\'s page while a song plays on, on the device that plays it and on another', (t) async {
      final call = await page(t), m = SpotifyMusic.instance;
      final began = await after(t, () async {
        await m.start();
        await m.add('spotify:track:${never.track}');
        // Pressed, and playing: what Spotify says from now on is of this song.
        await spotify.settle();
        await m.look();
      });
      expect(m.mine, isTrue);
      expect(began.reads, greaterThan(0));
      expect(onPage('Spotify'), findsOneWidget, reason: 'the music is among the people');
      final music = SpotifyMusic.instance;
      var reads = 0, built = 0;
      for (var i = 1; i <= 10; i++) {
        final (reads: r, built: b) = await after(t, () async {
          now = now.add(const Duration(seconds: 1));
          call.spotify.to(i);
          await music.look();
        });
        reads += r;
        built += b;
      }
      expect(music.state!.position, const Duration(seconds: 10), reason: 'it played on');
      _perf('calls24', 'times the whole call is read afresh in ten seconds of a song, on the device that plays it', reads, 'reads');
      _perf('calls24', 'widgets of the call\'s page built again in those ten seconds', built, 'widgets');
      expect((reads, built), (0, 0), reason: 'nothing the page shows has changed');
      final ended = await after(t, music.stop);
      expect(ended.reads, greaterThan(0));
      expect(onPage('Spotify'), findsNothing);

      Future<({int reads, int built})> says({int position = 1, Song song = never, bool playing = true, String trouble = ''}) => after(t, () async {
        now = now.add(const Duration(seconds: 5));
        call.maya.sayMusic({'k': 'state', ...MusicState(now: QueuedSong(id: 1, song: song, by: 'maya'), position: Duration(seconds: position), playing: playing, at: now, trouble: trouble).toWire()});
      });
      expect((await says()).reads, greaterThan(0));
      expect(onPage('playing Never Gonna Give You Up'), findsOneWidget);
      final a = await says(position: 6), b = await says(position: 11);
      expect(music.state!.position, const Duration(seconds: 11));
      _perf('calls24', 'times the whole call is read afresh for two words of how far a song has come, on another device', a.reads + b.reads, 'reads');
      _perf('calls24', 'widgets of the call\'s page built again for those two', a.built + b.built, 'widgets');
      expect((a.reads + b.reads, a.built + b.built), (0, 0));

      // What the page does show of it, each a frame later.
      expect((await says(playing: false)).reads, greaterThan(0));
      expect(onPage('paused'), findsOneWidget);
      expect((await says()).reads, greaterThan(0));
      expect(onPage('playing Never Gonna Give You Up'), findsOneWidget);
      const other = Song(track: '11dFghVXANMlKmJXsNCbNl', title: 'Cut To The Feeling', artist: 'Carly Rae Jepsen', length: Duration(seconds: 208));
      expect((await says(song: other)).reads, greaterThan(0));
      expect(onPage('playing Cut To The Feeling'), findsOneWidget);
      String? cover() => t.widget<SongCover>(find.descendant(of: find.byType(SpaceCallPage), matching: find.byType(SongCover))).url;
      expect(cover(), isNull);
      const cov = 'ab67616d00001e027359994525d219f64872d3b1';
      expect((await says(song: other.copyWith(cover: cov))).reads, greaterThan(0));
      expect(cover(), endsWith(cov));
      // And the line over the call, which says what is wrong too.
      await says(song: other, playing: false, trouble: 'closed');
      expect(find.text('Spotify was closed on their computer.'), findsOneWidget);
      final over = await after(t, () async => call.maya.sayMusic({'k': 'stop'}));
      expect(over.reads, greaterThan(0));
      expect(onPage('Spotify'), findsNothing);
      expect(find.byKey(const ValueKey('music-line')), findsNothing);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  });

  group('calls25: a talking face that is painted, not built', () {
    testWidgets('a square one, and Dial-Up\'s mark by who is in voice', (t) async {
      final h = await SpaceHarness.load(t);
      await pumpScreen(t, bevelled(h.sheet), const Center(child: RippleAvatar(name: 'Maya', level: 0.6, size: 44)), AppState());
      final face = await _built(find.byType(RippleAvatar), () => _sixty(t));
      _perf('calls25', 'widgets built again in 60 frames for one talking square face', _sum(face), 'widgets');
      expect(face, isEmpty);

      final room = h.room();
      addTearDown(room.close);
      _joined(channel: room.channel, me: room.me).levels.value = {'me': 0.65};
      await pumpScreen(t, bevelled(h.sheet), HangoutChat(room: room), AppState(), size: const Size(1130, 940));
      final mark = find.ancestor(of: find.byWidgetPredicate((w) => w is CustomPaint && '${w.painter.runtimeType}' == '_Speaker'), matching: find.byType(VoiceRipples));
      expect(mark, findsOneWidget);
      final built = await _built(mark, () => _sixty(t));
      _perf('calls25', 'widgets built again in 60 frames for the mark by someone talking in Dial-Up\'s People Here', _sum(built), 'widgets');
      final outside = await _paintedOutside(t.renderObject(mark), () => _sixty(t));
      _perf('calls25', 'parts of the space painted again round that mark in those 60 frames', outside, 'render objects');
      expect((_sum(built), outside), (0, 0));
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('the row of the music in a circle\'s list', (t) async {
      final sheet = await loadSheet(t);
      final v = sampleCircleView(wide: true);
      final lounge = v.spaces.firstWhere((s) => s.name == 'Lounge');
      _joined(channel: lounge.channel).levels.value = {'music': 0.5};
      final view = CircleView(
        circle: sampleCircle,
        spaces: [
          for (final s in v.spaces)
            s.name != 'Lounge'
                ? s
                : CircleSpaceView(space: s.space, channel: s.channel, inVoice: const ['You', 'Maya'], people: const [CircleVoicePerson(id: 'me', name: 'You'), CircleVoicePerson(id: 'maya', name: 'Maya')], here: true, music: (song: 'Cut To The Feeling', cover: null)),
        ],
        wide: true,
        online: 5,
        onOpen: v.onOpen,
        onNewSpace: v.onNewSpace,
        onSettings: v.onSettings,
        onInvite: v.onInvite,
        onBack: v.onBack,
        onMenu: v.onMenu,
      );
      await pumpScreen(t, sheet, CircleList(view: view), AppState(), size: const Size(320, 860), platform: 'desktop');
      final row = find.ancestor(of: find.byType(SongCover), matching: find.byType(RippleAvatar));
      expect(row, findsOneWidget);
      await _sixty(t);
      final outside = await _paintedOutside(t.renderObject(row), () => _sixty(t));
      _perf('calls25', 'parts of a circle\'s list painted again in 60 frames round the face of the music played to its call', outside, 'render objects');
      expect(outside, 0);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });

    // A face as it was drawn until 2026-12-22: built at every frame, its line a box over it.
    Widget old(BuildContext context, {required double level, required double corner, required bool ringed, required Widget child}) {
      final ink = context.tokens.online;
      final face = VoiceFace(size: 44, child: child);
      // The line: over a square's edge, just outside a squircle.
      const width = 2.5;
      final out = corner > 0 ? width : 0.0;
      Widget lined(Color color) => Stack(clipBehavior: Clip.none, children: [
        face,
        Positioned(
          left: -out,
          top: -out,
          right: -out,
          bottom: -out,
          child: IgnorePointer(child: DecoratedBox(decoration: BoxDecoration(borderRadius: BorderRadius.circular(corner > 0 ? corner + out : 0), border: Border.all(color: color, width: width)))),
        ),
      ]);
      return SizedBox.square(
        dimension: 44,
        child: VoiceRipples(
          level: level,
          color: ink,
          reach: 22 * 0.6,
          corner: corner,
          builder: (context, strength) => strength <= 0.05 && !ringed ? face : lined(strength > 0.05 ? ink.withValues(alpha: (0.4 + strength * 0.6).clamp(0, 1)) : ink),
        ),
      );
    }

    for (final (what, sprites, corner) in [('a square', false, 0.0), ('a squircle', true, 17.0)]) {
      testWidgets('$what is the same picture as it was, and the same face all along', (t) async {
        final sheet = bevelled(await loadSheet(t), sprites: sprites);
        if (sprites) {
          final r = ui.PictureRecorder();
          Canvas(r)
            ..drawColor(const Color(0xFF336699), BlendMode.src)
            ..drawCircle(const Offset(17, 17), 11, Paint()..color = const Color(0xFFCCAA44));
          final picture = r.endRecording(), tile = picture.toImageSync(34, 34), had = ResourcePacks.instance.current;
          const ink = Color(0xFF336699);
          ResourcePacks.instance.current = ResourcePack(
            entry: const PackEntry(id: 'local', name: 'Fixture', author: 'Test', commit: 'local'),
            sprites: {'other/minimap_orb_frame_small': tile},
            colours: const PackColours(window: ink, panel: ink, parchment: ink, band: ink, button: ink, line: ink),
          );
          addTearDown(() {
            ResourcePacks.instance.current = had;
            tile.dispose();
            picture.dispose();
          });
        }
        for (final ringed in [false, true]) {
          // Before a word, as they speak up, speak on, drop their voice and stop, and all the way through the rings' going.
          Future<({List<Uint8List> shots, int mounted})> through(Widget Function(BuildContext context, double level, Widget child) face) async {
            final level = ValueNotifier(0.0), shots = <Uint8List>[];
            _Mounts.count = 0;
            // The clock of what moves goes on from the tick it stopped at: at one of this screen's, for both.
            IonClock.instance.attach();
            for (var f = 0; f < 4; f++) {
              await t.pump(const Duration(microseconds: 16667));
            }
            IonClock.instance.detach();
            await pumpScreen(
              t,
              sheet,
              Center(
                child: RepaintBoundary(
                  key: const ValueKey('shot'),
                  child: ColoredBox(
                    color: const Color(0xFFF4F4F4),
                    child: Padding(padding: const EdgeInsets.all(30.3), child: ValueListenableBuilder(valueListenable: level, builder: (context, level, _) => face(context, level, const _Mounts()))),
                  ),
                ),
              ),
              AppState(),
            );
            for (final (says, frames) in [(0.0, 1), (0.6, 1), (0.6, 3), (0.6, 40), (0.3, 5), (0.0, 1), (0.0, 7), (0.0, 12), (0.0, 12), (0.0, 12), (0.0, 60)]) {
              level.value = says;
              for (var f = 0; f < frames; f++) {
                await t.pump(const Duration(microseconds: 16667));
              }
              await t.runAsync(() async {
                final image = await t.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('shot'))).toImage(pixelRatio: 2);
                shots.add((await image.toByteData())!.buffer.asUint8List());
                image.dispose();
              });
            }
            await t.pumpWidget(const SizedBox());
            return (shots: shots, mounted: _Mounts.count);
          }

          final was = await through((context, level, child) => old(context, level: level, corner: corner, ringed: ringed, child: child));
          final now = await through((_, level, child) => RippleAvatar(name: 'Maya', level: level, size: 44, ringed: ringed, child: child));
          expect([for (var i = 1; i < was.shots.length - 1; i++) _apart(was.shots[i], was.shots[i - 1])], everyElement(greaterThan(8)), reason: 'no two moments are the same picture, until the rings are gone');
          expect([for (final (i, s) in was.shots.indexed) _apart(s, now.shots[i])], everyElement(lessThanOrEqualTo(8)), reason: '$what${ringed ? ', ringed' : ''}');
          _perf('calls25', 'times the picture in $what${ringed ? ' of someone in a call' : ''} is put up as they talk once', now.mounted, 'times');
          expect(now.mounted, 1);
        }
      });
    }
  });

  group('calls26: how loud someone is, under another page', () {
    testWidgets('ten new levels while the call is covered, and the page over it gone', (t) async {
      final levels = ValueNotifier<Map<String, double>>(const {'a': 0.02}), shown = ValueNotifier(true);
      var builds = 0;
      double? drawn;
      await t.pumpWidget(ValueListenableBuilder(
        valueListenable: shown,
        builder: (_, on, child) => TickerMode(enabled: on, child: child!),
        child: VoiceLevelBuilder(
          levels: levels,
          id: 'a',
          builder: (_, level) {
            builds++;
            drawn = level;
            return const SizedBox();
          },
        ),
      ));
      expect(drawn, 0.02);
      shown.value = false;
      await t.pump();
      builds = 0;
      for (var i = 1; i <= 10; i++) {
        levels.value = {'a': i / 12};
        await t.pump();
      }
      _perf('calls26', 'times what shows someone\'s voice is built for ten new levels under another page', builds, 'builds');
      expect(builds, 0);
      shown.value = true;
      await t.pump();
      expect(drawn, 10 / 12, reason: 'as loud as they are by then, in the first frame back');
      builds = 0;
      levels.value = const {'a': 0.1};
      await t.pump();
      expect((builds, drawn), (1, 0.1));
      // A page that comes and goes with nobody any louder has nothing built.
      for (final on in [false, true]) {
        shown.value = on;
        await t.pump();
      }
      expect(builds, 1);
    });

    testWidgets('put on another page, as that page is', (t) async {
      final levels = ValueNotifier<Map<String, double>>(const {'a': 0.02}), key = GlobalKey();
      double? drawn;
      Widget pages({required bool behind}) => Column(children: [
        for (final covered in [false, true])
          TickerMode(
            enabled: !covered,
            child: covered != behind
                ? const SizedBox()
                : VoiceLevelBuilder(
                    key: key,
                    levels: levels,
                    id: 'a',
                    builder: (_, level) {
                      drawn = level;
                      return const SizedBox();
                    },
                  ),
          ),
      ]);
      var level = 0.02;
      for (final behind in [true, false, true, false]) {
        await t.pumpWidget(pages(behind: behind));
        expect(drawn, level, reason: 'as loud as they are by then');
        final was = level;
        levels.value = {'a': level += 0.2};
        await t.pump();
        expect(drawn, behind ? was : level);
      }
    });
  });
}

/// A picture for a face that counts how many times it was put up.
class _Mounts extends StatefulWidget {
  const _Mounts();
  static int count = 0;

  @override
  State<_Mounts> createState() => _MountsState();
}

class _MountsState extends State<_Mounts> {
  @override
  void initState() {
    super.initState();
    _Mounts.count++;
  }

  @override
  Widget build(BuildContext context) => const ColoredBox(color: Color(0xFF3355AA));
}

// --- the lanes -----------------------------------------------------------------------------------------------------------

/// The columns of the waveform of track [i], each drawn by itself until 2026-12-22 (lib/ui/calls/recording_float.dart's
/// _TimelinePainter, [lanes]).
List<Rect> _columns(dynamic lanes, int i, Size size) {
  final double start = lanes.start, perSecond = lanes.perSecond, rulerH = lanes.rulerH, laneH = lanes.laneH;
  final List<double> levels = lanes.tracks[i].levels;
  double x(double second) => (second - start) * perSecond;
  final left = math.max(x(0), -4.0), right = math.min(x(levels.length / RecordingMeter.perSecond), size.width + 4);
  if (levels.isEmpty || right <= left) return const [];
  const nameH = 13.0;
  final top = rulerH + laneH * i + 3, h = laneH - 7;
  final mid = top + nameH + (h - nameH) / 2, half = (h - nameH) / 2 - 2;
  double tall(double level) => math.max(0.75, math.sqrt(level.clamp(0.0, 1.0)) * half);
  final stepW = perSecond / RecordingMeter.perSecond;
  if (stepW >= 2) {
    final from = math.max(0, (start * RecordingMeter.perSecond).floor());
    final to = math.min(levels.length, ((start + size.width / perSecond) * RecordingMeter.perSecond).ceil() + 1);
    return [
      for (var k = from; k < to; k++)
        Rect.fromLTRB(x(k / RecordingMeter.perSecond) + 0.5, mid - tall(levels[k]), x(k / RecordingMeter.perSecond) + stepW - 0.5, mid + tall(levels[k])),
    ];
  }
  final out = <Rect>[];
  for (var px = math.max(0, left.floor()); px < math.min(size.width, right).ceil(); px++) {
    final a0 = ((start + px / perSecond) * RecordingMeter.perSecond).floor();
    final a1 = math.min(levels.length, ((start + (px + 1) / perSecond) * RecordingMeter.perSecond).ceil());
    var peak = 0.0;
    for (var k = math.max(0, a0); k < a1; k++) {
      if (levels[k] > peak) peak = levels[k];
    }
    out.add(Rect.fromLTRB(px.toDouble(), mid - tall(peak), px + 1.0, mid + tall(peak)));
  }
  return out;
}

/// A canvas that draws nothing and keeps the rectangles and the paths it was handed, each with its colour.
class _Kept extends Fake implements Canvas {
  final rects = <({Rect rect, int ink})>[];
  final paths = <({Path path, int ink})>[];

  @override
  void drawRect(Rect rect, Paint paint) => rects.add((rect: rect, ink: paint.color.toARGB32()));
  @override
  void drawPath(Path path, Paint paint) => paths.add((path: path, ink: paint.color.toARGB32()));
  @override
  void drawRRect(RRect rrect, Paint paint) {}
  @override
  void drawParagraph(ui.Paragraph paragraph, Offset offset) {}
  @override
  void clipRect(Rect rect, {ui.ClipOp clipOp = ui.ClipOp.intersect, bool doAntiAlias = true}) {}
  @override
  void clipRRect(RRect rrect, {bool doAntiAlias = true}) {}
  @override
  void save() {}
  @override
  void restore() {}
}

/// What is drawn on it goes on to [_to], but for a path in one of [inks]: in its place that track's [columns], one by one.
class _OneByOne extends Fake implements Canvas {
  _OneByOne(this._to, this.inks, List<List<Rect>> columns) : _left = [...columns.where((c) => c.isNotEmpty)];
  final Canvas _to;
  final List<int> inks;
  final List<List<Rect>> _left;

  @override
  void drawPath(Path path, Paint paint) {
    if (!inks.contains(paint.color.toARGB32())) return _to.drawPath(path, paint);
    for (final r in _left.removeAt(0)) {
      _to.drawRect(r, paint);
    }
  }

  @override
  void drawRect(Rect rect, Paint paint) => _to.drawRect(rect, paint);
  @override
  void drawRRect(RRect rrect, Paint paint) => _to.drawRRect(rrect, paint);
  @override
  void drawParagraph(ui.Paragraph paragraph, Offset offset) => _to.drawParagraph(paragraph, offset);
  @override
  void clipRect(Rect rect, {ui.ClipOp clipOp = ui.ClipOp.intersect, bool doAntiAlias = true}) => _to.clipRect(rect, clipOp: clipOp, doAntiAlias: doAntiAlias);
  @override
  void clipRRect(RRect rrect, {bool doAntiAlias = true}) => _to.clipRRect(rrect, doAntiAlias: doAntiAlias);
  @override
  void save() => _to.save();
  @override
  void restore() => _to.restore();
}

// --- the recording --------------------------------------------------------------------------------------------------------

/// A voice's player that plays nothing: where it was opened, and [onOpen] told of it.
class _Player implements VoicePlayer {
  _Player(this.onOpen);
  final void Function(String path) onOpen;
  String? path;

  @override
  Future<void> open(String path) async {
    this.path = path;
    onOpen(path);
  }

  @override
  Future<void> play() async => isPlaying = true;
  @override
  Future<void> pause() async => isPlaying = false;
  @override
  Future<void> seek(Duration to) async => position = to;
  @override
  Future<void> setGain(double gain) async {}
  @override
  Duration position = Duration.zero;
  @override
  bool isPlaying = false;
  @override
  Future<void> dispose() async {}
}

/// An MP4 of [tracks] tracks of sound, as a platform writes it, to be named (test/voice/call_recording_test.dart's, shorter).
Uint8List _mp4(int tracks) {
  Uint8List box(String type, List<List<int>> body) {
    final all = BytesBuilder()..add(latin1.encode(type));
    body.forEach(all.add);
    return Uint8List.fromList([...(ByteData(4)..setUint32(0, all.length + 4)).buffer.asUint8List(), ...all.toBytes()]);
  }

  List<int> of(ByteData d) => d.buffer.asUint8List();
  Uint8List trak(int id) => box('trak', [
    box('tkhd', [of(ByteData(84)..setUint32(0, 7)..setUint32(12, id))]),
    box('mdia', [
      box('hdlr', [[0, 0, 0, 0, 0, 0, 0, 0, ...latin1.encode('soun'), for (var i = 0; i < 12; i++) 0, ...latin1.encode('SoundHandler'), 0]]),
      box('minf', [box('stbl', [box('stco', [of(ByteData(12)..setUint32(4, 1)..setUint32(8, 24))])])]),
    ]),
  ]);
  return Uint8List.fromList([
    ...box('ftyp', [latin1.encode('isom')]),
    ...box('mdat', [Uint8List(100)]),
    ...box('moov', [box('mvhd', [Uint8List(100)]), for (var i = 1; i <= tracks; i++) trak(i)]),
  ]);
}
