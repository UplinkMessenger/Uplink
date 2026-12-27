import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/desk.dart';
import 'package:ghost_messaging/standalone/chats.dart';

import '../support/chat_words.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final restart in [false, true]) {
    test('a recent message reaches the old file before ${restart ? 'relaunch' : 'quit'}', () async {
      final dir = await Directory.systemTemp.createTemp('old-timing-');
      final file = File('${dir.path}/username_chats.json');
      final previous = UsernameChats.app;
      final chats = UsernameChats.app = UsernameChats(buddies: () => const []);
      try {
        await chats.open(file: '${dir.path}/username_chats.db', oldForm: file.path);
        await chats.textIn('@maya', 'earlier', 1000, mid: 'one');
        await chats.keepOldForm(after: Duration.zero);
        await chats.textIn('@maya', 'recent', 2000, mid: 'two');
        if (restart) {
          var ran = false;
          await restartApp(relaunch: () async {
            ran = true;
            expect(await file.readAsString(), contains('recent'));
          });
          expect(ran, isTrue);
        } else {
          await chats.settled();
          expect(await file.readAsString(), contains('recent'));
        }
      } finally {
        UsernameChats.app = previous;
        await chats.close();
        await chats.seat.end();
        await dir.delete(recursive: true);
      }
    });
  }
}
