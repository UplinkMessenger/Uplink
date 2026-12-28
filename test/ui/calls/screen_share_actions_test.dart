// Sharing the screen in a call (lib/ui/calls/screen_share.dart), with or without the computer's sound. Capture must not start
// once the person has left, cancelled or lost the right to share.
import 'dart:async';
import 'dart:ui' show SemanticsAction;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaStream;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/calls/screen_share.dart';
import 'package:ghost_messaging/ui/common/slider_track.dart';
import 'package:ghost_messaging/ui/calls/voice_screen.dart' show StreamView;
import 'package:ghost_messaging/voice/channels.dart';
import 'package:uplink_voice/rtc.dart' show RtcMedia;
import 'package:ghost_messaging/voice/screen_sound.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../../support/list_harness.dart';
import '../../support/open_space_fakes.dart';
import '../../support/space_call_harness.dart';

class _Computer implements SmsCalls {
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async => null;
}

class _Screen extends FakeMedia implements ScreenMedia, ScreenSoundMedia {
  final requests = <(bool, String?, bool)>[];
  bool fail = false;
  bool enumerationFailed = false;
  Future<bool> Function() probe = () async => true;

  @override
  bool screenSupported = true;
  @override
  bool screenWithSound = false;
  @override
  ShareSoundSource? screenSound;
  @override
  final localScreen = ValueNotifier<MediaStream?>(null);

  @override
  Future<bool> screenSoundSupported() => probe();
  @override
  Future<List<ScreenSource>> screenSources() async {
    if (enumerationFailed) throw StateError('Enumeration timed out');
    return const [ScreenSource(id: 'window:43', name: 'Offline notebook', window: true)];
  }

  @override
  Future<bool> setScreen(bool on, {String? source, void Function()? onEnded}) async {
    requests.add((on, source, screenWithSound));
    return !fail;
  }
}

class _Preview extends Fake implements RtcMedia {
  @override
  final localScreen = ValueNotifier<MediaStream?>(_Stream());
}

class _Stream extends Fake implements MediaStream {
  @override
  String get id => 'local-screen';
  @override
  String get ownerTag => 'test';
}

Finder _key(String id) => find.byKey(ValueKey(id));

void main() {
  late _Screen media;
  late VoiceSession session;
  late AppState app;
  late SmsCalls old;
  setUp(() {
    app = AppState();
    media = _Screen();
    session = VoiceSession(channel: VoiceChannel.make('Notebook'), route: FakeRoute(FakeHub(), 'me'), media: media, name: 'Me')..joined = true;
    old = Sms.calls;
    Sms.calls = _Computer();
  });
  tearDown(() {
    Sms.calls = old;
    CallPin.clear();
    ScreenSound.instance.followSession(null);
    ScreenSound.instance.store = null;
  });

  Future<void> show(WidgetTester t, {Widget? stage}) async {
    final h = await SpaceHarness.load(t);
    final button = Builder(
      builder: (context) => GestureDetector(
        onTap: () => toggleScreenShare(context, session),
        child: ListenableBuilder(listenable: session, builder: (_, _) => Text(screenShareLabel(session))),
      ),
    );
    await pumpScreen(t, h.sheet, stage ?? Center(child: button), app, size: const Size(1050, 910));
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.tap(target);
    await settle(t);
  }

  Future<void> open(WidgetTester t) async {
    await show(t);
    await tap(t, find.text('Share screen'));
    expect(find.text('Offline notebook'), findsOneWidget);
    expect(media.requests, isEmpty);
  }

  for (final locked in [false, true]) {
    testWidgets('a ${locked ? "restricted role" : "device without capture support"} cannot start sharing', (t) async {
      media.screenSupported = locked;
      session.videoLocked = locked;
      await show(t);
      await tap(t, find.text('Share screen'));
      expect(find.textContaining(locked ? 'Your role in this space' : "This device can't share its screen"), findsOneWidget);
      expect(find.byType(ScreenChoices), findsNothing);
      expect(media.requests, isEmpty);
    });
  }

  testWidgets('desktop sharing remembers an explicit audio opt-out and stops without another prompt', (t) async {
    await open(t);
    await tap(t, _key('share-sound'));
    await tap(t, find.text('Offline notebook'));
    expect(app.choice(shareSoundKey, ''), '0');
    expect(media.requests, [(true, 'window:43', false)]);
    expect(session.screen, isTrue);
    CallPin.toggle(session, 'me');
    final preview = _Preview();
    final previous = Voice.instance.media;
    Voice.instance.media = preview;
    addTearDown(() => Voice.instance.media = previous);
    final pin = stagedIn(session)!;
    expect(pin.stream, same(preview.localScreen.value));
    expect((pin.pinned, pin.name, pin.screen, pin.mirror), (true, 'You', true, false));
    await tap(t, find.text('Stop sharing'));
    expect(session.screen, isFalse);
    expect(stagedIn(session), isNull);
    expect(media.requests.last, (false, null, false));
    expect(find.byType(ScreenChoices), findsNothing);
  });

  testWidgets('a refused capture is reported and leaves the button ready to try again', (t) async {
    media.fail = true;
    await open(t);
    await tap(t, find.text('Offline notebook'));
    expect(find.text("Your screen wasn't shared"), findsOneWidget);
    expect(media.requests, [(true, 'window:43', true)]);
    expect(session.screen, isFalse);
    expect(find.text('Share screen'), findsOneWidget);
  });

  testWidgets('video can start without sound and reports why the requested sound is missing', (t) async {
    await open(t);
    await tap(t, find.text('Offline notebook'));
    expect(media.requests, [(true, 'window:43', true)]);
    expect(session.screen, isTrue);
    expect(session.screenSound, isFalse);
    expect(find.textContaining('Your screen is shared without its sound'), findsOneWidget);
    await tap(t, find.text('Stop sharing'));
  });

  testWidgets('a transient source enumeration error retries and cancellation leaves capture off', (t) async {
    media.enumerationFailed = true;
    await show(t);
    await tap(t, find.text('Share screen'));
    expect(find.text('Offline notebook'), findsNothing);
    media.enumerationFailed = false;
    await t.pump(ScreenChoices.soon);
    await settle(t);
    expect(find.text('Offline notebook'), findsOneWidget);
    await tap(t, find.text('Cancel'));
    expect(media.requests, isEmpty);
    expect(session.screen, isFalse);
  });

  for (final stale in ['left the call', 'lost video rights']) {
    testWidgets('a source choice cannot start capture after the user has $stale', (t) async {
      await open(t);
      if (stale == 'left the call') {
        await session.leave();
        expect(session.joined, isFalse);
      } else {
        session.videoLocked = true;
      }
      await tap(t, find.text('Offline notebook'));
      expect(media.requests, isEmpty);
      expect(session.screen, isFalse);
      expect(app.choice(shareSoundKey, ''), isEmpty);
    });
  }

  testWidgets('leaving while sound support is pending cancels the pending share', (t) async {
    final ready = Completer<bool>();
    media.probe = () => ready.future;
    await open(t);
    await tap(t, find.text('Offline notebook'));
    expect(media.requests, isEmpty);
    await session.leave();
    ready.complete(true);
    await settle(t);
    expect(media.requests, isEmpty);
    expect(app.choice(shareSoundKey, ''), isEmpty);
  });

  testWidgets('an unavailable audio API falls back to video-only sharing', (t) async {
    media.probe = () async => throw PlatformException(code: 'unavailable');
    await open(t);
    expect(_key('share-sound'), findsNothing);
    await tap(t, find.text('Offline notebook'));
    expect(t.takeException(), isNull);
    expect(media.requests, [(true, 'window:43', false)]);
    expect(session.screen, isTrue);
    await tap(t, find.text('Stop sharing'));
  });

  testWidgets('a failed sound probe removes the switch but the open picker still discovers a new window', (t) async {
    final canSound = Completer<bool>();
    final wanted = ValueNotifier(true);
    addTearDown(wanted.dispose);
    var window = 'Notes';
    await show(t);
    final picked = pickScreen(
      t.element(find.text('Share screen')),
      () async => [ScreenSource(id: 'window:1', name: window, window: true)],
      sound: wanted,
      canSound: canSound.future,
    );
    await settle(t);
    expect(_key('share-sound'), findsOneWidget);
    expect(find.text('Notes'), findsOneWidget);
    canSound.completeError(PlatformException(code: 'no_sound'));
    await settle(t);
    expect(_key('share-sound'), findsNothing);
    window = 'Calendar';
    await t.pump(ScreenChoices.again);
    await t.pump();
    expect(find.text('Calendar'), findsOneWidget);
    expect(find.text('Notes'), findsNothing);
    await tap(t, find.text('Cancel'));
    expect(await picked, isNull);
    expect(media.requests, isEmpty);
  });

  testWidgets('only Stop in my sharing banner ends capture', (t) async {
    await session.setScreen(true, source: 'window:43');
    await show(t, stage: Center(child: ListenableBuilder(
      listenable: session,
      builder: (_, _) => ScreenShareBanner(session: session),
    )));
    expect(ScreenShareBanner.shows(session), isTrue);
    await tap(t, find.text("You're sharing your screen"));
    expect(session.screen, isTrue);
    await tap(t, find.text('Stop'));
    expect(media.requests, [(true, 'window:43', false), (false, null, false)]);
    expect(ScreenShareBanner.shows(session), isFalse);
    expect(find.text('Stop'), findsNothing);
  });

  testWidgets('stage volume accepts accessibility and keyboard steps without exceeding its bounds', (t) async {
    var volume = 90;
    await show(
      t,
      stage: StatefulBuilder(
        builder: (context, set) => ScreenStage(
          name: 'Kai',
          stream: null,
          onBack: () {},
          desk: true,
          picture: const ColoredBox(color: Color(0xFF202020)),
          sound: (volume: volume, hearing: true, onVolume: (v) => set(() => volume = v)),
        ),
      ),
    );
    await tap(t, _key('stage-sound'));
    final slider = _key('stage-sound-volume');
    Future<void> change(SemanticsAction action) async {
      final node = t.getSemantics(slider);
      node.owner!.performAction(node.id, action);
      await t.pump();
    }

    await change(SemanticsAction.increase);
    expect(volume, 100);
    await change(SemanticsAction.increase);
    expect(volume, 100);
    await change(SemanticsAction.decrease);
    expect(volume, 90);
    final focus = find.descendant(of: find.byType(SliderTrack), matching: find.byType(MouseRegion)).first;
    Focus.of(t.element(focus)).requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.pump();
    expect(volume, 80);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pump();
    expect(volume, 90);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('an incoming share uses the sound state of the participant currently on stage', (t) async {
    final sound = ScreenSound.instance..store = app;
    app.set(ScreenSound.volumeKey, '0');
    session.members['kai'] = const VoiceMember('kai', screen: true, video: true);
    session.sharingSound.add('kai');
    sound.followSession(session);
    await show(
      t,
      stage: ScreenStage(name: 'Kai', stream: null, who: 'kai', picture: const SizedBox.expand(), desk: true, onBack: () {}),
    );
    await tap(t, _key('stage-sound'));
    expect(find.text('0%'), findsOneWidget);
    sound.followSession(null);
    await t.pump();
    expect(_key('stage-sound'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('system back exits a full stage without closing the call or its active renderer', (t) async {
    final m = t.binding.defaultBinaryMessenger;
    final sources = <String>[];
    m.setMockMethodCallHandler(const MethodChannel('FlutterWebRTC.Method'), (call) async {
      if (call.method == 'createVideoRenderer') return {'textureId': 7};
      if (call.method == 'videoRendererSetSrcObject') sources.add((call.arguments as Map)['streamId'] as String);
      return null;
    });
    m.setMockStreamHandler(const EventChannel('FlutterWebRTC/Texture7'), MockStreamHandler.inline(onListen: (_, _) {}));
    m.setMockStreamHandler(const EventChannel('FlutterWebRTC.Event'), MockStreamHandler.inline(onListen: (_, _) {}));
    var backs = 0;
    final stream = _Stream();
    await show(
      t,
      stage: ScreenStage(name: 'Kai', stream: stream, onBack: () => backs++, desk: false),
    );
    await settle(t);
    expect(t.widget<StreamView>(find.byType(StreamView)).stream, stream);
    await tap(t, _key('stage-full'));
    expect(find.bySemanticsLabel('Leave full screen'), findsOneWidget);
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.bySemanticsLabel('Full screen'), findsOneWidget);
    expect(backs, 0);
    expect(find.byType(ScreenStage), findsOneWidget);
    expect(find.byType(StreamView), findsOneWidget);
    expect(sources, contains(stream.id));
    await t.pumpWidget(const SizedBox());
    await t.pump();
  });
}
