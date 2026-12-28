import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/files/files_model.dart' show SpaceFile;
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/kit/semantic_colors.dart';
import 'package:ghost_messaging/kit/settings_type.dart' show pageText;
import 'package:uplink_crypto/crypto.dart' show NetCrypto, NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner, RoomEvent;
import 'package:ghost_messaging/plugins/live_captions.dart';
import 'package:ghost_messaging/plugins/record_call.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/watch_together.dart';
import 'package:ghost_messaging/ui/calls/call_layouts.dart';
import 'package:ghost_messaging/ui/circles/new_circle.dart' show circleHueInk;
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/look/ion_name.dart' show IonClock;
import 'package:ghost_messaging/ui/calls/recording_ui.dart' show RecordingStudio;
import 'package:ghost_messaging/ui/look/ripple_avatar.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/space_designs/space_design.dart';
import 'package:ghost_messaging/ui/space_designs/telegram.dart';
import 'package:ghost_messaging/ui/calls/voice_screen.dart' show CallPanel, VoiceScreen;
import 'package:ghost_messaging/voice/call_wait.dart';
import 'package:ghost_messaging/voice/captions.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/recorder.dart' show CallRecorder;
import 'package:ghost_messaging/voice/roles.dart';
import 'package:uplink_voice/rtc.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_messaging/voice/watch_together.dart';
import 'package:glacier/glacier.dart';

import '../support/call_crowd.dart';
import '../support/circle_records.dart';
import '../support/list_harness.dart';
import '../support/space_call_harness.dart';
import '../support/space_store.dart';

/// What a call's screens do while they are open and nothing on them changes: counted, never timed, so the numbers are
/// the same on every machine. Each is printed as `PERF|<finding>|<what was counted>|<number>|<unit>`.
void _perf(String id, String what, num n, String unit) => debugPrint('PERF|$id|$what|${n is double ? n.toStringAsFixed(n == n.roundToDouble() ? 0 : 1) : n}|$unit');

// --- counting --------------------------------------------------------------------------------------------------------

/// How many widgets were built again while [during] ran, by [of] (what an element is counted as; null for not at all).
Future<Map<String, int>> _built(Future<void> Function() during, {required String? Function(Element e) of}) async {
  final out = <String, int>{};
  debugOnRebuildDirtyWidget = (e, once) {
    final as = of(e);
    if (as != null) out[as] = (out[as] ?? 0) + 1;
  };
  try {
    await during();
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  return out;
}

/// The nearest of [parts] (widget types by name) an element is in or is; null outside all of them.
String? Function(Element e) _under(Set<String> parts) => (e) {
      final own = '${e.widget.runtimeType}';
      if (parts.contains(own)) return own;
      String? found;
      e.visitAncestorElements((a) {
        final n = '${a.widget.runtimeType}';
        if (!parts.contains(n)) return true;
        found = n;
        return false;
      });
      return found;
    };

/// The keyed widget named [prefix] and an id that an element is under, by that id: a person's tile or row.
String? Function(Element e) _keyed(String prefix) => (e) {
      String? idOf(Element a) {
        final k = a.widget.key;
        return k is ValueKey<String> && k.value.startsWith(prefix) ? k.value.substring(prefix.length) : null;
      }

      var id = idOf(e);
      if (id == null) {
        e.visitAncestorElements((a) => (id = idOf(a)) == null);
      }
      return id;
    };

/// How many render objects were painted while [during] ran: all of them, and those outside [apart].
Future<({int all, int rest})> _painted(Future<void> Function() during, {required RenderObject apart}) async {
  var all = 0, rest = 0;
  debugOnProfilePaint = (r) {
    all++;
    for (RenderObject? at = r; at != null; at = at.parent) {
      if (identical(at, apart)) return;
    }
    rest++;
  };
  try {
    await during();
  } finally {
    debugOnProfilePaint = null;
  }
  return (all: all, rest: rest);
}

/// A second of frames, as a 60 Hz screen draws them.
Future<void> _second(WidgetTester tester) async {
  for (var f = 0; f < 60; f++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

/// A canvas that draws nothing and keeps which paths and paints it was handed.
class _Handed extends Fake implements Canvas {
  final Set<Path> paths = Set.identity();
  final Set<Paint> paints = Set.identity();
  int drawn = 0;

  @override
  void drawPath(Path path, Paint paint) {
    drawn++;
    paths.add(path);
    paints.add(paint);
  }
}

/// How strong a talking person's rings are and where they are in their round, by the time alone: once round in 1.8
/// seconds while they go, and in each sixtieth of a second 0.35 of the way up to how strong the voice wants them, or 0.08
/// of it down; one of those for a new level, in the frame it comes with. (A step at every frame until 2026-12-22, however
/// many of them a screen draws: as fast as this on one of sixty.)
class _Rings {
  double time = 0, strength = 0;

  /// They go round: from a word until they have faded.
  bool going = false;
  double _want = 0, _moved = 0;
  double? _eased;

  static double _toward(double at, double want, double seconds) => want + (at - want) * math.pow(want > at ? 0.65 : 0.92, seconds * 60);

  /// The frame at [now], in seconds, with a [tick] of their clock, a new [level] or both.
  void frame(double now, {required bool tick, double? level}) {
    final gone = _eased == null ? 1 / 60 : now - _eased!, before = strength, was = _want;
    void ease() => strength = _want == was ? _toward(before, was, gone) : _toward(_toward(before, was, math.max(0, gone - 1 / 60)), _want, 1 / 60);
    if (tick) {
      time = (time + (now - _moved) / 1.8) % 1;
      _moved = now;
      ease();
      going = _want > 0 || strength >= 0.02;
    }
    if (level != null) {
      final speaks = level > RippleAvatar.talking;
      if (speaks && !going) _moved = now;
      going = speaks || (going && strength >= 0.02);
      _want = speaks ? math.min(1, 0.35 + level * 1.6) : 0;
      ease();
    }
    _eased = now;
  }
}

// --- the call made up for the count ----------------------------------------------------------------------------------

/// A relay of one process: what one says, everyone else in the room hears (as test/voice/perf_rooms_test.dart).
class _Hub {
  final Map<String, Map<String, _Route>> rooms = {};
}

class _Route implements VoiceRoute {
  _Route(this.hub, this.me);
  final _Hub hub;
  @override
  final String me;
  final _events = StreamController<RoomEvent>.broadcast(sync: true);
  final _packets = StreamController<({String room, String from, Uint8List bytes})>.broadcast(sync: true);

  @override
  Future<List<String>> join(String room, String token) async {
    final r = hub.rooms[room] ??= {}, others = r.keys.toList();
    r[me] = this;
    for (final o in [...r.values]) {
      if (o != this) scheduleMicrotask(() => o._events.add(RoomEvent(room, came: me)));
    }
    return others;
  }

  @override
  void leave(String room) {
    if (hub.rooms[room]?.remove(me) == null) return;
    for (final o in [...hub.rooms[room]!.values]) {
      scheduleMicrotask(() => o._events.add(RoomEvent(room, went: me)));
    }
  }

  @override
  void send(String room, Uint8List bytes) {
    for (final o in [...?hub.rooms[room]?.values]) {
      if (o != this) scheduleMicrotask(() => o._packets.add((room: room, from: me, bytes: bytes)));
    }
  }

  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => _events.stream;
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => _packets.stream;
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
}

/// No microphone, no camera and no connection to anyone.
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

final _circle = Circle(
  seed: '7' * 64,
  owner: '',
  manifest: CircleManifest(owner: '', version: 1, name: 'Night Owls', hue: 'indigo', icon: 'sparkles', spaces: [
    CircleSpace(seed: '7b' * 32, name: 'Lounge'),
    CircleSpace(seed: '7a' * 32, name: 'General', kind: SpaceKind.text, order: 1),
    CircleSpace(seed: '7c' * 32, name: 'Games', kind: SpaceKind.text, order: 2),
  ]),
);

VoiceChannel _space(String name) => _circle.channels.firstWhere((c) => c.name == name);

/// This device in [channel]'s call as Voice.join leaves it, without a relay or WebRTC: joined, the microphone heard,
/// [others] in it with it.
VoiceSession _joined(VoiceChannel channel, Iterable<String> others, {bool micLive = true}) {
  final v = Voice.instance;
  final s = VoiceSession(channel: channel, route: _Route(_Hub(), v.me ?? 'me-id'), media: _NoMedia(), name: 'Me');
  for (final (i, id) in others.indexed) {
    s.members[id] = VoiceMember(id, name: crowdNames[i % crowdNames.length], muted: i % 4 == 1);
  }
  s
    ..joined = true
    ..since = DateTime.now()
    ..addListener(v.notifyListeners);
  v
    ..media = (RtcMedia()..micLive.value = micLive)
    ..session = s
    ..notifyListeners();
  return s;
}

/// The app's own window with a circle open, twelve people in each of two of its spaces, and this device in the
/// Lounge's call with them: the call over its chat, beside the circle's list.
Future<({HangoutRoom room, List<HangoutRoom> here, List<HangoutRoom> elsewhere, VoiceSession session, AppState app})> _window(WidgetTester tester) async {
  ListPhone([for (var i = 1; i < 9; i++) ListPhone.conversation(i, '+1555123000$i', 'See you at $i', name: 'Friend $i')]).install();
  final hub = _Hub();
  await Circles.instance.join(_circle);
  final me = NetKeys.generate();
  Voice.instance.testRoute = _Route(hub, me.id);
  final keys = [for (var i = 0; i < 12; i++) NetKeys.generate()];
  List<HangoutRoom> people(VoiceChannel c) => [
        for (final (i, k) in keys.indexed) HangoutRoom(channel: c, route: _Route(hub, k.id), name: crowdNames[i], signer: KeysSigner(k), store: MemoryHangoutStore()),
      ];
  final here = people(_space('Lounge')), elsewhere = people(_space('General'));
  final app = AppState();
  Voice.instance.testApp = app;
  addTearDown(() async {
    final v = Voice.instance;
    v
      ..session = null
      ..media = null;
    for (final p in [...here, ...elsewhere]) {
      await p.close();
    }
    for (final c in _circle.channels) {
      await v.heldHangout(c)?.close();
    }
    v
      ..clearHangouts()
      ..testRoute = null
      ..testApp = null;
    await Circles.instance.clear();
  });
  final sheet = await loadSheet(tester);
  await pumpScreen(tester, sheet, const AppShell(), app, size: const Size(1400, 900), platform: 'desktop');
  late final HangoutRoom room, other;
  // The rail's previews read the same files first, on the test's own clock: a room opened meanwhile waits for them.
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
  }
  await tester.runAsync(() async {
    room = Voice.instance.hangoutFor(_space('Lounge'))!;
    other = Voice.instance.hangoutFor(_space('General'))!;
    await room.open();
    await other.open();
    for (final p in [...here, ...elsewhere]) {
      await p.open();
    }
    // Everyone has written in both: someone's first word in a space is news of who is in it, once.
    for (var i = 0; i < 24; i++) {
      (i < 12 ? here : elsewhere)[i % 12].send('Message number $i');
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    await Future<void>.delayed(const Duration(milliseconds: 400));
    bool all(HangoutRoom r) => {for (final m in r.messages) m.from}.length >= keys.length;
    for (var i = 0; i < 400 && !(all(room) && all(other)); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    expect((all(room), all(other)), (true, true), reason: 'everyone has been heard in both');
  });
  AppShellState.live!.openCircle(_circle);
  await settle(tester);
  if (find.byType(HangoutScreen).evaluate().isEmpty || find.text('Join voice').evaluate().isEmpty) {
    await tester.tap(find.text('Lounge').last);
    await settle(tester);
  }
  final session = _joined(_space('Lounge'), [for (final k in keys.skip(1)) k.id]);
  // The circle's third space is read from what is kept.
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
  await settle(tester);
  await settle(tester);
  // A space waits a little for what a relay still has of it, by the test's clock, and says once that it has it all.
  for (var i = 0; i < 100 && (room.receivingHistory || other.receivingHistory); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect((room.receivingHistory, other.receivingHistory), (false, false));
  await settle(tester);
  expect(find.byType(SpaceCallPage), findsOneWidget);
  expect(find.byType(HangoutChat), findsOneWidget, reason: 'the space\'s chat, under its call');
  return (room: room, here: here, elsewhere: elsewhere, session: session, app: app);
}

/// [what] done by someone else, and the frame after it. The test's clock does not move, so nothing that is drawn once a
/// second is counted with it.
Future<void> _said(WidgetTester tester, void Function() what) async {
  await tester.runAsync(() async {
    what();
    await Future<void>.delayed(const Duration(milliseconds: 60));
  });
  await tester.pump();
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
    await loader.load();
  });
  setUp(() {
    for (final name in ['ghost/voicefx', 'ghost/sound']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(name), (call) async => null);
    }
  });
  tearDown(() {
    CallPeople.debugPicture = null;
    Voice.instance
      ..session = null
      ..media = null;
  });

  group('calls1: a talking person', () {
    /// A call of twelve as its page draws it, four of them with a camera on, and [who] talking for a while now.
    Future<Finder> talking(WidgetTester tester, String who) async {
      final h = await SpaceHarness.load(tester);
      CallPeople.debugPicture = cameraStandIn;
      final call = crowd(h, 12, video: 4, chatBelow: true, levels: ValueNotifier({who: 0.6}));
      await pumpScreen(tester, h.sheet, TelegramCall(call: call), AppState(), size: SpaceHarness.computer, platform: 'desktop');
      await _second(tester);
      expect(find.byKey(const ValueKey('call-tile-p11')).evaluate().length + find.byKey(const ValueKey('call-tile-p10')).evaluate().length, greaterThan(0), reason: 'everyone has a tile');
      return find.byKey(ValueKey('call-tile-$who'));
    }

    /// The rings of whoever's tile [tile] is, as they are painted now.
    ({CustomPainter painter, Size size}) rings(WidgetTester tester, Finder tile) {
      final drawn = find.descendant(of: tile, matching: find.byWidgetPredicate((w) => w is CustomPaint && '${w.painter.runtimeType}' == '_Ripples'));
      // A tile with a picture has its own round it, one without has its face's inside: the one that is moving.
      final moving = [for (final e in drawn.evaluate()) if (find.ancestor(of: find.byElementPredicate((x) => identical(x, e)), matching: find.byType(VoiceRipples)).evaluate().isNotEmpty) e];
      final handed = _Handed();
      for (final e in moving) {
        final painter = (e.widget as CustomPaint).painter!, size = e.size!;
        painter.paint(handed, size);
        if (handed.drawn > 0) return (painter: painter, size: size);
      }
      throw StateError('no rings in $tile');
    }

    for (final (who, what) in [('p0', 'with a camera on'), ('p4', 'with only a voice')]) {
      testWidgets(what, (tester) async {
        final tile = await talking(tester, who);
        final built = await _built(() => _second(tester), of: _keyed('call-tile-'));
        _perf('calls1', 'widgets built again in 60 frames in the tile of someone talking $what', built[who] ?? 0, 'widgets');
        expect(built.keys.where((id) => id != who), isEmpty, reason: 'nobody else is drawn again');
        // Until 2026-12-21, 8 widgets a frame with a camera on and 3 without; and a build at every frame, however small,
        // laid out the tile's LayoutBuilder again and had the whole page painted.
        expect(built[who] ?? 0, 0, reason: 'the rings are painted, not built');

        final painted = await _painted(() => _second(tester), apart: tester.renderObject(tile));
        _perf('calls1', 'parts of the call page painted again in 60 frames outside the tile of someone talking $what', painted.rest, 'render objects');
        _perf('calls1', 'parts of the call page painted again in 60 frames in all while someone talks $what', painted.all, 'render objects');
        // In a layer of their own: until 2026-12-21 the whole page was painted with them, 454 parts of it a frame.
        expect(painted.rest, 0, reason: 'nothing round whoever talks');
        expect(painted.all, lessThanOrEqualTo(60 * 25));

        final handed = _Handed();
        for (var f = 0; f < 60; f++) {
          await tester.pump(const Duration(milliseconds: 16));
          final now = rings(tester, tile);
          now.painter.paint(handed, now.size);
        }
        expect(handed.drawn, 180, reason: 'three rings a frame');
        _perf('calls1', 'path and paint objects made for the rings in 60 frames of someone talking $what', handed.paths.length + handed.paints.length, 'objects');
        expect(handed.paths.length + handed.paints.length, 2);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('in the app\'s own window, a call over its chat', (tester) async {
      final w = await _window(tester);
      final who = w.session.members.values.firstWhere((m) => !m.muted).id;
      Voice.instance.media!.levels.value = {who: 0.6};
      await _second(tester);
      final tile = find.descendant(of: find.byType(SpaceCallPage), matching: find.byWidgetPredicate((w) => w.key == ValueKey('call-tile-$who') || w.key == ValueKey('call-face-$who')));
      final painted = await _painted(() => _second(tester), apart: tester.renderObject(tile));
      _perf('calls1', 'parts of the app\'s window painted again in 60 frames outside the tile of someone talking, a call of 12 over its chat', painted.rest, 'render objects');
      expect(painted.rest, lessThanOrEqualTo(60 * 25), reason: 'their face in the circle\'s list rings too, by itself');
      Voice.instance.media!.levels.value = const {};
      await _second(tester);
      await _second(tester);
    });
  });

  group('calls1: painted from their clock, the rings are what they were', () {
    /// [what] by how loud someone is, between two things beside it: before a word, as they speak up, speak on, drop their
    /// voice and stop, and once the rings are gone. Off the pixels' own lines, as a tile in the middle of a pane may stand.
    Future<List<Uint8List>> moments(WidgetTester tester, Widget Function(BuildContext context, double level) what) async {
      final sheet = await loadSheet(tester), app = AppState();
      final out = <Uint8List>[];
      const frame = Duration(microseconds: 16667);
      // Their clock goes on from the tick it stopped at: stopped at one of this screen's, so that whatever [what] is they
      // move in the same frames.
      IonClock.instance.attach();
      for (var f = 0; f < 4; f++) {
        await tester.pump(frame);
      }
      IonClock.instance.detach();
      for (final (level, frames) in [(0.0, 1), (0.6, 1), (0.6, 40), (0.3, 5), (0.0, 12), (0.0, 90)]) {
        await tester.pumpWidget(
          duration: frame,
          Directionality(
            textDirection: TextDirection.ltr,
            child: GlacierTheme(
              sheet: sheet,
              attrs: {'theme': 'light', ...ghostAttrs(app, 'desktop')},
              child: Center(
                child: RepaintBoundary(
                  key: const ValueKey('shot'),
                  child: ColoredBox(
                    color: const Color(0xFFF4F4F4),
                    child: Padding(
                      padding: const EdgeInsets.all(30.3),
                      child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
                        const ColoredBox(color: Color(0xFFCC4422), child: SizedBox(width: 40, height: 60)),
                        Builder(builder: (context) => what(context, level)),
                        const ColoredBox(color: Color(0xFF22AA88), child: SizedBox(width: 40, height: 60)),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        for (var f = 0; f < frames; f++) {
          await tester.pump(frame);
        }
        await tester.runAsync(() async {
          final image = await tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('shot'))).toImage(pixelRatio: 2);
          out.add((await image.toByteData())!.buffer.asUint8List());
          image.dispose();
        });
      }
      await tester.pumpWidget(const SizedBox.shrink());
      return out;
    }

    /// The most any pixel's red, green, blue or alpha is apart in two pictures, of 255.
    int apart(Uint8List a, Uint8List b) {
      expect(a.length, b.length);
      var most = 0;
      for (var i = 0; i < a.length; i++) {
        most = math.max(most, (a[i] - b[i]).abs());
      }
      return most;
    }

    void same(List<Uint8List> before, List<Uint8List> after) {
      final change = [for (var i = 1; i < before.length; i++) apart(before[i], before[i - 1])], off = [for (final (i, shot) in before.indexed) apart(shot, after[i])];
      expect(change, everyElement(greaterThan(16)), reason: 'no two moments are the same picture');
      // A curve's points are rounded from the page's corner in the one and from its own layer's in the other: a sixty-fourth
      // of a pixel, at the most, in one here and there.
      expect(off, everyElement(lessThanOrEqualTo(8)));
    }

    for (final (corner, what) in [(null, 'a face'), (18.0, 'a tile')]) {
      testWidgets('round $what, the same picture in a layer of their own', (tester) async {
        const picture = DecoratedBox(decoration: BoxDecoration(color: Color(0xFF3355AA)), child: SizedBox(width: 90, height: 90));
        const green = Color(0xFF2FB35A);
        final before = await moments(tester, (_, level) => VoiceRipples(level: level, reach: 24, corner: corner, color: green, builder: (_, _) => picture));
        final after = await moments(tester, (_, level) => VoiceRipples(level: level, reach: 24, corner: corner, color: green, isolate: true, child: picture));
        same(before, after);
      });
    }

    for (final (size, ringed, picture, what) in [(56.0, false, true, 'a picture'), (38.0, false, false, 'an initial'), (44.0, true, true, 'the face of someone in a call')]) {
      testWidgets('and the one over $what, the same picture', (tester) async {
        final child = picture ? SizedBox.square(dimension: size, child: const ColoredBox(color: Color(0xFF3355AA))) : null;
        // A face as it was drawn until 2026-12-21: built at every frame, the ring its own foreground.
        final before = await moments(tester, (context, level) {
          final t = context.tokens, ink = context.tokens.online;
          return SizedBox.square(
            dimension: size,
            child: VoiceRipples(
              level: level,
              color: ink,
              reach: size / 2 * 0.85,
              builder: (context, strength) => OverflowBox(
                maxWidth: size,
                maxHeight: size,
                child: Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: t.color('app-paper-3')),
                  foregroundDecoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: strength > 0.05 ? ink.withValues(alpha: (0.4 + strength * 0.6).clamp(0, 1)) : (ringed ? ink : t.color('app-rule')), width: strength > 0.05 || ringed ? 2.5 : 1),
                  ),
                  alignment: Alignment.center,
                  clipBehavior: child == null ? Clip.none : Clip.antiAlias,
                  child: child ?? Text('M', style: pageText(t, size * 0.4, weight: 'bold', color: t.color('app-ink'))),
                ),
              ),
            ),
          );
        });
        same(before, await moments(tester, (_, level) => RippleAvatar(name: 'Maya', level: level, size: size, ringed: ringed, isolate: true, child: child)));
      });
    }

    testWidgets('as strong and as far out as the time says, tick by tick', (tester) async {
      Widget at(double level, bool muted) => Center(child: VoiceRipples(level: level, muted: muted, reach: 5, color: const Color(0xFF2FB35A), child: const SizedBox.square(dimension: 10)));
      await tester.pumpWidget(at(0, false));
      final dynamic rings = tester.widget<CustomPaint>(find.byType(CustomPaint)).painter;
      final ValueListenable<double> time = rings.time, strength = rings.strength;
      final want = _Rings();
      var ticked = false;
      time.addListener(() => ticked = true);
      var now = 0, frames = 0, ticks = 0;
      Future<void> frame(int ms, {double? level, bool muted = false}) async {
        ticked = false;
        now += ms;
        level == null ? await tester.pump(Duration(milliseconds: ms)) : await tester.pumpWidget(at(level, muted), duration: Duration(milliseconds: ms));
        frames++;
        if (ticked) ticks++;
        if (ticked || level != null) want.frame(now / 1000, tick: ticked, level: muted ? 0 : level);
        expect(strength.value, moreOrLessEquals(want.strength, epsilon: 1e-9), reason: 'frame $frames');
        expect((time.value - want.time + 0.5) % 1, moreOrLessEquals(0.5, epsilon: 1e-9), reason: 'frame $frames');
        expect(IonClock.instance.running, want.going, reason: 'frame $frames');
      }

      // A level that comes in, and frames after it that bring none; some of them late.
      Future<void> say(double level, int count, {bool muted = false}) async {
        await frame(16, level: level, muted: muted);
        for (var f = 0; f < count; f++) {
          await frame(f % 7 == 3 ? 41 : 16);
        }
      }

      await say(0, 2);
      await say(0.6, 12);
      await say(0.2, 4);
      await say(0.05, 0);
      await say(0.9, 9);
      await say(0.9, 30, muted: true);
      await say(0.3, 3);
      // Quiet for about as long as the rings take to go, and speaking again just before, as and just after they have.
      for (var quiet = 30; quiet < 60; quiet++) {
        await say(0, quiet);
        await say(0.5, 6);
      }
      await say(0, 80);
      expect((want.going, tester.hasRunningAnimations), (false, false));
      expect(want.strength, lessThan(0.02));
      await say(0.7, 5);
      expect(want.going, isTrue);
      expect(ticks, greaterThan(400));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('calls4 and lens-timers3: words said while a call is open', () {
    testWidgets('only the current room can invalidate the live call when room details refresh', (tester) async {
      final w = await _window(tester);
      final other = Voice.instance.heldHangout(_space('General'))!;
      var pulses = 0;
      void changed() => pulses++;
      Voice.instance.people.addListener(changed);
      addTearDown(() => Voice.instance.people.removeListener(changed));
      SpaceCall.reads = 0;
      final built = await _built(() async {
        other.updateChannel(_space('General'));
        await tester.pump();
      }, of: _under(const {'SpaceCallPage'}));
      expect(pulses, greaterThan(0), reason: 'the list of people was notified');
      expect(built['SpaceCallPage'] ?? 0, 0);
      expect(SpaceCall.reads, 0);
      w.room.updateChannel(_space('Lounge'));
      await tester.pump();
      expect(SpaceCall.reads, greaterThan(0), reason: 'a refresh of this call’s room is still drawn');
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('in the call\'s own space and in another', (tester) async {
      final w = await _window(tester);
      const said = 10;
      for (final (people, id, where) in [(w.here, 'calls4', 'in the call\'s own space'), (w.elsewhere, 'lens-timers3', 'in another space')]) {
        SpaceCall.reads = 0;
        final built = await _built(() async {
          for (var i = 0; i < said; i++) {
            await _said(tester, () => people[i % 12].send('Word $i'));
          }
        }, of: _under(const {'SpaceCallPage', 'HangoutChat'}));
        _perf(id, 'widgets of the call\'s page built again for one message $where', (built['SpaceCallPage'] ?? 0) / said, 'widgets');
        _perf(id, 'times the whole call is read afresh for one message $where', SpaceCall.reads / said, 'reads');
        // Until 2026-12-21: 626 widgets, and the call read twice, for every one of them.
        expect(built['SpaceCallPage'] ?? 0, 0, reason: 'words $where are nothing to the call');
        expect(SpaceCall.reads, 0);
        if (identical(people, w.here)) expect(built['HangoutChat'] ?? 0, greaterThan(0), reason: 'the message itself is drawn, in the chat under the call');
      }
      for (final (what, act) in [
        ('a reaction', () => w.here[3].react(w.here[3].messages.last, '🔑')),
        ('an edit', () => w.here[9].edit(w.here[9].messages.lastWhere((m) => m.from == w.here[9].me), 'Another word')),
      ]) {
        SpaceCall.reads = 0;
        final built = await _built(() => _said(tester, act), of: _under(const {'SpaceCallPage'}));
        _perf('calls4', 'widgets of the call\'s page built again for $what in the call\'s own space', built['SpaceCallPage'] ?? 0, 'widgets');
        expect(built['SpaceCallPage'] ?? 0, 0);
      }
      expect(find.textContaining('Another word', findRichText: true), findsWidgets);
      // Someone hangs up, and then this device does: the space is as it was before its call.
      Finder onPage(String words) => find.descendant(of: find.byType(SpaceCallPage), matching: find.text(words));
      expect(onPage('12 in voice'), findsOneWidget);
      w.session.members.remove(w.session.members.keys.first);
      Voice.instance.notifyListeners();
      await tester.pump();
      expect(onPage('11 in voice'), findsOneWidget);
      Voice.instance
        ..session = null
        ..notifyListeners();
      await settle(tester);
      expect(find.byType(SpaceCallPage), findsNothing);
      expect(find.text('Join voice'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('while a group\'s call is on the screen', (tester) async {
      ListPhone(const []).install();
      final hub = _Hub();
      final me = NetKeys.generate();
      Voice.instance.testRoute = _Route(hub, me.id);
      final c = VoiceChannel.make('Friday hang');
      late final List<HangoutRoom> people;
      late final HangoutRoom room;
      addTearDown(() async {
        for (final p in [...people, room]) {
          await p.close();
        }
        Voice.instance
          ..clearHangouts()
          ..testRoute = null;
      });
      await tester.runAsync(() async {
        people = [for (var i = 0; i < 3; i++) (k: NetKeys.generate(), n: crowdNames[i])].map((p) => HangoutRoom(channel: c, route: _Route(hub, p.k.id), name: p.n, signer: KeysSigner(p.k), store: MemoryHangoutStore())).toList();
        room = Voice.instance.hangoutFor(c)!;
        await room.open();
        for (final p in people) {
          await p.open();
        }
        // Everyone has written in it before, as above.
        for (final p in people) {
          p.send('Anyone there?');
        }
        // Words said while a room is first read from the relay are not told one by one: past that.
        for (var i = 0; i < 100 && (room.receivingHistory || room.messages.length < people.length); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      });
      expect(room.receivingHistory, isFalse);
      expect(room.messages, hasLength(people.length));
      Voice.instance.session = crowdSession(6);
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const VoiceScreen(), AppState(), size: const Size(1280, 800), platform: 'desktop');
      const said = 10;
      final before = room.messages.length;
      SpaceCall.reads = 0;
      final built = await _built(() async {
        for (var i = 0; i < said; i++) {
          await _said(tester, () => people[i % 3].send('Word $i'));
        }
      }, of: _under(const {'VoiceScreen'}));
      expect(room.messages, hasLength(before + said));
      _perf('calls4', 'widgets of a group call\'s page built again for one message in a space', (built['VoiceScreen'] ?? 0) / said, 'widgets');
      _perf('calls4', 'times a group\'s whole call is read afresh for one message in a space', SpaceCall.reads / said, 'reads');
      expect(built['VoiceScreen'] ?? 0, 0);
      expect(SpaceCall.reads, 0);
      expect(tester.takeException(), isNull);
    });
  });

  group('calls5 and lens-timers2: a silent call left open', () {
    testWidgets('for ten seconds', (tester) async {
      ListPhone(const []).install();
      var frames = 0;
      tester.binding.addPersistentFrameCallback((_) => frames++);
      _joined(VoiceChannel.make('Friday hang'), [for (var i = 0; i < 11; i++) 'p$i']);
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const SpaceCallPage(inline: true), AppState(), size: const Size(1280, 800), platform: 'desktop');
      await _second(tester);
      expect(tester.hasRunningAnimations, isFalse, reason: 'through, and nobody heard: nothing moves');
      frames = 0;
      SpaceCall.reads = 0;
      final built = await _built(() async {
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
      }, of: _under(const {'SpaceCallPage'}));
      _perf('calls5', 'widgets of a silent call\'s page built again in ten seconds', built['SpaceCallPage'] ?? 0, 'widgets');
      _perf('lens-timers2', 'frames drawn in ten seconds of a silent call', frames, 'frames');
      _perf('lens-timers2', 'times the whole call is read afresh in ten seconds of a silent call', SpaceCall.reads, 'reads');
      // Until 2026-12-21 the whole page once a second, for a clock its header no longer had.
      expect(built['SpaceCallPage'] ?? 0, 0);
      expect(frames, 0);
      expect(SpaceCall.reads, 0);
      expect(find.text('12 in voice'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  // What the page used to catch up with at its next second, or with the next word said anywhere: each shown one frame
  // after whatever says it, the test's clock standing still.
  group('calls4 and calls5: the call\'s page still shows', () {
    /// This device in the call of a space of no circle with the space's owner, Maya, and with Sam, who has muted himself:
    /// everyone's chat room open and past its first history, and [screen] up, its people in a list.
    Future<({HangoutRoom owner, HangoutRoom other, HangoutRoom room, VoiceSession session, AppState app})> page(WidgetTester tester, {VoiceChannel? channel, Widget screen = const SpaceCallPage(inline: true), bool micLive = true}) async {
      ListPhone(const []).install();
      final hub = _Hub();
      final keys = [for (var i = 0; i < 3; i++) NetKeys.generate()];
      final c = channel ?? VoiceChannel.make('Friday hang', owner: NetCrypto.hex(keys[0].public));
      final app = AppState()..set(CallLayout.pref, CallLayout.list.name);
      final v = Voice.instance
        ..testRoute = _Route(hub, keys[2].id)
        ..testApp = app;
      HangoutRoom theirs(int i) => HangoutRoom(channel: c, route: _Route(hub, keys[i].id), name: crowdNames[i], signer: KeysSigner(keys[i]), store: MemoryHangoutStore());
      final owner = theirs(0), other = theirs(1);
      late final HangoutRoom room;
      addTearDown(() async {
        v
          ..session = null
          ..media = null
          ..viewing = null
          ..own = [];
        for (final r in [owner, other]) {
          await r.close();
        }
        await v.release(c);
        v
          ..clearHangouts()
          ..testRoute = null
          ..testApp = null;
        await Circles.instance.clear();
      });
      await tester.runAsync(() async {
        room = v.hangoutFor(c)!;
        // Held as the lists of spaces hold them: a page that goes does not close it.
        await v.hold(c);
        for (final r in [owner, other]) {
          await r.open();
        }
        for (var i = 0; i < 200 && [room, owner, other].any((r) => r.receivingHistory); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
      });
      final session = _joined(c, [owner.me, other.me], micLive: micLive);
      await pumpScreen(tester, await loadSheet(tester), screen, app, size: const Size(1280, 800), platform: 'desktop');
      await settle(tester);
      return (owner: owner, other: other, room: room, session: session, app: app);
    }

    Future<void> gone(WidgetTester tester) async {
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }

    Color? inkOf(WidgetTester tester, String name) => tester.widget<Text>(find.text(name).first).style?.color;

    /// What a plugin puts over the call is laid out unseen first, and shown in the frame after (CallBanners).
    Future<void> over(WidgetTester tester) async {
      await tester.pump();
      await tester.pump();
    }

    testWidgets('who is in the call, their mutes and hands, and the name a friend goes by', (tester) async {
      final c = await page(tester);
      final v = Voice.instance;
      expect(find.text('3 in voice'), findsOneWidget);
      expect(find.text('muted'), findsOneWidget, reason: 'Sam');
      c.session.members['riley'] = const VoiceMember('riley', name: 'Riley');
      v.notifyListeners();
      await tester.pump();
      expect(find.text('4 in voice'), findsOneWidget);
      expect(find.text('Riley'), findsOneWidget);
      c.session.members['riley'] = const VoiceMember('riley', name: 'Riley', muted: true, hand: true);
      v.notifyListeners();
      await tester.pump();
      expect(find.text('✋ Riley'), findsOneWidget);
      expect(find.text('muted'), findsNWidgets(2));
      c.session.setMuted(true);
      await tester.pump();
      expect(find.text('muted'), findsNWidgets(3), reason: 'this device too, by its own button');
      c.session.setMuted(false);
      // Someone who said no name in the call goes by a friend's, which nothing in the call says has changed.
      c.session.members['riley'] = const VoiceMember('riley');
      v.notifyListeners();
      await tester.pump();
      expect(find.text('Someone'), findsOneWidget);
      addTearDown(() => Buddies.instance.all = []);
      Buddies.instance
        ..all = const [Buddy(username: 'riley', id: 'riley', key: 'k', name: 'Riley Park')]
        ..notifyListeners();
      await tester.pump();
      expect(find.text('Riley Park'), findsOneWidget);
      c.session.members.remove('riley');
      v.notifyListeners();
      await tester.pump();
      expect(find.text('3 in voice'), findsOneWidget);
      await gone(tester);
    });

    testWidgets('a role given, a mute for everyone and a stage, as the space\'s owner has them', (tester) async {
      final c = await page(tester);
      final plain = inkOf(tester, 'Sam Ortiz');
      Future<void> says(Future<bool> Function() what) => _said(tester, () => unawaited(what()));
      await says(() => c.owner.setRole(c.other.me, Role.moderator));
      expect(inkOf(tester, 'Sam Ortiz'), isNot(plain));
      await says(() => c.owner.muteForAll(c.other.me, true));
      expect(find.text('muted for everyone'), findsOneWidget);
      await says(() => c.owner.muteForAll(c.other.me, false));
      expect(find.text('muted for everyone'), findsNothing);
      await says(() => c.owner.setStage(true));
      expect(find.byKey(const ValueKey('tg-stage-line')), findsOneWidget);
      await gone(tester);
      // The same call as a panel (an open space's, the People page of a group's).
      await pumpScreen(tester, await loadSheet(tester), CallPanel(session: c.session), c.app, size: const Size(700, 900), platform: 'desktop');
      expect(find.textContaining('muted for everyone', findRichText: true), findsNothing);
      await says(() => c.owner.muteForAll(c.other.me, true));
      expect(find.textContaining('muted for everyone', findRichText: true), findsOneWidget);
      await gone(tester);
    });

    testWidgets('that the microphone has had long enough, by its own timer alone', (tester) async {
      final c = await page(tester, micLive: false);
      c.session.since = DateTime.now().subtract(const Duration(seconds: 5));
      Voice.instance.notifyListeners();
      await tester.pump();
      expect(find.text('Connecting…'), findsOneWidget);
      // The test's clock moves timers and not DateTime.now(): the seconds the page waits, as if they had passed for both.
      c.session.since = DateTime.now().subtract(CallWait.micPatience);
      await tester.pump(const Duration(milliseconds: 3100));
      expect(find.text('Connecting…'), findsNothing);
      expect(find.text('3 in voice'), findsOneWidget);
      // And that is all: nothing looks again.
      await settle(tester);
      SpaceCall.reads = 0;
      await tester.pump(const Duration(seconds: 9));
      expect(SpaceCall.reads, 0);
      await gone(tester);
    });

    testWidgets('that the microphone is heard, before that', (tester) async {
      await page(tester, micLive: false);
      expect(find.text('Connecting…'), findsOneWidget);
      Voice.instance.media!.micLive.value = true;
      await tester.pump();
      expect(find.text('3 in voice'), findsOneWidget);
      await gone(tester);
    });

    testWidgets('something watched together, captions and the recording\'s buttons, as each is turned on', (tester) async {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(const MethodChannel('ghost/captions'), (_) async => null);
      final c = await page(tester);
      final registry = PluginRegistry.instance, store = AppStore(c.app), watch = WatchTogether.instance;
      addTearDown(() => watch.followSession(null));
      final film = SpaceFile.fromJson({'id': '0123456789abcdef' * 2, 'n': 'Film.mkv', 'z': 1000, 'm': 'video/x-matroska', 'k': base64Encode(List.filled(32, 7)), 'p': base64Encode(List.filled(8, 1))}, by: 'maya')!;
      const watching = WatchTogetherPlugin(), captions = LiveCaptionsPlugin(), recording = RecordCallPlugin();
      // One added or taken away: whatever it has for a call is asked for again.
      SpaceCall.reads = 0;
      registry.notifyListeners();
      await tester.pump();
      expect(SpaceCall.reads, greaterThan(0));
      registry.setOn(watching, store, true);
      await tester.pump();
      watch
        ..followSession(c.session)
        ..start(film, c.session.channel);
      await over(tester);
      expect(find.byType(WatchingLine), findsOneWidget);
      expect(find.textContaining('Film.mkv'), findsOneWidget);
      registry.setOn(watching, store, false);
      await over(tester);
      expect(find.byType(WatchingLine), findsNothing);
      registry.setOn(watching, store, true);
      await over(tester);
      expect(find.byType(WatchingLine), findsOneWidget);
      watch.stop();
      await over(tester);
      expect(find.byType(WatchingLine), findsNothing);

      // The captions are laid out unseen until there is a word in them.
      final panel = find.byType(CaptionsPanel, skipOffstage: false);
      registry.setOn(captions, store, true);
      CallCaptions.instance.follow();
      await over(tester);
      expect(panel, findsNothing);
      // Said by the call itself, so the captions are not among what the page goes by: they say every word.
      CallCaptions.instance.setOn(true);
      await over(tester);
      expect(panel, findsOneWidget);
      SpaceCall.reads = 0;
      c.session.onCaption!(c.owner.me, 'So where were we', false);
      await over(tester);
      expect(find.textContaining('So where were we', findRichText: true), findsOneWidget);
      expect(SpaceCall.reads, 0, reason: 'a word in the captions is theirs to draw');
      CallCaptions.instance.setOn(false);
      await over(tester);
      expect(panel, findsNothing);

      if (CallRecorder.supported) {
        expect(find.byType(RecordingStudio), findsNothing);
        registry.setOn(recording, store, true);
        await tester.pump();
        expect(find.byType(RecordingStudio), findsOneWidget);
      }
      await gone(tester);
      Voice.instance.session = null;
      CallCaptions.instance.follow();
    });

    testWidgets('what the circle it is in says: a role\'s colour, and a plugin on for everyone', (tester) async {
      final lounge = CircleSpace(seed: '9b' * 32, name: 'Lounge');
      final me = KeysSigner(NetKeys.generate()), key = NetCrypto.hex(me.publicKey), circles = Circles.instance..signerOverride = me;
      addTearDown(() => circles.signerOverride = null);
      await circles.join(Circle(seed: '9' * 64, owner: key, mine: true, manifest: await CircleManifest(owner: key, version: 1, name: 'Night Owls', spaces: [lounge]).signedBy(me.id, me.publicKey, me.sign)));
      Circle now() => Circles.instance.bySeed('9' * 64)!;
      final c = await page(tester, channel: now().channelOf(lounge));
      final watch = WatchTogether.instance;
      addTearDown(() => watch.followSession(null));
      final film = SpaceFile.fromJson({'id': '0123456789abcdef' * 2, 'n': 'Film.mkv', 'z': 1000, 'm': 'video/x-matroska', 'k': base64Encode(List.filled(32, 7)), 'p': base64Encode(List.filled(8, 1))}, by: 'maya')!;
      watch
        ..followSession(c.session)
        ..start(film, c.session.channel);
      await over(tester);
      expect(find.byType(WatchingLine), findsNothing, reason: 'not on in this circle');
      expect(await circles.setPlugin(now(), 'watch', on: true), isTrue);
      await over(tester);
      expect(find.byType(WatchingLine), findsOneWidget);
      watch.stop();
      final leads = CircleRole.make('Leads', hue: 'rose');
      final rose = circleHueInk(tester.element(find.text('Sam Ortiz')).tokens, 'rose');
      expect(inkOf(tester, 'Sam Ortiz'), isNot(rose));
      expect(await circles.saveRole(now(), leads), isTrue);
      expect(await circles.setRolesOf(now(), c.other.me, [leads.id]), isTrue);
      await tester.pump();
      expect(inkOf(tester, 'Sam Ortiz'), rose);
      // A circle says something of itself for much else: none of it is the call's.
      SpaceCall.reads = 0;
      Circles.instance.notifyListeners();
      await tester.pump();
      expect(SpaceCall.reads, 0);
      await gone(tester);
    });

    testWidgets('nothing once the call is over: its page goes, from under a sheet too', (tester) async {
      final opened = GlobalKey();
      final c = await page(tester, screen: Center(key: opened, child: const Text('The page under it')));
      Future<void> open() async {
        openSpaceCall(opened.currentContext!);
        await settle(tester);
        expect(find.byType(SpaceCallPage), findsOneWidget);
        expect(find.text('3 in voice'), findsOneWidget);
      }

      void over() => Voice.instance
        ..session = null
        ..notifyListeners();
      await open();
      over();
      await settle(tester);
      expect(find.byType(SpaceCallPage), findsNothing);
      expect(find.text('The page under it'), findsOneWidget);

      Voice.instance
        ..session = c.session
        ..notifyListeners();
      await open();
      unawaited(Navigator.of(opened.currentContext!).push(PageRouteBuilder<void>(opaque: false, pageBuilder: (_, _, _) => const Center(child: Text('A sheet')))));
      await settle(tester);
      over();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.text('A sheet'), findsOneWidget, reason: 'the sheet is not what closes');
      expect(find.text('Sam Ortiz'), findsNothing, reason: 'nor is a call that is over left on the screen under it');
      Navigator.of(opened.currentContext!).pop();
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
      expect(find.byType(SpaceCallPage), findsNothing);
      expect(find.text('The page under it'), findsOneWidget);
      await gone(tester);
    });

    testWidgets('in the list of spaces: who comes into a call, and a space made', (tester) async {
      final c = await page(tester, screen: const VoiceScreen());
      final v = Voice.instance;
      v
        ..session = null
        ..own = [c.session.channel]
        ..notifyListeners();
      await tester.pump();
      expect(find.text('Friday hang'), findsOneWidget);
      expect(find.text('Join'), findsOneWidget);
      v.putLook(c.session.channel.room, [c.owner.me]);
      await tester.pump();
      expect(find.text('Join · 1'), findsOneWidget);
      v
        ..own = [...v.own, VoiceChannel.make('Book club')]
        ..notifyListeners();
      await tester.pump();
      expect(find.text('Book club'), findsOneWidget);
      v.putLook(c.session.channel.room, const []);
      await gone(tester);
    });
  });

  group('calls7: a reading of how loud everyone is', () {
    testWidgets('in the list of thirty people', (tester) async {
      final h = await SpaceHarness.load(tester);
      final levels = ValueNotifier<Map<String, double>>({for (var i = 0; i < 29; i++) 'p$i': 0.0, 'p0': 0.5});
      final app = AppState()..set(CallLayout.pref, CallLayout.list.name);
      await pumpScreen(tester, h.sheet, TelegramCall(call: crowd(h, 30, levels: levels)), app, size: SpaceHarness.computer, platform: 'desktop');
      await _second(tester);
      final rows = <Element>{};
      String? row(Element e) {
        Element? at = '${e.widget.runtimeType}' == '_PersonRow' ? e : null;
        if (at == null) {
          e.visitAncestorElements((a) {
            if ('${a.widget.runtimeType}' != '_PersonRow') return true;
            at = a;
            return false;
          });
        }
        if (at == null) return null;
        rows.add(at!);
        return 'row';
      }

      Future<({int rows, int widgets})> reading(Map<String, double> now) async {
        rows.clear();
        final built = await _built(() async {
          levels.value = {...levels.value, ...now};
          await tester.pump();
        }, of: row);
        return (rows: rows.length, widgets: built['row'] ?? 0);
      }

      final louder = await reading({'p0': 0.6});
      _perf('calls7', 'rows of the list of 30 built again as one person\'s voice moves', louder.rows, 'rows');
      _perf('calls7', 'widgets of the list of 30 built again as one person\'s voice moves', louder.widgets, 'widgets');
      // The mark beside them has swelled to that by now.
      await _second(tester);
      final hair = await reading({'p2': 0.005});
      _perf('calls7', 'rows of the list of 30 built again for a move too small to see', hair.rows, 'rows');
      // All thirty at every reading until 2026-12-21, about seven times a second while anyone was heard.
      expect(louder.rows, 1);
      expect(hair.rows, 0);
      expect(find.text('talking'), findsOneWidget);
      levels.value = const {};
      await _second(tester);
      await _second(tester);
    });

    test('with music in the call', () {
      final a = ValueNotifier<Map<String, double>>({for (var i = 0; i < 30; i++) 'p$i': 0.1}), b = ValueNotifier<Map<String, double>>(const {'music': 0.3});
      final all = MergedLevels(a, b);
      final made = Set<Map<String, double>>.identity();
      for (var i = 0; i < 30; i++) {
        all.addListener(() => made.add(all.value));
      }
      a.value = {...a.value, 'p0': 0.5};
      _perf('calls7', 'maps of everyone\'s levels made for one reading with 30 people listening and music playing', made.length, 'maps');
      expect(all.value['p0'], 0.5);
      expect(all.value['music'], 0.3);
      expect(made, hasLength(1));
      expect(identical(all.value, all.value), isTrue);
      // The music's own reading, and one of each: what is read is always the newest of both.
      b.value = const {'music': 0.7};
      expect(all.value, {...a.value, 'music': 0.7});
      a.value = const {'p1': 0.2};
      expect(all.value, {'p1': 0.2, 'music': 0.7});
      b.value = const {};
      expect(all.value, {'p1': 0.2});
    });

    testWidgets('each row and tile still says and shows its own person\'s voice', (tester) async {
      final h = await SpaceHarness.load(tester);
      final levels = ValueNotifier<Map<String, double>>(const {});
      final app = AppState()..set(CallLayout.pref, CallLayout.list.name);
      // Sam (p1) is muted; the music is in it too.
      final five = crowd(h, 5, levels: levels);
      final call = SpaceCall(
        channel: five.channel,
        levels: levels,
        changes: five.changes,
        people: [...five.people, const SpacePerson(id: 'music', name: 'Spotify', tag: 'Music', doing: 'playing Nightswimming')],
        onMute: () {},
      );
      await pumpScreen(tester, h.sheet, TelegramCall(call: call), app, size: SpaceHarness.computer, platform: 'desktop');
      double ringing(String id) => tester.widget<RippleAvatar>(find.descendant(of: find.byKey(ValueKey('tg-face-$id')), matching: find.byType(RippleAvatar))).level;
      String says(String id) => tester.widget<Text>(find.descendant(of: find.ancestor(of: find.byKey(ValueKey('tg-face-$id')), matching: find.byWidgetPredicate((w) => '${w.runtimeType}' == '_PersonRow')), matching: find.byType(Text)).last).data!;
      Future<void> read(Map<String, double> now) async {
        levels.value = now;
        await tester.pump();
      }

      expect([for (final id in ['me', 'p0', 'p1', 'p2', 'p3', 'music']) says(id)], ['listening', 'listening', 'muted', 'listening', 'listening', 'playing Nightswimming']);
      await read(const {'p0': 0.5, 'p1': 0.4, 'music': 0.3});
      expect([for (final id in ['me', 'p0', 'p1', 'p2', 'p3', 'music']) says(id)], ['listening', 'talking', 'muted', 'listening', 'listening', 'playing Nightswimming']);
      expect([for (final id in ['me', 'p0', 'p1', 'p2', 'p3', 'music']) ringing(id)], [0, 0.5, 0, 0, 0, 0.3]);
      await read(const {'me': 0.2, 'p0': 0.0, 'p2': 0.6});
      expect([for (final id in ['me', 'p0', 'p1', 'p2', 'p3', 'music']) says(id)], ['talking', 'listening', 'muted', 'talking', 'listening', 'playing Nightswimming']);
      expect([for (final id in ['me', 'p0', 'p1', 'p2', 'p3', 'music']) ringing(id)], [0.2, 0, 0, 0.6, 0, 0]);
      expect(tester.widget<RippleAvatar>(find.byKey(const ValueKey('tg-mic-ripples'))).level, 0.2, reason: 'round the microphone too');
      // A hair past the line at which someone is talking, from a hair under it, is said though it is a small move.
      await read(const {'p3': SpaceCall.talking - 0.002});
      expect(says('p3'), 'listening');
      await read(const {'p3': SpaceCall.talking + 0.002});
      expect(says('p3'), 'talking');
      await read(const {});
      await _second(tester);
      await _second(tester);
      expect(tester.takeException(), isNull);
    });
  });
}
