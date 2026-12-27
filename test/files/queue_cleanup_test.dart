import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show NetSigner;

class _Offline implements NetSigner {
  @override
  Never noSuchMethod(Invocation invocation) => throw StateError('No signer in a local queue cleanup');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('leaving drives clears only the interrupted queue write even before the queue opens', () async {
    final dir = Directory.systemTemp.createTempSync('files-queue-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = FilesStore.forTest(base: null, signer: _Offline(), data: dir);
    final queue = File('${dir.path}/queue.json');
    final staging = File('${queue.path}.tmp');
    final unrelated = File('${queue.path}.tmp.other')..writeAsStringSync('untouched');

    staging.writeAsStringSync('[{"c":');
    await store.leaveDrives();
    expect(staging.existsSync(), isFalse);
    expect(queue.existsSync(), isFalse);

    final pending = '[{"c":{"s":"${'1' * 64}","n":"Trip","ci":"shared"},"p":"a.txt","n":"a","z":2,"m":"text/plain","later":2}]';
    queue.writeAsStringSync(pending);
    staging.writeAsStringSync('an interrupted replacement');
    await store.leaveDrives();
    expect(staging.existsSync(), isFalse);
    expect(queue.readAsStringSync(), pending);
    expect(unrelated.readAsStringSync(), 'untouched');

    Directory(staging.path).createSync();
    await store.leaveDrives();
    expect(Directory(staging.path).existsSync(), isTrue);
    expect(queue.readAsStringSync(), pending);
  });
}
