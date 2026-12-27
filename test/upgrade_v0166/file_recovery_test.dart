import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/standalone/overlay.dart';
import 'package:ghost_messaging/standalone/standalone.dart';

import '../support/version_before.dart';

class _Phone implements SmsCalls {
  bool unavailable = true;
  int writes = 0;
  String marks = '{"pinned:@other":42}';

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    switch (method) {
      case 'buddiesKept':
        return '[]' as T;
      case 'prefs':
        if (unavailable) throw PlatformException(code: 'unavailable');
        return {'chat_marks': marks} as T;
      case 'setPref':
        final change = arguments as Map;
        expect(change['key'], 'chat_marks');
        writes++;
        marks = change['value'] as String;
    }
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  File file(String name) => File('${root.path}/$name');
  List<File> aside(String name) => root.listSync().whereType<File>().where((f) => f.path.startsWith('${file(name).path}.unreadable-')).toList();
  DeskStore desk() => DeskStore(root, keychain: false);

  setUp(() {
    root = Directory.systemTemp.createTempSync('uplink-file-recovery-');
    final before = UsernameChats.app;
    addTearDown(() {
      UsernameChats.app = before;
      root.deleteSync(recursive: true);
    });
  });

  for (final damaged in {
    'empty': <int>[],
    'interrupted': utf8.encode('{"theme":"da'),
    'invalid UTF-8': [123, 34, 255, 34, 125],
  }.entries) {
    test('desktop keeps the ${damaged.key} preferences and opens with defaults', () async {
      final prefs = file('prefs.json')..writeAsBytesSync(damaged.value);
      final prior = file('prefs.json.unreadable-1')..writeAsStringSync('older');
      final store = desk();
      expect(await store.prefs(), isEmpty);
      expect(prefs.existsSync(), isFalse);
      final saved = aside('prefs.json').singleWhere((f) => f.path != prior.path);
      expect(saved.readAsBytesSync(), damaged.value);
      expect(prior.readAsStringSync(), 'older');
      await store.savePrefs({'theme': 'light'});
      expect(await desk().prefs(), {'theme': 'light'});
      expect(saved.readAsBytesSync(), damaged.value);
    });
  }

  for (final patch in {
    'invalid key': utf8.encode('{"base":"one","changes":{"fs_seen":"bad","theme":"light"}}'),
    'incomplete JSON': utf8.encode('{"base":"one","changes":'),
    'invalid UTF-8': [123, 255],
  }.entries) {
    test('desktop activity recovery preserves the snapshot and marks for ${patch.key}', () async {
      const base = '{"__uplink_activity_base_v1":"one","theme":"dark","fs_seen":"saved"}';
      const marks = '{"base":"one","changes":{"voice_read":"42"}}';
      final prefs = file('prefs.json')..writeAsStringSync(base);
      final read = file('prefs.marks.json')..writeAsStringSync(marks);
      final activity = file('prefs.activity.json')..writeAsBytesSync(patch.value);
      final older = file('prefs.activity.json.unreadable-1')..writeAsStringSync('older');
      const kept = {'theme': 'dark', 'fs_seen': 'saved', 'voice_read': '42'};
      expect(await desk().prefs(), kept);
      expect(activity.existsSync(), isFalse);
      final saved = aside('prefs.activity.json').singleWhere((f) => f.path != older.path);
      expect(saved.readAsBytesSync(), patch.value);
      expect(older.readAsStringSync(), 'older');
      expect(prefs.readAsStringSync(), base);
      expect(read.readAsStringSync(), marks);
      expect(aside('prefs.json'), isEmpty);
      final again = desk();
      expect(await again.prefs(), kept);
      final updated = {...kept, 'fs_seen': 'new'};
      await again.savePrefs(updated);
      expect(await desk().prefs(), updated);
      expect(saved.readAsBytesSync(), patch.value);
    });
  }

  test('desktop activity recovery never renames an unavailable overlay or a stale revision', () async {
    file('prefs.json').writeAsStringSync('{"__uplink_activity_base_v1":"one","theme":"dark"}');
    final blocked = Directory(file('prefs.activity.json').path)..createSync();
    await expectLater(desk().prefs(), throwsA(isA<FileSystemException>()));
    expect(blocked.existsSync(), isTrue);
    blocked.deleteSync();
    const stale = '{"base":"two","changes":{"fs_seen":"other"}}';
    file('prefs.activity.json').writeAsStringSync(stale);
    expect(await desk().prefs(), {'theme': 'dark'});
    expect(file('prefs.activity.json').readAsStringSync(), stale);
    expect(aside('prefs.activity.json'), isEmpty);
  });

  test('a desktop settings path that cannot be read still stops opening', () async {
    final blocked = Directory(file('prefs.json').path)..createSync();
    await expectLater(desk().prefs(), throwsA(isA<FileSystemException>()));
    expect(blocked.existsSync(), isTrue);
    expect(aside('prefs.json'), isEmpty);
  });

  test('standalone puts a large invalid UTF-8 record aside before any later save', () async {
    final bytes = utf8.encode(jsonEncode({'prefs': {'long': 'a' * (256 * 1024)}, 'buddies': '[]'}));
    bytes[256 * 1024] = 255;
    final record = file('standalone.json')..writeAsBytesSync(bytes);
    final calls = StandaloneCalls(root, keychain: false);
    addTearDown(() async {
      await calls.chats.close();
      calls.close();
      await calls.chats.seat.end();
    });
    await calls.loadAgain(tries: 1);
    expect(calls.chats.isOpen, isTrue);
    expect(await calls.invokeMethod<Map>('prefs'), isEmpty);
    final saved = aside('standalone.json').single;
    expect(saved.readAsBytesSync(), bytes);
    await calls.invokeMethod('setPref', {'key': 'theme', 'value': 'light'});
    await calls.flushed();
    expect(jsonDecode(record.readAsStringSync())['prefs']['theme'], 'light');
    expect(saved.readAsBytesSync(), bytes);
  });

  test('Android retries a failed preferences call before importing or rewriting chat marks', () async {
    final phone = _Phone();
    final old = VersionBefore()..say('@bee', 'kept', 1000);
    final fileBefore = old.record;
    final left = file('username_chats.json')..writeAsStringSync(fileBefore);
    final calls = OverlayCalls(phone, left);
    addTearDown(() async {
      await calls.chats.close();
      await calls.chats.seat.end();
    });
    expect(await calls.load(), isFalse);
    expect(calls.shut, isA<PlatformException>());
    expect(calls.chats.isOpen, isFalse);
    expect(file('username_chats.db').existsSync(), isFalse);
    expect(left.readAsStringSync(), fileBefore);
    expect(phone.writes, 0);

    phone.unavailable = false;
    expect(await calls.load(), isTrue);
    expect(calls.shut, isNull);
    expect(await wordsWith(calls.chats, '@bee'), ['kept']);
    await calls.chats.flag('muted', calls.chats.withAddress('@bee')!.id, true);
    await calls.flushed();
    expect(jsonDecode(phone.marks), {'pinned:@other': 42, 'muted:@bee': isPositive});
  });
}
