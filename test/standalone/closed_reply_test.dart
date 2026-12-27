import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/standalone/overlay.dart';
import 'package:uplink_core/uplink_core.dart' show ChatState, Turns;

class _Phone implements SmsCalls {
  var closed = true;
  var reads = 0;
  final failures = <Object?>[];

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method == 'prefs') {
      reads++;
      if (closed) throw const FileSystemException('Store unavailable');
      return <String, String>{} as T;
    }
    if (method == 'buddiesKept') return '[]' as T;
    if (method == 'chatReplyFailed') failures.add(arguments);
    return null;
  }
}

class _Overlay extends UsernameOverlay {
  _Overlay(super.inner, super.file);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const thread = UsernameOverlay.base + 17;
  late _Phone phone;
  late _Overlay calls;
  late List<String> offered;

  setUp(() async {
    final before = UsernameChats.app;
    final folder = Directory.systemTemp.createTempSync('uplink-closed-reply-');
    final file = File('${folder.path}/username_chats.json');
    file.writeAsStringSync(
      jsonEncode({
        'next': thread + 2,
        'threads': [
          {
            'id': thread,
            'a': '@river',
            'm': 1000,
            'u': true,
            'd': 'previous draft',
            'rows': [
              {'i': thread + 1, 'b': 'incoming', 't': 1000, 'o': false, 's': 'received'},
            ],
          },
        ],
      }),
    );
    phone = _Phone();
    calls = _Overlay(phone, file);
    offered = [];
    calls.chats.sendBy = (address, words) async {
      offered.add(words);
      return true;
    };
    addTearDown(() async {
      await calls.chats.close();
      await calls.chats.seat.end();
      UsernameChats.app = before;
      folder.deleteSync(recursive: true);
    });
  });

  Future<void> refusePreferences() async {
    expect(await calls.load(), isFalse);
    expect(calls.shut, isNotNull);
  }

  void noDraft() {
    final record = jsonDecode(calls.file.readAsStringSync()) as Map;
    ((record['threads'] as List).single as Map).remove('d');
    calls.file.writeAsStringSync(jsonEncode(record));
  }

  test('a reply with storage still shut reports failure without exposing words or sending later', () async {
    await refusePreferences();
    await calls.chatAction('reply', thread, '  only for River  ');
    expect(phone.failures, [
      {'thread': thread},
    ]);
    expect(phone.reads, 2);
    expect(offered, isEmpty);
    phone.closed = false;
    expect(await calls.load(), isTrue);
    expect(offered, isEmpty);
    expect(calls.chats[thread]!.draft, 'previous draft');
    final rows = await calls.chats.seat.running.chatRows(thread, 0);
    expect(rows, hasLength(2));
    expect(rows.first.state, ChatState.failed);
    expect(rows.first.body, 'only for River');
    expect(await calls.load(), isTrue);
    expect(await calls.chats.seat.running.chatRows(thread, 0), hasLength(2));
    expect(offered, isEmpty);
  });

  test('the unsent words reopen as a draft, with no action queued to send', () async {
    noDraft();
    await refusePreferences();
    await calls.chatAction('reply', thread, '  keep this  ');
    expect(await calls.load(), isFalse);
    phone.closed = false;
    expect(await calls.load(), isTrue);
    expect(calls.chats[thread]!.draft, 'keep this');
    expect(calls.chats[thread]!.unread, isTrue);
    expect(await calls.chats.seat.running.chatRows(thread, 0), hasLength(1));
    expect(offered, isEmpty);
  });

  test('a different account never inherits the reply', () async {
    noDraft();
    await refusePreferences();
    await calls.chatAction('reply', thread, 'stay private');
    // Only the identity label changes. No credentials are involved.
    await calls.chats.seat.running.signedIn('another');
    phone.closed = false;
    expect(await calls.load(), isTrue);
    expect(calls.chats[thread]!.draft, isNull);
    expect(await calls.chats.seat.running.chatRows(thread, 0), hasLength(1));
    expect(offered, isEmpty);
  });

  test('a reply succeeds after one reopen and is offered once', () async {
    await refusePreferences();
    phone.closed = false;
    await calls.chatAction('reply', thread, '  yes  ');
    expect(phone.reads, 2);
    expect(calls.chats[thread]!.unread, isFalse);
    expect(offered, ['yes']);
    expect(phone.failures, isEmpty);
  });

  test('unrelated ids, blank replies and unknown presses never open the store', () async {
    await refusePreferences();
    await calls.chatAction('reply', 7, 'for a text');
    await calls.chatAction('reply', thread, '  ');
    await calls.chatAction('another', thread, 'ignore');
    expect(phone.reads, 1);
    expect(phone.failures, isEmpty);
    expect(offered, isEmpty);
  });

  test('a simultaneous mark and mute share the same open', () async {
    await refusePreferences();
    phone.closed = false;
    await Future.wait([calls.chatAction('read', thread, ''), calls.chatAction('mute', thread, '')]);
    expect(phone.reads, 2);
    expect(calls.chats[thread]!.unread, isFalse);
    expect(calls.chats[thread]!.muted, isTrue);
    expect(phone.failures, isEmpty);
    expect(offered, isEmpty);
  });

  test('a reply also reports failure when the chat folder cannot open', () async {
    // A file where the directory should be, independent of preference reads.
    phone.closed = false;
    final blocked = _Overlay(phone, File('${calls.file.path}/username_chats.json'));
    addTearDown(() async {
      await blocked.chats.close();
      await blocked.chats.seat.end();
    });
    expect(await blocked.load(), isFalse);
    await blocked.chatAction('reply', thread, 'private');
    expect(phone.failures, [
      {'thread': thread},
    ]);
    expect(phone.reads, 0, reason: 'no preferences could be requested for the blocked path');
  });

  for (final action in ['read', 'mute']) {
    test('$action retries a closed store and acts on the recovered thread', () async {
      await refusePreferences();
      phone.closed = false;
      await calls.chatAction(action, thread, '');
      expect(phone.reads, 2);
      expect(calls.chats[thread]!.muted, action == 'mute');
      expect(calls.chats[thread]!.unread, action != 'read');
      expect(phone.failures, isEmpty);
      expect(offered, isEmpty);
    });
  }
}
