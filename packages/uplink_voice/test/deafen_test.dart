import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:uplink_voice/rtc.dart';

/// GMFB-143 (kevin, Windows 0.13.11): "Deafen is currently nonfunctional on windows". Deafening only switched the tracks
/// that arrive off, and set their volume again after; where WebRTC doesn't act on a remote track being switched off, it
/// went on playing, and WebRTC refuses a volume for a track that is off. Now a track is silenced at volume 0 before it
/// is switched off, and switched on before its volume comes back, so it is silent, and heard again, either way.

/// What WebRTC is told about a track, in the order it is told.
class _Track implements MediaStreamTrack {
  _Track(this.told);
  final List<String> told;
  bool _enabled = true;
  @override
  bool get enabled => _enabled;
  @override
  set enabled(bool on) {
    _enabled = on;
    told.add(on ? 'on' : 'off');
  }

  @override
  String get kind => 'audio';
  @override
  String get id => 'their-sound';
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

void main() {
  test('deafened: the volume goes to 0 while the track is still on, then it is switched off', () {
    final told = <String>[];
    final t = _Track(told);
    Future<void> volume(double v, MediaStreamTrack _) async => told.add('volume $v');
    RtcMedia.hearTrack(t, heard: false, volume: 1.0, setVolume: volume);
    expect(told, ['volume 0.0', 'off']);
    expect(t.enabled, isFalse);
  });

  test('undeafened: switched on first, then at its volume', () {
    final told = <String>[];
    final t = _Track(told)..enabled = false;
    told.clear();
    Future<void> volume(double v, MediaStreamTrack _) async => told.add('volume $v');
    RtcMedia.hearTrack(t, heard: true, volume: 0.8, setVolume: volume);
    expect(told, ['on', 'volume 0.8']);
    expect(t.enabled, isTrue);
  });

  test('a volume WebRTC refuses (a track gone) is let go of quietly', () async {
    final t = _Track([]);
    Future<void> volume(double v, MediaStreamTrack _) => Future.error(StateError('Unable to find provided track'));
    RtcMedia.hearTrack(t, heard: false, volume: 1.0, setVolume: volume);
    await Future<void>.delayed(Duration.zero);
    expect(t.enabled, isFalse);
  });
}
