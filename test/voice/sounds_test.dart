import 'dart:io';

import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/app/sounds.dart';
import 'package:ghost_messaging/ui/calls/call_sign.dart';

/// An uncompressed mono WAV in the same format as the interface sounds.
Uint8List _wav(List<int> samples) {
  final data = ByteData(44 + samples.length * 2);
  void text(int at, String s) {
    for (var i = 0; i < s.length; i++) {
      data.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  data.setUint32(4, 36 + samples.length * 2, Endian.little);
  text(8, 'WAVE');
  text(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little);
  data.setUint32(24, 44100, Endian.little);
  data.setUint32(28, 88200, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  text(36, 'data');
  data.setUint32(40, samples.length * 2, Endian.little);
  for (var i = 0; i < samples.length; i++) {
    data.setInt16(44 + i * 2, samples[i], Endian.little);
  }
  return data.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final played = <MethodCall>[];
  setUp(() {
    played.clear();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null);
    messenger.setMockMethodCallHandler(const MethodChannel('ghost/sound'), (call) async {
      played.add(call);
      return null;
    });
  });

  test('Orbit uses the studio score and alternates clean stereo attacks', () async {
    final sign = CallSign('Maya Chen');
    expect(sign.notes.map((n) => n.step), [5, 2, 7, 2]);
    expect(sign.notes.map((n) => n.long), [.24, .12, .24, .46]);
    final wav = await sign.render();
    final data = ByteData.sublistView(wav);
    expect(data.getUint16(22, Endian.little), 2);
    expect(data.getUint32(24, Endian.little), 44100);
    expect(data.getUint32(40, Endian.little), wav.length - 44);
    final samples = Int16List.sublistView(wav, 44);
    expect(samples.every((s) => s.abs() < 32767), isTrue);
    for (final (i, note) in sign.notes.indexed) {
      final start = (note.at * 44100).round() * 2;
      final energy = [0, 0];
      for (var j = 0; j < 3500; j++) {
        energy[j % 2] += samples[start + j].abs();
      }
      expect(energy[i % 2], greaterThan(energy[1 - i % 2] * 1.5));
    }
  });

  test('the received callsign is the exact stereo preview at message volume and honors both mutes', () async {
    final original = CallSign('Maya Chen');
    expect(original.score, '15272');
    for (final invalid in [null, {}, 15272, '1234', '40000', '10080', '15272\n', 'orbit-42']) {
      expect(CallSign.fromScore(invalid), isNull);
    }
    final received = CallSign.fromScore(original.score)!;
    expect(received.notes, original.notes);
    final sounds = Sounds.instance..start(AppState())..setQuiet(0);
    await sounds.playMessage(received);
    final call = played.single;
    expect(call.method, 'play');
    expect(call.arguments['preview'], isFalse);
    expect(call.arguments['loop'], isFalse);
    expect(call.arguments['bytes'], await original.render());
    sounds.setEnabled(UiSound.messageIn, false);
    await sounds.playMessage(received);
    sounds.setEnabled(UiSound.messageIn, true);
    sounds.setOn(false);
    await sounds.playMessage(received);
    expect(played, hasLength(1));
  });

  test('callsign keys reuse the exact preloaded strikes, including the landing', () async {
    final sign = CallSign('Maya Chen');
    final first = await sign.prepare(), second = await sign.prepare();
    expect(first.strikes, hasLength(4));
    for (var i = 0; i < 4; i++) {
      expect(identical(first.strikes[i], second.strikes[i]), isTrue);
      expect(first.strikes[i].length, 44 + 14112 * 4);
    }
    // Maya's second and last notes have the same pitch but different voices.
    expect(identical(first.strikes[1], first.strikes[3]), isFalse);
    expect(first.strikes.first.sublist(44, 4044), first.phrase.sublist(44, 4044));
  });

  test('a callsign respects mute, preview volume, and a ringing call', () async {
    final s = Sounds.instance..start(AppState());
    final wav = await CallSign('Zoe Ellis').render();
    s.setOn(false);
    s.playCallsign(wav);
    s.setOn(true);
    s.setQuiet(0);
    s.playCallsign(wav);
    expect(played, isEmpty);
    s.setQuiet(33);
    s.playCallsign(wav);
    expect(played.single.arguments['bytes'], Sounds.scaled(wav, .33));
    s.loop(UiSound.ringIn);
    s.playCallsign(wav);
    s.stopCallsign();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(played.map((c) => c.method), ['play', 'stop', 'play']);
    expect(played.last.arguments['name'], 'incoming-call');
    s.stopLoop();
  });

  test('a sound is scaled to its loudness in its samples, and nothing else in the file changes', () {
    final wav = _wav([10000, -10000, 32767, -32768]);
    final third = Sounds.scaled(wav, 0.33);
    final d = ByteData.sublistView(third);
    expect([for (var i = 0; i < 4; i++) d.getInt16(44 + i * 2, Endian.little)], [3300, -3300, 10813, -10813]);
    expect(third.sublist(0, 44), wav.sublist(0, 44));
    expect(Sounds.scaled(wav, 1), same(wav));
  });

  test('all 17 Orbit events have a bundled Center, Bounce and Orbit recording', () async {
    expect(UiSound.values, hasLength(17));
    final assets = {for (final m in SoundMotion.values) for (final s in UiSound.values) 'assets/sounds/${m.asset(s)}.wav'};
    expect(assets, hasLength(51));
    final files = Directory('assets/sounds').listSync(recursive: true).whereType<File>().map((f) => f.path.replaceAll('\\', '/'));
    expect(files.toSet(), assets);
    for (final path in assets) {
      expect((await rootBundle.load(path)).lengthInBytes, greaterThan(1000), reason: path);
    }
  });

  test('a new message and ringing at full loudness, the rest at a third; off is silent', () async {
    final app = AppState();
    final s = Sounds.instance..start(app);
    expect((s.quiet, s.on), (33, true));
    s.play(UiSound.mute);
    s.play(UiSound.messageIn);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect([for (final c in played) (c.arguments as Map)['name']], ['mute', 'new-message']);
    final mute = await rootBundle.load('assets/sounds/mute.wav');
    expect((played.first.arguments as Map)['bytes'], isNot(mute.buffer.asUint8List()), reason: 'scaled down');
    final message = await rootBundle.load('assets/sounds/new-message.wav');
    expect((played.last.arguments as Map)['bytes'], message.buffer.asUint8List(), reason: 'as it is');

    played.clear();
    s.loop(UiSound.ringIn);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect([for (final c in played) (c.arguments as Map)['name']], ['incoming-call']);
    expect((played.last.arguments as Map)['loop'], isTrue);
    s.stopLoop(UiSound.ringIn);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(played.last.method, 'stop');

    played.clear();
    s.setOn(false);
    s.play(UiSound.notification);
    s.loop(UiSound.ringIn);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(played, isEmpty);
    s.setOn(true);
  });

  test('Orbit uses stereo PCM, preserves loop gaps and previews both channels at the correct duration', () async {
    final s = Sounds.instance..start(AppState());
    for (final motion in SoundMotion.values) {
      s.setMotion(motion);
      for (final sound in UiSound.values) {
        final path = 'assets/sounds/${motion.asset(sound)}.wav';
        final wav = await rootBundle.load(path);
        final bytes = Uint8List.sublistView(wav);
        int word(int offset) => wav.getUint16(offset, Endian.little);
        expect([word(20), word(22), word(34)], [1, 2, 16], reason: path);
        expect(wav.getUint32(24, Endian.little), 44100);
        expect(String.fromCharCodes(bytes.sublist(36, 40)), 'data');
        expect(wav.getUint32(40, Endian.little), bytes.length - 44);
        final silent = Sounds.scaled(bytes, 0);
        expect(silent.sublist(0, 44), bytes.sublist(0, 44));
        expect(silent.skip(44).every((v) => v == 0), isTrue);
        final samples = Int16List.sublistView(bytes, 44);
        final frames = samples.length ~/ 2;
        expect(Sounds.duration(bytes).inMicroseconds, frames * 1000000 ~/ 44100);
        if (sound == UiSound.ringIn || sound == UiSound.ringOut) {
          expect(Sounds.duration(bytes).inMilliseconds, sound == UiSound.ringIn ? 3450 : 3920);
          expect(samples.skip(samples.length - 88200).every((v) => v == 0), isTrue, reason: path);
        }
        final peaks = List.filled(36, 0);
        var stereo = false;
        for (var i = 0; i < samples.length; i += 2) {
          if (samples[i] != samples[i + 1]) stereo = true;
          final bar = i * 36 ~/ samples.length;
          for (var j = i; j <= i + 1; j++) {
            if (samples[j].abs() > peaks[bar]) peaks[bar] = samples[j].abs();
          }
        }
        // A single push-to-talk tap has no second strike to bounce to.
        final singleTap = sound == UiSound.pushToTalkOn || sound == UiSound.pushToTalkOff;
        final centered = motion == SoundMotion.center || (motion == SoundMotion.bounce && singleTap);
        expect(stereo, !centered, reason: path);
        final max = peaks.reduce((a, b) => a > b ? a : b);
        expect(max, inInclusiveRange(1, 32766), reason: path);
        expect(await s.waveform(sound), [for (final peak in peaks) peak / max], reason: path);
      }
    }
  });

  test('changing stereo motion replaces a preview, persists and leaves a real ring alone', () async {
    final app = AppState()..set('sound_motion', 'unknown');
    final s = Sounds.instance..start(app);
    expect(s.motion, SoundMotion.bounce);
    s.setEnabled(UiSound.messageIn, false);
    s.preview(UiSound.messageIn);
    s.setMotion(SoundMotion.orbit);
    await pumpEventQueue();
    final orbit = await rootBundle.load('assets/sounds/orbit/new-message.wav');
    expect(played.where((c) => c.method == 'play').single.arguments['bytes'], Uint8List.sublistView(orbit));
    expect(s.enabled(UiSound.messageIn), isFalse);
    s.start(app);
    expect(s.motion, SoundMotion.orbit);
    played.clear();
    s.loop(UiSound.ringIn);
    await pumpEventQueue();
    s.setMotion(SoundMotion.center);
    expect(played.single.arguments['name'], 'orbit/incoming-call');
    expect(played.single.arguments['loop'], isTrue);
    s.stopLoop();
    s.setEnabled(UiSound.messageIn, true);
    s.play(UiSound.messageIn);
    await pumpEventQueue();
    expect(played.last.arguments['name'], 'center/new-message');
    expect(played.last.arguments['bytes'], Uint8List.sublistView(await rootBundle.load('assets/sounds/center/new-message.wav')));
    s.start(AppState());
  });

  test('an event can be silenced and auditioned without changing its setting or interrupting a call', () async {
    final app = AppState();
    final s = Sounds.instance..start(app);
    s.setEnabled(UiSound.ringIn, false);
    s.loop(UiSound.ringIn);
    s.setEnabled(UiSound.messageIn, false);
    s.play(UiSound.messageIn);
    expect(app.flag('sound_new-message'), isFalse);
    expect(s.enabled(UiSound.notification), isTrue);
    s.preview(UiSound.messageIn);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(played.single.arguments['preview'], isTrue);
    expect(played.single.arguments['loop'], isFalse);
    expect(s.enabled(UiSound.messageIn), isFalse);
    s.loop(UiSound.ringOut);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(s.previewing.value, isNull);
    expect(played.last.arguments['name'], 'outgoing-call');
    s.preview(UiSound.mute);
    expect(s.previewing.value, isNull);
    s.setQuiet(0);
    s.play(UiSound.mute);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(played.map((e) => e.method), ['play', 'stop', 'play', 'stop']);
    s.setEnabled(UiSound.ringIn, true);
    s.loop(UiSound.ringIn);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(played.last.arguments['name'], 'incoming-call');
    s.setOn(false);
    s.preview(UiSound.messageIn);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(played.last.method, 'stop');
    expect(s.previewing.value, isNull);
  });

  test('preview replacement and immediate cancellation cannot revive a stale ring', () async {
    final s = Sounds.instance..start(AppState());
    s.preview(UiSound.ringOut);
    s.preview(UiSound.ringIn);
    s.preview(UiSound.ringIn);
    s.loop(UiSound.ringIn);
    s.setEnabled(UiSound.ringIn, false);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(s.previewing.value, isNull);
    expect(played.where((e) => e.method == 'play'), isEmpty);
  });

  test('Android bundles a single message sound plus activity and problem tones', () {
    for (final tone in ['notify_message_hud', 'notify_problem', 'notify_social']) {
      final ogg = File('android/app/src/main/res/raw/$tone.ogg').readAsBytesSync();
      expect(ogg.length, greaterThan(1000));
      expect(String.fromCharCodes(ogg.take(4)), 'OggS');
    }
    expect(Directory('android/app/src/main/res/raw').listSync().map((f) => f.uri.pathSegments.last).where((n) => n.startsWith('notify_message')), ['notify_message_hud.ogg']);
  });
}
