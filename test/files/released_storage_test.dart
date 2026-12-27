// Offline replay of device files written by v0.16.6. Each test has its own
// paths and no signed-in account, active recorder or relay.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/files/folder_sync.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart' show NetKeys;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('uplink-files-0166-');
    addTearDown(() => root.deleteSync(recursive: true));
  });

  test('the released queue can wait offline across two opens', () async {
    final data = Directory('${root.path}/space-files')..createSync();
    final source = File('${root.path}/plan.txt')..writeAsStringSync('plan');
    final queue = File('${data.path}/queue.json');
    // Output of the released Transfer._toJson after hashing, before
    // newBlob. Relocate only the path and its device modification time.
    final tape = File('native/core/vectors/upload_waiting_0166.json').readAsStringSync();
    final row = (jsonDecode(tape) as List).single as Map;
    row['p'] = source.path;
    row['mt'] = source.lastModifiedSync().millisecondsSinceEpoch;
    final before = jsonEncode([row]);
    queue.writeAsStringSync(before);
    final signer = KeysSigner(NetKeys.generate());
    for (var run = 0; run < 2; run++) {
      final store = FilesStore.forTest(base: null, signer: signer, signerReady: () => false, data: data);
      try {
        await store.start();
        final item = store.transfers.single;
        final deadline = DateTime.now().add(const Duration(seconds: 10));
        while (item.state != TransferState.waiting && item.state != TransferState.failed && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(item.state, TransferState.waiting);
        expect(item.space.name, 'Studio');
        expect(item.folder, 'Week One');
        expect(item.path, source.path);
        expect(item.sha, row['h']);
        expect(item.fileKey, base64Decode(row['k'] as String));
        expect(item.prefix, base64Decode(row['x'] as String));
        expect(item.blob, isNull);
      } finally {
        await store.clear();
      }
      expect(queue.readAsStringSync(), before);
      expect(source.readAsStringSync(), 'plan');
    }
  });

  test('the released personal and space folder choices load and stop independently', () {
    final sync = Directory('${root.path}/folder-sync')..createSync();
    final mine = FolderSyncEngine.resolve((Directory('${root.path}/my files')..createSync()).path)!;
    final shared = FolderSyncEngine.resolve((Directory('${root.path}/shared')..createSync()).path)!;
    // v0.16.6 FolderSync._save omits the name on the personal choice.
    final personal = File('${sync.path}/choice.json')..writeAsStringSync(jsonEncode({'root': mine}));
    final space = File('${sync.path}/space-abc123.json')..writeAsStringSync(jsonEncode({'root': shared, 'name': 'Studio'}));
    final choices = core.folderChoices(paths: [personal.path, space.path], separator: '/');
    expect(choices.single.space, 'abc123');
    final name = core.folderChoiceRead(space.readAsStringSync()).name!;
    expect(name, 'Studio');
    FolderSync open({String? id}) {
      final folder = FolderSync(data: () => sync, drive: () async => null, own: () => [sync.path], space: id, driveName: name);
      addTearDown(folder.dispose);
      return folder..load();
    }

    final own = open(), team = open(id: choices.single.space);
    expect(own.root, mine);
    expect(team.root, shared);
    expect(team.choose(mine), contains('already synced'));
    expect(own.choose(shared), contains('already synced'));
    team.stop();
    expect(space.readAsStringSync(), '{"root":"","name":"Studio"}');
    expect(open(id: 'abc123').root, isNull);
    expect(open().root, mine);
    own.stop();
    expect(personal.readAsStringSync(), '{"root":""}');
    expect(open().root, isNull);
    expect(Directory(shared).existsSync() && Directory(mine).existsSync(), isTrue);
  });

  test('the released recording index opens existing media and keeps its fields on disk', () {
    final dir = Directory('${root.path}/recordings')..createSync();
    CallRecorder.folderForTest = dir;
    addTearDown(() => CallRecorder.folderForTest = null);
    final archive = jsonDecode(File('native/core/vectors/recordings_0166.json').readAsStringSync()) as Map;
    final rows = (jsonDecode(archive['same'] as String) as List).cast<Map>();
    for (final row in rows) {
      row['path'] = '${dir.path}/${row['path']}';
    }
    final index = File('${dir.path}/recordings.json')..writeAsStringSync(jsonEncode(rows));
    final old = File(rows.first['path'] as String)..writeAsStringSync('old');
    final media = File(rows[1]['path'] as String)..writeAsStringSync('saved');
    final stale = Directory('${dir.path}/rec1.parts')..createSync();
    final scratch = Directory('${dir.path}/uplink-recording-work/rec2.parts')..createSync(recursive: true);
    CallRecorder.reconcileWork();
    expect(stale.existsSync(), isFalse);
    expect(scratch.existsSync(), isFalse);
    final recorder = CallRecorder.instance;
    expect(recorder.kept.map((r) => r.id), ['rec0', 'rec1'], reason: 'The third file is missing.');
    final saved = recorder.kept.last;
    expect(saved.people, ['A', '3', 'null']);
    expect(saved.markers, [0.1, 2.0]);
    expect(saved.mixedFrom, 'rec0');
    expect(saved.video, isTrue);
    recorder.delete(recorder.kept.first);
    expect(old.existsSync(), isFalse);
    expect(media.readAsStringSync(), 'saved');
    expect(index.readAsStringSync(), jsonEncode([rows[1]]));
  });
}
