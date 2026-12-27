import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/desk_texts.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/standalone.dart';

import '../support/chat_words.dart';

/// The phone's side of the link, as a computer sees it: one conversation of texts, and every call it is asked kept.
class _Phone implements SmsCalls, CapableCalls {
  final asked = <String>[];

  @override
  Set<String> get caps => const {'sendPictures', 'handover'};

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    asked.add(method);
    final Object? answer = switch (method) {
      'conversations' => [
          {'id': 7, 'date': 1, 'snippet': 'See you at six', 'people': [{'address': '+15550100'}]},
        ],
      'conversationsPage' => {
          'items': [
            {'id': 7, 'date': 1, 'snippet': 'See you at six', 'people': [{'address': '+15550100'}]},
          ],
          'next': null,
        },
      'archivedCount' => 2,
      'e2eList' => [
          {'address': '+15550100'},
          {'address': '@phoneOnly'},
        ],
      'messages' => [
          {'id': 70, 'body': 'See you at six'},
        ],
      'threadFor' => 7,
      'update' => {'phase': 'idle'},
      _ => null,
    };
    return answer as T?;
  }
}

/// A computer of its own with a phone linked for its texts: everything is the computer's, and only the texts are the
/// phone's.
void main() {
  late Directory dir;
  late StandaloneCalls own;
  late _Phone phone;
  late DeskTexts calls;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('ghost-desk-texts');
    own = StandaloneCalls(dir, keychain: false);
    await own.load();
    phone = _Phone();
    calls = DeskTexts(own, phone);
  });
  tearDown(() async {
    // What was being written is let finish first.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await own.flushed();
    dir.deleteSync(recursive: true);
  });

  test('who this is, its choices and its friends are the computer\'s own, never asked of the phone', () async {
    final id = await calls.invokeMethod<Map>('netIdentity');
    expect(id?['id'], isNotEmpty);
    await calls.invokeMethod('setPref', {'key': 'me_username', 'value': 'matt'});
    expect((await own.invokeMethod<Map>('prefs'))?['me_username'], 'matt');
    expect((await calls.invokeMethod<Map>('prefs'))?['me_username'], 'matt');
    await calls.invokeMethod('buddiesKeep', {'json': '[]'});
    expect(await calls.invokeMethod('netSmsAvailable'), isFalse, reason: 'friends go over the internet, not as texts');
    expect(phone.asked, isEmpty);
  });

  test('the list is the phone\'s texts with the computer\'s own conversations, and each goes to the side that keeps it', () async {
    final notes = await calls.invokeMethod<int>('threadFor', {
      'addresses': ['@ann'],
    });
    own.chats.textIn('@ann', 'Coming tonight?', 2);
    expect(phone.asked, isEmpty, reason: 'a friend by username is the computer\'s');
    final list = await calls.invokeMethod<List>('conversations');
    expect(list!.map(_who), containsAll(['+15550100', '@ann']));
    final page = await calls.invokeMethod<Map>('conversationsPage', {'offset': 0});
    expect((page!['items'] as List).map(_who), containsAll(['+15550100', '@ann']));
    expect(await calls.invokeMethod('archivedCount'), 2);

    phone.asked.clear();
    expect(await calls.invokeMethod<List>('messages', {'thread': 7, 'limit': 20}), isNotEmpty);
    expect(phone.asked, ['messages'], reason: 'a conversation of texts is the phone\'s');
    phone.asked.clear();
    await calls.invokeMethod<List>('messages', {'thread': notes, 'limit': 20});
    await calls.invokeMethod('markRead', {'thread': notes});
    expect(phone.asked, isEmpty, reason: 'one kept here is the computer\'s');

    expect(
        await calls.invokeMethod<int>('threadFor', {
          'addresses': ['+15550100'],
        }),
        7);
    expect(phone.asked, ['threadFor'], reason: 'a number is the phone\'s to text');

    phone.asked.clear();
    await calls.invokeMethod('deleteThreads', {
      'threads': [7, notes],
    });
    expect(phone.asked, ['deleteThreads']);
    expect(own.chats.ownsThread(notes!), isFalse, reason: 'and the computer\'s own deleted here');
  });

  test('deleteMessage checks the stored row when no thread is supplied', () async {
    final id = await own.chats.textOut('@ann', 'Kept here');
    await calls.invokeMethod('deleteMessage', {'id': id, 'address': '+15550100'});
    expect(phone.asked, isEmpty, reason: 'the row was on this computer despite its stale address');

    await calls.invokeMethod('deleteMessage', {'id': id, 'address': '@ann'});
    await calls.invokeMethod('deleteMessage', {'id': 70});
    expect(phone.asked, ['deleteMessage', 'deleteMessage'], reason: 'the deleted row no longer belongs to this computer');
  });

  test('what only the phone does is asked of it; where it stands says texts are here', () async {
    expect(await calls.invokeMethod<Map>('update'), {'phase': 'idle'});
    await calls.invokeMethod('ownNumber');
    expect(phone.asked, ['update', 'ownNumber']);
    final status = await calls.invokeMethod<Map>('status');
    expect(status?['sms'], isTrue);
    expect(calls.caps, contains('sendPictures'));
  });

  test('the phone contributes number records and cannot deliver username messages', () async {
    expect(await calls.invokeMethod<List>('netSmsDrain'), isEmpty);
    expect(phone.asked, isEmpty);
    final peers = await calls.invokeMethod<List>('e2eList');
    final addresses = peers!.map((e) => (e as Map)['address']);
    expect(addresses, contains('+15550100'));
    expect(addresses, isNot(contains('@phoneOnly')));
    expect(phone.asked, ['e2eList']);
  });

  test('an offline page keeps local conversations only on the first page', () async {
    final away = DeskTexts(own, _Away());
    own.chats.textIn('@ann', 'Coming tonight?', 2);
    final first = await away.invokeMethod<Map>('conversationsPage');
    expect((first!['items'] as List).map(_who), ['@ann']);
    expect(first['next'], isNull);
    final rest = await away.invokeMethod<Map>('conversationsPage', {'offset': 2});
    expect(rest, {'items': [], 'next': null});
  });

  test('a list goes on without the texts where the phone can\'t be reached', () async {
    final away = DeskTexts(own, _Away());
    own.chats.textIn('@ann', 'Coming tonight?', 2);
    expect((await away.invokeMethod<List>('conversations'))!.map(_who), ['@ann']);
    expect(await away.invokeMethod('archivedCount'), 0);
  });
}

/// Who a conversation in a list is with: its first person's address.
String _who(Object? c) => '${(((c as Map)['people'] as List).first as Map)['address']}';

/// A phone that can't be reached.
class _Away implements SmsCalls {
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async => throw StateError('Your phone isn\'t reachable');
}
