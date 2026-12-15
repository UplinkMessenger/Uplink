import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_voice/rtc.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('WebRTC lists and refreshes screens without windows on Wayland', () async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const methods = MethodChannel('FlutterWebRTC.Method');
    const events = MethodChannel('FlutterWebRTC.Event');
    final requests = <String>[];
    final types = <Object?>[];
    messenger.setMockMethodCallHandler(events, (_) async => null);
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (call.method != 'getDesktopSources' && call.method != 'updateDesktopSources') return null;
      requests.add(call.method);
      types.add(call.arguments['types']);
      return {'sources': [], 'result': true};
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(methods, null);
      messenger.setMockMethodCallHandler(events, null);
      RtcMedia.platformForTest = null;
      RtcMedia.environmentForTest = null;
    });

    final media = RtcMedia();
    RtcMedia.platformForTest = 'linux';
    RtcMedia.environmentForTest = {'XDG_SESSION_TYPE': 'wayland', 'WAYLAND_DISPLAY': 'wayland-1', 'DISPLAY': ':0'};
    await media.screenSources();
    await media.screenSources();
    RtcMedia.environmentForTest = {'WAYLAND_DISPLAY': 'wayland-1'};
    await media.screenSources();
    expect(requests, ['getDesktopSources', 'updateDesktopSources', 'updateDesktopSources']);
    expect(types, everyElement(['screen']));

    types.clear();
    RtcMedia.environmentForTest = {'XDG_SESSION_TYPE': 'x11', 'DISPLAY': ':0'};
    await media.screenSources();
    RtcMedia.platformForTest = 'windows';
    RtcMedia.environmentForTest = {'XDG_SESSION_TYPE': 'wayland'};
    await media.screenSources();
    expect(types, [
      ['screen', 'window'],
      ['screen', 'window'],
    ]);
  });
}
