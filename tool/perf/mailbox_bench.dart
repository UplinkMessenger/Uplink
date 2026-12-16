// dart compile exe tool/perf/mailbox_bench.dart -o /tmp/mailbench && /tmp/mailbench
// Compare accepted deliveries at different depths. Exclude priming and disk I/O.
import 'dart:io';
import 'dart:typed_data';

import 'package:ghost_relay/hub.dart';

double sample(int depth) {
  final hub = Hub()..start();
  const count = 100, boxes = 16;
  final packet = Uint8List(256);
  final ids = [for (var i = 1; i <= boxes; i++) i.toRadixString(16).padLeft(32, '0')];
  final sender = 'ab' * 16;
  void deliver(int n) {
    for (var i = 0; i < n; i++) {
      for (final id in ids) {
        if (hub.deliver(id, sender, packet) != false) {
          throw StateError('Expected offline delivery');
        }
      }
    }
  }

  try {
    deliver(depth);
    final timer = Stopwatch()..start();
    deliver(count);
    timer.stop();
    if (hub.heldCount != boxes * (depth + count)) throw StateError('Unexpected mailbox size');
    return timer.elapsedMicroseconds / (count * boxes);
  } finally {
    hub.stop();
  }
}

void main() {
  sample(100);
  const depths = [0, 500, 1000, 1400];
  final samples = {for (final depth in depths) depth: <double>[]};
  for (var i = 0; i < 7; i++) {
    for (final depth in i.isEven ? depths : depths.reversed) {
      samples[depth]!.add(sample(depth));
    }
  }
  for (final e in samples.entries) {
    final values = e.value..sort();
    stdout.writeln('depth ${e.key} to ${e.key + 99}, median ${values[3].toStringAsFixed(2)} us per accepted packet');
  }
}
