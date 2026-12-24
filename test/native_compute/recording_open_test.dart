// Opening a call recording (lib/voice/recording_playback.dart): the loudness drawn for each voice and the WAV that
// plays are the same from Rust as from Dart.

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/voice/recording_playback.dart';
import 'package:ghost_messaging/voice/voice_shape.dart';

List<double> _peaks(Uint8List bytes, int step) {
  final d = ByteData.sublistView(bytes);
  final peaks = <double>[];
  for (var at = 0; at < bytes.length ~/ 2; at += step) {
    var peak = 0;
    final end = min(at + step, bytes.length ~/ 2);
    for (var i = at; i < end; i++) {
      peak = max(peak, d.getInt16(i * 2, Endian.little).abs());
    }
    peaks.add(peak / 32768);
  }
  return peaks;
}

Uint8List _size(int n) => (ByteData(4)..setUint32(0, n, Endian.little)).buffer.asUint8List();

void main() {
  test('unsupported targets or formats return before opening files', () {
    if (!useNativeCompute) expect(nativePcmReadings('absent', 4800), isNull);
    expect(nativePcmReadings('absent', 0), isNull);
    expect(nativePcmReadings('absent', 480001), isNull);
    expect(nativePcmReadings('absent', 4800, wav: (path: 'unused', rate: 48000, channels: 20, prefix: _size)), isNull);
  });
  if (!useNativeCompute) return;
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('uplink-wave-test-'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('native peaks preserve a clipped sample, partial bins, interleaved voice notes and exact duration', () {
    final file = File('${dir.path}/vøice.raw');
    for (final each in [22050, 48000, 88200, 96000]) {
      final step = each ~/ 10;
      final raw = Uint8List(each * 5 + 1);
      final samples = ByteData.sublistView(raw);
      for (var i = 0; i < raw.length ~/ 2; i++) {
        samples.setInt16(2 * i, (i * 227) % 901 - 600, Endian.little);
      }
      samples.setInt16(2 * (step - 1), -32768, Endian.little);
      for (final length in [0, 1, 2, 2 * step - 1, 2 * step, 2 * step + 2, raw.length]) {
        final part = Uint8List.sublistView(raw, 0, length);
        file.writeAsBytesSync(Uint8List(44));
        file.writeAsBytesSync(part, mode: FileMode.append);
        final (peaks, count) = nativePcmReadings(file.path, step, header: 44)!;
        final expected = _peaks(part, step);
        expect(count, length ~/ 2);
        expect(peaks, expected);
        final duration = Duration(milliseconds: count * 1000 ~/ each);
        expect(VoiceShape.of(peaks, duration).said, VoiceShape.of(expected, duration).said);
      }
    }
    expect(() => nativePcmReadings('${dir.path}/missing', 4800), throwsA(isA<FileSystemException>()));
  });

  test('fused output and peaks match Dart across seconds, odd bytes and incomplete frames', () {
    final raw = File('${dir.path}/input.raw'), plain = File('${dir.path}/plain.pcm'), out = File('${dir.path}/out.wav');
    final random = Random(53);
    for (final (rate, channels) in [
      (48000, 1),
      (48000, 2),
      (44100, 2),
      (22050, 1),
      (96000, 4),
      (48001, 3),
      (8000, 1),
    ]) {
      final bytes = Uint8List((rate * 2 + 227) * channels * 2 + 1);
      for (var i = 0; i < bytes.length; i++) {
        bytes[i] = random.nextInt(256);
      }
      raw.writeAsBytesSync(bytes);
      toMono48k(raw.path, plain.path, fromRate: rate, channels: channels);
      final expected = plain.readAsBytesSync();
      // A direct binding call rules out a successful Dart fallback.
      final (levels, count) = nativePcmReadings(
        raw.path,
        4800,
        wav: (path: out.path, rate: rate, channels: channels, prefix: _size),
      )!;
      final wrapped = out.readAsBytesSync();
      expect(ByteData.sublistView(wrapped).getUint32(0, Endian.little), expected.length);
      expect(listEquals(Uint8List.sublistView(wrapped, 4), expected), isTrue, reason: '$rate / $channels');
      expect(count, expected.length ~/ 2);
      expect(levels, _peaks(expected, 4800));
    }
  });
}
