import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/td_json.dart';
import 'package:ghost_messaging/inbox/telegram.dart';

import 'map_helper.dart';

/// TDLib as these tests have it: what Telegram (lib/inbox/telegram.dart) sends is kept, and each test says what TDLib
/// answers. Requests that carry an "@extra" are answered by [answer], with the same "@extra".
class FakeTd {
  final sent = <Map<String, Object?>>[];
  final _in = StreamController<Map<String, Object?>>.broadcast();
  Map<String, Object?>? Function(Map<String, Object?> request) answer = (_) => {'@type': 'ok'};

  /// It as the app speaks to it.
  late final HelperLink lines = _Client(this).lines;

  void say(Map<String, Object?> m) => _in.add(m);
  void auth(String state, [Map<String, Object?> more = const {}]) => say({'@type': 'updateAuthorizationState', 'authorization_state': {'@type': state, ...more}});

  void _asked(Map<String, Object?> request) {
    sent.add(request);
    final extra = request['@extra'];
    if (extra == null) return;
    final a = answer(request);
    if (a != null) scheduleMicrotask(() => _in.add({...a, '@extra': extra}));
  }

  Iterable<String> get types => sent.map((r) => r['@type'] as String);
}

/// A Telegram signed in through [td], as user 1, with a private chat with Jo (user and chat 42).
Future<Telegram> signedInTo(FakeTd td) async {
  final answer = td.answer;
  td.answer = (r) => switch (r['@type']) {
    'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Matt'},
    'loadChats' => {'@type': 'error', 'code': 404, 'message': 'Not Found'},
    _ => answer(r),
  };
  final tg = Telegram(apiId: 1, apiHash: 'h', folder: '/tmp/tg', link: () async => td.lines)..listStore = AppState();
  addTearDown(tg.dispose);
  await tg.start(AppState());
  await tg.begin();
  td.auth('authorizationStateReady');
  td.say({'@type': 'updateUser', 'user': {'id': 42, 'first_name': 'Jo', 'type': {'@type': 'userTypeRegular'}}});
  td.say({
    '@type': 'updateNewChat',
    'chat': {
      'id': 42, 'title': 'Jo', 'type': {'@type': 'chatTypePrivate', 'user_id': 42},
      'positions': [{'list': {'@type': 'chatListMain'}, 'order': '42'}],
    },
  });
  await settle();
  return tg;
}

class _Client with MapHelper {
  _Client(this._td);
  final FakeTd _td;

  @override
  Stream<Map<String, Object?>> get heard => _td._in.stream;
  @override
  void say(Map<String, Object?> line) => _td._asked(line);
  @override
  Future<void> close() async {}
}

Map<String, Object?> _read(String line) => jsonDecode(line) as Map<String, Object?>;

Future<void> settle() async {
  for (var i = 0; i < 6; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
  });

  testWidgets('the initial import batches list listeners, keeps reads current and drains the last page', (tester) async {
    final td = FakeTd();
    final tg = Telegram(apiId: 1, apiHash: 'test', link: () async => td.lines);
    addTearDown(tg.dispose);
    td.answer = (r) => r['@type'] == 'loadChats' ? null : {'@type': 'ok'};
    await tg.start(AppState());
    await tg.begin();
    td.auth('authorizationStateReady');
    await tester.pump();
    var updates = 0;
    tg.addListener(() { updates++; tg.chats; });
    void add(int id) => td.say({
      '@type': 'updateNewChat',
      'chat': {
        'id': id, 'title': 'Chat $id', 'type': {'@type': 'chatTypePrivate', 'user_id': id},
        'positions': [{'list': {'@type': 'chatListMain'}, 'order': '$id'}],
      },
    });
    for (var i = 1; i <= 100; i++) { add(i); }
    await tester.pump();
    expect(updates, 0);
    expect(tg.chats, hasLength(100));
    await tester.pump(const Duration(milliseconds: 40));
    expect(updates, 1);
    add(101);
    for (var page = 0; page < 2; page++) {
      final call = td.sent.lastWhere((r) => r['@type'] == 'loadChats');
      td.say({'@type': 'error', 'code': 404, '@extra': call['@extra']});
      await tester.pump();
    }
    expect(updates, 2);
    expect(tg.chats, hasLength(101));
    add(102);
    await tester.pump();
    expect(updates, 3);
    await tester.pump(const Duration(milliseconds: 100));
    expect(updates, 3);
  });

  test('without an app id this build has no Telegram', () async {
    final tg = Telegram(apiId: 0, apiHash: '', link: () async => FakeTd().lines);
    await tg.start(AppState());
    expect(tg.state, InboxState.unavailable);
    expect(tg.configured, isFalse);
  });

  test('TDLib is not loaded until someone starts signing in', () async {
    var made = 0;
    final tg = Telegram(apiId: 1, apiHash: 'h', folder: '/tmp/x', link: () async {
      made++;
      return FakeTd().lines;
    });
    await tg.start(AppState());
    expect(tg.state, InboxState.signedOut);
    expect(made, 0);
  });

  test('signs in by number, code and two-step password, then lists the chats it can write in', () async {
    final td = FakeTd();
    final app = AppState();
    final tg = Telegram(apiId: 12345, apiHash: 'hash', folder: '/tmp/tg', link: () async => td.lines);
    await tg.start(app);
    await tg.begin();
    expect(app.flag('tg_used', fallback: false), isTrue);
    await settle();
    expect(td.types, contains('getAuthorizationState'));

    td.auth('authorizationStateWaitTdlibParameters');
    await settle();
    final params = td.sent.firstWhere((r) => r['@type'] == 'setTdlibParameters');
    expect(params['api_id'], 12345);
    expect(params['database_directory'], '/tmp/tg/db');
    expect(params['use_secret_chats'], false);

    td.auth('authorizationStateWaitPhoneNumber');
    await settle();
    expect(tg.state, InboxState.signingIn);
    expect(tg.step, InboxStep.phone);

    td.answer = (r) => r['@type'] == 'setAuthenticationPhoneNumber' && r['phone_number'] == '+15550100199' ? {'@type': 'ok'} : {'@type': 'error', 'code': 400, 'message': 'PHONE_NUMBER_INVALID'};
    await tg.sendPhone('12');
    expect(tg.error, contains('country code'));
    await tg.sendPhone(' +15550100199 ');
    expect(tg.error, isNull);

    td.auth('authorizationStateWaitCode', {
      'code_info': {'phone_number': '+15550100199', 'type': {'@type': 'authenticationCodeTypeTelegramMessage', 'length': 5}},
    });
    await settle();
    expect(tg.step, InboxStep.code);
    expect(tg.codeWhere, 'your Telegram app on another device');
    expect(tg.codeDigits, 5);

    td.answer = (r) => {'@type': 'ok'};
    await tg.sendCode('12345');
    td.auth('authorizationStateWaitPassword', {'password_hint': 'dog'});
    await settle();
    expect(tg.step, InboxStep.password);
    expect(tg.passwordHint, 'dog');
    expect(tg.codeDigits, isNull);

    td.answer = (r) => switch (r['@type']) {
          'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Matt', 'last_name': '', 'usernames': {'active_usernames': ['matt']}},
          _ => {'@type': 'ok'},
        };
    await tg.sendPassword('hunter2');
    td.auth('authorizationStateReady');
    await settle();
    await settle();
    expect(tg.state, InboxState.ready);
    expect(tg.account, '@matt');
    expect(td.types, contains('loadChats'));

    // Three chats: a person, a group, and a broadcast channel (shown as read-only unless the account may post).
    td.say({'@type': 'updateUser', 'user': {'id': 7, 'first_name': 'Jo', 'last_name': 'Park'}});
    for (final (id, title, type, order) in [
      (10, 'Jo Park', {'@type': 'chatTypePrivate', 'user_id': 7}, '300'),
      (20, 'Weekend crew', {'@type': 'chatTypeBasicGroup', 'basic_group_id': 2}, '200'),
      (30, 'News', {'@type': 'chatTypeSupergroup', 'supergroup_id': 3, 'is_channel': true}, '400'),
    ]) {
      td.say({
        '@type': 'updateNewChat',
        'chat': {
          'id': id,
          'title': title,
          'type': type,
          'unread_count': id == 10 ? 2 : 0,
          'positions': [
            {'list': {'@type': 'chatListMain'}, 'order': order},
          ],
          'last_message': {'id': 1, 'chat_id': id, 'is_outgoing': false, 'date': 1763200000, 'content': {'@type': 'messageText', 'text': {'text': 'hi from $title'}}},
        },
      });
    }
    await settle();
    expect(tg.chats.map((c) => c.title).toSet(), {'Jo Park', 'Weekend crew', 'News'});
    expect(tg.chatById('10')!.unread, 2);
    expect(tg.chatById('20')!.group, isTrue);
    expect(tg.chatById('20')!.channel, isFalse);
    expect(tg.chatById('20')!.canSend, isTrue);
    final channel = tg.chatById('30')!;
    expect((channel.group, channel.channel, channel.canSend, channel.adminsWrite), (true, true, false, true));
    expect(tg.unreadChats, 1);

    // An admin with posting rights can post in the channel while adminsWrite stays true.
    td.say({
      '@type': 'updateSupergroup',
      'supergroup': {
        'id': 3,
        'is_channel': true,
        'status': {'@type': 'chatMemberStatusAdministrator', 'rights': {'can_post_messages': true}},
      },
    });
    await settle();
    expect((tg.chatById('30')!.canSend, tg.chatById('30')!.adminsWrite), (true, true));
    tg.dispose();
  });

  test('every chat is loaded, the newest first, each with its picture once brought down', () async {
    final td = FakeTd();
    var loads = 0;
    td.answer = (r) => switch (r['@type']) {
          'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Matt'},
          // Three lots of chats, then none left.
          'loadChats' when (r['chat_list'] as Map)['@type'] == 'chatListMain' => ++loads <= 3 ? {'@type': 'ok'} : {'@type': 'error', 'code': 404, 'message': 'Not Found'},
          'loadChats' => {'@type': 'error', 'code': 404, 'message': 'Not Found'},
          _ => {'@type': 'ok'},
        };
    final tg = Telegram(apiId: 12345, apiHash: 'hash', folder: '/tmp/tg', link: () async => td.lines);
    await tg.start(AppState());
    await tg.begin();
    td.auth('authorizationStateReady');
    for (var i = 0; i < 12; i++) {
      await settle();
    }
    final lists = [for (final r in td.sent) if (r['@type'] == 'loadChats') (r['chat_list'] as Map)['@type']];
    expect(lists.where((l) => l == 'chatListMain').length, 4, reason: 'asked again until there were no more');
    expect(lists, contains('chatListArchive'), reason: 'and the archive');

    Map<String, Object?> chat(int id, String title, int date, String order, {Map<String, Object?>? small}) => {
          '@type': 'updateNewChat',
          'chat': {
            'id': id,
            'title': title,
            'type': {'@type': 'chatTypePrivate', 'user_id': id},
            'positions': [
              {'list': {'@type': 'chatListMain'}, 'order': order},
            ],
            'photo': ?(small == null ? null : {'small': small}),
            'last_message': {'id': 1, 'chat_id': id, 'is_outgoing': false, 'date': date, 'content': {'@type': 'messageText', 'text': {'text': 'hi'}}},
          },
        };
    // A pinned chat (the highest order) that is old, and a newer one with a picture not yet brought down.
    td.say(chat(10, 'Old but pinned', 1700000000, '900'));
    td.say(chat(20, 'Jo Park', 1763200000, '100', small: {'id': 55, 'local': {'path': '', 'is_downloading_completed': false}}));
    await settle();
    expect(tg.chats.map((c) => c.title), ['Jo Park', 'Old but pinned'], reason: 'the newest first, as among the texts');
    expect(tg.chats.first.avatar, isNull);
    final asked = td.sent.where((r) => r['@type'] == 'downloadFile').toList();
    expect(asked.single['file_id'], 55);

    td.say({'@type': 'updateFile', 'file': {'id': 55, 'local': {'path': '/data/tg/photos/55.jpg', 'is_downloading_completed': true}}});
    await settle();
    expect(tg.chats.first.avatar, '/data/tg/photos/55.jpg');
    expect(td.sent.where((r) => r['@type'] == 'downloadFile').length, 1, reason: 'asked for once');
    tg.dispose();
  });

  test('archiving and deleting go to Telegram itself', () async {
    final td = FakeTd();
    td.answer = (r) => r['@type'] == 'getMe' ? {'@type': 'user', 'id': 1, 'first_name': 'Matt'} : (r['@type'] == 'loadChats' ? {'@type': 'error', 'code': 404, 'message': 'Not Found'} : {'@type': 'ok'});
    final tg = Telegram(apiId: 12345, apiHash: 'hash', folder: '/tmp/tg', link: () async => td.lines);
    await tg.start(AppState());
    await tg.begin();
    td.auth('authorizationStateReady');
    for (var i = 0; i < 6; i++) {
      await settle();
    }
    Map<String, Object?> chat(int id, String title, String list, {Map<String, Object?> type = const {'@type': 'chatTypePrivate', 'user_id': 7}}) => {
          '@type': 'updateNewChat',
          'chat': {
            'id': id, 'title': title, 'type': type,
            'positions': [
              {'list': {'@type': list}, 'order': '5'},
            ],
            'last_message': {'id': 1, 'chat_id': id, 'is_outgoing': false, 'date': 1763200000, 'content': {'@type': 'messageText', 'text': {'text': 'hi'}}},
          },
        };
    td.say(chat(10, 'Jo Park', 'chatListMain'));
    td.say(chat(20, 'Old crew', 'chatListArchive', type: const {'@type': 'chatTypeBasicGroup', 'basic_group_id': 2}));
    await settle();
    expect(tg.chats.map((c) => c.title), ['Jo Park']);
    expect(tg.archivedChats.map((c) => c.title), ['Old crew'], reason: 'Telegram\'s archive is Uplink\'s Archived');

    await tg.archive('10', true);
    final add = td.sent.lastWhere((r) => r['@type'] == 'addChatToList');
    expect(add['chat_id'], 10);
    expect((add['chat_list'] as Map)['@type'], 'chatListArchive');

    await tg.deleteChat('20');
    expect(td.types, containsAllInOrder(['leaveChat', 'deleteChatHistory']), reason: 'a group is left, then its history goes');
    final del = td.sent.lastWhere((r) => r['@type'] == 'deleteChatHistory');
    expect(del['remove_from_chat_list'], true);
    expect(del['revoke'], false);
    expect(tg.archivedChats, isEmpty);

    // A message: for this account, or for everyone where Telegram allows it.
    td.say({'@type': 'updateNewMessage', 'message': {'id': 77, 'chat_id': 10, 'is_outgoing': true, 'date': 1763200100, 'can_be_deleted_for_all_users': true, 'content': {'@type': 'messageText', 'text': {'text': 'oops'}}}});
    await settle();
    final oops = tg.messagesOf('10').single;
    expect(tg.topicAccountFor('10', oops.id), '1');
    td.say({'@type': 'updateChatMessageAutoDeleteTime', 'chat_id': 10, 'message_auto_delete_time': 600});
    await settle();
    expect(tg.topicAccountFor('10', oops.id), isNull);
    td.say({'@type': 'updateChatMessageAutoDeleteTime', 'chat_id': 10, 'message_auto_delete_time': 0});
    await settle();
    expect(tg.topicAccountFor('10', oops.id), '1');
    expect(tg.canDeleteForEveryone('10', oops), isTrue);
    await tg.deleteMessage('10', '77', forEveryone: true);
    final dm = td.sent.lastWhere((r) => r['@type'] == 'deleteMessages');
    expect(dm['message_ids'], [77]);
    expect(dm['revoke'], true);
    expect(tg.messagesOf('10'), isEmpty);

    // Things that happened rather than things said, and kinds Uplink doesn't draw: words for each, not "Message".
    td.say({'@type': 'updateUser', 'user': {'id': 41, 'first_name': 'Esther'}});
    td.say({'@type': 'updateUser', 'user': {'id': 42, 'first_name': 'Robin'}});
    var n = 100;
    void say(int? from, Map<String, Object?> content) => td.say({'@type': 'updateNewMessage', 'message': {'id': n++, 'chat_id': 10, 'is_outgoing': false, 'date': 1763200200, if (from != null) 'sender_id': {'@type': 'messageSenderUser', 'user_id': from}, 'content': content}});
    say(41, {'@type': 'messageChatJoinByLink'});
    say(42, {'@type': 'messageChatAddMembers', 'member_user_ids': [42]});
    say(41, {'@type': 'messageChatAddMembers', 'member_user_ids': [42]});
    say(42, {'@type': 'messageChatDeleteMember', 'user_id': 42});
    say(41, {'@type': 'messagePinMessage', 'message_id': 5});
    say(41, {'@type': 'messageDice', 'emoji': '🎯', 'value': 3});
    say(41, {'@type': 'messageSomethingNew'});
    await settle();
    final seen = {for (final m in tg.messagesOf('10')) m.text: m.event};
    expect(seen, {
      'Esther joined with an invite link': true,
      'Robin joined the group': true,
      'Esther added Robin': true,
      'Robin left the group': true,
      'Esther pinned a message': true,
      '🎯': false,
      'A kind of message Uplink can\'t show yet: open Telegram to see it': false,
    });
    expect(tg.messagesOf('10').map((m) => m.text), isNot(contains('Message')));
    // Posted as a chat, not a person (an admin as the group itself): by that chat's name.
    td.say({'@type': 'updateNewChat', 'chat': {'id': -30, 'title': 'Weekend crew', 'type': {'@type': 'chatTypeBasicGroup', 'basic_group_id': 3}}});
    td.say({'@type': 'updateNewMessage', 'message': {'id': n++, 'chat_id': 10, 'is_outgoing': false, 'date': 1763200201, 'sender_id': {'@type': 'messageSenderChat', 'chat_id': -30}, 'content': {'@type': 'messageText', 'text': {'text': 'from the group'}}}});
    await settle();
    final posted = tg.messagesOf('10').last;
    expect((posted.text, posted.sender, posted.senderId), ('from the group', 'Weekend crew', ''));
    tg.dispose();
  });

  test('pictures, videos and files come in and are brought down; files go out as what they are', () async {
    final td = FakeTd();
    var sentId = 500;
    td.answer = (r) => switch (r['@type']) {
          'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Matt'},
          'loadChats' => {'@type': 'error', 'code': 404, 'message': 'Not Found'},
          'sendMessage' => {'@type': 'message', 'id': ++sentId, 'chat_id': r['chat_id'], 'is_outgoing': true, 'date': 1763200200, 'content': {'@type': 'messageText', 'text': {'text': ''}}},
          _ => {'@type': 'ok'},
        };
    final tg = Telegram(apiId: 12345, apiHash: 'hash', folder: '/tmp/tg', link: () async => td.lines);
    await tg.start(AppState());
    await tg.begin();
    td.auth('authorizationStateReady');
    for (var i = 0; i < 6; i++) {
      await settle();
    }
    Map<String, Object?> file(int id, {String path = '', bool done = false}) => {'id': id, 'size': 2048, 'local': {'path': path, 'is_downloading_completed': done}};
    td.say({
      '@type': 'updateNewMessage',
      'message': {
        'id': 1, 'chat_id': 10, 'is_outgoing': false, 'date': 1763200000,
        'content': {
          '@type': 'messagePhoto',
          'caption': {'text': 'the view'},
          'photo': {'sizes': [
            {'type': 's', 'width': 90, 'height': 60, 'photo': file(1)},
            {'type': 'x', 'width': 800, 'height': 600, 'photo': file(2)},
            {'type': 'w', 'width': 2560, 'height': 1920, 'photo': file(3)},
          ]},
        },
      },
    });
    td.say({
      '@type': 'updateNewMessage',
      'message': {
        'id': 2, 'chat_id': 10, 'is_outgoing': false, 'date': 1763200010,
        'content': {'@type': 'messageDocument', 'caption': {'text': ''}, 'document': {'file_name': 'menu.pdf', 'document': file(9, path: '/tg/menu.pdf', done: true)}},
      },
    });
    await settle();
    final photo = tg.messagesOf('10').first;
    expect(photo.text, 'the view', reason: 'its words are its caption');
    expect(photo.media.single.kind, 'photo');
    expect(photo.media.single.path, isNull);
    tg.wantFile(photo.media.single.fileId);
    tg.wantFile(photo.media.single.fileId);
    while (!td.types.contains('downloadFile')) {
      await settle();
    }
    // The largest no wider than 1280.
    expect(td.sent.where((r) => r['@type'] == 'downloadFile' && r['file_id'] == 2).length, 1, reason: 'asked for once');
    td.say({'@type': 'updateFile', 'file': file(2, path: '/tg/photos/2.jpg', done: true)});
    await settle();
    expect(tg.messagesOf('10').first.media.single.path, '/tg/photos/2.jpg');
    final doc = tg.messagesOf('10').last.media.single;
    expect((doc.kind, doc.name, doc.path), ('file', 'menu.pdf', '/tg/menu.pdf'));
    expect(await tg.fileOf(doc.fileId), '/tg/menu.pdf');

    await tg.sendFiles('10', ['/cache/beach.jpg', '/cache/clip.mp4', '/cache/notes.pdf'], caption: 'from today');
    final went = [for (final r in td.sent) if (r['@type'] == 'sendMessage') r['input_message_content'] as Map];
    expect(went.map((c) => c['@type']), ['inputMessagePhoto', 'inputMessageVideo', 'inputMessageDocument']);
    expect((went.first['photo'] as Map)['path'], '/cache/beach.jpg');
    expect(went.first.containsKey('caption'), isFalse);
    expect(((went.last['caption'] as Map)['text']), 'from today', reason: 'the words go with the last');
    await tg.sendFiles('10', ['/cache/voice.m4a'], voice: true);
    final voice = td.sent.lastWhere((r) => r['@type'] == 'sendMessage')['input_message_content'] as Map;
    expect((voice['@type'], voice['title']), ('inputMessageAudio', 'Voice message'));

    // A sticker is a sticker both ways, drawn with no bubble.
    td.say({
      '@type': 'updateNewMessage',
      'message': {
        'id': 3, 'chat_id': 10, 'is_outgoing': false, 'date': 1763200020,
        'content': {'@type': 'messageSticker', 'sticker': {'width': 512, 'height': 512, 'emoji': '😂', 'format': {'@type': 'stickerFormatWebp'}, 'sticker': file(11)}},
      },
    });
    await settle();
    expect(tg.messagesOf('10').firstWhere((m) => m.id == '3').media.single.kind, 'sticker');
    await tg.sendFiles('10', ['/cache/ghost-sticker/01.webp'], sticker: true);
    final stuck = td.sent.lastWhere((r) => r['@type'] == 'sendMessage')['input_message_content'] as Map;
    expect((stuck['@type'], (stuck['sticker'] as Map)['path']), ('inputMessageSticker', '/cache/ghost-sticker/01.webp'));
    await tg.sendFiles('10', ['/cache/ghost-sticker/01.png'], sticker: true);
    final png = td.sent.lastWhere((r) => r['@type'] == 'sendMessage')['input_message_content'] as Map;
    expect(png['@type'], 'inputMessagePhoto', reason: 'Telegram takes WEBP for a sticker; another picture goes as one');
    tg.dispose();
  });

  test('a stranger who wrote first, and an account Telegram marks a scam, are told to the list; mark read needs no open chat', () async {
    final td = FakeTd();
    td.answer = (r) => r['@type'] == 'getMe' ? {'@type': 'user', 'id': 1, 'first_name': 'Matt'} : (r['@type'] == 'loadChats' ? {'@type': 'error', 'code': 404, 'message': 'Not Found'} : {'@type': 'ok'});
    final tg = Telegram(apiId: 12345, apiHash: 'hash', folder: '/tmp/tg', link: () async => td.lines);
    await tg.start(AppState());
    await tg.begin();
    td.auth('authorizationStateReady');
    for (var i = 0; i < 6; i++) {
      await settle();
    }
    td.say({'@type': 'updateUser', 'user': {'id': 7, 'first_name': 'Ana', 'is_contact': false}});
    td.say({'@type': 'updateUser', 'user': {'id': 8, 'first_name': 'Support', 'is_contact': false, 'verification_status': {'is_scam': true}}});
    td.say({'@type': 'updateUser', 'user': {'id': 9, 'first_name': 'Jo', 'is_contact': true}});
    for (final (id, user, bar) in [(10, 7, 'chatActionBarReportSpam'), (20, 8, null), (30, 9, null)]) {
      td.say({
        '@type': 'updateNewChat',
        'chat': {
          'id': id, 'title': 'chat $id', 'type': {'@type': 'chatTypePrivate', 'user_id': user}, 'unread_count': 3,
          'action_bar': ?(bar == null ? null : {'@type': bar}),
          'positions': [
            {'list': {'@type': 'chatListMain'}, 'order': '$id'},
          ],
          'last_message': {'id': 55, 'chat_id': id, 'is_outgoing': false, 'date': 1763200000 + id, 'content': {'@type': 'messageText', 'text': {'text': 'hi'}}},
        },
      });
    }
    await settle();
    final by = {for (final c in tg.chats) c.id: c};
    expect(by['10']!.stranger, isTrue);
    expect(by['20']!.flag, 'Telegram marks this account as a scam');
    expect((by['30']!.stranger, by['30']!.flag), (false, null));
    await tg.markRead('30');
    final viewed = td.sent.lastWhere((r) => r['@type'] == 'viewMessages');
    expect(viewed['message_ids'], [55], reason: 'its newest message reads the chat that was never opened');
    expect(tg.chats.firstWhere((c) => c.id == '30').unread, 0);
    tg.dispose();
  });

  test('a chat\'s messages, a reply sent and confirmed, and reading it', () async {
    final td = FakeTd();
    final tg = Telegram(apiId: 1, apiHash: 'h', folder: '/tmp/tg', link: () async => td.lines);
    await tg.start(AppState());
    await tg.begin();
    td.auth('authorizationStateReady');
    await settle();
    td.say({'@type': 'updateUser', 'user': {'id': 7, 'first_name': 'Jo'}});
    td.say({
      '@type': 'updateNewChat',
      'chat': {
        'id': 10,
        'title': 'Jo',
        'unread_count': 2,
        'type': {'@type': 'chatTypePrivate', 'user_id': 7},
        'positions': [
          {'list': {'@type': 'chatListMain'}, 'order': '5'},
        ],
      },
    });
    Map<String, Object?> msg(int id, String text, {bool out = false, int date = 1763200000, Map<String, Object?>? content}) => {
          '@type': 'message',
          'id': id,
          'chat_id': 10,
          'is_outgoing': out,
          'date': date,
          'sender_id': {'@type': 'messageSenderUser', 'user_id': out ? 1 : 7},
          'content': content ?? {'@type': 'messageText', 'text': {'@type': 'formattedText', 'text': text}},
        };
    var history = 0;
    td.answer = (r) {
      if (r['@type'] == 'getChatHistory') {
        // First a single message, as TDLib does, then the ones before it, then nothing.
        history++;
        return switch (history) {
          1 => {'@type': 'messages', 'messages': [msg(3, 'and you?', date: 1763200300)]},
          2 => {'@type': 'messages', 'messages': [msg(2, '', date: 1763200200, content: {'@type': 'messagePhoto', 'caption': {'text': 'the view'}}), msg(1, 'hi', out: true, date: 1763200100)]},
          _ => {'@type': 'messages', 'messages': []},
        };
      }
      if (r['@type'] == 'sendMessage') {
        return {...msg(99, ((r['input_message_content'] as Map)['text'] as Map)['text'] as String, out: true, date: 1763200400), 'sending_state': {'@type': 'messageSendingStatePending'}};
      }
      return {'@type': 'ok'};
    };
    tg.watching = '10';
    await settle();
    expect(td.sent.last, allOf(containsPair('@type', 'openChat'), containsPair('chat_id', 10)));
    await tg.load('10');
    expect(tg.messagesOf('10').map((m) => m.text), ['hi', 'Photo: the view', 'and you?']);
    expect(tg.messagesOf('10').first.mine, isTrue);
    expect(tg.hasOlder('10'), isFalse);

    await tg.send('10', 'all good');
    expect(tg.messagesOf('10').last.state, 'sending');
    td.say({'@type': 'updateMessageSendSucceeded', 'old_message_id': 99, 'message': msg(100, 'all good', out: true, date: 1763200401)});
    await settle();
    expect(tg.messagesOf('10').where((m) => m.text == 'all good').single.state, 'sent');
    expect(tg.messagesOf('10').last.id, '100');

    await tg.markRead('10');
    final viewed = td.sent.lastWhere((r) => r['@type'] == 'viewMessages');
    expect(viewed['message_ids'], [2, 3]);

    tg.watching = null;
    await settle();
    expect(td.sent.last, allOf(containsPair('@type', 'closeChat'), containsPair('chat_id', 10)));

    // Something new arrives while the list is open.
    td.say({'@type': 'updateNewMessage', 'message': msg(101, 'great', date: 1763200500)});
    await settle();
    expect(tg.messagesOf('10').last.text, 'great');
    tg.dispose();
  });

  test('signing out logs out of Telegram and forgets the chats', () async {
    final td = FakeTd();
    final app = AppState();
    final tg = Telegram(apiId: 1, apiHash: 'h', folder: '/tmp/tg', link: () async => td.lines);
    await tg.start(app);
    await tg.begin();
    td.auth('authorizationStateReady');
    await settle();
    await tg.signOut();
    expect(td.types, contains('logOut'));
    expect(tg.state, InboxState.signedOut);
    expect(tg.chats, isEmpty);
    expect(app.flag('tg_used', fallback: false), isFalse);
    tg.dispose();
  });

  test('errors in plain words', () async {
    final td = FakeTd();
    final tg = await signedInTo(td);
    Future<String> saidFor(String error) async {
      td.answer = (_) => {'@type': 'error', 'code': 400, 'message': error};
      return tg.react('42', '7', '👍').then((_) => '', onError: (Object e) => (e as StateError).message);
    }

    expect(await saidFor('CHAT_WRITE_FORBIDDEN'), 'You can\'t write in this chat.');
    expect(await saidFor('FLOOD_WAIT_30'), contains('wait'));
    expect(await saidFor('SOMETHING_NEW'), 'SOMETHING_NEW');
  });

  // The real library (tool/build/build-tdlib.sh mac), where it has been built: TDLib starts in this process and asks for
  // its parameters, which is the first thing a new client always says.
  final lib = File('build/tdlib/mac/libtdjson.dylib');
  test('TDLib itself answers through td_json.dart', () async {
    final td = await TdJson.start();
    expect(td, isNotNull);
    final first = td!.heard.map(_read).firstWhere((m) => m['@type'] == 'updateAuthorizationState');
    td.say(jsonEncode({'@type': 'getAuthorizationState', '@extra': 'x'}));
    final state = await first.timeout(const Duration(seconds: 20));
    expect((state['authorization_state'] as Map)['@type'], 'authorizationStateWaitTdlibParameters');
    await td.close();
  }, skip: Platform.isMacOS && lib.existsSync() ? false : 'TDLib is not built on this computer (sh tool/build/build-tdlib.sh mac)');

  // Two clients at once (a sign-out and a new sign-in overlap): TDLib aborts the process if td_receive is ever called
  // from two threads, so both must be served by the one receiving isolate, each getting only its own.
  test('two TDLib clients share the one receiver', () async {
    final a = (await TdJson.start())!, b = (await TdJson.start())!;
    Future<String> stateOf(TdJson td, String extra) async {
      final got = td.heard.map(_read).firstWhere((m) => m['@extra'] == extra);
      td.say(jsonEncode({'@type': 'getAuthorizationState', '@extra': extra}));
      return ((await got.timeout(const Duration(seconds: 20)))['@type']) as String;
    }

    expect(await Future.wait([stateOf(a, 'a'), stateOf(b, 'b')]), ['authorizationStateWaitTdlibParameters', 'authorizationStateWaitTdlibParameters']);
    await Future.wait([a.close(), b.close()]);
  }, skip: Platform.isMacOS && lib.existsSync() ? false : 'TDLib is not built on this computer (sh tool/build/build-tdlib.sh mac)');

  test('a Telegram direct contact uses the private user named by the chat', () async {
    final td = FakeTd(), tg = await signedInTo(td);
    td.say({
      '@type': 'updateUser',
      'user': {
        'id': 42, 'first_name': 'Jo', 'phone_number': '15550102',
        'usernames': {'active_usernames': ['jo']},
        'type': {'@type': 'userTypeRegular'},
      },
    });
    for (final (id, kind, who) in [(60, 'chatTypePrivate', 42), (61, 'chatTypeSecret', 42), (62, 'chatTypePrivate', 1), (63, 'chatTypeBasicGroup', 42)]) {
      td.say({
        '@type': 'updateNewChat',
        'chat': {
          'id': id, 'title': 'Chat', 'type': {'@type': kind, 'user_id': who},
          'positions': [{'list': {'@type': 'chatListMain'}, 'order': '$id'}],
        },
      });
    }
    await settle();
    final person = tg.directContact(tg.chatById('60')!)!;
    expect((person.id, person.handle, person.number), ('42', '@jo', '+15550102'));
    expect(tg.peerHandle('60'), '@jo');
    for (final id in ['61', '62', '63']) {
      expect(tg.directContact(tg.chatById(id)!), isNull);
      expect(tg.peerHandle(id), isNull);
    }
  });

  test('explicit public search returns people outside Telegram contacts and excludes bots, self and groups', () async {
    final td = FakeTd();
    td.answer = (r) => switch (r['@type']) {
      'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Matt'},
      'loadChats' => {'@type': 'error', 'code': 404},
      'searchUserByPhoneNumber' => {'@type': 'user', 'id': 42, 'type': {'@type': 'userTypeRegular'}, 'first_name': 'Nia'},
      'searchPublicChats' => {'@type': 'chats', 'chat_ids': [1, -2, 42, 42, 48, 777000]},
      'getUser' => {
        '@type': 'user', 'id': r['user_id'], 'type': {'@type': r['user_id'] == 42 ? 'userTypeRegular' : 'userTypeBot'},
        'first_name': 'Nia', 'usernames': {'active_usernames': ['niarose']},
      },
      'createPrivateChat' => {'@type': 'chat', 'id': 42},
      _ => {'@type': 'ok'},
    };
    final tg = Telegram(apiId: 1, apiHash: 'h', folder: '/tmp/tg-lookup', link: () async => td.lines);
    addTearDown(tg.dispose);
    await tg.start(AppState());
    await tg.begin();
    td.auth('authorizationStateReady');
    await settle();
    expect(await tg.findPeople('nia'), isEmpty);
    expect(td.types, isNot(contains('searchPublicChats')));
    final hit = (await tg.lookupPeople('@niarose')).single;
    expect((await tg.lookupPeople('+1 (555) 010-1234')).single.number, '+15550101234');
    expect((hit.id, hit.handle), ('42', '@niarose'));
    expect(td.types, isNot(contains('createPrivateChat')));
    expect(await tg.chatWith(hit), '42');
    expect(tg.contacts, isEmpty);
  });

  test('Telegram\'s contacts once signed in, kept in step, and a private chat made with one', () async {
    final td = FakeTd();
    td.answer = (r) => switch (r['@type']) {
          'getContacts' => {'@type': 'users', 'total_count': 3, 'user_ids': [11, 12, 777000]},
          'getUser' => {'@type': 'user', 'id': r['user_id'], 'first_name': 'Jo', 'last_name': 'Park', 'phone_number': '', 'usernames': {'active_usernames': ['jopark']}, 'is_contact': true},
          'createPrivateChat' => {'@type': 'chat', 'id': 5011},
          'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Matt'},
          'loadChats' => {'@type': 'error', 'code': 404},
          _ => {'@type': 'ok'},
        };
    final tg = Telegram(apiId: 1, apiHash: 'h', folder: '/tmp/tg-contacts', link: () async => td.lines);
    await tg.start(AppState());
    await tg.begin();
    // Maya is heard of before the list comes; Jo (12) is asked for; Telegram's own account (777000) is never a contact.
    td.say({'@type': 'updateUser', 'user': {'id': 11, 'first_name': 'Maya', 'last_name': 'Chen', 'phone_number': '15551230001', 'is_contact': true}});
    td.say({'@type': 'updateUser', 'user': {'id': 777000, 'first_name': 'Telegram', 'is_contact': true}});
    td.auth('authorizationStateReady');
    for (var i = 0; i < 10; i++) {
      await settle();
    }
    expect(td.types, contains('getContacts'));
    expect([for (final c in tg.contacts) (c.name, c.number, c.handle)], [('Jo Park', null, '@jopark'), ('Maya Chen', '+15551230001', null)]);

    // Taken out of the contacts in Telegram: gone from here too.
    td.say({'@type': 'updateUser', 'user': {'id': 11, 'first_name': 'Maya', 'last_name': 'Chen', 'is_contact': false}});
    await settle();
    expect([for (final c in tg.contacts) c.name], ['Jo Park']);

    expect(await tg.chatWith(tg.contacts.single), '5011');
    expect(td.sent.lastWhere((r) => r['@type'] == 'createPrivateChat')['user_id'], 12);
  });

  test('a computer asks for a login link; a phone signed in approves it, and refuses anything else', () async {
    // The computer: signing in, it asks Telegram for a link to be approved elsewhere.
    final td = FakeTd();
    td.answer = (r) => r['@type'] == 'requestQrCodeAuthentication' ? {'@type': 'ok'} : {'@type': 'ok'};
    final computer = Telegram(apiId: 1, apiHash: 'h', folder: '/tmp/tg-qr', link: () async => td.lines);
    await computer.start(AppState());
    await computer.begin();
    td.auth('authorizationStateWaitPhoneNumber');
    await settle();
    final asked = computer.askLoginLink();
    await settle();
    expect(td.types, contains('requestQrCodeAuthentication'));
    td.auth('authorizationStateWaitOtherDeviceConfirmation', {'link': 'tg://login?token=AQAbc-_123='});
    expect(await asked, 'tg://login?token=AQAbc-_123=');
    expect(computer.step, InboxStep.elsewhere);
    expect(computer.error, isNull, reason: 'waiting for another device is no longer an error');

    // Asked again while it waits, the link in hand is given: Telegram refuses to make another.
    td.auth('authorizationStateWaitOtherDeviceConfirmation', {'link': 'tg://login?token=renewed'});
    await settle();
    expect(await computer.askLoginLink(), 'tg://login?token=renewed');
    expect(td.types.where((t) => t == 'requestQrCodeAuthentication'), hasLength(1));

    // The number after all: Telegram takes none while it waits for the link, so the sign-in is begun again first.
    final phoned = computer.sendPhone('+15550100199');
    await settle();
    expect(td.types.last, 'destroy');
    td.auth('authorizationStateClosed');
    await settle();
    await settle();
    expect(td.types.last, 'getAuthorizationState');
    td.auth('authorizationStateWaitPhoneNumber');
    await phoned;
    expect((td.types.last, computer.loginLink), ('setAuthenticationPhoneNumber', null));

    // The phone: signed in, it approves that link with its own session.
    final ptd = FakeTd();
    ptd.answer = (r) => switch (r['@type']) {
          'confirmQrCodeAuthentication' => {'@type': 'session', 'id': '7'},
          'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Matt', 'usernames': {'active_usernames': ['matt']}},
          'loadChats' => {'@type': 'error', 'code': 404},
          'getContacts' => {'@type': 'users', 'user_ids': const []},
          _ => {'@type': 'ok'},
        };
    final phone = Telegram(apiId: 1, apiHash: 'h', folder: '/tmp/tg-qr-phone', link: () async => ptd.lines);
    await phone.start(AppState());
    // Not signed in yet: it says so, and asks Telegram nothing.
    expect(await phone.approveLogin('tg://login?token=AQAbc-_123='), contains('isn\'t signed in'));
    await phone.begin();
    ptd.auth('authorizationStateReady');
    for (var i = 0; i < 6; i++) {
      await settle();
    }
    expect(await phone.answerComputer({'what': {'dir': 'status'}}), {'ready': true, 'account': '@matt'});
    expect(await phone.answerComputer({'what': {'dir': 'approve', 'link': 'tg://login?token=AQAbc-_123='}}), {'approved': true});
    expect(ptd.sent.lastWhere((r) => r['@type'] == 'confirmQrCodeAuthentication')['link'], 'tg://login?token=AQAbc-_123=');

    // Anything but a Telegram login link is refused before Telegram is asked.
    final before = ptd.sent.where((r) => r['@type'] == 'confirmQrCodeAuthentication').length;
    expect(await phone.approveLogin('https://evil.example/login?token=x'), contains('isn\'t a Telegram login link'));
    await expectLater(phone.answerComputer({'what': {'dir': 'approve', 'link': 'tg://resolve?domain=x'}}), throwsA(isA<StateError>()));
    expect(ptd.sent.where((r) => r['@type'] == 'confirmQrCodeAuthentication').length, before);

    // Telegram refusing it: its reason comes back.
    ptd.answer = (r) => r['@type'] == 'confirmQrCodeAuthentication' ? {'@type': 'error', 'code': 400, 'message': 'AUTH_TOKEN_EXPIRED'} : {'@type': 'ok'};
    expect(await phone.approveLogin('tg://login?token=AQAbc-_123='), isNotNull);
  });
}
