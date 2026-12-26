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
