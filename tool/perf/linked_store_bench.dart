// dart build cli -t tool/perf/linked_store_bench.dart -o build/linked
// build/linked/bundle/bin/linked_store_bench
import 'dart:convert';
import 'dart:io';

import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/inbox/kept_writer.dart';

int _previous(String path, Object? data) {
  final at = File(path);
  at.parent.createSync(recursive: true);
  final tmp = File('$path.tmp'), text = jsonEncode(data);
  tmp.writeAsStringSync(text);
  tmp.renameSync(path);
  return text.length;
}

// Signal and WhatsApp keep chats and their message maps in a single file.
Map _snapshot(bool emoji) => {
  'chats': {
    for (var t = 1; t <= 50; t++) 'chat$t': {'unread': t, 'last': 1760001000000},
  },
  'messages': {
    for (var t = 1; t <= 50; t++)
      'chat$t': [
        for (var i = 1; i <= 1000; i++)
          {
            'id': 'msg-$t.$i',
            'ts': 1760000000000 + i * 1000,
            'from': 'chat$t',
            'mine': i.isEven,
            'text': '$t.$i Have you seen the new notes about our winter event? Meet at 5 pm.${emoji && i % 10 == 0 ? ' 👋' : ''}',
            'media': const [],
            'state': i.isEven ? 'sent' : 'received',
          },
      ],
  },
  'names': {for (var t = 1; t <= 50; t++) 'chat$t': 'Friend $t'},
  'numbers': {},
  'groups': [],
};

void _bench(String path, bool emoji) {
  final data = _snapshot(emoji);
  final samples = {false: <int>[], true: <int>[]};
  final expected = jsonEncode(data);
  for (var i = 0; i < 18; i++) {
    for (final streamed in [i.isEven, i.isOdd]) {
      final write = streamed ? KeptWriter.putWhole : _previous;
      final sw = Stopwatch()..start();
      final n = write(path, data);
      sw.stop();
      if (n != expected.length || (i == 0 && File(path).readAsStringSync() != expected)) throw StateError('Output differs');
      if (i >= 4) samples[streamed]!.add(sw.elapsedMicroseconds);
    }
  }
  for (final e in samples.entries) {
    final us = e.value..sort();
    stdout.writeln('50k linked emoji=$emoji streaming=${e.key} median=${(us[6] + us[7]) / 2000} ms samples (µs)=$us');
  }
}

void main() {
  if (nativeEncodedUnits(utf8.encode('👋')) != 2) throw StateError('Run on a native platform');
  final dir = Directory.systemTemp.createTempSync('linked-store');
  try {
    for (final emoji in [true, false]) {
      _bench('${dir.path}/linked.json', emoji);
    }
  } finally {
    dir.deleteSync(recursive: true);
  }
}
