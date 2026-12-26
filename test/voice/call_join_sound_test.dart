import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/voice/voice.dart';

/// Someone coming into the call this device is in is heard (GMFB-168, davidb: "Would be nice to hear a sound when
/// someone else joins a call or VC"), and not where it would be noise: those already there, a connection that dropped
/// for a moment, several at once, a large call, deafened. The relay is stood in for: the test says who came and went.
class _Route implements VoiceRoute {
  _Route(this.there);
  List<String> there;
  final on = StreamController<RoomEvent>.broadcast(sync: true);
  @override
  String get me => 'me';
  @override
  Future<List<String>> join(String room, String token) async => there;
  @override
  void leave(String room) {}
  @override
  void send(String room, Uint8List bytes) {}
  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => on.stream;
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => const Stream.empty();
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
}

class _Media implements VoiceMedia {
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
  VoicePeer peer(String id, {required void Function(Map<String, dynamic> candidate) onCandidate}) => _Peer();
  @override
  void setPeerVolume(String id, double volume) {}
  @override
  void setPeerMuted(String id, bool muted) {}
}

class _Peer implements VoicePeer {
  static const _opus = 'v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=rtpmap:111 opus/48000/2\r\n';
  @override
  Future<String> makeOffer() async => _opus;
  @override
  Future<String> takeOffer(String sdp) async => _opus;
  @override
  Future<void> takeAnswer(String sdp) async {}
  @override
  Future<void> addCandidate(Map<String, dynamic> candidate) async {}
  @override
  Future<void> close() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final played = <String>[];
  late _Route route;
  late VoiceSession call;
  late DateTime now;
  final c = VoiceChannel.make('Lounge');

  setUp(() {
    played.clear();
    now = DateTime(2026, 12, 12);
    final old = AppCore.clock;
    AppCore.clock = () => now;
    addTearDown(() => AppCore.clock = old);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost/sound'), (call) async {
      if (call.method == 'play') played.add('${(call.arguments as Map)['name']}');
      return null;
    });
  });
  tearDown(() => call.leave());

  Future<void> start([List<String> there = const []]) async {
    route = _Route(there);
    call = VoiceSession(channel: c, route: route, media: _Media(), name: 'Me');
    await call.join();
  }

  void came(String id) => route.on.add(RoomEvent(c.room, came: id));
  void went(String id) => route.on.add(RoomEvent(c.room, went: id));
  Future<void> later(int seconds) async {
    // Let the previous room event reach the core before moving its clock.
    await Future<void>.delayed(Duration.zero);
    now = now.add(Duration(seconds: seconds));
  }

  /// How often someone was heard coming in, once every sound asked for has had its file read.
  Future<int> heard() async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    return played.where((n) => n == 'user-joined').length;
  }

  test('someone coming in is heard; those already there, this person\'s own other device and someone going are not', () async {
    await start(['ann']);
    expect(await heard(), 0, reason: 'Ann was here first');
    came('me');
    came('ann');
    expect(await heard(), 0);
    came('bob');
    expect(await heard(), 1);
    await later(60);
    went('bob');
    expect(await heard(), 1);
    expect(played, isNot(contains('disconnected')), reason: 'Ann is still here');
  });

  test('several coming in together are heard once, and the next one after them again', () async {
    await start();
    came('ann');
    came('bob');
    came('cat');
    expect(await heard(), 1);
    await later(3);
    came('dan');
    expect(await heard(), 2);
  });

  test('someone whose connection dropped for a moment is not heard again; back after a while, they are', () async {
    await start(['ann', 'bob']);
    went('bob');
    await later(8);
    came('bob');
    expect(await heard(), 0);
    await later(60);
    went('bob');
    await later(31);
    came('bob');
    expect(await heard(), 1);
  });

  test('the last of the others said to be gone is heard when they come back', () async {
    await start(['ann']);
    went('ann');
    await later(8);
    came('ann');
    expect(await heard(), 1);
    expect(played, contains('disconnected'));
  });

  test('the relay starting again under everyone is not everyone coming in', () async {
    await start(['ann', 'bob']);
    route.on.add(RoomEvent(c.room, closed: true));
    route.on.add(RoomEvent(c.room, members: const []));
    await later(2);
    came('ann');
    await later(3);
    came('bob');
    expect(await heard(), 0);
    await later(3);
    came('cat');
    expect(await heard(), 1, reason: 'someone new');
  });

  test('deafened, or in a large call, nobody is heard coming in', () async {
    await start(['ann']);
    await call.setDeafened(true);
    came('bob');
    expect(await heard(), 0);
    await call.setDeafened(false);
    came('cat');
    expect(await heard(), 1);
    await call.leave();

    played.clear();
    await start([for (var i = 0; i < VoiceSession.cameMost; i++) 'p$i']);
    came('bob');
    expect(await heard(), 0);
  });
}
