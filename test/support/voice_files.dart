import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:uplink_voice/recording.dart' show RecordingMeter;

/// The waveform of [voice] (48 kHz, one channel, 16 bits a sample): the loudest of each tenth of a second, 0 to 1.
List<double> peaksOf(Uint8List voice) {
  final samples = ByteData.sublistView(voice), n = voice.length ~/ 2;
  return [
    for (var at = 0; at < n; at += RecordingMeter.step)
      [for (var i = at; i < math.min(n, at + RecordingMeter.step); i++) samples.getInt16(i * 2, Endian.little).abs()].reduce(math.max) / 32768,
  ];
}

/// [voice] as a WAV: the 44 bytes every one of them starts with but for the two lengths in them, then the voice.
Uint8List wavOf(Uint8List voice) {
  final head = ByteData.sublistView(Uint8List.fromList([
    ...'RIFF'.codeUnits, 0, 0, 0, 0, ...'WAVEfmt '.codeUnits, 16, 0, 0, 0, 1, 0, 1, 0, //
    0x80, 0xBB, 0, 0, 0, 0x77, 1, 0, 2, 0, 16, 0, ...'data'.codeUnits, 0, 0, 0, 0,
  ]));
  head.setUint32(4, 36 + voice.length, Endian.little);
  head.setUint32(40, voice.length, Endian.little);
  return (BytesBuilder()..add(head.buffer.asUint8List())..add(voice)).takeBytes();
}

/// Looks at the voices' files, to hold a recording's meter to ([RecordingMeter.readAsync], which keeps them open): every
/// file looked for and read whole each time.
class VoiceLooks {
  final levels = <String, List<double>>{};
  final now = <String, ({double peak, double rms})>{};
  final clipped = <String>{};
  final _read = <String, int>{}, _length = <String, int>{};

  /// Whether there was anything to tell.
  bool read(Map<String, String> files) {
    var any = false;
    for (final e in files.entries) {
      final f = File(e.value);
      if (!f.existsSync()) continue;
      final bytes = f.readAsBytesSync(), length = bytes.length, from = _read[e.key] ?? 0;
      final grew = length != (_length[e.key] ?? -1);
      _length[e.key] = length;
      int at(int i) => ByteData.sublistView(bytes).getInt16(i, Endian.little);
      final was = now[e.key];
      if (grew && length >= 2) {
        final take = math.min(length, RecordingMeter.window * 2) & ~1, start = (length - take) & ~1;
        var peak = 0, sum = 0.0;
        for (var i = start; i < start + take; i += 2) {
          peak = math.max(peak, at(i).abs());
          sum += at(i) * at(i);
        }
        final level = (peak: peak / 32768, rms: math.sqrt(sum / (take ~/ 2)) / 32768);
        now[e.key] = level;
        if (level.peak >= RecordingMeter.clipAt && clipped.add(e.key)) any = true;
        if (was != level) any = true;
      } else if (was != null && was != (peak: 0.0, rms: 0.0)) {
        now[e.key] = (peak: 0, rms: 0);
        any = true;
      }
      const step = RecordingMeter.step * 2;
      final whole = ((length - from) ~/ step) * step;
      if (whole <= 0) continue;
      for (var s = from; s < from + whole; s += step) {
        var peak = 0;
        for (var i = s; i < s + step; i += 2) {
          peak = math.max(peak, at(i).abs());
        }
        levels.putIfAbsent(e.key, () => []).add(peak / 32768);
      }
      _read[e.key] = from + whole;
      any = true;
    }
    return any;
  }
}
