import 'dart:io';

import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/sounds.dart';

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

  test('a sound is scaled to its loudness in its samples, and nothing else in the file changes', () {
    final wav = _wav([10000, -10000, 32767, -32768]);
    final third = Sounds.scaled(wav, 0.33);
    final d = ByteData.sublistView(third);
    expect([for (var i = 0; i < 4; i++) d.getInt16(44 + i * 2, Endian.little)], [3300, -3300, 10813, -10813]);
    expect(third.sublist(0, 44), wav.sublist(0, 44));
    expect(Sounds.scaled(wav, 1), same(wav));
  });

  test('every sound is in the app, and nothing that is not one of them', () async {
    for (final s in UiSound.values) {
      expect((await rootBundle.load('assets/sounds/${s.file}.wav')).lengthInBytes, greaterThan(1000), reason: s.file);
    }
    // Matt, 2026-11-30: "remove sounds that we don't have listed if they exist in the app".
    final files = {for (final f in Directory('assets/sounds').listSync()) f.uri.pathSegments.last};
    expect(files, {for (final s in UiSound.values) '${s.file}.wav'});
    expect(UiSound.values.length, 17);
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

  test('the Satellite HUD recordings retain their metadata and preview only the audio', () async {
    for (final sound in UiSound.values) {
      final wav = await rootBundle.load('assets/sounds/${sound.file}.wav');
      final bytes = Uint8List.sublistView(wav);
      int word(int offset) => wav.getUint16(offset, Endian.little);
      expect([word(20), word(22), word(34)], [1, 1, 16], reason: sound.file);
      expect(wav.getUint32(24, Endian.little), 44100);
      expect(String.fromCharCodes(bytes.sublist(36, 40)), 'LIST', reason: sound.file);
      final chunk = 44 + wav.getUint32(40, Endian.little);
      expect(String.fromCharCodes(bytes.sublist(chunk, chunk + 4)), 'data');
      final start = chunk + 8;
      expect(wav.getUint32(chunk + 4, Endian.little), bytes.length - start);
      final silent = Sounds.scaled(bytes, 0);
      expect(silent.sublist(0, start), bytes.sublist(0, start));
      expect(silent.skip(start).every((v) => v == 0), isTrue);
      final samples = Int16List.sublistView(bytes, start);
      final peaks = List.filled(36, 0);
      for (var i = 0; i < samples.length; i++) {
        final j = i * 36 ~/ samples.length;
        if (samples[i].abs() > peaks[j]) peaks[j] = samples[i].abs();
      }
      final max = peaks.reduce((a, b) => a > b ? a : b);
      expect(max, inInclusiveRange(1, 32766), reason: sound.file);
      expect(await Sounds.instance.waveform(sound), [for (final peak in peaks) peak / max], reason: sound.file);
    }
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
