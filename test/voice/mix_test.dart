// The voices of a call mixed by the core: the same samples as uplink_voice's mixPcm, with loudness changed on the way,
// clipping and voices of different lengths.

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/core/core.dart' as core;
import 'package:uplink_voice/recording.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('uplink-mix-'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('the mix through ramps, clipping, short tracks and partial blocks', () async {
    final random = Random(7474);
    final inputs = <String>[];
    for (final n in [110507, 96000, 48001, 47999, 0]) {
      final samples = Int16List.fromList(List.generate(n, (_) => random.nextInt(65536) - 32768));
      final path = '${dir.path}/mïc-$n.pcm';
      File(path).writeAsBytesSync(samples.buffer.asUint8List());
      inputs.add(path);
    }
    // A trailing partial sample cannot be mixed.
    File(inputs.first).writeAsBytesSync([255], mode: FileMode.append);
    const changes = <List<GainPoint>>[
      [
        (sample: 0, gain: 0.5),
        (sample: 47920, gain: 2.0),
        (sample: 48003, gain: 0.5),
        (sample: 48003, gain: 0.0),
        (sample: 96000, gain: 1.25),
      ],
      [(sample: 10, gain: 0.0), (sample: 47000, gain: 0.875)],
      [(sample: 48000, gain: 1.25)],
    ];
    final reference = '${dir.path}/reference.pcm', actual = '${dir.path}/actual.pcm';
    for (final gains in const [<List<GainPoint>>[], changes]) {
      mixPcm(inputs, reference, gains: gains);
      await core.mixVoices(voices: [for (final (i, path) in inputs.indexed) (path: path, gains: i < gains.length ? gains[i] : const [], alone: null)], header: 0, out: actual);
      expect(listEquals(File(actual).readAsBytesSync(), File(reference).readAsBytesSync()), isTrue);
    }
    await core.mixVoices(voices: [(path: inputs.last, gains: const [], alone: null)], header: 0, out: actual);
    expect(File(actual).lengthSync(), 0);
  });

  test('a WAV remix skips the header and copies the original voices before applying gains', () async {
    final paths = [for (var i = 0; i < 3; i++) '${dir.path}/$i'];
    final inputs = [for (final path in paths) '$path.wav'];
    final outputs = [for (final path in paths) '$path-out.pcm'];
    final original = [for (final path in paths) '$path.pcm'];
    const gains = <List<GainPoint>>[
      [(sample: 0, gain: 0.0)],
      [],
      [(sample: 0, gain: 2.0)],
    ];
    for (var i = 0; i < inputs.length; i++) {
      final raw = Uint8List.fromList(List.generate([96005, 96000, 1022][i], (j) => (j + i * 5) & 255));
      File(original[i]).writeAsBytesSync(raw);
      File(inputs[i]).writeAsBytesSync([...List.filled(44, 0x99), ...raw]);
    }
    final reference = '${dir.path}/raw.mix', actual = '${dir.path}/wav.mix';
    mixPcm(original, reference, gains: gains);
    await core.mixVoices(voices: [for (var i = 0; i < 3; i++) (path: inputs[i], gains: gains[i], alone: outputs[i])], header: 44, out: actual);
    expect(listEquals(File(actual).readAsBytesSync(), File(reference).readAsBytesSync()), isTrue);
    for (var i = 0; i < inputs.length; i++) {
      expect(listEquals(File(outputs[i]).readAsBytesSync(), File(original[i]).readAsBytesSync()), isTrue);
    }
  });
}
