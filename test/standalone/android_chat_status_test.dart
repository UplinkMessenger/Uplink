import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/standalone/overlay.dart';

class _Phone implements SmsCalls {
  final status = <bool>[];

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method == 'friendChatsOpen') status.add((arguments as Map)['open'] as bool);
    if (method == 'buddiesKept') return '[]' as T;
    if (method == 'prefs') return <String, String>{} as T;
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Android hears when chats cannot open and when a retry succeeds', () async {
    final previous = UsernameChats.app;
    final root = Directory.systemTemp.createTempSync('uplink-chat-status-');
    final busy = File('${root.path}/busy')..writeAsStringSync('not a directory');
    final phone = _Phone();
    final calls = OverlayCalls(phone, File('${busy.path}/username_chats.json'));
    addTearDown(() async {
      await calls.chats.close();
      await calls.chats.seat.end();
      UsernameChats.app = previous;
      root.deleteSync(recursive: true);
    });

    expect(await calls.load(), isFalse);
    expect(phone.status, [false]);
    busy.deleteSync();
    expect(await calls.load(), isTrue);
    expect(phone.status, [false, true]);
  });
}
