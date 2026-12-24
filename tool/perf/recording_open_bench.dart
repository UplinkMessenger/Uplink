// flutter test --no-pub tool/perf/recording_open_bench.dart
// Compare the complete open() pipeline on synthetic data. The platform
// decoder writes the same PCM bytes for both implementations. Playback
// uses a silent stand-in. Cache validation, file writes, flush/rename,
// waveform generation, worker startup and opening meter readers are timed.
// This Flutter test fixture needs the playback test doubles and counters.
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:ghost_messaging/voice/recording_playback.dart';

class _Silent implements VoicePlayer {
  @override
  Future<void> open(String path) async {}
  @override
  Future<void> setGain(double gain) async {}
  @override
  Future<void> dispose() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('ghost/scribe');

  for (final (seconds, tracks, rate, channels) in [(30, 4, 48000, 1), (30, 2, 44100, 2)]) {
    test('open $seconds s x $tracks tracks at $rate Hz / $channels channel(s)', () async {
      expect(useNativeCompute, isTrue, reason: 'Run on macOS, Windows or Android.');
      final dir = Directory.systemTemp.createTempSync('uplink-open-benchmark-');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() {
        RecordingPlayback.playerForTest = null;
        CallRecorder.folderForTest = null;
        messenger.setMockMethodCallHandler(channel, null);
        dir.deleteSync(recursive: true);
      });
      CallRecorder.folderForTest = dir;
      RecordingPlayback.playerForTest = _Silent.new;
      final file = File('${dir.path}/source.mp4')..writeAsBytesSync([0]);
      file.setLastModifiedSync(DateTime.now().subtract(const Duration(minutes: 5)));
      final source = Recording(
        id: 'fixture',
        path: file.path,
        space: 'bench',
        at: DateTime(2026),
        seconds: seconds,
        people: [for (var i = 0; i < tracks; i++) 'Person $i'],
      );
      final pcm = Int16List(rate * channels * seconds);
      for (var i = 0; i < pcm.length; i++) {
        pcm[i] = ((i * 37) % 1201 - 600) * ((i ~/ 4800 * 37) % 97) ~/ 4;
      }
      var decoded = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        decoded++;
        File((call.arguments as Map)['out'] as String).writeAsBytesSync(pcm.buffer.asUint8List());
        return {'rate': rate, 'channels': channels};
      });
      final cache = RecordingPlayback.folderFor(source);
      final times = List.generate(4, (_) => <int>[]);
      Uint8List? reference;
      List<double>? levels;
      for (var round = 0; round < 14; round++) {
        for (final dart in [round.isEven, round.isOdd]) {
          if (cache.existsSync()) cache.deleteSync(recursive: true);
          for (final cached in [false, true]) {
            decoded = 0;
            final p = RecordingPlayback(source)..debugDartWaveforms = dart;
            final watch = Stopwatch()..start();
            await p.open();
            watch.stop();
            try {
              expect(p.error, isNull);
              expect(p.ready, isTrue);
              expect(p.debugNativeWaveforms, dart ? 0 : tracks);
              expect(decoded, cached ? 0 : tracks);
              expect(p.length, seconds * RecordingPlayback.rate);
              for (final key in p.keys) {
                final peaks = p.meter.levels[key]!;
                levels ??= peaks;
                expect(listEquals(peaks, levels), isTrue);
                if (round == 0) {
                  final bytes = File('${cache.path}/$key.wav').readAsBytesSync();
                  reference ??= bytes;
                  expect(listEquals(bytes, reference), isTrue);
                }
              }
              if (round >= 3) times[(dart ? 0 : 2) + (cached ? 1 : 0)].add(watch.elapsedMicroseconds);
            } finally {
              p.dispose();
            }
          }
        }
      }
      for (final samples in times) {
        samples.sort();
      }
      // ignore: avoid_print
      print(
        'PERF|open|$seconds s x $tracks|$rate Hz / $channels|median11 ms|'
        'Dart fresh=${times[0][5] / 1000} cached=${times[1][5] / 1000}|'
        'Rust fresh=${times[2][5] / 1000} cached=${times[3][5] / 1000}',
      );
    });
  }
}
