import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/spotify_stand_ins.dart';
import 'spotify_music_test.dart' show Device;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a request window, connection choices, output volume and trouble recovery', () async {
    const sms = MethodChannel('ghost_messaging/sms');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(sms, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(sms, null));
    final hub = FakeHub();
    final channel = VoiceChannel(seed: 'e' * 64, name: 'Friday');
    final dj = Device(hub, channel, 'anna')..relay = true;
    final guest = Device(hub, channel, 'sam', computer: false);
    await dj.join();
    await guest.join();
    addTearDown(() async {
      await dj.leave();
      await guest.leave();
    });
    Future<void> heard() async {
      await dj.session.deckHost.core.settled;
      await guest.session.deckHost.core.settled;
      await settle();
    }

    final result = <String, Object?>{};
    final refused = <String?>[];
    for (final flags in [(false, true, true), (true, false, false), (true, true, false)]) {
      dj.spotify
        ..system = flags.$1
        ..installed = flags.$2
        ..running = flags.$3;
      await dj.music.start();
      refused.add(dj.music.startTrouble);
    }
    result['refused'] = refused;
    dj.spotify.running = true;
    expect(await dj.music.start(), isTrue);
    await heard();
    final since = dj.now;
    final asks = <Object>[];
    for (final elapsed in [0, 9999, 10000, 10001]) {
      dj.now = since.add(Duration(milliseconds: elapsed));
      guest.said.clear();
      for (var i = 0; i < 14; i++) {
        dj.session.onMusic!('sam', {'k': 'hi'});
      }
      await heard();
      asks.add([elapsed, guest.said.where((a) => a.m['k'] == 'state').length]);
    }
    result['asks'] = asks;
    final offers = <Object>[];
    for (final request in [(0, 0, null), (1999, 1, null), (2000, 1, null), (4000, 0, 1), (6000, 1, 1), (8000, 0, 0), (10000, 1, 0)]) {
      dj.now = since.add(Duration(milliseconds: 20000 + request.$1));
      dj.source.log.clear();
      dj.session.onMusic!('sam', {'k': 'ask', 'to': 'anna', 'n': request.$2, 'll': ?request.$3});
      await settle();
      offers.add([request.$1, request.$2, request.$3, dj.source.log.where((s) => s.startsWith('offer')).toList()]);
    }
    result['offers'] = offers;
    final volumes = <Object>[];
    for (final n in [-1, 0, 22, 100, 501]) {
      guest.music.setVolume(n);
      volumes.add([n, guest.music.volume]);
    }
    result['volume'] = volumes;
    dj.now = since.add(const Duration(minutes: 2));
    expect(await dj.music.add('spotify:track:${'a' * 22}'), isNull);
    await settle();
    final silence = <String?>[];
    for (var i = 0; i < 12; i++) {
      dj.source.loud = i < 11 ? 0 : 0.0005;
      await dj.look();
      silence.add(dj.music.state?.trouble);
    }
    result['silence'] = silence;
    final fixture = File('native/core/vectors/music_policy_v1.json');
    expect(result, jsonDecode(fixture.readAsStringSync()));
  });
}
