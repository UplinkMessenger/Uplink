import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/standalone/overlay.dart';

import '../support/version_before.dart';

class _Phone implements SmsCalls {
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method == 'buddiesKept') return '[]' as T;
    if (method == 'prefs') return <String, String>{} as T;
    return null;
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late File file;
  const id = OverlayCalls.base + 1;

  setUp(() {
    final before = Sms.calls, app = UsernameChats.app, noScreen = Sms.noScreen;
    final root = Directory.systemTemp.createTempSync('uplink-android-wake-');
    file = File('${root.path}/username_chats.json');
    // The form Android kept before the update, without a database beside it.
    file.writeAsStringSync(
      jsonEncode({
        'next': id + 2,
        'threads': [
          {
            'id': id,
            'a': '@bee',
            'm': 1000,
            'u': true,
            'rows': [
              {'i': id + 1, 'b': 'one', 't': 2000, 'o': false, 's': 'received'},
            ],
          },
        ],
      }),
    );
    Sms.noScreen = true;
    Sms.calls = _Phone();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
    addTearDown(() async {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      if (Sms.calls case final OverlayCalls calls) {
        await calls.chats.close();
        await calls.chats.seat.end();
      }
      Sms.calls = before;
      Sms.noScreen = noScreen;
      UsernameChats.app = app;
      root.deleteSync(recursive: true);
    });
  });

  test('Android opens a small pre-update history on the first wake without a screen', () async {
    final setup = overlaySetup(file: file);
    try {
      await setup.timeout(const Duration(seconds: 3));
      final opened = Sms.calls as OverlayCalls;
      expect(binding.lifecycleState, AppLifecycleState.detached);
      expect(await wordsWith(opened.chats, '@bee'), ['one']);
      expect(opened.chats.withAddress('@bee')!.id, id);
      expect(await opened.leftOver(), isFalse);
    } finally {
      // Let a start that waited for a screen finish before the fixture is removed.
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await setup;
    }
  });

  test('Android leaves a large pre-update history untouched until there is a screen', () async {
    // Pad valid JSON so this exercises the byte limit without a long SQLite import.
    file.writeAsStringSync(' ' * (4 * 1024 * 1024), mode: FileMode.append);
    final before = file.readAsStringSync();
    final setup = overlaySetup(file: file);
    try {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(Sms.calls, isA<_Phone>());
      expect(file.readAsStringSync(), before);
      expect(File('${file.parent.path}/username_chats.db').existsSync(), isFalse);
    } finally {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await setup;
    }
    final opened = Sms.calls as OverlayCalls;
    expect(await wordsWith(opened.chats, '@bee'), ['one']);
    expect(await opened.leftOver(), isFalse);
  });
}
