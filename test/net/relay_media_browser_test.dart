// Run with bash tool/net/live_media.sh. Chrome supplies synthetic devices.
// The app negotiates over two real hubs. Only TURN paths are permitted.
@TestOn('browser')
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_routes/carrier.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/net/official_relays.dart';
import 'package:uplink_voice/rtc.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/relay_pairs.dart';

class _BrowserSound extends SoundDevices {
  @override
  Future<List<MediaDeviceInfo>> list() => super.list().timeout(const Duration(seconds: 10), onTimeout: () => fail('Chrome did not list devices'));

  @override
  Future<MediaStream> open(Map<String, dynamic> constraints) async {
    final kind = constraints['audio'] == false ? 'camera' : 'microphone';
    final stream = await super.open(constraints).timeout(const Duration(seconds: 12), onTimeout: () => fail('Chrome did not open the $kind'));
    debugPrint('Opened $kind');
    return stream;
  }
}

Future<void> _wait(String step, FutureOr<bool> Function() ready) async {
  final elapsed = Stopwatch()..start();
  while (!await ready()) {
    if (elapsed.elapsed > const Duration(seconds: 35)) fail('Timed out waiting for $step');
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
}

Future<VoiceSession> _join(OfficialRelay relay, VoiceChannel channel) async {
  final hub = HubCarrier(url: relay.hub, signer: KeysSigner(NetKeys.generate()));
  addTearDown(() => hub.stop().timeout(const Duration(seconds: 10)));
  unawaited(hub.start());
  await _wait('${relay.code} sign-in', () => hub.state.value == CarrierState.up);
  debugPrint('${relay.code}: signed in');
  final session = VoiceSession(
    channel: channel,
    name: relay.code,
    route: HubVoiceRoute(hub),
    media: RtcMedia(relay: () => hub.callRelay),
    directWith: (_) => false,
  );
  addTearDown(() => session.leave().timeout(const Duration(seconds: 10)));
  await session
      .join(withVideo: true)
      .timeout(const Duration(seconds: 30), onTimeout: () => fail('${relay.code}: opening media or joining took over 30 seconds'));
  expect(hub.callRelay, isNotNull, reason: '${relay.code} did not provide TURN');
  debugPrint('${relay.code}: joined with video');
  return session;
}

// Meter connections are created outside RtcMedia.connect. Require two
// distinct active connections, each receiving both sound and moving video.
Future<({num energy, num frames})> _inbound(RTCPeerConnection pc) async {
  num energy = 0, frames = 0;
  for (final report in await pc.getStats().timeout(const Duration(seconds: 5))) {
    if (report.type != 'inbound-rtp') continue;
    final v = report.values;
    if (v['kind'] == 'audio') energy += (v['totalAudioEnergy'] as num?) ?? 0;
    if (v['kind'] == 'video') frames += (v['framesDecoded'] as num?) ?? 0;
  }
  return (energy: energy, frames: frames);
}

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (!const bool.fromEnvironment('UPLINK_LIVE')) {
    test('real calls', () {}, skip: 'Use bash tool/net/live_media.sh');
    return;
  }
  // The official relay list itself now comes from Rust.
  await core.open();
  for (final (left, right) in relayPairs(const String.fromEnvironment('UPLINK_LIVE_RELAYS'))) {
    test('${left.code} ↔ ${right.code} TURN call receives audio and video both ways, mutes and leaves', () async {
      // The Chrome test shell has no native voice effects plugin. Capture,
      // ICE, transport, signalling, encoding and decoding all run for real.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('ghost/voicefx'),
        (_) async => null,
      );
      final sound = RtcMedia.sound;
      RtcMedia.sound = _BrowserSound();
      addTearDown(() => RtcMedia.sound = sound);
      final peers = <RTCPeerConnection>{};
      RtcMedia.connect = (config) async {
        expect(config['iceTransportPolicy'], 'relay');
        final pc = await createPeerConnection(config);
        peers.add(pc);
        return pc;
      };
      addTearDown(() => RtcMedia.connect = null);
      final channel = VoiceChannel.make('A/B');
      final a = await _join(left, channel);
      final b = await _join(right, channel.copyWith(mine: false));
      await _wait('both cameras announced', () => a.members[b.route.me]?.video == true && b.members[a.route.me]?.video == true);
      final previous = <RTCPeerConnection, ({num energy, num frames})>{};
      await _wait('increasing inbound audio energy and decoded video on each peer', () async {
        var moving = 0;
        for (final pc in peers.toList()) {
          if (pc.connectionState != RTCPeerConnectionState.RTCPeerConnectionStateConnected) continue;
          final now = await _inbound(pc), last = previous[pc];
          if (last != null && now.energy > last.energy && now.frames > last.frames) moving++;
          previous[pc] = now;
        }
        return moving == 2;
      });
      debugPrint('${left.code} ↔ ${right.code}: audio and video received on both connections');
      for (final on in [true, false]) {
        await a.setMuted(on, quiet: true);
        await _wait('remote mute = $on', () => b.members[a.route.me]?.muted == on);
      }
      await b.leave().timeout(const Duration(seconds: 10));
      await _wait('remote leave', () => a.members.isEmpty);
    }, timeout: const Timeout(Duration(minutes: 3)));
  }
}
