// Times loading 50,000 kept messages as the app starts: the Rust reader (lib/standalone/restore.dart) and the Dart
// one it falls back on.
// Run with flutter test --no-pub --reporter expanded tool/perf/standalone_restore_bench.dart on a Mac or Windows.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_crypto/aside.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/standalone/restore.dart';

Object? _oldThread(Object? key, Object? value) {
  if (key is int && value is Map && value['id'] is num && value['a'] is String && value['rows'] is List) {
    return ChatThread.fromJson(value);
  }
  return value;
}

/// Include the worker, file read, parse, page packing and return transfer for
/// both versions. File generation, migration, key loading and drawing are separate.
Future<(Map, int)> _restore(String path, bool native) => runAside(() async {
  if (native) return restorePackedHistory(path)!;
  final file = File(path);
  final data = await file.openRead().transform(utf8.decoder).transform(const JsonDecoder(_oldThread)).single;
  return (data as Map, await file.length());
});

void main() {
  test('alternate restoring 50k messages in 50 conversations', () async {
    expect(useNativeCompute, isTrue, reason: 'Run on a native restore platform');
    final dir = Directory.systemTemp.createTempSync('restore-bench');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/standalone.json');
    final out = file.openSync(mode: FileMode.write);
    out.writeStringSync('{"prefs":{},"buddies":"[]","next":50001,"threads":[');
    for (var t = 1; t <= 50; t++) {
      if (t > 1) out.writeStringSync(',');
      final th = ChatThread(id: t, address: '@desk$t', made: 1760000000000)..unread = true;
      for (var i = 1; i <= 1000; i++) {
        th.rows.add(
          ChatRow(
            id: 1000 * (t - 1) + i,
            at: 1760000000000 + i * 1000,
            body: '$t.$i Have you seen the new notes about our winter event? Meet at 5 pm. 👋',
            state: i.isEven ? 'sent' : 'received',
            out: i.isEven,
          ),
        );
      }
      out.writeStringSync(jsonEncode(th.toJson()));
    }
    out.writeStringSync(']}');
    out.closeSync();
    final samples = {false: <int>[], true: <int>[]};
    for (var i = 0; i < 14; i++) {
      for (final native in [i.isEven, i.isOdd]) {
        final sw = Stopwatch()..start();
        final (header, length) = await _restore(file.path, native);
        sw.stop();
        if (i >= 2) samples[native]!.add(sw.elapsedMicroseconds);
        expect(length, file.lengthSync());
        final chats = UsernameChats(buddies: () => const [], save: () {})..load(header);
        expect(chats.threads.length, 50);
        expect(chats.messages(50, 120).last['id'], 49881);
      }
    }
    for (final e in samples.entries) {
      final us = e.value..sort();
      // ignore: avoid_print
      print('50k restore native=${e.key} median=${(us[5] + us[6]) / 2000} ms samples (µs)=$us');
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
