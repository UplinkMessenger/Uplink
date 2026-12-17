// Synthetic registration set and no-op push sender. No network calls.
// dart --packages=relay/.dart_tool/package_config.json docs/audit/relay_push_bench.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ghost_relay/hub.dart';
import 'package:ghost_relay/pushes.dart';

String id(int i) => i.toRadixString(16).padLeft(32, '0');

void measure(Directory dir, int count, {required bool miss}) {
  final rows = {
    for (var i = 0; i < count; i++)
      '${id(i)}|phone': {'t': 'dummy', 's': true, 'd': '2026-12-01'},
  };
  File('${dir.path}/pushes.json').writeAsStringSync(jsonEncode(rows));
  var sent = 0;
  final pushes = Pushes(
    dataDir: dir,
    now: () => DateTime.utc(2026, 12, 2),
    send: (_, _) async {
      sent++;
      return true;
    },
  );
  if (pushes.registered != count) {
    throw StateError('Registration fixture failed');
  }
  final hub = Hub(pushes: pushes);
  final from = id(count + 1), to = id(miss ? count + 2 : 0);
  final packet = Uint8List(1024);
  void batch() {
    for (var i = 0; i < 100; i++) {
      if (hub.deliver(to, from, packet) != false) {
        throw StateError('Unexpected delivery outcome');
      }
    }
  }

  batch(); // First wake, all further calls are within the same quiet minute.
  final runs = <int>[];
  for (var i = 0; i < 5; i++) {
    final sw = Stopwatch()..start();
    batch();
    runs.add(sw.elapsedMicroseconds);
  }
  if (sent != (!miss && count > 0 ? 1 : 0) || hub.heldCount != 600) {
    throw StateError('Unexpected wake or mailbox count');
  }
  hub.stop();
  runs.sort();
  stdout.writeln(
    'registrations=$count, miss=$miss, wakes=$sent, held=${hub.heldCount}, median per 100 holds=${(runs[2] / 1000).toStringAsFixed(2)} ms',
  );
}

void main() {
  final dir = Directory.systemTemp.createTempSync('uplink-push-bench-');
  try {
    for (final count in [0, 1000, 10000, 50000]) {
      measure(dir, count, miss: false);
      if (count > 0) measure(dir, count, miss: true);
    }
  } finally {
    dir.deleteSync(recursive: true);
  }
}
