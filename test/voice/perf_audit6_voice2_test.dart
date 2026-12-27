import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:ghost_messaging/circles/blend.dart' show BlendKeys;
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show RoomEvent;
import 'package:uplink_routes/lan/lan_ground_io.dart';
import 'package:uplink_routes/lan/lan_wire.dart';
import 'package:ghost_messaging/voice/leveler.dart';
import 'package:uplink_voice/rtc.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:uplink_voice/voice_fx.dart';

/// The sixth performance audit, batch "voice2": what a call costs while nobody in it speaks, and a timer with nothing
/// to do.
///
/// - voice21: how loud each voice is was read seven times a second from up to four connections' whole statistics,
///   whoever was muted (packages/uplink_voice/lib/rtc.dart, and what the call knows: lib/voice/voice.dart).
/// - voice22: the local network route woke ten times a second to start a count again that nothing had added to
///   (packages/uplink_routes/lib/lan/lan_ground_io.dart).
///
/// Each measurement prints `PERF|<finding>|<what>|<number>|<unit>`. Every one is a count: time is the test's own.
void _perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

// --- a call -----------------------------------------------------------------------------------------------------------

class _Track implements MediaStreamTrack {
  @override
  bool enabled = true;
  @override
  String get id => 'mic-track';
  @override
  String get kind => 'audio';
  @override
  Future<void> stop() async {}
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _Mic implements MediaStream {
  final _track = _Track();
  @override
  String get id => 'mic';
  @override
  List<MediaStreamTrack> getAudioTracks() => [_track];
  @override
  List<MediaStreamTrack> getTracks() => [_track];
  @override
  Future<void> dispose() async {}
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _Sound implements SoundDevices {
  @override
  Future<void> ready() async {}
  @override
  Future<List<MediaDeviceInfo>> list() async => [MediaDeviceInfo(kind: 'audioinput', deviceId: 'default', label: 'Microphone'), MediaDeviceInfo(kind: 'audiooutput', deviceId: 'default', label: 'Speakers')];
  @override
  Future<MediaStream> open(Map<String, dynamic> constraints) async => _Mic();
  @override
  Future<void> selectInput(String id) async {}
  @override
  Future<void> selectOutput(String id) async {}
  @override
  Future<void> speakerphone(bool on) async {}
  @override
  Future<({String input, String output})> defaults() async => (input: '', output: '');
}

class _Way implements RTCRtpTransceiver {
  @override
  final RTCRtpSender sender = _Sender();
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _Sender implements RTCRtpSender {
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

/// The connection to someone: what WebRTC's statistics say of it, and each time they are asked for written down.
class _Far implements RTCPeerConnection {
  _Far(this.call, this.id);
  final _Call call;
  final String id;

  /// How loud they are as they arrive, 0 to 1: nothing while their microphone is off.
  double level = 0;

  /// How long a word takes there and back, in seconds.
  double trip = 0.05;

  /// It has been through, so it sends the microphone's sound and its report says how loud that is; and whether the
  /// report says so at all.
  bool sending = false, saysMine = true;

  @override
  void Function(RTCPeerConnectionState state)? onConnectionState;
  @override
  void Function(RTCIceCandidate candidate)? onIceCandidate;
  @override
  void Function(RTCTrackEvent event)? onTrack;

  @override
  Future<List<StatsReport>> getStats([MediaStreamTrack? track]) async {
    call.asked.add(id);
    return [
      StatsReport('T', 'transport', 0, {'selectedCandidatePairId': 'P'}),
      StatsReport('P', 'candidate-pair', 0, {'nominated': sending, 'state': sending ? 'succeeded' : 'in-progress', if (sending) 'currentRoundTripTime': trip}),
      StatsReport('I', 'inbound-rtp', 0, {'kind': 'audio', 'audioLevel': level}),
      StatsReport('V', 'inbound-rtp', 0, {'kind': 'video', 'framesDecoded': 0}),
      // One still finding its way is handed none of the microphone's sound: it says nothing is heard.
      StatsReport('S', 'media-source', 0, {'kind': 'audio', if (saysMine) 'audioLevel': sending ? call.mic : 0.0}),
    ];
  }

  static const _sdp = 'v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=rtpmap:111 opus/48000/2\r\n';
  @override
  Future<RTCSessionDescription> createOffer([Map<String, dynamic>? constraints]) async => RTCSessionDescription(_sdp, 'offer');
  @override
  Future<RTCSessionDescription> createAnswer([Map<String, dynamic>? constraints]) async => RTCSessionDescription(_sdp, 'answer');
  @override
  Future<void> setLocalDescription(RTCSessionDescription description) async {}
  @override
  Future<void> setRemoteDescription(RTCSessionDescription description) async {}
  @override
  Future<void> addCandidate(RTCIceCandidate candidate) async {}
  @override
  Future<RTCRtpTransceiver> addTransceiver({MediaStreamTrack? track, RTCRtpMediaType? kind, RTCRtpTransceiverInit? init}) async => _Way();
  @override
  Future<List<RTCRtpTransceiver>> getTransceivers() async => [];
  @override
  Future<List<RTCRtpSender>> getSenders() async => [];
  @override
  Future<void> close() async {}
  @override
  Future<void> dispose() async {}
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

/// The call's room on the relay: who is in it already, and what the others do and say as the test has them.
class _Room implements VoiceRoute {
  _Room(this.there);
  final List<String> there;
  final happened = StreamController<RoomEvent>.broadcast();
  final said = StreamController<({String room, String from, Uint8List bytes})>.broadcast();
  @override
  String get me => 'm-this-device';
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
  Stream<RoomEvent> get events => happened.stream;
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => said.stream;
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
}

/// A Discord voice channel's (lib/inbox/discord_voice.dart), as far as the call can tell one from its own.
class _DiscordRoom extends _Room implements SessionRoute {
  _DiscordRoom(super.there);
  @override
  void attach(VoiceSession session) {}
  @override
  void beginPeer(String id) {}
  @override
  void detach() {}
}

/// A real call, the app's own from the words said in it to the levels its faces ripple with: only the relay's room, the
/// microphone and each connection are stood in for. Everyone is through, and nobody has said they are muted.
class _Call {
  _Call(int others, {bool discord = false, bool blend = false}) {
    ids = [for (var i = 0; i < others; i++) 'p$i'.padRight(4, '-')];
    room = discord ? _DiscordRoom(ids) : _Room(ids);
    if (blend) {
      channel = VoiceChannel(seed: channel.seed, name: channel.name, blend: true);
      [mine, theirs].forEach(newKey);
      _now(() => session.blendKeys = mine);
    }
    // peerWith announces each line before the offers start opening their WebRTC connections.
    // In a batch all the announcements can arrive before the first connection opens.
    var links = media.links.value;
    final making = Queue<String>();
    media.links.addListener(() {
      final now = media.links.value;
      for (final e in now.entries) {
        if (e.value == PeerLink.connecting && links[e.key] != PeerLink.connecting) making.addLast(e.key);
      }
      links = now;
    });
    RtcMedia.connect = (_) async {
      final id = making.removeFirst();
      return far[id] = _Far(this, id);
    };
    media.clock = () => DateTime(2026, 12, 18, 12).add(stopped ?? time.elapsed);
    var joined = false;
    _now(() => unawaited(session.join().then((_) => joined = true)));
    expect([joined, far.keys.toList()], [true, ids]);
    expect(making, isEmpty);
    ids.forEach(through);
    calls.add(this);
  }

  static final calls = <_Call>[];
  final time = FakeAsync();
  var channel = VoiceChannel.make('Lounge');

  /// The keys a blend's call is sealed under (lib/circles/blend.dart): those this device holds, and the others'.
  final mine = BlendKeys(), theirs = BlendKeys();
  final media = RtcMedia();
  late final List<String> ids;
  late final _Room room;
  late final session = VoiceSession(channel: channel, route: room, media: media, name: 'Matt');
  final far = <String, _Far>{};

  /// How loud this device's microphone hears its person.
  double mic = 0;

  /// Whose statistics were asked for, in order.
  final asked = <String>[];

  /// Where the clock the round trips are read by stands still, where it does: only the levels are then asked for.
  Duration? stopped;

  void _now(void Function() what) {
    time.run((_) => what());
    time.flushMicrotasks();
  }

  void state(String id, RTCPeerConnectionState s) => _now(() => far[id]!.onConnectionState!(s));

  /// Their connection is through.
  void through(String id) {
    far[id]!.sending = true;
    state(id, RTCPeerConnectionState.RTCPeerConnectionStateConnected);
    expect(media.links.value[id], PeerLink.connected, reason: 'the connection must report back for $id');
  }

  void say(String id, Map<String, Object?> what) {
    final clear = utf8.encode(jsonEncode(what));
    final bytes = channel.blend ? theirs.seal(channel.seed, channel.key, 'call', clear)! : NetCrypto.seal(channel.key, clear);
    _now(() => room.said.add((room: channel.room, from: id, bytes: bytes)));
  }

  /// The blend's next key comes to whoever holds [keys].
  void newKey(BlendKeys keys) {
    final epoch = keys.newest(channel.seed) + 1;
    _now(() => keys.take(channel.seed, epoch, List.filled(32, epoch)));
  }

  /// [id]'s app says their microphone is off, or on.
  void muted(String id, bool on) => say(id, {'t': 'me', 'n': id, 'm': on, 'v': false});

  void event(RoomEvent Function(String room) e) => _now(() => room.happened.add(e(channel.room)));

  /// [id] comes into the call, and offers their connection as whoever comes in does; not through yet.
  void comes(String id) {
    event((r) => RoomEvent(r, came: id));
    say(id, {'t': 'offer', 'to': room.me, 'sdp': _Far._sdp, 'j': 'join-${asked.length}-$id'});
  }

  /// This device's own microphone.
  void mute(bool on) => _now(() => session.setMuted(on, quiet: true));

  /// Time goes by for [n] readings of the levels.
  void readings(int n) => time.elapse(RtcMedia.levelEvery * n);

  /// Whose statistics are asked for while time goes by for [d].
  List<String> during(Duration d) {
    asked.clear();
    time.elapse(d);
    return [...asked];
  }

  double level(String id) => media.levels.value[id] ?? -1;

  void end() {
    if (calls.remove(this)) _now(() => unawaited(session.leave()));
  }
}

/// What a call told its faces before this batch, worked out apart from it: four people read at a time in turn, everyone
/// where the round trips are read, a level eased up fast and down slowly, and nothing told where no face would move.
class _AsItWas {
  Map<String, double> told = const {};
  int _turn = 0;

  void read(List<String> others, Map<String, double> heard, double mine, {required bool everyone}) {
    final next = {'me': mine};
    final asked = {for (var i = 0; i < math.min(4, others.length); i++) others[(_turn + i) % others.length]};
    if (!everyone) _turn = (_turn + asked.length) % others.length;
    for (final id in others) {
      if (everyone || asked.contains(id)) {
        next[id] = heard[id]!;
      } else if (told.containsKey(id)) {
        next[id] = told[id]!;
      }
    }
    double ease(double from, double to) => to > from ? from + (to - from) * 0.6 : from + (to - from) * 0.25;
    final eased = {for (final k in {...told.keys, ...next.keys}) k: ease(told[k] ?? 0, next[k] ?? 0)};
    if (eased.length != told.length || eased.entries.any((e) => ((told[e.key] ?? -1) - e.value).abs() > 0.01)) told = eased;
  }
}

// --- the local network ------------------------------------------------------------------------------------------------

/// The local network route's ear on a real socket of this machine's loopback, its timers on the test's own clock and
/// each firing counted.
class _Ear {
  _Ear._(this.port);
  final int port;
  final time = FakeAsync();
  late final LanAir air;
  int fired = 0, heard = 0;

  /// The most heard between one firing and the next.
  int most = 0;
  int _since = 0;

  static final _loop = InternetAddress.loopbackIPv4;

  static Future<_Ear> open() async {
    final free = await RawDatagramSocket.bind(_loop, 0, reuseAddress: false);
    final port = free.port;
    final closed = free.drain<void>();
    free.close();
    await closed;
    final ear = _Ear._(port);
    LanAir? open;
    ear.time.run((_) => runZoned(
          () => unawaited(LanSockets(port: port, bind: _loop).air((_, _) => ear._hears()).then((a) => open = a)),
          zoneSpecification: ZoneSpecification(
            createTimer: (_, parent, zone, after, run) => parent.createTimer(zone, after, () {
              ear._fires();
              run();
            }),
            createPeriodicTimer: (_, parent, zone, every, run) => parent.createPeriodicTimer(zone, every, (t) {
              ear._fires();
              run(t);
            }),
          ),
        ));
    await ear.until(() => open != null);
    ear.air = open!;
    addTearDown(ear.air.close);
    return ear;
  }

  void _hears() {
    heard++;
    most = math.max(most, ++_since);
  }

  void _fires() {
    fired++;
    _since = 0;
  }

  /// Lets the machine hand over what has come, for up to [turns] turns of 5 ms, until [ok]. No time goes by for the
  /// route.
  Future<void> until(bool Function() ok, {int turns = 2000}) async {
    for (var i = 0; i < turns && !ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      time.flushMicrotasks();
    }
  }

  /// Says [n] things to it, as a network's devices say their beacons.
  Future<void> say(int n) async {
    final out = await RawDatagramSocket.bind(_loop, 0);
    var sent = 0;
    for (var i = 0; i < n; i++) {
      if (out.send(Uint8List.fromList([1, 2, 3]), _loop, port) > 0) sent++;
    }
    out.close();
    expect(sent, n);
  }

  int firings(Duration d) {
    final before = fired;
    time.elapse(d);
    return fired - before;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  group('voice21: a call at rest', () {
    const window = Duration(seconds: 10);

    /// What the phone's own half answers, where a test has one (android VoiceFx.kt).
    Object? Function(MethodCall call)? phone;

    setUp(() {
      phone = null;
      RtcMedia.sound = _Sound();
      RtcMedia.platformForTest = 'macos';
      messenger.setMockMethodCallHandler(const MethodChannel('ghost/voicefx'), (call) async => phone?.call(call));
      for (final name in ['ghost/ducking', 'ghost/sound']) {
        messenger.setMockMethodCallHandler(MethodChannel(name), (call) async => null);
      }
      // No WebRTC underneath: the meter for this device's own voice, alone, is never made.
      messenger.setMockMethodCallHandler(const MethodChannel('FlutterWebRTC.Method'), (call) async => throw PlatformException(code: 'none'));
    });
    tearDown(() {
      for (final c in [..._Call.calls]) {
        c.end();
      }
      VoiceFx.reset();
      RtcMedia.connect = null;
      RtcMedia.sound = const SoundDevices();
      RtcMedia.platformForTest = null;
      for (final name in ['ghost/voicefx', 'ghost/ducking', 'ghost/sound', 'FlutterWebRTC.Method']) {
        messenger.setMockMethodCallHandler(MethodChannel(name), null);
      }
    });

    /// A call with [others] others, all of them muted but the first [open], and this device muted or not; every face
    /// at rest and the next reading a millisecond away.
    _Call atRest(int others, {int open = 0, required bool muted}) {
      final c = _Call(others);
      for (final id in c.ids.skip(open)) {
        c.muted(id, true);
      }
      c.mute(muted);
      c.time.elapse(RtcMedia.levelEvery * 3 - const Duration(milliseconds: 1));
      return c;
    }

    test('how often WebRTC is asked for a connection\'s whole statistics', () {
      final counted = <String, int>{};
      for (final (others, open, muted) in const [(1, 0, true), (4, 0, true), (4, 0, false), (4, 2, true), (4, 2, false), (11, 0, true), (11, 0, false), (11, 2, true), (11, 2, false)]) {
        final c = atRest(others, open: open, muted: muted)..stopped = Duration.zero;
        var told = 0;
        c.media.levels.addListener(() => told++);
        final n = counted['$others/$open/${muted ? 'muted' : 'open'}'] = c.during(window).length;
        final who = open == 0 ? (muted ? 'everyone muted' : 'only this device unmuted') : '$open of them unmuted, this device ${muted ? 'muted' : 'unmuted'}';
        _perf('voice21', 'whole connection statistics asked of WebRTC in 10 s of a call with $others other${others == 1 ? '' : 's'}, $who (the 3 s round trips apart)', n, 'times');
        expect(told, 0, reason: 'nobody speaks: no face is told anything');
        c.end();
      }
      // It was 67 with one other, and 268 whoever was muted with four or more. Now each who is not muted is asked at
      // their turn, and where this device is not, one at every reading at least: it has this device's own level too.
      expect(counted, {
        '1/0/muted': 0,
        '4/0/muted': 0,
        '4/0/open': 67,
        '4/2/muted': 134,
        '4/2/open': 134,
        '11/0/muted': 0,
        '11/0/open': 67,
        '11/2/muted': 48,
        '11/2/open': 85,
      });
    });

    test('the round trips, read every 3 s, are read of everyone, muted or not', () {
      for (final others in [4, 11]) {
        final c = atRest(others, muted: true);
        // The first reading of all read them, at 150 ms; then each 3 s after.
        final each = <Set<String>>[], all = <String>[];
        for (var n = 3; n < 70; n++) {
          c.asked.clear();
          c.readings(1);
          all.addAll(c.asked);
          if (n % 20 == 1) each.add({...c.asked});
        }
        _perf('voice21', 'whole connection statistics asked of WebRTC in 10 s of a call with $others others, everyone muted, the 3 s round trips with them', all.length, 'times');
        _perf('voice21', 'connections asked at each 3 s reading of the round trips, $others others, everyone muted', each.first.length, 'connections');
        expect(each, List.filled(3, c.ids.toSet()));
        expect(all.length, 3 * others, reason: 'and nothing between them: it was 268 and 289');
        // And what comes of them: a slow way through is marked, on someone muted as on anyone.
        expect(c.media.links.value.values.toSet(), {PeerLink.connected});
        c.far[c.ids.last]!.trip = 0.9;
        c.readings(20);
        expect(c.media.links.value[c.ids.last], PeerLink.poor);
        c.end();
      }
    });

    test('five minutes of people talking, muting and unmuting: every face is told what it was told before', () {
      for (final others in [1, 3, 4, 7, 11]) {
        final c = _Call(others), was = _AsItWas(), random = math.Random(others);
        final off = <String>{};
        var mine = true, last = -20, talked = 0;
        for (var n = 0; n < 2000; n++) {
          for (final id in c.ids) {
            // Now and then someone's microphone goes off or on, mid-word as often as not; what it sends off is silence.
            if (random.nextInt(60) == 0) c.muted(id, off.add(id) || !off.remove(id));
            if (random.nextInt(8) == 0) c.far[id]!.level = random.nextBool() ? random.nextDouble() : 0;
            if (off.contains(id)) c.far[id]!.level = 0;
          }
          if (random.nextInt(60) == 0) c.mute(!(mine = !mine));
          if (random.nextInt(8) == 0) c.mic = random.nextBool() ? random.nextDouble() : 0;
          c.readings(1);
          final everyone = n - last >= 20;
          if (everyone) last = n;
          was.read(c.ids, {for (final id in c.ids) id: c.far[id]!.level}, mine ? c.mic : 0, everyone: everyone);
          expect(c.media.levels.value, was.told, reason: '$others others, reading $n');
          if (was.told.values.any((l) => l > 0.045)) talked++;
        }
        expect(talked, greaterThan(1000), reason: 'somebody was talking most of the time');
        c.end();
      }
    });

    test('someone muted stays in the levels at 0, and is heard at the next reading once unmuted', () {
      final c = _Call(4), core = LevelerCore(), ann = c.ids[1];
      c.media.levels.addListener(() => core.feed(c.media.levels.value));
      c.far[ann]!.level = 0.2;
      c.readings(20);
      expect(c.level(ann), closeTo(0.2, 0.02));

      c.far[ann]!.level = 0;
      c.muted(ann, true);
      c.readings(20);
      final learned = core.heardDb(ann);
      expect(learned, isNotNull);
      c.readings(200);
      expect(c.media.levels.value.keys.toSet(), {'me', ...c.ids});
      expect(c.level(ann), closeTo(0, 0.05));
      expect(core.heardDb(ann), learned, reason: 'the auto leveler forgets whoever is not among the levels');

      c.muted(ann, false);
      c.far[ann]!.level = 0.5;
      c.readings(1);
      expect(c.level(ann), greaterThan(0.29), reason: 'read at once: over half the way there');
    });

    test('this device\'s own face follows its voice, whoever else is muted', () {
      final c = atRest(4, muted: false);
      c.mic = 0.5;
      final followed = <double>[];
      for (var i = 0; i < 3; i++) {
        c.readings(1);
        followed.add(c.level('me'));
      }
      expect(followed, [closeTo(0.3, 1e-9), closeTo(0.42, 1e-9), closeTo(0.468, 1e-9)]);

      // Someone new, still finding their way through: their connection has nothing of the microphone yet.
      c.comes('newcomer');
      c.readings(10);
      expect(c.level('me'), closeTo(0.5, 0.02));
      c.through('newcomer');
      c.muted('newcomer', true);
      c.readings(10);
      expect(c.level('me'), closeTo(0.5, 0.02));

      // A connection whose report says nothing of the microphone: another's does.
      c.far[c.ids.first]!.saysMine = false;
      c.readings(10);
      expect(c.level('me'), closeTo(0.5, 0.02));

      // The network drops for a moment, for everyone at once: the microphone is heard all the same.
      for (final id in [...c.ids, 'newcomer']) {
        c.state(id, RTCPeerConnectionState.RTCPeerConnectionStateDisconnected);
      }
      c.mic = 0.9;
      c.readings(10);
      expect(c.level('me'), closeTo(0.9, 0.02));
      c.mute(true);
      c.readings(30);
      expect(c.level('me'), closeTo(0, 0.05));
    });

    test('whoever comes in, goes and comes back is read until they say they are muted again', () {
      final c = _Call(3), ann = c.ids.first;
      c.muted(ann, true);
      c.readings(5);
      expect(c.level(ann), 0);

      // In again from another device, never having said they went (VoiceSession's member is a new one).
      c.comes(ann);
      c.through(ann);
      c.far[ann]!.level = 0.5;
      c.readings(5);
      expect(c.level(ann), closeTo(0.5, 0.02));

      c.muted(ann, true);
      c.far[ann]!.level = 0;
      c.readings(30);
      c.event((r) => RoomEvent(r, went: ann));
      c.readings(5);
      c.comes(ann);
      c.through(ann);
      c.far[ann]!.level = 0.5;
      c.readings(5);
      expect(c.level(ann), closeTo(0.5, 0.02));
    });

    test('while the relay is lost, whoever was muted is still read: they may have unmuted, unheard', () {
      final c = _Call(3), ann = c.ids.first;
      c.muted(ann, true);
      c.event((r) => RoomEvent(r, closed: true));
      expect(c.session.reconnecting, isTrue);
      c.far[ann]!.level = 0.5;
      c.readings(5);
      expect(c.level(ann), closeTo(0.5, 0.02));
      // Back: everyone's connection is made again, and each says how they are.
      c.event((r) => RoomEvent(r, members: [c.room.me, ...c.ids]));
      c.ids.forEach(c.through);
      c.muted(ann, false);
      c.far[ann]!.level = 0.5;
      c.readings(5);
      expect(c.level(ann), closeTo(0.5, 0.02));
    });

    test('while a key of the call\'s is awaited, whoever was muted is still read: they may have unmuted, unread', () {
      final c = _Call(3, blend: true)..stopped = Duration.zero, ann = c.ids.first;
      c.muted(ann, true);
      c.readings(1);
      expect(c.during(RtcMedia.levelEvery * 5), isNot(contains(ann)));
      // The key changes, and the others are handed the new one first: what they say under it can't be opened here.
      c.newKey(c.theirs);
      c.muted(ann, false);
      c.far[ann]!.level = 0.5;
      c.readings(5);
      expect(c.session.members[ann]!.muted, isTrue);
      expect(c.level(ann), closeTo(0.5, 0.02));
      // It comes: everyone's connection is made again, and each says how they are.
      c.newKey(c.mine);
      c.ids.forEach(c.through);
      c.muted(ann, false);
      c.far[ann]!.level = 0.5;
      c.readings(5);
      expect(c.level(ann), closeTo(0.5, 0.02));
      c.muted(ann, true);
      expect(c.during(RtcMedia.levelEvery * 5), isNot(contains(ann)));
    });

    test('in a Discord voice channel everyone is read: a music bot that is only deafened is said to be muted, and plays on', () {
      final c = _Call(4, discord: true), bot = c.ids.first;
      c.muted(bot, true);
      c.far[bot]!.level = 0.5;
      c.readings(5);
      expect(c.level(bot), closeTo(0.5, 0.02));
    });

    test('on the phone, whose own half hears each voice, only one it cannot hear is asked for', () {
      final heard = <String, double>{'me': 0.4};
      phone = (call) => switch (call.method) {
            'modes' => ['levels'],
            'hear' => (call.arguments as Map)['key'] != 'p3--',
            'levels' => heard,
            _ => null,
          };
      final c = _Call(4)..stopped = Duration.zero;
      c._now(() => c.media.sounds.value = {for (final id in c.ids) id: (track: 'track-$id', link: 1)});
      for (final id in c.ids.take(3)) {
        heard[id] = 0.2;
      }
      c.far['p3--']!.level = 0.5;
      c.readings(3);
      expect(c.during(RtcMedia.levelEvery * 10), List.filled(10, 'p3--'));
      expect([for (final id in ['me', ...c.ids]) c.level(id)], [closeTo(0.4, 0.02), closeTo(0.2, 0.02), closeTo(0.2, 0.02), closeTo(0.2, 0.02), closeTo(0.5, 0.02)]);
      // Muted, a voice the phone hears itself is still the phone's to say.
      c.muted('p0--', true);
      c.readings(3);
      expect(c.level('p0--'), closeTo(0.2, 0.02));
    });
  });

  group('voice22: the local network route', () {
    test('how often it wakes', () async {
      final ear = await _Ear.open();
      final quiet = ear.firings(const Duration(seconds: 2));
      _perf('voice22', 'timer firings in 2 s of the local network route with nothing heard', quiet, 'firings');

      await ear.say(1);
      await ear.until(() => ear.heard == 1);
      final one = ear.firings(const Duration(seconds: 2));
      _perf('voice22', 'timer firings in 2 s of the local network route with one beacon heard', one, 'firings');

      await ear.say(1);
      await ear.until(() => ear.heard == 2);
      await ear.air.close();
      final closed = ear.firings(const Duration(milliseconds: 500));
      _perf('voice22', 'timer firings in 0.5 s after the local network route is closed', closed, 'firings');
      expect([ear.heard, closed], [2, 0]);
      expect([quiet, one], [0, 1], reason: 'only once something is heard: it was 20 whatever was');
    });

    test('a flood is heard fifty at a time, and all of it in the end', () async {
      final ear = await _Ear.open();
      const flood = 200;
      await ear.say(flood);
      await ear.until(() => ear.heard >= 50);
      // Time for more, where nothing held it back.
      await ear.until(() => ear.heard > 50, turns: 20);
      expect(ear.heard, 50, reason: 'and no more until a tenth of a second has gone by');
      ear.time.elapse(LanSockets.tick - const Duration(milliseconds: 1));
      await ear.until(() => ear.heard > 50, turns: 20);
      final early = ear.heard;
      for (var i = 0; i < 100 && ear.heard < flood; i++) {
        ear.time.elapse(LanSockets.tick);
        await ear.until(() => ear.heard == flood, turns: 5);
      }
      expect([early, ear.heard, ear.most], [50, flood, 50]);
      _perf('voice22', 'the most heard between two firings in a flood of $flood', ear.most, 'beacons');
      // And it goes on hearing after.
      ear.time.elapse(LanSockets.tick * 3);
      await ear.say(1);
      await ear.until(() => ear.heard > flood);
      expect(ear.heard, flood + 1);
    });
  });
}
