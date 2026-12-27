import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show RoomEvent;
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart' show RolesScreen;
import 'package:ghost_messaging/ui/calls/recording_ui.dart' show RecordingStudio;
import 'package:ghost_messaging/ui/look/ripple_avatar.dart';
import 'package:ghost_messaging/ui/calls/screen_share.dart';
import 'package:ghost_messaging/ui/settings/settings.dart' show SettingsSectionScreen;
import 'package:ghost_messaging/ui/space_designs/space_design.dart';
import 'package:ghost_messaging/ui/space_designs/telegram.dart';
import 'package:ghost_messaging/ui/calls/voice_screen.dart' show showPerson;
import 'package:ghost_messaging/ui/shell/window_chrome.dart' show MacChrome;
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../../support/list_harness.dart' show pumpScreen, settle;
import '../../support/open_space_fakes.dart' show FakeHub, FakeMedia, FakeRoute;
import '../../support/settings_actions.dart' show keyed, popPage, press, selectText;
import '../../support/space_call_harness.dart';

/// What is shown large in a call (GMFB-27, "Viewers see the share as its own large tile, can pin it, and full-screen
/// it"): full screen for a shared screen, over the whole window on a computer, and Esc out of it; Pin, which keeps
/// one person's picture large on this device until Unpin; and the same stage in a friend's or a group's call, where a
/// shared screen was only a tile. And a stage's listener count, said to everyone in it (GMFB-29).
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

/// A call with Maya sharing her screen, Sam's camera on and Riley with neither.
VoiceSession _call() {
  final s = VoiceSession(channel: VoiceChannel.make('Friday hang'), route: _NoRoute(), media: _NoMedia(), name: 'Me')
    ..members['a'] = const VoiceMember('a', name: 'Maya Chen', video: true, screen: true)
    ..members['b'] = const VoiceMember('b', name: 'Sam Ortiz', video: true)
    ..members['c'] = const VoiceMember('c', name: 'Riley');
  Voice.instance.session = s;
  return s;
}

void main() {
  final native = <String>[];
  setUp(() {
    native.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('com.alexmercerind/media_kit_video'), (call) async {
      native.add(call.method);
      return null;
    });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('com.alexmercerind/media_kit_video'), null);
    Voice.instance.session = null;
    CallPin.clear();
    MacChrome.covered.value = false;
  });

  testWidgets('the active speaker ignores music and muted people while the music face tracks its own levels', (tester) async {
    final h = await SpaceHarness.load(tester);
    final music = ValueNotifier<Map<String, double>>(const {'music': 1});
    addTearDown(music.dispose);
    final levels = MergedLevels(h.levels, music);
    expect({levels, MergedLevels(h.levels, music)}, hasLength(1));
    const song = SpacePerson(id: 'music', name: 'Music', doing: 'Playing');
    final start = DateTime(2026, 5, 6, 22, 45);
    final call = SpaceCall(
      channel: VoiceChannel.make('Listening together'),
      people: [...h.call(withChat: false).people, song],
      levels: levels,
      changes: levels,
      since: start,
    );
    expect(call.clock(start.add(const Duration(minutes: 4, seconds: 5))), '4:05');
    expect(call.clock(start.add(const Duration(hours: 1, minutes: 2, seconds: 9))), '1:02:09');
    expect(call.loudest(levels.value)?.id, 'a');
    await pumpScreen(tester, h.sheet, Center(child: SpaceFace(call: call, person: song)), AppState());
    expect(tester.widget<RippleAvatar>(find.byType(RippleAvatar)).level, 1);
    h.levels.value = {'b': .98, 'a': SpaceCall.talking};
    music.value = {'music': .85};
    await tester.pump();
    expect(call.loudest(levels.value), isNull);
    expect(tester.widget<RippleAvatar>(find.byType(RippleAvatar)).level, .85);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('space call pin, back and View keep the same session and restore the shared screen', (tester) async {
    final h = await SpaceHarness.load(tester);
    final session = _call();
    const page = SpaceCallPage(inline: true, chatBelow: true);
    expect(page.usagePage, 'call');
    await pumpScreen(tester, h.sheet, page, AppState(), size: SpaceHarness.computer);
    expect(find.text("Maya Chen's screen"), findsOneWidget);
    await press(tester, keyed('stage-pin'));
    expect(CallPin.inCall(session), 'a');
    await selectText(tester, 'Back to call');
    expect(CallPin.inCall(session), isNull);
    expect(find.byType(ScreenStage), findsNothing);
    expect(find.byType(CallBanners), findsOneWidget);
    await selectText(tester, 'View');
    expect(find.byType(ScreenStage), findsOneWidget);
    await selectText(tester, 'Back to call');
    await press(tester, keyed('tg-slot-mic'));
    expect(session.muted, isTrue);
    await press(tester, keyed('tg-slot-deafen'));
    expect(session.deafened, isTrue);
    await press(tester, keyed('tg-slot-video'));
    expect(session.video, isTrue);
    expect(Voice.instance.session, same(session));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a recording request stays visible above the call and the local studio keeps its own chat', (tester) async {
    final h = await SpaceHarness.load(tester);
    // The core tracks unanswered recording requests for the joined call.
    final hub = FakeHub(), channel = VoiceChannel.make('Friday hang');
    VoiceSession participant(String id, String name) => VoiceSession(channel: channel, route: FakeRoute(hub, id), media: FakeMedia(), name: name);
    final session = Voice.instance.session = participant('me-id', 'Me');
    final maya = participant('a', 'Maya Chen'), sam = participant('b', 'Sam Ortiz'), riley = participant('c', 'Riley');
    await session.join();
    await maya.join();
    await sam.join(withVideo: true);
    await riley.join();
    await session.setRecording('mine');
    await session.answerRecording('mine', true);
    await maya.setRecording('ask', video: true);
    await tester.pump();
    expect(session.recording, 'mine');
    expect(session.members['a']?.recording, 'ask');
    await pumpScreen(tester, h.sheet, const SpaceCallPage(inline: true), AppState(), size: SpaceHarness.computer);
    expect(find.byType(RecordingStudio), findsOneWidget);
    expect(keyed('recording-ask-ask'), findsOneWidget);
    expect(find.textContaining('Include your voice and video?'), findsOneWidget);
    expect(session.unanswered, ['ask']);
    expect(tester.getBottomLeft(keyed('recording-ask-ask')).dy, lessThanOrEqualTo(tester.getTopLeft(keyed('space-call')).dy));
    await tester.pumpWidget(const SizedBox());
    await riley.leave();
    await sam.leave();
    await maya.leave();
    await session.leave();
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('the stage menu changes who can speak, counts hands and offers the room settings', (tester) async {
    final h = await SpaceHarness.load(tester);
    final room = h.room();
    Voice.instance.putHangout(room);
    addTearDown(Voice.instance.clearHangouts);
    final session = VoiceSession(channel: room.channel, route: _NoRoute(), media: _NoMedia(), name: 'Me')
      ..members['c'] = const VoiceMember('c', name: 'Riley', hand: true);
    Voice.instance.session = session;
    await pumpScreen(tester, h.sheet, const Text('Call'), AppState(), size: SpaceHarness.computer);
    final context = tester.element(find.text('Call'));
    void choose(String label) => SpaceCall.stageExtras(session, room).singleWhere((e) => e.label.startsWith(label)).run(context);
    choose('Make it a stage');
    await settle(tester);
    expect(room.stage, isTrue);
    expect(SpaceCall.live()?.hands, 1);
    session.locked = true;
    choose('Raise your hand');
    expect(session.hand, isTrue);
    choose('Lower your hand');
    expect(session.hand, isFalse);
    choose('End the stage');
    await settle(tester);
    expect(room.stage, isFalse);
    SpaceCall.live()!.onSettings!(context);
    await settle(tester);
    expect(tester.widget<RolesScreen>(find.byType(RolesScreen)).room, same(room));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('browser call help and the device action both open voice settings', (tester) async {
    final h = await SpaceHarness.load(tester);
    final prior = Sms.browser;
    Sms.browser = true;
    addTearDown(() => Sms.browser = prior);
    _call();
    await pumpScreen(tester, h.sheet, const Text('Call'), AppState(), size: SpaceHarness.computer);
    final context = tester.element(find.text('Call'));
    final call = SpaceCall.live()!;
    call.extras.singleWhere((e) => e.label == 'In a browser').run(context);
    await settle(tester);
    await selectText(tester, 'Voice and video settings');
    expect(find.byType(SettingsSectionScreen), findsOneWidget);
    await popPage(tester);
    call.onDevices!(context);
    await settle(tester);
    expect(find.byType(SettingsSectionScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a shared screen goes full screen over the whole window on a computer, and Esc or the button leaves it', (tester) async {
    final h = await SpaceHarness.load(tester);
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    const picture = ColoredBox(key: ValueKey('picture'), color: Color(0xFF224466), child: SizedBox.expand());
    await h.shoot(
      tester,
      Row(children: [
        const SizedBox(width: 320, child: ColoredBox(color: Color(0xFFEEEEEE), child: Center(child: Text('The list')))),
        Expanded(child: ScreenStage(name: 'Maya Chen', stream: null, picture: picture, desk: true, onBack: () {})),
      ]),
      'call-stage-full',
      size: SpaceHarness.computer,
    );
    Rect at() => tester.getRect(find.byKey(const ValueKey('picture')));
    expect(at().left, 320);
    await tester.tap(find.bySemanticsLabel('Full screen'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(native, ['Utils.EnterNativeFullscreen']);
    expect(MacChrome.covered.value, isTrue, reason: 'the Mac\'s title strip goes, as for a played video');
    expect(at(), Offset.zero & SpaceHarness.computer, reason: 'alone over the whole window, the list under it');
    expect(find.text('The list').hitTestable(), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(native, ['Utils.EnterNativeFullscreen', 'Utils.ExitNativeFullscreen']);
    expect(MacChrome.covered.value, isFalse);
    expect(at().left, 320);
    expect(find.text('The list').hitTestable(), findsOneWidget);
    // The button both ways.
    await tester.tap(find.bySemanticsLabel('Full screen'));
    await tester.pump();
    expect(at().left, 0);
    await tester.tap(find.bySemanticsLabel('Leave full screen'));
    await tester.pump();
    expect(at().left, 320);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    semantics.dispose();
  });

  // GMFB-104 (tintin, Windows): the bar over a large screen had no background.
  testWidgets('the bar over a large screen is on a dark wash, gone once the mouse is still on a computer, back as it moves', (tester) async {
    final h = await SpaceHarness.load(tester);
    addTearDown(tester.view.reset);
    await h.shoot(tester, ScreenStage(name: 'Sam Ortiz', stream: null, desk: true, onBack: () {}), 'call-stage-bar', size: SpaceHarness.computer, dir: '../build/call-stage');
    double opacity(String key) => tester.widget<AnimatedOpacity>(find.byKey(ValueKey(key))).opacity;
    // h.shoot pumps about 1.5 s: still up.
    expect(opacity('stage-bar'), 1);
    expect(opacity('stage-bar-wash'), 1);
    await tester.pump(ScreenStage.barStays);
    expect(opacity('stage-bar'), 0, reason: 'the mouse still');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(400, 300));
    await mouse.moveTo(const Offset(420, 320));
    await tester.pump();
    expect(opacity('stage-bar'), 1, reason: 'back as the mouse moves');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no full screen until the picture is here; the pin button pins and says when it is pinned', (tester) async {
    final h = await SpaceHarness.load(tester);
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    var pins = 0;
    await h.shoot(tester, ScreenStage(name: 'Sam Ortiz', stream: null, screen: false, onPin: () => pins++, onBack: () {}), 'call-stage-waiting');
    expect(find.text('Waiting for Sam Ortiz\'s video…'), findsOneWidget);
    expect(find.text('Sam Ortiz'), findsOneWidget, reason: 'a camera is named as the person is');
    expect(find.bySemanticsLabel('Full screen'), findsNothing);
    await tester.tap(find.bySemanticsLabel('Pin'));
    expect(pins, 1);
    await h.shoot(tester, ScreenStage(name: 'Sam Ortiz', stream: null, screen: false, pinned: true, onPin: () => pins++, onBack: () {}), 'call-stage-pinned');
    expect(find.bySemanticsLabel('Unpin'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    semantics.dispose();
  });

  test('what is shown large: the one pinned, else the screen someone shares unless it was put away', () {
    final s = _call();
    expect(stagedIn(s), (id: 'a', name: 'Maya Chen', stream: null, screen: true, pinned: false, mirror: false));
    expect(stagedIn(s, putAway: 'a'), isNull);
    expect(CallPin.canPin(s, 'b'), isTrue);
    expect(CallPin.canPin(s, 'c'), isFalse, reason: 'no camera and no screen: nothing to keep large');
    CallPin.toggle(s, 'b');
    expect(stagedIn(s, putAway: 'a'), (id: 'b', name: 'Sam Ortiz', stream: null, screen: false, pinned: true, mirror: false));
    // Someone pinned whose camera has gone off is not shown large.
    s.members['b'] = const VoiceMember('b', name: 'Sam Ortiz');
    expect(stagedIn(s)?.id, 'a');
    // Another call's pin is not this one's.
    final other = VoiceSession(channel: VoiceChannel.make('Other'), route: _NoRoute(), media: _NoMedia(), name: 'Me')..members['b'] = const VoiceMember('b', name: 'Sam Ortiz', video: true);
    expect(CallPin.inCall(other), isNull);
    CallPin.toggle(s, 'b');
    expect(CallPin.inCall(s), isNull, reason: 'again unpins');
  });

  testWidgets('a friend\'s call: a shared screen covers the call until Back to call, View brings it back, and a pin outlasts it', (tester) async {
    final h = await SpaceHarness.load(tester);
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    final s = _call();
    await h.shoot(tester, StagedCall(session: s, child: const Center(child: Text('The call'))), 'call-stage-friend');
    expect(find.text('Maya Chen\'s screen'), findsOneWidget);
    expect(find.text('The call').hitTestable(), findsNothing);
    await tester.tap(find.text('Back to call'));
    await tester.pump();
    // It is on its way out: the call under it can be used at once.
    expect(find.text('The call').hitTestable(), findsOneWidget);
    expect(find.text('Maya Chen is sharing their screen'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Maya Chen\'s screen'), findsNothing);
    await tester.tap(find.text('View'));
    await tester.pump();
    expect(find.text('Maya Chen\'s screen'), findsOneWidget);
    // Sam pinned: his camera is the one large, over Maya's screen, until unpinned.
    CallPin.toggle(s, 'b');
    await tester.pump();
    expect(find.text('Maya Chen\'s screen'), findsNothing);
    expect(find.text('Sam Ortiz'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Unpin'));
    await tester.pump();
    expect(CallPin.inCall(s), isNull);
    expect(find.text('Maya Chen\'s screen'), findsOneWidget);
    // Pinned from the stage itself, a shared screen stays through Back to call's line.
    await tester.tap(find.bySemanticsLabel('Pin'));
    await tester.pump();
    expect(CallPin.inCall(s), 'a');
    await tester.tap(find.text('Back to call'));
    await tester.pump();
    expect(CallPin.inCall(s), isNull, reason: 'Back to call lets the pin go');
    expect(find.text('The call').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    semantics.dispose();
  });

  testWidgets('desktop participant controls open at the button and close on Pin', (tester) async {
    final h = await SpaceHarness.load(tester);
    final session = _call();
    await pumpScreen(tester, h.sheet, Align(
      alignment: Alignment.topLeft,
      child: Builder(builder: (context) => IconTap(
        icon: Lucide.ellipsis,
        label: 'Participant options',
        onPressed: () => showPerson(context, session, 'b', 'Sam Ortiz'),
      )),
    ), AppState(), platform: 'desktop', size: const Size(960, 680));
    final button = find.byType(IconTap);
    final rect = tester.getRect(button);
    await tester.tap(button, kind: PointerDeviceKind.mouse);
    await settle(tester);
    final popup = find.byKey(const ValueKey('action-popover'));
    expect(tester.getRect(popup).top, closeTo(rect.bottom + 5, 1));
    await tester.tap(find.byKey(const ValueKey('sheet-pin')));
    await settle(tester);
    expect(CallPin.inCall(session), 'b');
    expect(popup, findsNothing);
  });

  testWidgets('what a press on someone opens has Pin while their picture is on, and Unpin once pinned', (tester) async {
    final h = await SpaceHarness.load(tester);
    addTearDown(tester.view.reset);
    final s = _call();
    late BuildContext page;
    await h.shoot(tester, Builder(builder: (context) {
      page = context;
      return const SizedBox.expand();
    }), 'call-stage-sheet');
    showPerson(page, s, 'c', 'Riley');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('sheet-pin')), findsNothing, reason: 'no picture to pin');
    Navigator.of(page, rootNavigator: true).pop();
    await tester.pump(const Duration(milliseconds: 400));
    showPerson(page, s, 'b', 'Sam Ortiz');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Pin'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sheet-pin')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(CallPin.inCall(s), 'b');
    expect(find.byKey(const ValueKey('sheet-pin')), findsNothing, reason: 'the sheet closes on the choice');
    showPerson(page, s, 'b', 'Sam Ortiz');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Unpin'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sheet-pin')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(CallPin.inCall(s), isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  // GMFB-29: "A stage/stream mode: some people speak, many listen, with a listener count". Only whoever managed the
  // space was told the count, in a row of the call's menu.
  testWidgets('a stage says how many are listening under the space\'s name, and hands raised to whoever manages it', (tester) async {
    final h = await SpaceHarness.load(tester);
    addTearDown(tester.view.reset);
    final base = h.call(people: 3, withChat: false);
    SpaceCall stage({int? listening, int hands = 0}) => SpaceCall(channel: base.channel, people: base.people, levels: base.levels, changes: base.changes, listening: listening, hands: hands);
    await h.shoot(tester, TelegramCall(call: stage()), 'space-telegram-not-stage');
    expect(find.text('4 in voice'), findsOneWidget);
    expect(find.byKey(const ValueKey('tg-stage-line')), findsNothing);
    await h.shoot(tester, TelegramCall(call: stage(listening: 2)), 'space-telegram-stage');
    expect(find.text('Stage · 2 listening'), findsOneWidget);
    expect(find.text('4 in voice'), findsNothing);
    await h.shoot(tester, TelegramCall(call: stage(listening: 3, hands: 1)), 'space-telegram-stage-hands');
    expect(find.text('Stage · 3 listening · 1 hand raised'), findsOneWidget);
    expect(SpaceCall.stageLine(12, hands: 2), 'Stage · 12 listening · 2 hands raised');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });
}
