
import 'dart:async';
import 'dart:ui' show PointerDeviceKind, SemanticsAction;

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaDeviceInfo, MediaStream;
import 'package:ghost_messaging/analytics/analytics.dart' show UsagePage;
import 'package:ghost_messaging/app_seen.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/art/app_icon.dart' show Lucide;
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/desktop/mini_window.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/discord_voice.dart';
import 'package:ghost_messaging/main.dart' show InkOverrides, ghostTypography;
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner, RoomEvent;
import 'package:ghost_messaging/plugins/plugin.dart' show GhostPlugin, PluginAction, SlotFill, Slots;
import 'package:ghost_messaging/plugins/record_call.dart' show RecordCallPlugin;
import 'package:ghost_messaging/plugins/registry.dart' show PluginRegistry;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/call_float.dart';
import 'package:ghost_messaging/ui/call_layouts.dart';
import 'package:ghost_messaging/ui/call_mini.dart';
import 'package:ghost_messaging/ui/call_pip.dart';
import 'package:ghost_messaging/ui/circles/blend_ui.dart';
import 'package:ghost_messaging/ui/common.dart' show Avatar;
import 'package:ghost_messaging/ui/hangout_screen.dart';
import 'package:ghost_messaging/ui/motion/motion.dart' show Leaving, Parting;
import 'package:ghost_messaging/ui/screen_share.dart' show CallPin;
import 'package:ghost_messaging/ui/shell.dart';
import 'package:ghost_messaging/ui/space_designs/call_plugins.dart' show CallPlugins;
import 'package:ghost_messaging/ui/space_designs/space_design.dart' show SpaceCallPage;
import 'package:ghost_messaging/ui/tile_grid.dart' show VideoShapes;
import 'package:ghost_messaging/ui/voice_screen.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice, VoiceRing;
import 'package:ghost_messaging/voice/hangout.dart' show HangoutPerson;
import 'package:ghost_messaging/voice/leveler.dart' show AutoLeveler;
import 'package:ghost_messaging/voice/roles.dart' show Roster;
import 'package:ghost_messaging/voice/rtc.dart' show RtcMedia;
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart';

import 'support/list_harness.dart' show ListPhone, pumpScreen;
import 'support/space_call_harness.dart' show SpaceHarness;

/// The call's picture floating over the app (GMFB-64, Kevin, Android 0.12.29: "Streaming or video calling would be nice
/// if there were a pop out option"),
/// and the Dart half of Android's picture in picture. Run with --update-goldens, the pictures go to build/popout/.

class _CallTools extends GhostPlugin {
  @override
  String get id => 'calltools';
  @override
  String get name => 'Call tools';
  @override
  String get description => 'Copy the room name and display the participant count.';
  @override
  bool get onByDefault => true;
  @override
  List<SlotFill> get slots => [
    Slots.spaceHeader.fill(
      (place, prefs) => [
        if (place.inCall)
          PluginAction(
            label: 'Copy name',
            icon: Lucide.copy,
            run: (host) {
              host.prefs.set('room', place.spaceName);
              host.copy(place.spaceName, say: 'Name copied');
            },
          ),
      ],
    ),
    Slots.callControls.fill(
      (place, prefs) => [
        PluginAction(
          label: 'Attendance',
          icon: Lucide.users,
          run: (host) async {
            // A plugin can also offer thread actions, but a call host has no
            // conversation. None of them should navigate or edit a message here.
            host.open(1);
            await host.markRead(1);
            host.move(1, 'later');
            host.write('draft');
            await host.deleteThread(1);
            await host.reload();
            host.present((_) => Center(child: Text('${host.prefs.get('room')}: ${place.people.length} people')));
          },
        ),
      ],
    ),
  ];
}

class _Stream implements MediaStream {
  _Stream(this.id);
  @override
  final String id;
  @override
  String get ownerTag => 'test';
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// flutter_webrtc's renderers stood in for: which stream each texture was told to draw, while it lives. [overlaps] is
/// every time one stream was put on a second living renderer.
class _Renderers {
  var next = 1;
  final live = <int, String>{};
  final overlaps = <String>[];
  final made = <int>[];
  final disposed = <int>[];
  Completer<void>? firstCreation;
  bool unavailable = false;
  final log = <String>[];

  void install() {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('FlutterWebRTC.Method'), (call) async {
      final args = (call.arguments as Map?) ?? const {};
      log.add('${call.method} $args');
      switch (call.method) {
        case 'createVideoRenderer':
          final id = next++;
          made.add(id);
          if (id == 1 && firstCreation != null) await firstCreation!.future;
          if (unavailable) throw PlatformException(code: 'no-renderer');
          return {'textureId': id};
        case 'videoRendererSetSrcObject':
          final id = args['streamId'] as String;
          final tex = args['textureId'] as int;
          if (id.isNotEmpty && live.entries.any((e) => e.key != tex && e.value == id)) overlaps.add('$id on $tex beside ${live.entries.where((e) => e.value == id).map((e) => e.key)}');
          live[tex] = id;
        case 'videoRendererDispose':
          disposed.add(args['textureId'] as int);
          live.remove(args['textureId'] as int);
      }
      return null;
    });
    m.setMockStreamHandler(const EventChannel('FlutterWebRTC.Event'), MockStreamHandler.inline(onListen: (_, _) {}));
    for (var i = 1; i < 80; i++) {
      m.setMockStreamHandler(EventChannel('FlutterWebRTC/Texture$i'), MockStreamHandler.inline(onListen: (_, _) {}));
    }
  }

  int drawing(String stream) => live.values.where((s) => s == stream).length;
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

class _NoPort extends Fake implements BuddiesPort {}

class _CallFriends extends Buddies {
  _CallFriends() : super(_NoPort());

  final requested = <String>[];

  @override
  Future<Buddy> add(String username, {String? keyPrefix, String? pay}) async {
    requested.add(username);
    if (requested.length == 1) throw StateError('Directory unavailable');
    return Buddy(username: username, id: 'c', key: '', state: 'asked');
  }
}

class _Computer implements SmsCalls {
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async => null;
}

const _names = {'a': 'Maya Chen', 'b': 'Sam Ortiz', 'c': 'Riley'};

/// In [c]'s call as Voice.join leaves it: [video] the ids with a camera on (their pictures arrived), [screens] those
/// sharing their screen, [mine] this device's own camera.
VoiceSession _call(VoiceChannel c, {Set<String> people = const {'a'}, Set<String> video = const {'a'}, Set<String> screens = const {}, bool mine = false}) {
  final v = Voice.instance;
  final media = RtcMedia();
  v.media = media;
  final s = VoiceSession(channel: c, route: _NoRoute(), media: _NoMedia(), name: 'Me');
  for (final id in people) {
    s.members[id] = VoiceMember(id, name: _names[id]!, video: video.contains(id) || screens.contains(id), screen: screens.contains(id));
  }
  v.session = s;
  media.remote.value = {for (final id in people) if (video.contains(id) || screens.contains(id)) id: _Stream('s-$id')};
  if (mine) media.localVideo.value = _Stream('s-me');
  v.putLook(c.room, people.toList());
  return s;
}

/// Someone leaves the call, or turns their picture off.
void _gone(String id, {bool leave = true}) {
  final v = Voice.instance;
  final s = v.session!;
  if (leave) {
    s.members.remove(id);
  } else {
    s.members[id] = VoiceMember(id, name: _names[id]!);
  }
  v.media!.remote.value = {...v.media!.remote.value}..remove(id);
  v.putLook(s.channel.room, s.members.keys.toList());
}

late TokenSheet _sheet;

/// The app's frame as the phone (or, [computer], the Mac) draws it, [size] big, light or [dark], [look].
Future<AppState> _pump(WidgetTester tester, {Size size = const Size(412, 892), bool dark = false, Look look = Look.ghost, bool computer = false, AppState? state}) async {
  tester.view.physicalSize = size * 2.0;
  tester.view.devicePixelRatio = 2.0;
  tester.view.padding = computer ? FakeViewPadding.zero : const FakeViewPadding(top: 48, bottom: 32);
  addTearDown(tester.view.reset);
  final app = state ??
      (AppState()
        ..setTheme(dark ? 'dark' : 'light')
        ..setLook(look));
  final was = Sms.calls;
  if (computer) {
    Sms.calls = _Computer();
    addTearDown(() => Sms.calls = was);
  }
  await tester.pumpWidget(AppScope(
    state: app,
    child: WidgetsApp(
      key: ValueKey('$size$dark$look$computer'),
      color: const Color(0xFF4F5BD5),
      debugShowCheckedModeBanner: false,
      pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => b(c)),
      builder: (context, child) => GlacierTheme(
        sheet: _sheet,
        attrs: ghostAttrs(app, computer ? 'desktop' : 'mobile'),
        typography: ghostTypography('noto'),
        child: InkOverrides(child: GlacierToastProvider(child: CallPipFrame(child: child!))),
      ),
      home: const AppShell(),
    ),
  ));
  await _settle(tester);
  return app;
}

Future<void> _settle(WidgetTester tester, [int frames = 14]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    // The platform's answers (a renderer's stream cancelled) come in real time.
    if (i % 4 == 0) await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
  }
}

/// Keeps the frame as build/popout/[name].png, when run with --update-goldens.
Future<void> _shot(WidgetTester tester, String name) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
  await _settle(tester, 6);
  if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/popout/$name.png'));
}

final _float = find.byKey(const ValueKey('call-float'));

/// The people of the call's own page, whichever way they are laid out (lib/ui/call_layouts.dart): the list's panel
/// where the list was chosen, else the layout's.
Finder _people({bool skipOffstage = true}) => find.byWidgetPredicate((w) => w is CallPanel || w is LiveCallPeople, skipOffstage: skipOffstage);

/// The call's own page is drawn both ways it can be: as a device that never chose has it, and as the list.
const _layouts = [CallLayout.fallback, CallLayout.list];
AppState _chose(CallLayout layout) => AppState()
  ..setTheme('light')
  ..setLook(Look.ghost)
  ..set(CallLayout.pref, layout.name);
final _tile = find.byKey(const ValueKey('call-float-tile'));
String? _floatName(WidgetTester tester) => _float.evaluate().isEmpty ? null : tester.widget<Text>(find.descendant(of: _float, matching: find.byKey(const ValueKey('call-float-name')))).data;
bool _bannerShown() => find.descendant(of: find.byType(CallBanner), matching: find.byType(GlacierPressable)).evaluate().isNotEmpty;

/// Shows the picture's buttons with a tap, once those a tap showed before have gone again.
Future<void> _buttons(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.tap(_tile);
  await _settle(tester, 4);
}

Future<void> _press(WidgetTester tester, String label) async {
  await tester.tap(find.bySemanticsLabel(label).last);
  await _settle(tester);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Renderers renderers;
  final film = VoiceChannel.ofGroup('g-film', 'Film night');

  setUp(() async {
    ListPhone(const []).install();
    renderers = _Renderers()..install();
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('ghost/voicefx'), (call) async => null);
    m.setMockMethodCallHandler(CallPip.channel, (call) async => null);
    CallFloat.instance.reset();
    StreamClaims.reset();
    AppSeen.set(true);
  });
  tearDown(() async {
    final v = Voice.instance;
    v.session = null;
    v.media = null;
    v.putLook(film.room, const []);
    VideoShapes.changes.value = const {};
  });

  group('which picture', () {
    CallPicture p(String id, {bool screen = false, bool me = false}) => CallPicture(id: id, name: id, stream: _Stream('$id-${screen ? 's' : 'c'}'), screen: screen, me: me);
    test('a shared screen first, then whoever talks, then the latest camera, and your own only when it is all there is', () {
      final maya = p('a'), sam = p('b'), samScreen = p('b', screen: true), me = p('me', me: true), myScreen = p('me', screen: true, me: true);
      final order = {maya.key: 1, sam.key: 2, me.key: 3, samScreen.key: 4, myScreen.key: 5};
      expect(pickPicture([me, maya, sam, samScreen], order: order, talker: 'a'), samScreen, reason: 'a shared screen before anyone talking');
      expect(pickPicture([me, maya, sam], order: order, talker: 'a'), maya, reason: 'Maya is talking, though Sam\'s camera came later');
      expect(pickPicture([me, maya, sam], order: order), sam, reason: 'nobody talking: the latest camera');
      expect(pickPicture([me, maya], order: order), maya, reason: 'never your own while there is another');
      expect(pickPicture([myScreen, maya], order: order), maya, reason: 'not even your own screen');
      expect(pickPicture([me], order: order), me, reason: 'your own where it is all there is');
      expect(pickPicture(const []), isNull);
      // An open space pops out a shared screen alone.
      expect(pickPicture([me, maya, sam], order: order, screensOnly: true), isNull);
      expect(pickPicture([maya, samScreen], order: order, screensOnly: true), samScreen);
    });
  });

  for (final layout in _layouts) {
    testWidgets('leaving a video call\'s page leaves its picture floating, in place of the call\'s bar; coming back takes it away (the people as ${layout.name})', (tester) async {
      _sheet = (await SpaceHarness.load(tester)).sheet;
      await _pump(tester, state: _chose(layout));
      final shell = AppShellState.live!;
      _call(film);
      shell.go('voice');
      await _settle(tester);
      expect(_people(), findsOneWidget);
      expect(_float, findsNothing, reason: 'on the call\'s page nothing floats');
      expect(renderers.drawing('s-a'), 1, reason: 'the call\'s page draws Maya');

      shell.close();
      await _settle(tester);
      expect(_float, findsOneWidget, reason: 'left the page: the picture floats');
      expect(_floatName(tester), 'Maya Chen');
      expect(_bannerShown(), isFalse, reason: 'the picture stands in for the call\'s bar');
      expect(renderers.drawing('s-a'), 1, reason: 'drawn once, by the picture');
      await _shot(tester, 'phone-light');

      // Its buttons, shown by a tap.
      await _buttons(tester);
      await _shot(tester, 'phone-light-buttons');

      shell.go('voice');
      await _settle(tester);
      expect(_float, findsNothing, reason: 'back on the call\'s page');
      expect(renderers.drawing('s-a'), 1);
      expect(renderers.overlaps, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a voice-only call keeps its bar and never floats', (tester) async {
    _sheet = (await SpaceHarness.load(tester)).sheet;
    await _pump(tester);
    _call(film, video: const {});
    await _settle(tester);
    expect(_float, findsNothing);
    expect(_bannerShown(), isTrue, reason: 'the call\'s bar, as before');
    expect(CallFloat.instance.canPopOut, isFalse);
    expect(tester.takeException(), isNull);
  });

  for (final layout in _layouts) {
    testWidgets('one stream is never on two renderers: a call\'s page kept under another hands it over while it floats (the people as ${layout.name})', (tester) async {
      _sheet = (await SpaceHarness.load(tester)).sheet;
      await _pump(tester, state: _chose(layout));
      final shell = AppShellState.live!;
      _call(film);
      shell.go('voice');
      await _settle(tester);
      final pageTexture = renderers.live.entries.single.key;

      // A page over the call's, in the pane: the call's is still built under it, out of sight.
      final nav = Navigator.of(tester.element(_people()));
      nav.push(PageRouteBuilder<void>(pageBuilder: (context, _, _) => const ColoredBox(color: Color(0xFFFFFFFF), child: Center(child: Text('Another page')))));
      await _settle(tester);
      expect(_people(skipOffstage: false), findsOneWidget, reason: 'the call\'s page is kept');
      expect(_float, findsOneWidget, reason: 'covered, the call\'s page is left');
      expect(renderers.live.keys, [pageTexture], reason: 'the page\'s own, handed over: the picture is never dark on its way');
      expect(renderers.drawing('s-a'), 1, reason: 'the picture holds the only one');
      expect(StreamClaims.heldOf('s-a'), 1);

      nav.pop();
      await _settle(tester);
      expect(_float, findsNothing);
      expect(renderers.drawing('s-a'), 1, reason: 'the page took it back');
      expect(renderers.live.keys, [pageTexture], reason: 'and it is still the same one');
      expect(StreamClaims.heldOf('s-a'), 1);
      expect(renderers.overlaps, isEmpty, reason: 'never two at once');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the picture comes out of its place on the call\'s page as that is left, and goes back into it', (tester) async {
    _sheet = (await SpaceHarness.load(tester)).sheet;
    await _pump(tester, size: const Size(1180, 760), computer: true, state: _chose(CallLayout.grid));
    final shell = AppShellState.live!;
    _call(film);
    // Up over whatever is open when there is no page to come out of: it comes up in its place.
    await tester.pump();
    await tester.pump();
    final rest = tester.getRect(_tile);
    await _settle(tester);
    expect(rest.width, lessThan(tester.getRect(_tile).width));
    expect(rest.center.dx, moreOrLessEquals(tester.getRect(_tile).center.dx, epsilon: .5));

    StreamView.debugPicture = (stream) => Text('picture of ${stream.id}', textDirection: TextDirection.ltr);
    addTearDown(() => StreamView.debugPicture = null);
    final small = tester.getRect(_tile);
    shell.go('voice');
    await tester.pump();
    final tile = find.byKey(const ValueKey('call-tile-a'));
    await tester.pump();
    expect((tester.getRect(find.descendant(of: tile, matching: find.byType(Leaving))).center - small.center).distance, lessThan(30), reason: 'from where it floated');
    await _settle(tester);
    expect(_float, findsNothing);
    expect(find.text('picture of s-a'), findsOneWidget);
    final large = tester.getRect(tile);

    shell.close();
    await tester.pump();
    await tester.pump();
    expect(_float, findsOneWidget, reason: 'the page is still going, and is not waited for');
    expect((tester.getRect(_tile).center - large.center).distance, lessThan(30));
    await _settle(tester, 20);
    expect(tester.getRect(_tile), small);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dragged anywhere it snaps to the nearest corner, inside the screen and clear of the bars, and the corner is kept', (tester) async {
    _sheet = (await SpaceHarness.load(tester)).sheet;
    final app = await _pump(tester);
    _call(film);
    await _settle(tester);
    final t = tester.element(_float).tokens;
    final window = tester.view.physicalSize / tester.view.devicePixelRatio;
    final pad = MediaQuery.paddingOf(tester.element(_float));
    final area = CallFloatLayer.areaIn(window, pad, t);
    Rect at() => tester.getRect(_tile);
    expect(at().topRight, area.topRight, reason: 'it starts at the top right');

    await tester.drag(_tile, const Offset(-260, 420));
    await _settle(tester);
    expect(app.choice(CallFloat.cornerPref, ''), 'bl');
    expect(at().bottomLeft, area.bottomLeft);

    // Thrown far past the edge: still inside.
    await tester.drag(_tile, const Offset(2000, -2000));
    await _settle(tester);
    expect(app.choice(CallFloat.cornerPref, ''), 'tr');
    expect(area.contains(at().topLeft) && area.contains(at().bottomRight - const Offset(0.1, 0.1)), isTrue, reason: '${at()} in $area');
    expect(at().top, greaterThanOrEqualTo(pad.top + 64), reason: 'under the title bar');
    expect(at().bottom, lessThanOrEqualTo(window.height - pad.bottom - 88), reason: 'above the composer and the dock');

    // Kept: a picture floated again starts where it was left.
    await tester.drag(_tile, const Offset(0, 400));
    await _settle(tester);
    expect(app.choice(CallFloat.cornerPref, ''), 'br');
    Voice.instance.session = null;
    Voice.instance.putLook(film.room, const []);
    await _settle(tester);
    expect(_float, findsNothing);
    _call(film);
    await _settle(tester);
    expect(at().bottomRight, area.bottomRight);
    expect(tester.takeException(), isNull);
  });

  for (final layout in _layouts) {
    testWidgets('Close puts it away for this call; the bar\'s Pop out and the call\'s own bring it back (the people as ${layout.name})', (tester) async {
      _sheet = (await SpaceHarness.load(tester)).sheet;
      await _pump(tester, state: _chose(layout));
      final shell = AppShellState.live!;
      _call(film);
      await _settle(tester);
      await _buttons(tester);
      await _press(tester, FloatWords.close);
      expect(_float, findsNothing);
      expect(Voice.instance.session, isNotNull, reason: 'the call goes on');
      expect(_bannerShown(), isTrue, reason: 'the bar stands in');
      expect(find.byKey(const ValueKey('call-banner-pop-out')), findsOneWidget);
      expect(renderers.drawing('s-a'), 0, reason: 'nothing draws Maya now');

      await tester.tap(find.byKey(const ValueKey('call-banner-pop-out')));
      await _settle(tester);
      expect(_float, findsOneWidget, reason: 'popped out again from the bar');

      // Closed again, then Pop out on the call's own page: off the page, with the picture.
      await _buttons(tester);
      await _press(tester, FloatWords.close);
      shell.go('voice');
      await _settle(tester);
      expect(_people(), findsOneWidget);
      await _press(tester, FloatWords.popOut);
      expect(_people(), findsNothing, reason: 'the call\'s page is left');
      expect(_float, findsOneWidget);

      // A call of its own after this one starts with its picture.
      await _buttons(tester);
      await _press(tester, FloatWords.close);
      Voice.instance.session = null;
      Voice.instance.putLook(film.room, const []);
      await _settle(tester);
      _call(VoiceChannel.ofGroup('g-other', 'Lunch'));
      await _settle(tester);
      expect(_float, findsOneWidget, reason: 'closed for the last call, not this');
      expect(renderers.overlaps, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  for (final layout in _layouts) {
    testWidgets('its buttons: back to the call, mute and leave (the people as ${layout.name})', (tester) async {
      _sheet = (await SpaceHarness.load(tester)).sheet;
      await _pump(tester, state: _chose(layout));
      final s = _call(film);
      await _settle(tester);
      await _buttons(tester);
      await _press(tester, 'Mute');
      expect(s.muted, isTrue);
      expect(find.descendant(of: _float, matching: find.byKey(const ValueKey('call-float-my-mic'))), findsOneWidget, reason: 'it says you are muted');
      await _buttons(tester);
      await _press(tester, 'Unmute');
      expect(s.muted, isFalse);

      await _buttons(tester);
      await _press(tester, FloatWords.back);
      expect(_people(), findsOneWidget, reason: 'the call\'s page');
      expect(_float, findsNothing);

      AppShellState.live!.close();
      await _settle(tester);
      await _buttons(tester);
      await _press(tester, FloatWords.leave);
      expect(Voice.instance.session, isNull, reason: 'out of the call');
      expect(_float, findsNothing);
      expect(renderers.drawing('s-a'), 0);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('it follows the call: a shared screen over a camera, whoever talks, the next when one leaves, gone when it ends', (tester) async {
    _sheet = (await SpaceHarness.load(tester)).sheet;
    await _pump(tester);
    _call(film, people: const {'a', 'b', 'c'}, video: const {'a', 'c'}, screens: const {'b'}, mine: true);
    await _settle(tester);
    expect(_floatName(tester), 'Sam Ortiz\'s screen', reason: 'a shared screen first');

    _gone('b', leave: false);
    await _settle(tester);
    expect(_floatName(tester), 'Riley', reason: 'the latest camera, not your own');

    Voice.instance.media!.levels.value = const {'a': 0.4};
    await _settle(tester);
    expect(_floatName(tester), 'Maya Chen', reason: 'Maya is talking');
    Voice.instance.media!.levels.value = const {};
    await _settle(tester);
    expect(_floatName(tester), 'Maya Chen', reason: 'and keeps it between her words');

    _gone('a');
    await _settle(tester);
    expect(_floatName(tester), 'Riley', reason: 'Maya left: the next');
    _gone('c');
    await _settle(tester);
    expect(_floatName(tester), 'You', reason: 'your own, now it is all there is');
    expect(renderers.drawing('s-a'), 0);
    expect(renderers.drawing('s-c'), 0);

    Voice.instance.media!.localVideo.value = null;
    await _settle(tester);
    expect(_float, findsNothing, reason: 'no pictures left');
    expect(_bannerShown(), isTrue, reason: 'the bar again');

    _call(film);
    await _settle(tester);
    expect(_float, findsOneWidget);
    Voice.instance.session = null;
    Voice.instance.putLook(film.room, const []);
    await _settle(tester);
    expect(_float, findsNothing, reason: 'the call ended');
    expect(renderers.live, isEmpty, reason: 'every renderer let go');
    expect(renderers.overlaps, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an open space pops out a shared screen alone', (tester) async {
    _sheet = (await SpaceHarness.load(tester)).sheet;
    await _pump(tester);
    final floor = VoiceChannel.make('The floor', kind: SpaceKind.open);
    _call(floor, people: const {'a', 'b'}, video: const {'a'});
    await _settle(tester);
    expect(_float, findsNothing, reason: 'a camera on the floor is not popped out');
    Voice.instance.session = null;
    Voice.instance.putLook(floor.room, const []);
    await _settle(tester);
    _call(floor, people: const {'a', 'b'}, video: const {'a'}, screens: const {'b'});
    await _settle(tester);
    expect(_floatName(tester), 'Sam Ortiz\'s screen');
    expect(tester.takeException(), isNull);
  });

  testWidgets('away, nothing is drawn', (tester) async {
    _sheet = (await SpaceHarness.load(tester)).sheet;
    await _pump(tester);
    _call(film);
    await _settle(tester);
    expect(_float, findsOneWidget);
    AppSeen.set(false);
    await _settle(tester);
    expect(_float, findsNothing);
    expect(renderers.drawing('s-a'), 0, reason: 'its renderer let go while the app is away: ${renderers.log}');
    AppSeen.set(true);
    await _settle(tester);
    expect(_float, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a narrow phone: small, and inside it', (tester) async {
    _sheet = (await SpaceHarness.load(tester)).sheet;
    await _pump(tester, size: const Size(340, 700));
    _call(film);
    await _settle(tester);
    final r = tester.getRect(_tile);
    expect(r.width, lessThanOrEqualTo(340 * 0.46));
    expect(r.left, greaterThanOrEqualTo(0));
    expect(r.right, lessThanOrEqualTo(340));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a space\'s call: Pop out in its menu', (tester) async {
    _sheet = (await SpaceHarness.load(tester)).sheet;
    await _pump(tester);
    final shell = AppShellState.live!;
    _call(VoiceChannel.make('Friday hang'));
    shell.go('voice');
    await _settle(tester);
    expect(find.byType(SpaceCallPage), findsOneWidget);
    expect(_float, findsNothing);
    await tester.tap(find.bySemanticsLabel(RegExp('^More')).last);
    await _settle(tester);
    await _press(tester, FloatWords.popOut);
    expect(find.byType(SpaceCallPage), findsNothing);
    expect(_float, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final dark in [false, true]) {
    testWidgets('on a computer, ${dark ? 'dark' : 'light'}: a small size and a large', (tester) async {
      _sheet = (await SpaceHarness.load(tester)).sheet;
      final app = await _pump(tester, size: const Size(1280, 800), dark: dark, computer: true);
      _call(film, people: const {'a', 'b'}, video: const {'a'}, screens: const {'b'});
      VideoShapes.say('s-b', 16 / 9);
      await _settle(tester);
      expect(Sms.computer, isTrue);
      final small = tester.getRect(_tile);
      expect(small.width, 240);
      await _shot(tester, 'desktop-${dark ? 'dark' : 'light'}');
      await _buttons(tester);
      await _press(tester, FloatWords.larger);
      expect(app.choice(CallFloat.largePref, ''), '1');
      final large = tester.getRect(_tile);
      expect(large.width, 400);
      expect(large.height, closeTo(400 / (16 / 9), 0.5), reason: 'the screen\'s own shape');
      await _shot(tester, 'desktop-${dark ? 'dark' : 'light'}-large');
      await _buttons(tester);
      await _press(tester, FloatWords.smaller);
      expect(tester.getRect(_tile).width, 240);
      expect(tester.takeException(), isNull);
    });
  }

  group('Android\'s picture in picture, from Dart', () {
    late List<Map<Object?, Object?>> told;
    setUp(() {
      told = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(CallPip.channel, (call) async {
        if (call.method == 'pip') told.add(Map.of(call.arguments as Map));
        return null;
      });
    });
    tearDown(CallPip.instance.stop);

    Future<void> said(String method, Map<String, Object?> args) async {
      final codec = const StandardMethodCodec();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(CallPip.channel.name, codec.encodeMethodCall(MethodCall(method, args)), (_) {});
    }

    testWidgets('told the picture as a video starts, changes shape and stops; muting; nothing outside a video call', (tester) async {
      CallPip.instance.follow();
      await tester.pump();
      expect(told, isEmpty, reason: 'no call: nothing said');
      final v = Voice.instance;
      final s = _call(film, video: const {});
      await tester.pump();
      expect(told, isEmpty, reason: 'a voice-only call: nothing said, so it never goes into picture in picture');

      v.session = null;
      v.putLook(film.room, const []);
      _call(film);
      await tester.pump();
      expect(told.last, {'on': true, 'w': 133, 'h': 100, 'muted': false, 'screen': false}, reason: 'a camera\'s 4:3 until a frame says');
      VideoShapes.say('s-a', 9 / 16);
      await tester.pump();
      expect(told.last, {'on': true, 'w': 56, 'h': 100, 'muted': false, 'screen': false}, reason: 'an upright phone camera');
      final n = told.length;
      VideoShapes.say('s-a', 9 / 16);
      await tester.pump();
      expect(told, hasLength(n), reason: 'nothing said twice');

      v.session!.setMuted(true);
      await tester.pump();
      expect(told.last['muted'], isTrue, reason: 'the Mute button shows Unmute');

      _gone('a', leave: false);
      await tester.pump();
      expect(told.last, {'on': false}, reason: 'the picture stopped: no picture in picture');
      expect(s, isNot(v.session));
    });

    testWidgets('a screen is wide and held to what Android allows', (tester) async {
      CallPip.instance.follow();
      _call(film, people: const {'b'}, video: const {}, screens: const {'b'});
      await tester.pump();
      expect(told.last, {'on': true, 'w': 178, 'h': 100, 'muted': false, 'screen': true});
      VideoShapes.say('s-b', 5.0);
      await tester.pump();
      expect(told.last['w'], 239, reason: '2.39:1 at most');
      Voice.instance.session = null;
      Voice.instance.putLook(film.room, const []);
      await tester.pump();
      expect(told.last, {'on': false}, reason: 'the call ended');
    });

    testWidgets('its Mute and Leave, and the app drawn as the picture alone while in', (tester) async {
      _sheet = (await SpaceHarness.load(tester)).sheet;
      CallPip.instance.follow();
      await _pump(tester);
      final s = _call(film);
      await _settle(tester);
      expect(_float, findsOneWidget);

      await said('changed', {'in': true});
      await _settle(tester);
      expect(find.byKey(const ValueKey('pip-picture')), findsOneWidget);
      expect(_float, findsNothing, reason: 'the window shows it instead');
      expect(find.byType(AppShell), findsNothing, reason: 'nothing of the app is seen');
      expect(find.byType(AppShell, skipOffstage: false), findsOneWidget, reason: 'it is kept under the picture');
      expect(renderers.drawing('s-a'), 1, reason: 'the window\'s picture, once');
      await _shot(tester, 'phone-pip');

      await said('action', {'do': 'mute'});
      await tester.pump();
      expect(s.muted, isTrue);
      await said('action', {'do': 'mute'});
      await tester.pump();
      expect(s.muted, isFalse);

      await said('changed', {'in': false});
      await _settle(tester);
      expect(find.byKey(const ValueKey('pip-picture')), findsNothing);
      expect(find.byType(AppShell), findsOneWidget, reason: 'the app comes back as it was');
      expect(_float, findsOneWidget);

      await said('action', {'do': 'leave'});
      await _settle(tester);
      expect(Voice.instance.session, isNull);
      expect(told.last, {'on': false});
      expect(renderers.overlaps, isEmpty);
      expect(tester.takeException(), isNull);
    });
  });

  group('the call behind the floating picture', () {
    testWidgets('a pinned camera takes the wide pane from the screen share, then returns it', (tester) async {
      final h = await SpaceHarness.load(tester);
      final s = _call(film, people: const {'a', 'b'}, screens: const {'b'}, mine: true);
      addTearDown(CallPin.clear);
      expect(CallVideos.any(s), isTrue);
      await pumpScreen(tester, h.sheet, CallVideos(session: s), AppState(), size: SpaceHarness.computer);
      Finder stream(String id) => find.byWidgetPredicate((w) => w is StreamView && w.stream.id == 's-$id');
      double height(String id) => tester.getSize(stream(id)).height;
      expect(height('b'), greaterThan(height('a')));
      expect(tester.widget<StreamView>(stream('me')).mirror, isTrue);
      expect(tester.widget<StreamView>(stream('b')).contain, isTrue);
      for (final pinned in [true, false]) {
        await tester.tap(stream('a'));
        await _settle(tester);
        await tester.tap(find.text(pinned ? 'Pin' : 'Unpin'));
        await _settle(tester);
        expect(CallPin.inCall(s), pinned ? 'a' : isNull);
        expect(height('a') > height('b'), pinned);
        expect(find.byType(StreamView), findsNWidgets(3));
      }
      _gone('b');
      await _settle(tester);
      expect(height('a'), height('me'));
      _gone('a');
      Voice.instance.media!.localVideo.value = null;
      await _settle(tester);
      expect(CallVideos.any(s), isFalse);
      expect(find.byType(StreamView), findsNothing);
      expect(renderers.live, isEmpty);
    });

    testWidgets('a claimed view replaces a stream and releases the old renderer', (tester) async {
      final h = await SpaceHarness.load(tester);
      final camera = ValueNotifier(_Stream('front'));
      addTearDown(camera.dispose);
      await pumpScreen(
        tester,
        h.sheet,
        ValueListenableBuilder<_Stream>(
          valueListenable: camera,
          builder: (_, stream, _) => StreamView(stream: stream, claim: true),
        ),
        AppState(),
      );
      final first = renderers.live.keys.single;
      expect(renderers.live[first], 'front');
      camera.value = _Stream('front');
      await _settle(tester);
      expect(renderers.live, {first: 'front'});
      camera.value = _Stream('rear');
      await _settle(tester);
      expect(renderers.live.keys, isNot(contains(first)));
      expect(renderers.live.values, ['rear']);
      expect(renderers.overlaps, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await _settle(tester);
      expect(renderers.live, isEmpty);
    });

    testWidgets('the person menu manages a raised hand, copies their handle and retries a failed request', (tester) async {
      final h = await SpaceHarness.load(tester);
      final room = h.room();
      addTearDown(room.close);
      final v = Voice.instance;
      v.putHangout(room);
      addTearDown(v.clearHangouts);
      final friends = _CallFriends();
      final previous = Buddies.instance;
      Buddies.instance = friends;
      addTearDown(() => Buddies.instance = previous);
      final s = _call(room.channel, people: const {'c'}, video: const {});
      addTearDown(() => v.putLook(room.channel.room, const []));
      s.members['c'] = const VoiceMember('c', name: 'Riley', guest: true, username: 'riley', hand: true);
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      });
      await room.setStage(true);
      expect(room.listens('c'), isTrue);
      await pumpScreen(tester, h.sheet, CallPanel(session: s), AppState(), size: const Size(810, 1080));
      await tester.longPress(find.textContaining('guest', findRichText: true).first);
      await _settle(tester);
      Future<void> press(String label) async {
        final action = find.text(label);
        await tester.ensureVisible(action);
        await tester.tap(action);
        await _settle(tester);
      }

      await press('Bring up to speak (hand raised)');
      expect(room.listens('c'), isFalse);
      await press('Copy name');
      expect(copied, '@riley');
      await press('Add @riley as a friend');
      expect(find.textContaining('Directory unavailable'), findsOneWidget);
      await press('Add @riley as a friend');
      expect(friends.requested, ['riley', 'riley']);
      expect(find.text('Asked @riley'), findsOneWidget);
      await press('Whisper');
      expect(find.text('Copy name'), findsNothing);
      expect(s.whispers.target, isNull, reason: 'There is no private route to this guest.');
    });

    testWidgets('mute and deafen only control the local participant, remote volume has accessible 10% steps', (tester) async {
      final h = await SpaceHarness.load(tester);
      final room = h.room();
      addTearDown(room.close);
      final v = Voice.instance;
      v.putHangout(room);
      addTearDown(v.clearHangouts);
      final s = _call(room.channel, video: const {});
      addTearDown(() => v.putLook(room.channel.room, const []));
      v.setSilenced('a', true);
      addTearDown(() => v.setSilenced('a', false));
      addTearDown(() => v.setVolume('a', 1));
      final leveler = AutoLeveler.instance;
      final original = leveler.isOn;
      leveler.isOn = () => true;
      leveler.attachForTest(h.levels);
      addTearDown(() {
        leveler.attachForTest(null);
        leveler.isOn = original;
      });
      await pumpScreen(tester, h.sheet, CallPanel(session: s), AppState(), size: const Size(810, 960));
      await tester.tap(find.text('You', findRichText: true).first);
      await _settle(tester);
      expect(find.text('Your role'), findsOneWidget);
      await _press(tester, 'Mute');
      expect(s.muted, isTrue);
      await _press(tester, 'Deafen');
      expect(s.deafened, isTrue);
      await tester.tapAt(const Offset(3, 3));
      await _settle(tester);
      await tester.tap(find.textContaining('muted for you', findRichText: true).first, buttons: kSecondaryButton);
      await _settle(tester);
      expect(find.textContaining('Auto leveler:'), findsOneWidget);
      final slider = find.byType(VolumeSlider);
      Future<void> adjust(SemanticsAction action) async {
        final node = tester.getSemantics(slider);
        node.owner!.performAction(node.id, action);
        await _settle(tester);
      }

      await adjust(SemanticsAction.decrease);
      expect(v.volumeOf('a'), closeTo(.9, .001));
      await adjust(SemanticsAction.increase);
      expect(v.volumeOf('a'), 1);
      final track = find.descendant(of: slider, matching: find.byType(MouseRegion));
      Focus.of(tester.element(track.first)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await _settle(tester);
      expect(v.volumeOf('a'), closeTo(1.1, .001));
      expect(s.deafened, isTrue);
    });
  });

  group('video renderer lifecycle', () {
    testWidgets('a replacement stream takes over even if the old texture is still being allocated', (tester) async {
      final h = await SpaceHarness.load(tester);
      final creating = renderers.firstCreation = Completer<void>();
      final camera = ValueNotifier(_Stream('old'));
      addTearDown(camera.dispose);
      await pumpScreen(
        tester,
        h.sheet,
        ValueListenableBuilder<_Stream>(
          valueListenable: camera,
          builder: (_, stream, _) => StreamView(stream: stream),
        ),
        AppState(),
      );
      expect(renderers.made, [1]);
      camera.value = _Stream('replacement');
      await _settle(tester);
      creating.complete();
      await _settle(tester);
      expect(renderers.live.values, ['replacement']);
      expect(renderers.disposed, [1]);
      expect(StreamClaims.heldOf('old'), 0);
      expect(renderers.overlaps, isEmpty);
    });

    testWidgets('leaving before texture allocation completes returns the native texture once', (tester) async {
      final h = await SpaceHarness.load(tester);
      final creating = renderers.firstCreation = Completer<void>();
      await pumpScreen(tester, h.sheet, StreamView(stream: _Stream('closing'), claim: true), AppState());
      expect(renderers.made, [1]);
      await tester.pumpWidget(const SizedBox());
      creating.complete();
      await _settle(tester);
      expect(renderers.live, isEmpty);
      expect(renderers.disposed, [1]);
      expect(StreamClaims.heldOf('closing'), 0);
    });

    testWidgets('a view can take and release an exclusive claim on the same stream', (tester) async {
      final h = await SpaceHarness.load(tester);
      final stream = _Stream('shared');
      final claim = ValueNotifier(false);
      addTearDown(claim.dispose);
      await pumpScreen(
        tester,
        h.sheet,
        ValueListenableBuilder<bool>(
          valueListenable: claim,
          builder: (_, exclusive, _) => StreamView(stream: stream, claim: exclusive),
        ),
        AppState(),
      );
      claim.value = true;
      await _settle(tester);
      expect(StreamClaims.takerOf(stream.id), isNotNull);
      expect(renderers.drawing(stream.id), 1);
      claim.value = false;
      await _settle(tester);
      expect(StreamClaims.takerOf(stream.id), isNull);
      expect(renderers.drawing(stream.id), 1);
      expect(renderers.overlaps, isEmpty);
    });

    testWidgets('renderer initialization failure displays no video and releases the claim on exit', (tester) async {
      final h = await SpaceHarness.load(tester);
      renderers.unavailable = true;
      await pumpScreen(tester, h.sheet, StreamView(stream: _Stream('missing'), claim: true), AppState());
      expect(find.byType(Texture), findsNothing);
      expect(renderers.live, isEmpty);
      expect(StreamClaims.heldOf('missing'), 0);
      await tester.pumpWidget(const SizedBox());
      expect(StreamClaims.takerOf('missing'), isNull);
    });
  });

  group('call surfaces', () {
    test('a portrait call picture respects the maximum height in a short window', () {
      final size = CallFloatLayer.sizeFor(window: const Size(900, 400), shape: .5, large: true, computer: true);
      expect(size, const Size(80, 160));
    });

    testWidgets('a beveled picture exposes mute, resize, device choices and leave while floating', (tester) async {
      final h = await SpaceHarness.load(tester);
      final sheet = TokenSheet.kept([...h.sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]);
      final original = Sms.calls;
      Sms.calls = _Computer();
      addTearDown(() => Sms.calls = original);
      RtcMedia.enumerate = () async => [MediaDeviceInfo(kind: 'audioinput', deviceId: 'desk', label: 'Desk microphone')];
      addTearDown(() => RtcMedia.enumerate = null);
      final app = AppState();
      final s = _call(film);
      var opened = false;
      await pumpScreen(
        tester,
        sheet,
        CallFloatLayer(onOpen: () => opened = true),
        app,
        size: SpaceHarness.computer,
        platform: 'desktop',
      );
      expect(_tile, findsOneWidget);
      expect(CallFloat.instance.onCallPage, isFalse);
      expect(CallFloat.instance.picture.toString(), 'CallPicture(camera:a)');
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(_tile));
      await _settle(tester);
      final small = tester.getSize(_tile);
      await _press(tester, FloatWords.larger);
      expect(tester.getSize(_tile).width, greaterThan(small.width));
      await _press(tester, 'Mute');
      expect(s.muted, isTrue);
      await tester.tap(find.bySemanticsLabel('Unmute').last, buttons: kSecondaryButton);
      await _settle(tester);
      expect(find.text('Desk microphone'), findsOneWidget);
      await tester.tap(find.text('Desk microphone'));
      await _settle(tester);
      await mouse.moveTo(Offset.zero);
      await mouse.removePointer();
      await _press(tester, FloatWords.back);
      expect(opened, isTrue);
      await _press(tester, FloatWords.leave);
      expect(Voice.instance.session, isNull);
      expect(_tile, findsNothing);
    });

    testWidgets('closed, it goes into the button that brings it back, and comes out of it again', (tester) async {
      final h = await SpaceHarness.load(tester);
      _call(film);
      Widget page({bool bar = true}) => Stack(children: [
        CallFloatLayer(onOpen: () {}),
        if (bar) Align(alignment: Alignment.topLeft, child: SizedBox(width: 300, child: CallBanner(onOpen: () {}))),
      ]);
      await pumpScreen(tester, h.sheet, page(), AppState(), size: SpaceHarness.computer);
      final home = tester.getRect(_tile);
      final going = find.descendant(of: find.byType(Parting), matching: find.byType(CustomPaint));
      Rect at() {
        late Rect found;
        expect(going, paints..something((method, args) {
          if (method != #drawImageRect) return false;
          found = args[2] as Rect;
          return true;
        }));
        return found;
      }

      Future<void> on(int ms) async {
        for (var i = 0; i < ms ~/ 16; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      }

      CallFloat.instance.close();
      await tester.pump();
      await tester.pump();
      expect(_tile, findsNothing);
      expect(at().center.dx, closeTo(home.center.dx, 4));
      await on(180);
      final button = tester.getRect(find.byKey(const ValueKey('call-banner-pop-out')));
      expect(at().width, inExclusiveRange(button.width, home.width));
      expect(at().center.dx, inExclusiveRange(button.center.dx, home.center.dx));
      // Something round it built again on the way: it goes on from where it is.
      final under = at();
      tester.element(find.byType(Parting)).markNeedsBuild();
      await tester.pump();
      expect(at(), under);
      await on(500);
      expect(find.byType(Parting), findsNothing);

      // Out of the button it went into.
      await tester.tap(find.byKey(const ValueKey('call-banner-pop-out')));
      await tester.pump();
      expect(tester.getRect(_tile).center.dx, closeTo(button.center.dx, 30));
      expect(tester.getRect(_tile).width, lessThan(home.width / 2));
      // Closed again and brought back at once: only the picture itself is there.
      await _settle(tester);
      CallFloat.instance.close();
      await tester.pump();
      expect(find.byType(Parting), findsOneWidget);
      CallFloat.instance.reopen();
      await tester.pump();
      expect(find.byType(Parting), findsNothing);
      expect(_tile, findsOneWidget);
      await _settle(tester);

      // Its call left, with no bar to go into: it goes down where it stood.
      await pumpScreen(tester, h.sheet, page(bar: false), AppState(), size: SpaceHarness.computer);
      await _settle(tester);
      final stood = tester.getRect(_tile);
      unawaited(Voice.instance.leave());
      await tester.pump();
      await tester.pump();
      await on(64);
      expect(at().center, offsetMoreOrLessEquals(stood.center, epsilon: 1));
      expect(at().width, lessThan(stood.width));
      await _settle(tester);
      expect(find.byType(Parting), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the bar brings the closed picture back and can end the call', (tester) async {
      final h = await SpaceHarness.load(tester);
      final s = _call(film);
      await pumpScreen(
        tester,
        h.sheet,
        Stack(
          children: [
            CallFloatLayer(onOpen: () {}),
            Align(
              alignment: Alignment.topCenter,
              child: CallBanner(onOpen: () {}),
            ),
          ],
        ),
        AppState(),
        size: SpaceHarness.computer,
      );
      CallFloat.instance.close();
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('call-banner-pop-out')));
      await _settle(tester);
      expect(_tile, findsOneWidget);
      expect(Voice.instance.session, s);
      CallFloat.instance.close();
      await _settle(tester);
      await _press(tester, FloatWords.leave);
      expect(Voice.instance.session, isNull);
      expect(_tile, findsNothing);
    });

    testWidgets('standalone pop out returns to the list and reports when the platform rejects a mini window', (tester) async {
      final h = await SpaceHarness.load(tester);
      final s = _call(film);
      CallMini.offeredForTest = true;
      addTearDown(() => CallMini.offeredForTest = null);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_desktop/window'), (call) async => false);
      await pumpScreen(
        tester,
        h.sheet,
        Center(
          child: Builder(
            builder: (context) => VoiceRow(
              channel: film,
              onPress: () {
                Navigator.of(context).push(
                  PageRouteBuilder<void>(
                    pageBuilder: (_, _, _) => CallPageMark(
                      child: Center(child: CallDock(session: s)),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        AppState(),
        size: SpaceHarness.computer,
      );
      expect(find.textContaining("You're in"), findsOneWidget);
      await tester.tap(find.text(film.name));
      await _settle(tester);
      expect(CallFloat.instance.onCallPage, isTrue);
      await _press(tester, MiniWords.enter);
      expect(find.text(MiniWords.cant), findsOneWidget);
      await _press(tester, FloatWords.popOut);
      expect(find.byType(VoiceRow), findsOneWidget);
      expect(CallFloat.instance.onCallPage, isFalse);
      expect(Voice.instance.session, s);
    });

    testWidgets('the device pill and participant sheet both change cameras without leaving the call', (tester) async {
      final h = await SpaceHarness.load(tester);
      final app = AppState();
      final v = Voice.instance;
      v.testApp = app;
      addTearDown(() => v.testApp = null);
      RtcMedia.platformForTest = 'macos';
      RtcMedia.enumerate = () async => [
        MediaDeviceInfo(kind: 'videoinput', deviceId: 'desk', label: 'Desk camera'),
        MediaDeviceInfo(kind: 'videoinput', deviceId: 'studio', label: 'Studio camera'),
      ];
      addTearDown(() {
        RtcMedia.platformForTest = null;
        RtcMedia.enumerate = null;
      });
      final s = _call(film, video: const {});
      await pumpScreen(
        tester,
        h.sheet,
        Column(
          children: [
            CallPanel(session: s),
            CallDock(session: s),
          ],
        ),
        app,
        size: SpaceHarness.computer,
      );
      await _press(tester, 'Choose a camera');
      await tester.tap(find.text('Desk camera'));
      await _settle(tester);
      expect(v.settings.camera, 'desk');
      await _press(tester, 'Turn video on');
      await tester.tap(find.text('You', findRichText: true).first);
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('sheet-camera')));
      await _settle(tester);
      await tester.tap(find.text('Studio camera'));
      await _settle(tester);
      expect(v.settings.camera, 'studio');
      expect(v.settings.cameraName, 'Studio camera');
      expect(s.video, isTrue);
      await _press(tester, 'Choose a camera');
      await tester.tap(find.text('Voice settings…'));
      await _settle(tester);
      expect(find.text('Voice settings…'), findsNothing);
      expect(v.session, s);
    });
  });

  group('call navigation and accessibility', () {
    final v = Voice.instance;
    tearDown(() {
      v.ringing = null;
      v.clearHangouts();
      v.viewing = null;
      v.own = [];
    });
    for (final voice in [false, true]) {
      testWidgets('the shell opens a new ${voice ? 'voice' : 'text'} space after saving', (tester) async {
        _sheet = (await SpaceHarness.load(tester)).sheet;
        await _pump(tester, size: const Size(660, 1120));
        AppShellState.live!.show(const NewChannelScreen(), showing: 'new');
        await _settle(tester);
        expect(tester.widget<NewChannelScreen>(find.byType(NewChannelScreen)).usagePage, 'new/space');
        await tester.enterText(find.descendant(of: find.byType(NewChannelScreen), matching: find.byType(EditableText)), 'Trip');
        if (!voice) await tester.tap(find.text('Text'));
        await _settle(tester);
        final save = find.byKey(const ValueKey('new-space-make'));
        await tester.ensureVisible(save);
        await _settle(tester);
        await tester.tap(save);
        await _settle(tester);
        expect(v.own.single.name, 'Trip');
        expect(v.own.single.hasVoice, voice);
        expect(find.byType(VoiceScreen), findsOneWidget);
        expect(v.viewing, voice ? isNull : v.own.single);
      });
    }

    for (final shell in [false, true]) {
      testWidgets('answering a call already connected opens it ${shell ? 'in the shell' : 'from a standalone page'}', (tester) async {
        _sheet = (await SpaceHarness.load(tester)).sheet;
        final session = _call(film, video: const {});
        v.ringing = VoiceRing(film, 'Maya', DateTime.now(), call: 'abc');
        if (shell) {
          await _pump(tester);
        } else {
          await pumpScreen(tester, _sheet, const RingCard(), AppState());
        }
        await tester.tap(find.byKey(const ValueKey('ring-answer')));
        await _settle(tester);
        expect(v.session, session);
        expect(find.byType(VoiceScreen), findsOneWidget);
      });
    }

    testWidgets('focus keeps floating controls available when the tap reveal times out', (tester) async {
      final h = await SpaceHarness.load(tester);
      _call(film);
      await pumpScreen(tester, h.sheet, Stack(children: [CallFloatLayer(onOpen: () {})]), AppState());
      await _buttons(tester);
      final controls = find.descendant(of: _tile, matching: find.byType(GlacierFocusRing));
      final button = Focus.of(tester.element(controls.first));
      button.requestFocus();
      await tester.pump();
      expect(button.hasFocus, isTrue);
      await tester.pump(const Duration(seconds: 6));
      await _settle(tester);
      final opacity = find.descendant(of: _tile, matching: find.byType(AnimatedOpacity));
      expect(tester.widget<AnimatedOpacity>(opacity.first).opacity, 1);
      button.unfocus();
      await _settle(tester);
      expect(tester.widget<AnimatedOpacity>(opacity.first).opacity, 0);
    });

    testWidgets('a Discord participant shows the avatar from the connected account', (tester) async {
      final h = await SpaceHarness.load(tester);
      final c = discordCallChannel(guild: '100', channel: '300', name: 'Hall');
      final account = AccountHelper(discordService, link: () async => null);
      final route = DiscordVoiceRoute(link: account, channel: c, guild: '100', channelId: '300', myUserId: '9');
      v.session = VoiceSession(channel: c, route: route, media: _NoMedia(), name: 'Me');
      await pumpScreen(
        tester,
        h.sheet,
        Center(
          child: Builder(builder: (context) => callFace(context, c, 'discord:11', name: 'Maya', size: 34)),
        ),
        AppState(),
      );
      final avatar = tester.widget<Avatar>(find.byType(Avatar));
      expect(avatar.people.single.name, 'Maya');
      expect(avatar.people.single.address, 'discord:11');
      expect(avatar.presence, isFalse);
      expect(avatar.size, 34);
    });

    testWidgets('a regular member sees a moderator mute without permission to reverse it', (tester) async {
      final h = await SpaceHarness.load(tester);
      final room = h.room();
      addTearDown(room.close);
      final other = h.room();
      addTearDown(other.close);
      room.roster = Roster.first(other.channel.owner).next(muted: {'a'});
      v.putHangout(room);
      final s = _call(room.channel, video: const {});
      addTearDown(() => v.putLook(room.channel.room, const []));
      await pumpScreen(tester, h.sheet, CallPanel(session: s), AppState(), size: const Size(790, 1120));
      await tester.tap(find.textContaining('Maya Chen', findRichText: true).first);
      await _settle(tester);
      final page = find.byWidgetPredicate((w) => w is UsagePage && (w as UsagePage).usagePage == 'drawer/call-person');
      expect(page, findsOneWidget);
      await tester.tap(find.text('Maya Chen').last);
      await _settle(tester);
      expect(find.byKey(const ValueKey('muted-for-everyone')), findsOneWidget);
      expect(room.canMuteForAll('a'), isFalse);
    });

    testWidgets('the call device menu can open voice settings in the shell', (tester) async {
      _sheet = (await SpaceHarness.load(tester)).sheet;
      await _pump(tester);
      _call(film, video: const {});
      final shell = AppShellState.live!;
      shell.go('voice');
      await _settle(tester);
      await _press(tester, 'Choose a camera');
      await tester.tap(find.text('Voice settings…'));
      await _settle(tester);
      expect(shell.settingsOpen, isTrue);
      expect(v.session!.channel, film);
    });
  });

  group('chat alongside the call', () {
    final v = Voice.instance;
    for (final open in [false, true]) {
      testWidgets('a ${open ? 'floor' : 'regular'} call shows the shared screen above its chat', (tester) async {
        final h = await SpaceHarness.load(tester);
        final room = h.room();
        if (open) room.channel = room.channel.copyWith(kind: SpaceKind.open);
        final c = room.channel;
        addTearDown(room.close);
        v.putHangout(room);
        addTearDown(v.clearHangouts);
        final session = _call(c, screens: const {'a'});
        addTearDown(() => v.putLook(c.room, const []));
        await pumpScreen(tester, h.sheet, HangoutStage(channel: c), AppState(), size: const Size(980, 1190));
        expect(find.byType(HangoutChat), findsOneWidget);
        expect(find.byType(CallVideos), findsOneWidget);
        expect(find.byType(CallDock), open ? findsOneWidget : findsNothing);
        expect(tester.getBottomLeft(find.byType(CallVideos)).dy, lessThan(tester.getTopLeft(find.byType(HangoutChat)).dy));
        _gone('a');
        await _settle(tester);
        expect(find.byType(CallVideos), findsNothing);
        expect(find.byType(HangoutChat), findsOneWidget);
        expect(v.session, session);
        await _press(tester, 'Space settings');
        expect(find.byType(RolesScreen), findsOneWidget);
      });
    }

    testWidgets('a live call in a shared space labels callers with their home circles', (tester) async {
      final h = await SpaceHarness.load(tester);
      final cs = Circles.instance;
      cs.signerOverride = KeysSigner(NetKeys.generate());
      addTearDown(() async {
        cs.signerOverride = null;
        await cs.clear();
        BlendKeys.app.clear();
      });
      late Circle host, guest;
      final space = CircleSpace.make('Movie night');
      await tester.runAsync(() async {
        // Start with an empty queue so signing and blend synchronization run in the same zone.
        await cs.clear();
        host = (await cs.make(name: 'Owls', spaces: [space]))!;
        guest = (await cs.make(name: 'Comets'))!;
        expect(await cs.blends.enable(host, space.seed), isTrue);
        expect(await cs.blends.bringIn(cs.bySeed(host.seed)!, space.seed, guest), isTrue);
      });
      host = cs.bySeed(host.seed)!;
      guest = cs.bySeed(guest.seed)!;
      final c = host.channelOf(host.space(space.seed)!);
      cs.blends.speakFrom(host, space.seed);
      final room = h.room()
        ..channel = c
        ..blendTag = () => cs.blends.tagFor(c);
      addTearDown(room.close);
      v.putHangout(room);
      addTearDown(v.clearHangouts);
      final guestTag = cs.blends.tagFor(guest.channelOf(guest.space(space.seed)!))!;
      room.blendTags['a'] = guestTag;
      room.present['a'] = const HangoutPerson('a', name: 'Maya', inVoice: true);
      final s = _call(c, video: const {});
      addTearDown(() => v.putLook(c.room, const []));
      await pumpScreen(tester, h.sheet, CallPanel(session: s), AppState(), size: const Size(810, 1010));
      expect(find.text('Owls'), findsOneWidget);
      expect(find.text('Comets'), findsOneWidget);
      expect(blendHereByCircle(room), {blendHostId: 1, guestTag.id: 1});
      await pumpScreen(tester, h.sheet, HangoutStage(channel: c), AppState(), size: const Size(810, 1010));
      expect(find.bySemanticsLabel('Space settings'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('space-members')));
      await _settle(tester);
      expect(find.byType(BlendCircleHeading), findsWidgets);
      expect(find.text('Comets'), findsWidgets);
    });
  });

  testWidgets('call plugins get the active space and people without access to chat actions', (tester) async {
    final h = await SpaceHarness.load(tester);
    final phone = ListPhone(const [])..install();
    final oldRegistry = PluginRegistry.instance;
    final app = AppState();
    final voice = Voice.instance;
    final previous = voice.app;
    PluginRegistry.instance = PluginRegistry([_CallTools()]);
    voice.testApp = app;
    addTearDown(() {
      PluginRegistry.instance = oldRegistry;
      voice.testApp = previous;
    });
    final key = GlobalKey();
    await pumpScreen(tester, h.sheet, Center(key: key, child: const Text('In a call')), app);
    expect(CallPlugins.header(film), isEmpty);
    expect(CallPlugins.extras(), isEmpty);
    _call(film, video: const {});
    expect(CallPlugins.recordingEnabled(film), const RecordCallPlugin().onByDefault);
    expect(CallPlugins.header(VoiceChannel.make('Elsewhere')), isEmpty);
    final copy = CallPlugins.header(film).single;
    expect(copy.label, 'Copy name');
    copy.run(key.currentContext!);
    await _settle(tester);
    expect(phone.copied, ['Film night']);
    expect(find.text('Name copied'), findsOneWidget);
    final attendance = CallPlugins.extras().single;
    expect(attendance.label, 'Attendance');
    attendance.run(key.currentContext!);
    await _settle(tester);
    expect(find.text('Film night: 2 people'), findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('the waiting room drops its invitation and then its subtitle in a shallow pane', (tester) async {
    final h = await SpaceHarness.load(tester);
    final call = h.call(people: 0, withChat: false);
    for (final height in [80.0, 36.0, 12.0]) {
      await pumpScreen(
        tester,
        h.sheet,
        Center(
          child: SizedBox(
            width: 550,
            height: height,
            child: CallPeople(call: call, layout: CallLayout.grid, padding: EdgeInsets.zero),
          ),
        ),
        AppState(),
      );
      expect(find.byKey(const ValueKey('call-alone')), findsOneWidget);
      expect(find.textContaining('Invite people, and'), height >= 80 ? findsOneWidget : findsNothing);
      expect(find.byKey(const ValueKey('call-waiting')), height >= 36 ? findsOneWidget : findsNothing);
      expect(tester.takeException(), isNull);
    }
  });
}
