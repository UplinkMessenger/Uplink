import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/topics/chat_topics.dart';
import 'package:ghost_messaging/ui/chat/chat_rail.dart' show RailMark;

void main() {
  testWidgets('a chat kept in pages, its map and a small picture through the app core', (tester) async {
    final thread = {
      'id': 1,
      'a': '@test',
      'ra': 450,
      'rows': [
        for (var i = 1; i <= 500; i++) {'i': i, 't': i, 'b': 'Meeting $i', 's': 'received', 'o': false},
      ],
    };
    // The old lazy Dart pages now live in the Rust store. Reopen the
    // persisted blocks and check that reading just the notification tail
    // neither rewrites those blocks nor loses the rest of the history.
    final unread = (await tester.runAsync(() async {
      final blocks = <String, Uint8List>{};
      var writes = 0;
      void keep(String name, Uint8List? bytes) {
        writes++;
        if (bytes == null) {
          blocks.remove(name);
        } else {
          blocks[name] = bytes;
        }
      }
      final chats = UsernameChats(buddies: () => const []);
      try {
        await chats.open(record: utf8.encode(jsonEncode({'threads': [thread]})), keepBlock: keep);
        await chats.close();
        expect(blocks.length, greaterThan(1));
        await chats.open(blocks: blocks, keepBlock: keep);
        final before = writes;
        final recent = await chats.unread(1, 8);
        expect(writes, before);
        expect((await chats.messages(1, 0)).length, 500);
        return recent;
      } finally {
        await chats.close();
        await chats.seat.running.end();
      }
    }))!;
    expect(unread.total, 50);
    expect(unread.rows, hasLength(8));
    expect(unread.rows.first.body, 'Meeting 493');
    expect(unread.rows.last.body, 'Meeting 500');

    final sections = ChatTopics.sectionsOf([
      for (final row in unread.rows.reversed) RailMark(at: row.at, who: 'test', mine: false, text: row.body),
    ]);
    expect(sections.single.count, 8);

    final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');
    final preview = await tester.runAsync(() => FilesStore.thumbnailOf(png));
    expect(preview?.png.take(4), [137, 80, 78, 71]);
  });
}
