import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:uplink_core/uplink_core.dart';

import 'linked_release.dart';

// No accounts or helpers are started. Feed the same JSON event a helper would
// give the app directly to the core, with an isolated directory and clock.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final network in [LinkedService.signal, LinkedService.whatsApp]) {
    final signal = network == LinkedService.signal;
    final name = signal ? 'signal' : 'whatsapp';
    group('0.16.6 $name', () {
      late Directory root;
      late File shared;
      late DateTime now;
      const a = 'standalone/secret-chats.key', b = 'own/chats.db';

      setUp(() {
        root = Directory.systemTemp.createTempSync('uplink-linked-');
        addTearDown(() => root.deleteSync(recursive: true));
        final folder = Directory('${root.path}/$name')..createSync();
        shared = File('$linkedRecording/$name.json').copySync('${folder.path}/chats.json');
        now = DateTime.fromMillisecondsSinceEpoch(epoch + 2000);
      });

      Future<void> open(String? path, Future<void> Function(Core) check) async {
        final host = AppCore(now: () => now);
        final core = host.running;
        try {
          if (path != null) {
            final database = File('${root.path}/$path');
            database.parent.createSync(recursive: true);
            final begun = await core.startChats((
              file: database.path,
              oldForm: path == b ? '${database.parent.path}/chats.json' : null,
              base: 0,
              record: null,
              recordFile: null,
              again: false,
              blocks: false,
            ));
            expect(begun.needs, isNull);
          }
          await core.linkedBegin(network: network, oldForm: shared.path, off: const [], hidden: const [], leaving: false);
          await check(core);
          await core.linkedEnd(network);
          if (path != null) await core.chatsEnd();
        } finally {
          await host.end();
        }
      }

      Future<void> checkLines(Core core, List<int> indices, {String chat = 'river'}) async {
        final rows = await core.linkedMessages(network: network, chat: chat, newest: 100);
        expect(rows.map((m) => m.text), [for (final i in indices) 'line $i'], reason: '$name $chat');
        expect(rows.map((m) => m.id), [for (final i in indices) signal ? '${epoch + i * 1000}' : 'WA-$i']);
        expect(rows.map((m) => m.at), [for (final i in indices) epoch + i * 1000]);
      }

      Future<void> receive(Core core, int index) async {
        now = DateTime.fromMillisecondsSinceEpoch(epoch + index * 1000);
        await core.linkedCame(network, jsonEncode(incoming(signal, index)));
      }

      test('released rows survive a write, a read by the release and another start', () async {
        await open(a, (core) async {
          await checkLines(core, [0]);
          await checkLines(core, [1], chat: 'left');
          await receive(core, 3);
          await checkLines(core, [0, 3]);
          await core.linkedKeepOldForm(0);
        });
        expect(ReleasedLinked(shared, signal: signal).lines('river'), ['line 0', 'line 3']);
        await open(a, (core) => checkLines(core, [0, 3]));
      });

      test('standalone, then phone, then standalone keeps additions and removals', () async {
        await open(a, (core) async {
          await checkLines(core, [0]);
          await receive(core, 3);
          await core.linkedKeepOldForm(0);
        });
        await open(b, (core) async {
          await checkLines(core, [0, 3]);
          await receive(core, 4);
          await core.linkedDeleteChat(network: network, number: 1, chat: 'left');
          await checkLines(core, [0, 3, 4]);
          await checkLines(core, [], chat: 'left');
          await core.linkedKeepOldForm(0);
        });
        expect(ReleasedLinked(shared, signal: signal).lines('river'), ['line 0', 'line 3', 'line 4']);
        await open(a, (core) async {
          await checkLines(core, [0, 3, 4]);
          await checkLines(core, [], chat: 'left');
          await core.linkedKeepOldForm(0);
        });
        await open(b, (core) => checkLines(core, [0, 3, 4]));
      });

      for (final release in [true, false]) {
        final writer = release ? '0.16.6' : 'an in-memory session';
        test('after $writer writes, the next update merges unpublished rows exactly once', () async {
          late List<int> exported;
          await open(a, (core) async {
            await checkLines(core, [0]);
            await core.linkedKeepOldForm(0);
            exported = shared.readAsBytesSync();
            await receive(core, 3);
            await checkLines(core, [0, 3]);
          });
          // Model a stop with the row committed but the last export still on
          // disk. Even a version which exports on clean shutdown must recover it.
          shared.writeAsBytesSync(exported, flush: true);
          if (release) {
            final old = ReleasedLinked(shared, signal: signal);
            expect(old.lines('river'), ['line 0']);
            old
              ..deleteChat('left')
              ..add(4)
              ..flush();
          } else {
            await open(null, (core) async {
              await checkLines(core, [0]);
              await receive(core, 4);
              await core.linkedDeleteChat(network: network, number: 1, chat: 'left');
              await core.linkedKeepOldForm(0);
            });
          }
          expect(ReleasedLinked(shared, signal: signal).lines('river'), ['line 0', 'line 4']);
          expect(ReleasedLinked(shared, signal: signal).lines('left'), isEmpty);
          now = DateTime.fromMillisecondsSinceEpoch(epoch + 5000);
          for (var run = 0; run < 2; run++) {
            await open(a, (core) async {
              await checkLines(core, [0, 3, 4]);
              await checkLines(core, [], chat: 'left');
              await core.linkedKeepOldForm(0);
            });
          }
          expect(ReleasedLinked(shared, signal: signal).lines('river'), ['line 0', 'line 3', 'line 4']);
        });
      }
    });
  }
}
