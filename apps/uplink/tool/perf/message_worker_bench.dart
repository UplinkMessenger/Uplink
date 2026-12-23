// Compile AOT and place the release library beside the executable as described
// in docs/rust-port/search-v1.md. Fail if a requested Rust run falls back.
import 'dart:convert';
import 'dart:io';

import 'package:ghost_messaging/compute/search_factory.dart';

Future<void> main(List<String> args) async {
  final native = args.first == 'rust';
  const edits = ['b', 'bo', 'board', 'pass', 'flight 1', 'harbor gate', 'excluded', 'missing'];
  for (final chats in [34, 334, 1667]) {
    final rows = <SearchRow>[
      for (var c = 0; c < chats; c++)
        for (var i = 30; i > 0; i--)
          (
            title: 'Boarding pass for flight $c, seat $i. Please meet at the gate.',
            detail: 'Harbor',
            keywords: 'Harbor ',
            date: (31 * c + i) * 1000,
          ),
    ];
    final times = <int>[];
    final snapshot = (epoch: 1, revision: chats);
    final before = ProcessInfo.currentRss;
    final clock = Stopwatch()..start();
    final worker = platformSearch!((snapshot: snapshot, length: rows.length, row: (int i) => rows[i]), native: native);
    var first = 0, id = 0;
    try {
      for (var run = 0; run < 7; run++) {
        for (final term in edits) {
          final start = clock.elapsedMicroseconds;
          final result = await worker.find(MessageQuery(snapshot, ++id, term));
          final stop = clock.elapsedMicroseconds;
          if (result == null || result.native != native) throw StateError('Unexpected search backend');
          if (id == 1) first = stop;
          if (run > 0) times.add(stop - start);
          if (args.contains('--hits')) stdout.writeln([result.total, ...result.slots]);
        }
      }
      times.sort();
      stdout.writeln(
        jsonEncode({
          'mode': native ? 'rust' : 'dart',
          'rows': rows.length,
          'firstUs': first,
          'p50Us': times[(times.length * .50).ceil() - 1],
          'p95Us': times[(times.length * .95).ceil() - 1],
          'rssDelta': ProcessInfo.currentRss - before,
          'peakRss': ProcessInfo.maxRss,
        }),
      );
    } finally {
      worker.close();
    }
  }
}
