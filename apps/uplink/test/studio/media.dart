// Desktop controls in Studio always use synthetic devices and samples.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaDeviceInfo;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/voice_pane.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/ducking.dart';
import 'package:ghost_messaging/voice/rtc.dart';
import 'package:ghost_messaging/voice/voice_settings.dart';

void installStudioMedia(AppState app) {
  Voice.instance.testApp = app;
  Ducking.platformForTest = 'macos';
  RtcMedia.platformForTest = 'macos';
  RtcMedia.enumerate = () async => [
    for (final (kind, id, label) in const [
      ('audioinput', 'internal-mic', 'MacBook Pro Microphone'),
      ('audioinput', 'external-mic', 'USB Microphone'),
      ('audiooutput', 'speakers', 'MacBook Pro Speakers'),
      ('audiooutput', 'phones', 'Studio Headphones'),
      ('videoinput', 'camera', 'FaceTime HD Camera'),
      ('videoinput', 'usb-camera', 'USB Camera'),
    ])
      MediaDeviceInfo(kind: kind, deviceId: id, label: label),
  ];
  AudioTest.make = (settings) => _StudioMedia(settings, app);
}

class _StudioMedia extends RtcMedia {
  _StudioMedia(VoiceSettings settings, this.app) : super(settings: settings);
  final AppState app;
  Timer? _meter;

  @override
  Future<void> start() async {
    _meter?.cancel();
    _meter = Timer.periodic(const Duration(milliseconds: 85), (clock) {
      final t = clock.tick;
      final level = .36 + .20 * math.sin(t * .4) + .14 * math.cos(t * .93);
      levels.value = {'me': (level * VoiceSettings.of(app).inputVolume / 100).clamp(0.0, 1.0)};
    });
  }

  @override
  Future<void> stop() async {
    _meter?.cancel();
    _meter = null;
  }

  @override
  Future<void> setInput(String deviceId, {String name = ''}) async {}
  @override
  Future<void> setOutput(String deviceId, {String name = ''}) async {}
}
