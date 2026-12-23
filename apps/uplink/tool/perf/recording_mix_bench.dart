// flutter test --no-pub tool/perf/recording_mix_bench.dart
// Alternate the order of both mixers over the same local recordings.
// Include all file I/O and, in worker runs, isolate startup. Decode,
// platform AAC encoding, and live playback are outside the timer.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/aside.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:uplink_voice/recording.dart';

// Mirror RecordingPlayback's fallback pass over the cached WAV samples.
void _copyRaw(String wav, String path) {
  final sink = File(path).openSync(mode: FileMode.write);
  try {
    final file = File(wav).openSync()..setPositionSync(44);
    try {
      final bytes = Uint8List(RecordingMeter.piece);
      for (var n = 0; (n = file.readIntoSync(bytes)) > 0;) {
        sink.writeFromSync(Uint8List.sublistView(bytes, 0, n));
      }
    } finally {
      file.closeSync();
    }
  } finally {
    sink.closeSync();
  }
}

bool _run(bool native, List<String> inputs, String out, List<List<GainPoint>>? gains, List<String>? voices) {
  if (native) return nativeMixPcm(inputs, out, gains: gains, extracted: voices, header: voices == null ? 0 : 44);
  if (voices != null) {
    for (var i = 0; i < inputs.length; i++) {
      _copyRaw(inputs[i], voices[i]);
    }
  }
  mixPcm(voices ?? inputs, out, gains: gains);
  return true;
}

Future<double> _measure(
  bool worker,
  bool native,
  List<String> inputs,
  String out,
  List<List<GainPoint>>? gains,
  List<String>? voices,
) async {
  final t = Stopwatch()..start();
  final ok = worker
      ? await runAside(() => _run(native, inputs, out, gains, voices))
      : _run(native, inputs, out, gains, voices);
  t.stop();
  expect(ok, isTrue);
  return t.elapsedMicroseconds / 1000;
}

void main() {
  test('30s x 4 tracks paired end-to-end tests', () async {
    expect(useNativeCompute, isTrue, reason: 'Run on macOS, Windows or Android.');
    final dir = Directory.systemTemp.createTempSync('uplink-mix-bench-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final inputs = [for (var i = 0; i < 4; i++) '${dir.path}/$i.pcm'];
    final wav = [for (var i = 0; i < 4; i++) '${dir.path}/$i.wav'];
    for (var i = 0; i < 4; i++) {
      final data = Int16List(48000 * 30);
      for (var x = 0; x < data.length; x++) {
        data[x] = ((x * (277 + i * 7)) & 0x7fff) - 16384;
      }
      File(inputs[i]).writeAsBytesSync(data.buffer.asUint8List());
      File(wav[i]).writeAsBytesSync(Uint8List(44));
      File(wav[i]).writeAsBytesSync(data.buffer.asUint8List(), mode: FileMode.append);
    }
    const moves = <List<GainPoint>>[
      [(sample: 0, gain: 0.4), (sample: 36000, gain: 0.7), (sample: 640000, gain: 1.4)],
      [],
      [(sample: 100000, gain: 1.5), (sample: 1234000, gain: 0.0)],
      [(sample: 5000, gain: 0.0)],
    ];
    const fixed = <List<GainPoint>>[
      [(sample: 0, gain: 0.5)],
      [],
      [(sample: 0, gain: 1.2)],
      [(sample: 0, gain: 0.0)],
    ];
    final dartOut = '${dir.path}/d.mix', rustOut = '${dir.path}/r.mix';
    final dartVoices = [for (var i = 0; i < 4; i++) '${dir.path}/d-$i.pcm'];
    final rustVoices = [for (var i = 0; i < 4; i++) '${dir.path}/r-$i.pcm'];
    for (final (name, worker, gains, extract) in [
      ('pcm', true, null, false),
      ('moves', true, moves, false),
      ('wav', true, fixed, true),
      ('pcm', false, null, false),
      ('moves', false, moves, false),
    ]) {
      final times = <double>[], rust = <double>[];
      for (var i = 0; i < 14; i++) {
        for (final native in [i.isEven, i.isOdd]) {
          final ms = await _measure(
            worker,
            native,
            extract ? wav : inputs,
            native ? rustOut : dartOut,
            gains,
            extract ? (native ? rustVoices : dartVoices) : null,
          );
          if (i >= 3) (native ? rust : times).add(ms);
        }
      }
      expect(listEquals(File(rustOut).readAsBytesSync(), File(dartOut).readAsBytesSync()), isTrue);
      if (extract) {
        for (var i = 0; i < 4; i++) {
          expect(listEquals(File(rustVoices[i]).readAsBytesSync(), File(dartVoices[i]).readAsBytesSync()), isTrue);
        }
      }
      times.sort();
      rust.sort();
      // ignore: avoid_print
      print(
        'PERF|name=$name|worker=$worker|Dart=${times[5]}|Rust=${rust[5]}|median11after3|minD=${times.first}|minR=${rust.first}',
      );
    }
  });
}
