import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/inbox/helper_start.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('offline helper cleanup removes only old history copies and downloaded files', () async {
    final dir = Directory.systemTemp.createTempSync('helper-cleanup-');
    addTearDown(() => dir.deleteSync(recursive: true));
    File file(String name) => File('${dir.path}/$name');
    final gone = [
      'chats.json.unreadable-1000',
      'chats.json.unreadable-2000',
      'chats.json.new',
      'chats.json.tmp',
      'chats.json.111222333.tmp',
      'files/clip.bin',
    ];
    final kept = [
      'chats.json',
      'session.json',
      'chats.json.unreadable-',
      'chats.json.unreadable-draft',
      'chats.json.working.tmp',
      'other/chats.json.unreadable-1',
      'chats.json.unreadable-7/inside.txt',
    ];
    for (final name in [...gone, ...kept]) {
      file(name).createSync(recursive: true);
    }
    await forgetHelperFiles(dir.path);
    await forgetHelperFiles(dir.path);
    for (final name in gone) {
      expect(file(name).existsSync(), isFalse, reason: name);
    }
    for (final name in kept) {
      expect(file(name).existsSync(), isTrue, reason: name);
    }
  });
}
