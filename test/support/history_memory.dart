// Run explicitly with flutter test --no-pub --enable-vmservice test/support/history_memory.dart.
// Compare the same Flutter SDK, machine and fixture. This measures the test
// isolate's live heap and external data after GC, not total process RSS.
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/standalone/standalone.dart';
// ignore: depend_on_referenced_packages
import 'package:vm_service/vm_service_io.dart';

void writeFixture(File file, int count) {
  final random = Random(23);
  final data = file.openSync(mode: FileMode.write);
  try {
    data.writeStringSync('{"prefs":{},"buddies":"[]","next":${count + 1},"threads":[');
    for (var t = 0; t < 20; t++) {
      if (t != 0) data.writeStringSync(',');
      final rows = <Map<String, Object>>[];
      for (var i = t; i < count; i += 20) {
        final body = List.generate(14, (_) => random.nextInt(1000000000).toString().padLeft(9, '0')).join(' ');
        rows.add({'i': i + 1, 'b': 'Test message: $body', 't': 1700000000000 + i, 'o': false, 's': 'received'});
      }
      data.writeStringSync(jsonEncode({'id': t + 1, 'a': '@user$t', 'm': 1700000000000, 'rows': rows}));
    }
    data.writeStringSync(']}');
  } finally {
    data.closeSync();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('standalone history retention after opening and saving', () async {
    const count = int.fromEnvironment('HISTORY_ROWS', defaultValue: 100000);
    final dir = Directory.systemTemp.createTempSync('uplink-history-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/standalone.json');
    writeFixture(file, count);
    final uri = (await dev.Service.getInfo()).serverWebSocketUri!;
    final service = await vmServiceConnectUri(uri.toString());
    addTearDown(service.dispose);
    final id = dev.Service.getIsolateId(Isolate.current)!;
    final calls = StandaloneCalls(dir, keychain: false);
    addTearDown(calls.close);
    Future<void> measure(String step, int ms) async {
      await service.getAllocationProfile(id, gc: true);
      final usage = (await service.getAllocationProfile(id, gc: true)).memoryUsage!;
      // ignore: avoid_print
      print('history rows=$count step=$step ms=$ms heap=${usage.heapUsage} external=${usage.externalUsage}');
    }

    await measure('empty', 0);
    final watch = Stopwatch()..start();
    await calls.load();
    await measure('loaded', watch.elapsedMilliseconds);
    expect(calls.chats.threads, hasLength(20));
    watch.reset();
    calls.chats.textOut('@user0', 'One new message');
    await calls.flushed();
    await measure('saved', watch.elapsedMilliseconds);
    expect(calls.chats.threads.values.fold<int>(0, (n, t) => n + t.rows.length), count + 1);
    final reopened = StandaloneCalls(dir, keychain: false);
    addTearDown(reopened.close);
    await reopened.load();
    expect(reopened.chats.threads.values.fold<int>(0, (n, t) => n + t.rows.length), count + 1);
    expect(reopened.chats.threads[1]!.rows.last.body, 'One new message');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
