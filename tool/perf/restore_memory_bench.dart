// At the repository's root, create build/ and run:
// dart compile exe tool/perf/restore_memory_bench.dart -o build/restore
// build/restore <previous release library> <current release library>
// Pass paths to the previous and current release libraries built by cargo.
// A fresh process per sample gives each version its own peak RSS measurement.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

typedef _Before = Size Function(Pointer<Uint8>, Size, Pointer<Uint8>);
typedef _After = Size Function(Pointer<Uint8>, Size);

void _run(String path, String library, bool inPlace) {
  final asset = DynamicLibrary.open(library);
  final before = inPlace ? null : asset.lookupFunction<_Before, int Function(Pointer<Uint8>, int, Pointer<Uint8>)>('uplink_restore_v1');
  final after = inPlace ? asset.lookupFunction<_After, int Function(Pointer<Uint8>, int)>('uplink_restore_v2') : null;
  final clock = Stopwatch()..start();
  final source = File(path).openSync();
  final length = source.lengthSync();
  final n = using((arena) {
    final input = arena<Uint8>(length);
    final data = input.asTypedList(length);
    var at = 0;
    while (at < length) {
      final count = source.readIntoSync(data, at);
      if (count == 0) throw StateError('Short read');
      at += count;
    }
    final output = inPlace ? input : arena<Uint8>(length);
    return inPlace ? after!(input, length) : before!(input, length, output);
  });
  source.closeSync();
  clock.stop();
  if (n < 4 || n > length) throw StateError('Native restore failed');
  stdout.writeln('${clock.elapsedMicroseconds} ${ProcessInfo.maxRss}');
}

void _generate(File file, int threads, int rows) {
  final writer = file.openSync(mode: FileMode.write);
  writer.writeStringSync('{"prefs":{},"buddies":"[]","next":${threads * rows + 1},"threads":[');
  for (var t = 1; t <= threads; t++) {
    if (t > 1) writer.writeStringSync(',');
    writer.writeStringSync(
      jsonEncode({
        'id': t,
        'a': '@desk$t',
        'm': 1760000000000,
        'u': true,
        'ra': 0,
        'ar': false,
        'p': false,
        'mu': false,
        'd': null,
        'rows': [
          for (var i = 1; i <= rows; i++)
            {
              'i': rows * (t - 1) + i,
              'b': '$t.$i Have you seen the new notes about our winter event? Meet at 5 pm. 👋',
              't': 1760000000000 + i * 1000,
              'o': i.isEven,
              's': i.isEven ? 'sent' : 'received',
              'm': 'event-$t-$i',
              'k': 1760000000000 + i * 1000 + 17,
            },
        ],
      }),
    );
  }
  writer.writeStringSync(']}');
  writer.closeSync();
}

void main(List<String> args) {
  if (args.length == 3) return _run(args[0], args[1], args[2] == '2');
  if (args.length != 2) throw ArgumentError('Supply v1 and v2 release library paths');
  final dir = Directory.systemTemp.createTempSync('restore-memory');
  try {
    final file = File('${dir.path}/history.json');
    for (final (threads, rows) in [(50, 1000), (500, 100), (1, 100000)]) {
      _generate(file, threads, rows);
      final times = [<int>[], <int>[]];
      final peaks = [<int>[], <int>[]];
      for (var i = 0; i < 14; i++) {
        for (final v in [i % 2, 1 - i % 2]) {
          final run = Process.runSync(Platform.resolvedExecutable, [file.path, args[v], '${v + 1}']);
          if (run.exitCode != 0) throw StateError('${run.stderr}');
          final parts = (run.stdout as String).trim().split(' ').map(int.parse);
          if (i < 2) continue;
          times[v].add(parts.first);
          peaks[v].add(parts.last);
        }
      }
      for (final v in [0, 1]) {
        final us = times[v]..sort();
        final rss = peaks[v]..sort();
        stdout.writeln(
          '$threads x $rows (${file.lengthSync()} B) v${v + 1} median ${(us[5] + us[6]) / 2000} ms, ${((rss[5] + rss[6]) / (2 << 20)).toStringAsFixed(2)} MiB peak RSS. µs=$us RSS=$rss',
        );
      }
    }
  } finally {
    dir.deleteSync(recursive: true);
  }
}
