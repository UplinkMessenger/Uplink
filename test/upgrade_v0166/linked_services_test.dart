import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:uplink_core/uplink_core.dart';

import 'linked_release.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  const standalone = 'standalone/secret-chats.key', paired = 'own/chats.db';
  setUp(() {
    root = Directory.systemTemp.createTempSync('uplink-0166-services-');
    addTearDown(() => root.deleteSync(recursive: true));
  });

  // A persistence-only turn. No network instance, user profile or helper
  // process is attached to these synthetic accounts.
  Future<void> visit(String name, Future<void> Function(Core) check) async {
    final file = File('${root.path}/$name')..parent.createSync(recursive: true);
    final host = AppCore();
    final core = host.running;
    try {
      final start = await core.startChats((file: file.path, oldForm: null, base: 0, record: null, recordFile: null, again: false, blocks: false));
      expect(start.needs, isNull);
      await check(core);
      await core.chatsEnd();
    } finally {
      await host.end();
    }
  }

  File history(LinkedService network) => File('${root.path}/${network.name}/chats.json')..parent.createSync(recursive: true);
  void install(LinkedService network, String source) => File('$linkedRecording/$source.json').copySync(history(network).path);

  Future<void> read(Core core, LinkedService network, List<String> expected) async {
    await core.linkedBegin(network: network, oldForm: history(network).path, off: const [], hidden: const [], leaving: false);
    final rows = await core.linkedMessages(network: network, chat: 'river', newest: 10);
    expect(rows.map((r) => r.text), expected, reason: network.name);
  }

  for (final network in [LinkedService.signal, LinkedService.whatsApp]) {
    test('${network.name} stays empty after signing out on the other database', () async {
      install(network, network == LinkedService.signal ? 'signal' : 'whatsapp');
      await visit(standalone, (core) => read(core, network, ['line 0']));
      await visit(paired, (core) async {
        await read(core, network, ['line 0']);
        await core.linkedSignOut(network, 1);
        expect(await core.linkedMessages(network: network, chat: 'river', newest: 10), isEmpty);
      });
      await visit(standalone, (core) async {
        await read(core, network, []);
        expect(await core.linkedMessages(network: network, chat: 'left', newest: 10), isEmpty);
        await core.linkedKeepOldForm(0);
      });
      await visit(paired, (core) => read(core, network, []));
    });
  }

  test('another database can replace the shared server-backed cache from the release', () async {
    const services = [LinkedService.slack, LinkedService.discord, LinkedService.messenger, LinkedService.instagram, LinkedService.twitter];
    await visit(standalone, (core) async {
      for (final network in services) {
        install(network, 'shared-first');
        await read(core, network, ['line first']);
      }
    });
    await visit(paired, (core) async {
      for (final network in services) {
        install(network, 'shared-second');
        await read(core, network, ['line second']);
      }
      await core.linkedKeepOldForm(0);
    });
    await visit(standalone, (core) async {
      for (final network in services) {
        await read(core, network, ['line second']);
      }
    });
  });

  test('the Matrix record is readable after its file has been retired', () async {
    const matrix = LinkedService.matrix;
    install(matrix, 'matrix');
    await visit(standalone, (core) => read(core, matrix, ['line first']));
    expect(history(matrix).existsSync(), isFalse);
    await visit(standalone, (core) => read(core, matrix, ['line first']));
  });
}
