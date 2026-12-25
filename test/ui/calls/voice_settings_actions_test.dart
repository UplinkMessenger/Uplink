// Voice settings (lib/ui/calls/voice_pane.dart): microphone, speaker, camera, sound quality and the microphone test.
// The devices are made up, and the tests check what is stored and what the native side is told.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaDeviceInfo;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/calls/voice_pane.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:uplink_voice/ducking.dart';
import 'package:uplink_voice/rtc.dart';
import 'package:uplink_voice/voice_settings.dart';
import 'package:glacier/glacier.dart';

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';

class _ActiveTest extends RtcMedia {
  final received = <(String, String)>[];
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> setInput(String deviceId, {String name = ''}) async {
    received.add((deviceId, name));
  }

  @override
  Future<void> setOutput(String deviceId, {String name = ''}) async {
    received.add((deviceId, name));
  }
}

class _Unavailable extends RtcMedia {
  bool stopped = false;
  @override
  Future<void> start() async => throw StateError('Input not available');
  @override
  Future<void> stop() async => stopped = true;
}

void main() {
  late AppState app;
  setUp(() {
    app = AppState();
    Voice.instance.testApp = app;
    RtcMedia.platformForTest = 'macos';
    Ducking.platformForTest = 'macos';
    RtcMedia.enumerate = () async => [
      MediaDeviceInfo(kind: 'audioinput', deviceId: 'mic', label: 'USB microphone'),
      MediaDeviceInfo(kind: 'audiooutput', deviceId: 'speaker', label: 'Studio monitors'),
      MediaDeviceInfo(kind: 'videoinput', deviceId: 'cam', label: 'USB camera'),
    ];
  });
  tearDown(() {
    Voice.instance.testApp = null;
    RtcMedia.platformForTest = null;
    Ducking.platformForTest = null;
    RtcMedia.enumerate = null;
    AudioTest.make = null;
  });

  Future<void> show(WidgetTester tester, {VoidCallback? shortcut}) async {
    final h = await SpaceHarness.load(tester);
    await pumpScreen(
      tester,
      h.sheet,
      SingleChildScrollView(
        child: Column(
          children: [
            VoicePane(shortcuts: shortcut),
            Builder(builder: (context) => Column(children: audioProcessing(context, AppState.of(context)))),
          ],
        ),
      ),
      app,
      size: const Size(960, 2800),
    );
  }

  Future<void> press(WidgetTester tester, Finder item) async {
    await tester.ensureVisible(item);
    await tester.tap(item);
    await settle(tester);
  }

  Finder toggle(String name) => find.byWidgetPredicate((w) => w is GlacierSwitch && w.ariaLabel == name);

  testWidgets('microphone, speaker and camera choices store the selected ID and human readable name', (tester) async {
    final media = _ActiveTest();
    AudioTest.make = (_) => media;
    await show(tester);
    final testButton = find.byKey(const ValueKey('audio-test'));
    await press(tester, testButton);
    expect(AudioTest.running, media);
    for (final (label, name) in [('Input', 'USB microphone'), ('Output', 'Studio monitors'), ('Camera', 'USB camera')]) {
      await press(tester, find.text(label));
      await press(tester, find.text(name).last);
    }
    final settings = VoiceSettings.of(app);
    expect((settings.input, settings.inputName), ('mic', 'USB microphone'));
    expect((settings.output, settings.outputName), ('speaker', 'Studio monitors'));
    expect((settings.camera, settings.cameraName), ('cam', 'USB camera'));
    await press(tester, find.text('Input'));
    await press(tester, find.text('System default').last);
    expect((VoiceSettings.of(app).input, VoiceSettings.of(app).inputName), ('', ''));
    expect(media.received.take(2), [('mic', 'USB microphone'), ('speaker', 'Studio monitors')]);
    expect(media.received.last.$1, isEmpty);
    await press(tester, testButton);
    expect(AudioTest.running, isNull);
  });

  testWidgets('quality choices persist, music mode overrides processing only until it is turned off', (tester) async {
    var shortcuts = 0;
    await show(tester, shortcut: () => shortcuts++);
    await press(tester, find.text('Push to talk'));
    expect(shortcuts, 1);
    await press(tester, find.text('Video quality'));
    await press(tester, find.textContaining('up to 1.5 Mb/s'));
    expect(VoiceSettings.of(app).video, 480);
    await press(tester, find.text('Bit rate'));
    await press(tester, find.text('32 kb/s'));
    expect(VoiceSettings.of(app).audioKbps, 32);
    final stereo = VoiceSettings.of(app).sendStereo;
    await press(tester, toggle('Stereo'));
    expect(VoiceSettings.of(app).sendStereo, !stereo);
    await press(tester, toggle('Music mode'));
    expect(VoiceSettings.of(app).audioKbps, 32);
    expect(VoiceSettings.of(app).sendKbps, 510);
    expect(tester.widget<GlacierSwitch>(toggle('Stereo')).disabled, isTrue);
    await press(tester, toggle('Music mode'));
    expect(VoiceSettings.of(app).audioKbps, 32);
    expect(VoiceSettings.of(app).sendStereo, !stereo);
  });

  testWidgets('the setting for lowering other audio changes the native leaveOthers preference', (tester) async {
    final values = <bool>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost/ducking'), (call) async {
      if (call.method == 'set') values.add(call.arguments['leaveOthers'] as bool);
      return 0;
    });
    await show(tester);
    expect(VoiceSettings.of(app).duckOthers, isFalse);
    final duck = toggle('Lower other sounds in calls');
    await press(tester, duck);
    expect(VoiceSettings.of(app).duckOthers, isTrue);
    await press(tester, duck);
    expect(VoiceSettings.of(app).duckOthers, isFalse);
    expect(values, [false, true]);
  });

  testWidgets('a failed mic test releases its resources, shows the problem and allows another attempt', (tester) async {
    final attempted = <_Unavailable>[];
    AudioTest.make = (_) {
      final media = _Unavailable();
      attempted.add(media);
      return media;
    };
    await show(tester);
    for (var i = 1; i <= 2; i++) {
      await press(tester, find.byKey(const ValueKey('audio-test')));
      expect(find.textContaining('Input not available'), findsOneWidget);
      expect(attempted, hasLength(i));
      expect(attempted.last.stopped, isTrue);
      expect(AudioTest.running, isNull);
    }
  });
}
