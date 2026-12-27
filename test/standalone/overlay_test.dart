import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/me/call_sign.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/chat_notice.dart';
import 'package:ghost_messaging/standalone/overlay.dart';
import 'package:uplink_core/uplink_core.dart' show ChatLine, CoreFault;
import 'package:uplink_crypto/packet.dart';

import '../support/chat_words.dart';
import '../support/fake_friends.dart';
import '../support/version_before.dart';

/// The phone's own channel, as a test holds it: a texts conversation (id 7) and a contact, and every call it is asked.
class _Phone implements SmsCalls {
  final asked = <String>[];
  List<int>? deleted;

  /// What each friend's notification was told to say (`notifyChat`, android Notifier.chat).
  final notices = <Map>[];
  String buddies = jsonEncode([
    {'u': 'bee', 'i': 'b' * 32, 'k': 'x', 'n': 'Bee', 'b': '', 's': 'yes', 'a': 0},
  ]);

  /// The person's choices, which the phone keeps.
  final prefs = <String, String>{};

  /// The phone's encryption records (android E2e.list).
  List<Object?> records = [
    {'address': '+15551234567', 'state': 'on', 'friend': 'yes'},
  ];

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    asked.add(method);
    if (method == 'deleteThreads') deleted = ((arguments as Map)['threads'] as List).cast<int>();
    if (method == 'notifyChat') notices.add(arguments as Map);
    if (method == 'setPref') prefs['${(arguments as Map)['key']}'] = '${arguments['value']}';
    final Object? answer = switch (method) {
      'buddiesKept' => buddies,
      'prefs' => prefs,
      'conversationsPage' => {
          'items': [
            {'id': 7, 'date': 5000, 'people': [{'address': '+15551234567', 'name': 'Sam'}], 'snippet': 'a text', 'unread': false, 'error': false, 'archived': false},
          ],
          'next': null,
        },
      'messages' => [
          {'id': 1, 'kind': 'sms', 'address': '+15551234567', 'body': 'a text', 'date': 5000, 'outgoing': false, 'state': 'received'},
        ],
      'e2eList' => records,
      'searchContacts' => [
          {'name': 'Sam', 'address': '+15551234567'},
        ],
      'archivedCount' => 2,
      _ => null,
    };
    return answer as T?;
  }
}

/// On the Android phone, friends by username kept by the app beside its texts (lib/standalone/overlay.dart).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late _Phone phone;
  late OverlayCalls calls;
  late FakePort port;
  late Friends friends;

  File file() => File('${root.path}/chats.json');

  /// The app starts with what is kept in [file].
  Future<void> open() async {
    calls = OverlayCalls(phone, file());
    await calls.load();
    port = FakePort('@matt', chats: calls.chats)..stand('@bee', friend: 'yes');
    friends = Friends(port);
    await friends.start();
  }

  Future<void> close() async {
    await calls.flushed();
    await friends.shutdown();
    await calls.chats.close();
  }

  /// The app is ended and started again.
  Future<void> again() async {
    await close();
    await open();
  }

  /// The conversation with Bee.
  ChatLine bee() => calls.chats.withAddress('@bee')!;

  // FakePort now hands encrypted packets to the real receiver. Keep the timeline relative to
  // this run, including across restarts, so these messages are inside its replay window.
  late int startAt;
  int sentAt(int offset) => startAt + offset;

  /// What Bee writes comes, and the phone has been told what to say of it.
  Future<void> comes(String body, int offset, {String? id, String? tune}) async {
    port.arriveAgain('@bee', Envelope(id: id, kind: 'text', at: sentAt(offset), body: {'t': body, 'cs': ?tune}));
    await pumpEventQueue();
  }

  /// What was written to Bee, and what became of it.
  Future<List<(Object?, Object?)>> written() async => [
        for (final m in await calls.chats.messages(bee().id, 0))
          if (m['outgoing'] == true) (m['body'], m['state']),
      ];

  setUp(() async {
    root = Directory.systemTemp.createTempSync('overlay');
    phone = _Phone();
    await open();
    startAt = calls.chats.seat.now().millisecondsSinceEpoch - 10000;
    // A notification is said as its message comes, not a moment after (a run of them said once has its own test).
    ChatNotice.after = Duration.zero;
  });
  tearDown(() async {
    await close();
    root.deleteSync(recursive: true);
    ChatNotice.resetTiming();
    UsernameOverlay.replyEvery = const Duration(seconds: 1);
  });

  test('unrelated phone calls can carry textual identifiers and offsets', () async {
    await calls.invokeMethod<void>('lookup', {'id': 'phone', 'thread': 'abc', 'offset': 'start'});
    expect(phone.asked.where((name) => name == 'lookup'), hasLength(1));
  });

  test('the app starts without the conversations where the core fails as it opens them, and has them once it is back', () async {
    await comes('hello', 9000, id: 'm1');
    await close();
    calls = OverlayCalls(phone, file());
    // After the second it is not begun again for a second.
    for (var i = 0; i < 2; i++) {
      await calls.chats.seat.running.debugFail().catchError((_) {});
    }
    expect(await calls.load(), isFalse);
    expect(calls.shut, isA<CoreFault>());
    expect(calls.buddyList.single.username, 'bee');
    while (!calls.chats.isOpen) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(await wordsWith(calls.chats, '@bee'), ['hello']);
  });

  test('a large history an older version left is taken in once there is a screen', () async {
    final binding = TestWidgetsFlutterBinding.instance, before = Sms.calls;
    Sms.calls = phone;
    Sms.noScreen = true;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
    addTearDown(() {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      Sms.noScreen = false;
      Sms.calls = before;
    });
    final left = File('${root.path}/left.json');
    final text = (VersionBefore()..say('@bee', 'hello', 1000)).record.padRight(4 * 1024 * 1024);
    left.writeAsStringSync(text);
    var isSet = false;
    final setup = overlaySetup(file: left).then((_) => isSet = true);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect((isSet, left.readAsStringSync(), File('${root.path}/left.db').existsSync()), (false, text, false));

    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await setup;
    final chats = (Sms.calls as OverlayCalls).chats;
    expect(await wordsWith(chats, '@bee'), ['hello']);
    await chats.close();

    // It is not waited for where nothing is to be taken in.
    binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
    Sms.calls = phone;
    await overlaySetup(file: left);
    await (Sms.calls as OverlayCalls).chats.close();
  });

  test('Android receives the callsign WAV once, rendered locally for an unread DM', () async {
    final sign = CallSign('orbit-222');
    final wav = await sign.render();
    await comes('hi', 9000, id: 'm1', tune: sign.score);
    await comes('hi', 9000, id: 'm1', tune: sign.score);
    expect(phone.notices.single['callsign'], wav);
    await comes('hi', 9000, id: 'm2', tune: '08990');
    expect(phone.notices.last.containsKey('callsign'), isFalse);
  });

  test('it stands on the phone: the phone\'s screens stay the phone\'s', () {
    final before = Sms.calls;
    Sms.calls = calls;
    addTearDown(() => Sms.calls = before);
    expect(Sms.remote, isFalse);
    expect(Sms.paired, isFalse);
    // Everything the phone can do is still offered: pictures, stickers, voice, deleting.
    for (final what in ['sendPictures', 'sendSticker', 'sendVoice', 'deleteThreads', 'deleteMessage', 'editMessage', 'e2eOffer']) {
      expect(Sms.can(what), isTrue, reason: what);
    }
  });

  test('a friend by username\'s words are kept here, and the list is the phone\'s with them', () async {
    await comes('hi from an iPhone', 9000);
    final page = (await calls.invokeMethod<Map>('conversationsPage', {'limit': 30, 'offset': 0, 'pinned': true}))!;
    final items = [for (final c in page['items'] as List) Conversation.from(c as Map)];
    expect(items.map((c) => c.people.single.address), containsAll(['+15551234567', '@bee']));
    final bee = items.firstWhere((c) => c.people.single.address == '@bee');
    expect(bee.id, greaterThanOrEqualTo(OverlayCalls.base));
    expect(bee.title, 'Bee');
    expect(bee.unread, isTrue);
    // Its messages are kept here; the phone's conversation is the phone's.
    final mine = [for (final m in (await calls.invokeMethod<List>('messages', {'thread': bee.id, 'limit': 50}))!) Message.from(m as Map)];
    expect(mine.single.body, 'hi from an iPhone');
    phone.asked.clear();
    final theirs = (await calls.invokeMethod<List>('messages', {'thread': 7, 'limit': 50}))!;
    expect((theirs.single as Map)['body'], 'a text');
    expect(phone.asked, ['messages']);
    // A later lot is the phone's alone: these come once.
    final later = (await calls.invokeMethod<Map>('conversationsPage', {'limit': 30, 'offset': 30}))!;
    expect([for (final c in later['items'] as List) (c as Map)['id']], isNot(contains(bee.id)));
  });

  test('with texts off, Android is asked for no conversations; friends\' chats go on; a number says why it can\'t', () async {
    Sms.textsOff = true;
    addTearDown(() => Sms.textsOff = false);
    await comes('hi', 9000);
    phone.asked.clear();
    final page = (await calls.invokeMethod<Map>('conversationsPage', {'limit': 30, 'offset': 0, 'pinned': true}))!;
    expect([for (final c in page['items'] as List) Conversation.from(c as Map).people.single.address], ['@bee']);
    expect(await calls.invokeMethod('archivedCount', const {}), 0);
    expect(phone.asked, isNot(anyOf(contains('conversationsPage'), contains('archivedCount'))));
    expect(() => calls.invokeMethod('threadFor', {'addresses': ['+15551234567']}), throwsA(isA<StateError>().having((e) => e.message, 'says', textsOffWords)));
    expect(() => calls.invokeMethod('send', {'addresses': ['+15551234567'], 'body': 'x'}), throwsA(isA<StateError>()));
    await expectLater(calls.invokeMethod('sendGmGroup', {'thread': -42, 'conv': 'gm:shortcut:one', 'body': 'x'}), throwsStateError);
    expect(phone.asked, isNot(contains('sendGmGroup')));
  });

  test('sending, where things stand, contacts: friends by username added to the phone\'s', () async {
    // A phone row's state is the phone's.
    await calls.invokeMethod('netTextState', {'id': 3, 'state': 'sent'});
    expect(phone.asked, contains('netTextState'));

    final states = [for (final s in (await calls.invokeMethod<List>('e2eList'))!) E2eState.from(s as Map)];
    expect(states.map((s) => s.address), ['+15551234567', '@bee']);
    expect(states.last.isFriend, isTrue);
    final found = (await calls.invokeMethod<List>('searchContacts', {'query': 'be'}))!;
    expect(found.map((c) => (c as Map)['address']), containsAll(['+15551234567', '@bee']));
    expect((await calls.invokeMethod<Map>('contact', {'address': '@bee'}))!['name'], 'Bee');
    expect(await calls.invokeMethod<int>('threadFor', {'addresses': ['@bee']}), greaterThanOrEqualTo(OverlayCalls.base));
    phone.asked.clear();
    await calls.invokeMethod('threadFor', {'addresses': ['+15551234567']});
    expect(phone.asked, ['threadFor']);
  });

  test('a new friend by username is read as the phone keeps the list', () async {
    expect(await calls.invokeMethod('contact', {'address': '@cee'}), {'address': '@cee', 'name': null});
    phone.buddies = jsonEncode([
      {'u': 'cee', 'i': 'c' * 32, 'k': 'x', 'n': 'Cee', 'b': '', 's': 'yes', 'a': 0},
    ]);
    await calls.invokeMethod('buddiesKeep', {'json': phone.buddies});
    expect(phone.asked, contains('buddiesKeep'), reason: 'the phone works out the sealing keys from it');
    expect((await calls.invokeMethod<Map>('contact', {'address': '@cee'}))!['name'], 'Cee');
  });

  // Found in review, 2026-11-23: who sent a friend's words, and where they go, is decided by the ids the records name
  // (lib/friends/friends.dart), so a friend by username's record names them, and nothing else can be one.
  test('friends by username are one record each, naming the install their username stands for and their others; a phone record under a username is no one\'s', () async {
    phone.buddies = jsonEncode([
      {'u': 'bee', 'i': 'b' * 32, 'k': 'x', 'n': 'Bee', 's': 'yes', 'a': 1},
      // The same username again, an install of theirs that came with a new key: the newest stands for them.
      {'u': 'bee', 'i': 'd' * 32, 'k': 'x', 'n': 'Bee', 's': 'yes', 'a': 2},
      {'u': 'cee', 'i': 'c' * 32, 'k': 'x', 'n': 'Cee', 's': 'invited', 'a': 3},
    ]);
    await calls.invokeMethod('buddiesKeep', {'json': phone.buddies});
    phone.records = [
      {'address': '+15551234567', 'state': 'on', 'friend': 'yes', 'id': 'a' * 32},
      // A text from a sender that named itself "@bee" (some networks let it): an encryption record under a username.
      {'address': '@bee', 'state': 'on', 'friend': 'yes', 'id': 'e' * 32},
    ];
    final states = [for (final s in (await calls.invokeMethod<List>('e2eList'))!) E2eState.from(s as Map)];
    expect(states.map((s) => s.address), ['+15551234567', '@bee']);
    expect(states.map((s) => s.id), ['a' * 32, 'd' * 32]);
    expect(states.last.otherIds, ['b' * 32]);
    expect(states.last.isFriend, isTrue);
    // The conversation's own word on where things stand is that one record too.
    expect(E2eState.from((await calls.invokeMethod<Map>('e2e', {'address': '@bee'}))!).id, 'd' * 32);
  });

  test('deleting several: each kept where it is', () async {
    await comes('x', 1);
    phone.asked.clear();
    await calls.invokeMethod('deleteThreads', {'threads': [7, bee().id]});
    expect(calls.chats.all, isEmpty);
    expect(phone.asked, ['deleteThreads']);
    expect(phone.deleted, [7], reason: 'the phone gets no username ids, even after they have been deleted here');
    expect(await calls.invokeMethod('archivedCount'), 2);
  });

  test('kept across a restart', () async {
    await comes('stays', 1);
    await again();
    expect(calls.chats.all.single.last!.body, 'stays');
  });

  test('when the person pinned a conversation is kept with the phone\'s choices', () async {
    await comes('hi', 1);
    await calls.invokeMethod('threadFlag', {'thread': bee().id, 'name': 'pinned', 'on': true});
    final said = phone.prefs['chat_marks']!;
    expect(jsonDecode(said), {'pinned:@bee': isPositive});
    await again();
    expect((bee().pinned, phone.prefs['chat_marks']), (true, said));
  });

  group('the file of the version before', () {
    /// A message as that version kept it, [n] of the phone's.
    Map<String, Object?> row(int n, String body, {bool out = false}) =>
        {'i': OverlayCalls.base + n, 'b': body, 't': sentAt(n * 1000), 'o': out, 's': out ? 'sent' : 'received'};
    Future<List<Object?>> said() => wordsWith(calls.chats, '@bee');

    setUp(() async {
      await close();
      root.deleteSync(recursive: true);
      root.createSync();
      file().writeAsStringSync(jsonEncode({
        'next': OverlayCalls.base + 3,
        'threads': [
          {'id': OverlayCalls.base + 5, 'a': '@bee', 'm': sentAt(500), 'u': true, 'ra': sentAt(1000), 'ar': false, 'p': true, 'mu': false, 'd': 'half', 'rows': [row(1, 'one', out: true), row(2, 'two')]},
        ],
      }));
      await open();
    });

    test('is taken in once, and what is gone since stays gone', () async {
      final chat = bee();
      expect((chat.id, chat.unread, chat.readAt, chat.pinned, chat.draft), (OverlayCalls.base + 5, true, sentAt(1000), true, 'half'));
      expect(await said(), ['one', 'two']);
      await calls.invokeMethod('deleteMessage', {'id': OverlayCalls.base + 2});
      await again();
      expect(await said(), ['one']);
      await calls.invokeMethod('deleteThread', {'thread': chat.id});
      await again();
      expect(calls.chats.all, isEmpty);
    });

    test('is taken in again where that version went on with it, beside what came here since', () async {
      await comes('three', 3000);
      await calls.flushed();
      final kept = jsonDecode(file().readAsStringSync()) as Map;
      // It writes the fields it knows, and so without the core's sign.
      final thread = (kept['threads'] as List).single as Map<String, Object?>;
      thread.addAll({'mu': true, 'd': null, 'rows': [...thread['rows'] as List, row(4, 'four', out: true)]});
      file().writeAsStringSync(jsonEncode({'next': OverlayCalls.base + 5, 'threads': kept['threads']}));
      for (var start = 0; start < 2; start++) {
        await again();
        expect(await said(), ['one', 'two', 'three', 'four']);
        expect((bee().muted, bee().draft), (true, null));
        await calls.flushed();
        expect(jsonDecode(file().readAsStringSync()), {'core': 1, 'next': anything, 'threads': [containsPair('rows', hasLength(4))]}, reason: 'for that version to find');
      }
    });

    test('is put aside where it can not be read, and the phone goes on with what it has', () async {
      await calls.chats.close();
      file().writeAsStringSync('not one');
      await again();
      expect(await said(), ['one', 'two']);
      final aside = root.listSync().whereType<File>().singleWhere((it) => it.path.contains('.unreadable-'));
      expect(aside.readAsStringSync(), 'not one');
    });
  });

  // GMFB-133: a friend's notification's Mark as read and Mute (android Notifier.chat) act on the conversation kept here.
  test('a friend\'s notification\'s Mark as read reads the conversation, and Mute mutes it', () async {
    await comes('are you up', 9000);
    expect(bee().unread, isTrue);
    await calls.chatAction('read', bee().id, '');
    expect((bee().unread, bee().muted), (false, false));
    await calls.chatAction('mute', bee().id, '');
    expect(bee().muted, isTrue);
    // A conversation not kept here, and a reply with no words: nothing.
    await calls.chatAction('mute', 7, '');
    await calls.chatAction('reply', bee().id, '  ');
    expect(await written(), isEmpty);
  });

  // Matt, 2026-12-07: "I don't see stuff like "new message from tintin" with a mesasge preview or anything I'd like to
  // have better notifications in the app".
  test('a friend\'s notification names them and lists every line still unread, oldest first', () async {
    await comes('are you up', 9000);
    await comes('call me', 9500);
    expect(phone.notices, hasLength(2));
    final n = phone.notices.last;
    expect(n['thread'], bee().id);
    expect(n['who'], 'Bee');
    expect(n['body'], 'call me', reason: 'what has just come');
    expect(n['lines'], [
      {'body': 'are you up', 'at': sentAt(9000)},
      {'body': 'call me', 'at': sentAt(9500)},
    ], reason: 'the first is still unread: it used to be gone from the notification once the second came');
    expect(n['unread'], 2);
    expect(n.containsKey('picture'), isFalse, reason: 'no picture of theirs: their letter');
    // Read, and then another: only what is unread now.
    await calls.invokeMethod('markRead', {'thread': bee().id});
    await comes('never mind', 9900);
    expect(phone.notices.last['lines'], [
      {'body': 'never mind', 'at': sentAt(9900)},
    ]);
    expect(phone.notices.last['unread'], 1);
    // An answer reads what came before it, and is never a line itself; a muted conversation says nothing.
    await calls.chats.textOut('@bee', 'ok', at: sentAt(9950));
    await comes('good', 9990);
    expect([for (final l in phone.notices.last['lines'] as List) (l as Map)['body']], ['good']);
    final said = phone.notices.length;
    await calls.chatAction('mute', bee().id, '');
    await comes('hello?', 9999);
    expect(phone.notices, hasLength(said));
  });

  test('a friend\'s notification lists no more than the newest eight, and counts them all', () async {
    for (var i = 1; i <= 11; i++) {
      await comes('line $i', 9000 + i);
    }
    final n = phone.notices.last;
    expect([for (final l in n['lines'] as List) (l as Map)['body']], [for (var i = 4; i <= 11; i++) 'line $i']);
    expect(n['unread'], 11);
  });

  test('a friend\'s notification says a message as the list does', () async {
    // A reply by its answer, a reaction in the list's words, a card without the line that is for the app.
    expect(ChatNotice.words('> are you coming?\nYes, at 7'), 'Yes, at 7');
    expect(ChatNotice.words('Loved “See you at 7”'), 'Reacted ❤️ to “See you at 7”');
    expect(ChatNotice.words('I sent you 5 Souls.\nSouls receipt: 0123456789abcdef0123456789abcdef'), 'I sent you 5 Souls.');
    expect(ChatNotice.words('just words'), 'just words');
    await comes('> are you coming?\nYes, at 7', 9000);
    expect(phone.notices.last['body'], 'Yes, at 7');
    expect(phone.notices.last['lines'], [
      {'body': 'Yes, at 7', 'at': sentAt(9000)},
    ]);
  });

  // What the relay held for a closed phone comes all at once (android HubPeek.kt): the phone rang for each message, and
  // Android drops changes to a notification made faster than five a second, the newest among them.
  test('a run of a friend\'s messages is one notification, said a moment after the last', () async {
    ChatNotice.after = const Duration(milliseconds: 150);
    for (var i = 1; i <= 5; i++) {
      await comes('line $i', 9000 + i);
    }
    expect(phone.notices, isEmpty, reason: 'waiting for another');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(phone.notices, hasLength(1));
    expect([for (final l in phone.notices.single['lines'] as List) (l as Map)['body']], [for (var i = 1; i <= 5; i++) 'line $i']);
    expect(phone.notices.single['body'], 'line 5');
    expect(phone.notices.single['unread'], 5);
    // Read while it waited (on another of the account's devices, or opened): nothing to say.
    await comes('line 6', 9010);
    await calls.invokeMethod('markRead', {'thread': bee().id});
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(phone.notices, hasLength(1));
  });

  test('a run of messages that goes on is said before it ends', () async {
    ChatNotice.after = const Duration(milliseconds: 150);
    ChatNotice.most = const Duration(milliseconds: 400);
    // One every 60 ms for most of a second: each comes before the last one's moment is up.
    for (var i = 1; i <= 15; i++) {
      await comes('line $i', 9000 + i);
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
    expect(phone.notices, isNotEmpty, reason: 'the first did not wait for the fifteenth');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(phone.notices.length, lessThan(15));
    expect(phone.notices.last['unread'], 15);
    expect(phone.notices.last['body'], 'line 15');
  });

  for (final taken in [false, true]) {
    test('late route answer does not restore a deleted conversation (taken: $taken)', () async {
      await comes('old', 9000);
      final original = bee().id;
      calls.chats.sendBy = (address, body) async {
        await calls.chats.delete([original]);
        return taken;
      };
      expect(await calls.chats.send('@bee', 'answer'), original);
      expect(calls.chats.withAddress('@bee'), isNull);
      expect(await calls.chats.messages(original, 0), isEmpty);
    });
  }

  // Seen on the emulator, 2026-12-07: a reply written on the notification of an app Android had cut off was kept as
  // "Not sent", a second before the relay was reached again.
  test('a reply written on a notification is offered until a route takes it', () async {
    UsernameOverlay.replyEvery = Duration.zero;
    await comes('are you up', 9000);
    // The relay is reached by the third offer: the app was cut off, or only just started, as the reply was written.
    var offers = 0;
    calls.chats.sendBy = (address, body) async {
      expect((address, body), ('@bee', 'yes'), reason: 'the words without the space around them');
      return ++offers == 3;
    };
    await calls.chatAction('reply', bee().id, ' yes ');
    expect(offers, 3);
    expect(bee().unread, isFalse, reason: 'answered is read');
    expect(await written(), isEmpty, reason: 'taken by a route, which keeps it as it goes: nothing kept as not sent');
    // Never reached: offered its thirty times, and then kept as not sent, once.
    offers = 0;
    calls.chats.sendBy = (_, _) async {
      offers++;
      return false;
    };
    await calls.chatAction('reply', bee().id, 'again');
    expect(offers, UsernameOverlay.replyTries);
    expect(await written(), [('again', 'failed')]);
    // Sent from the conversation itself, it is offered once, as ever: the person is looking at it.
    offers = 0;
    await calls.chats.send('@bee', 'from the page');
    expect(offers, 1);
  });

  test('a friend\'s notification carries their own picture where they have one', () async {
    // A picture as friends send it (lib/me/pictures.dart): base64, here of four bytes.
    final picture = base64Encode([1, 2, 3, 4]);
    calls.keepBuddies(jsonEncode([
      {'u': 'bee', 'i': 'b' * 32, 'k': 'x', 'n': 'Bee', 'b': '', 's': 'yes', 'a': 0, 'p': picture},
    ]));
    await comes('look', 9000);
    expect(phone.notices.last['picture'], [1, 2, 3, 4]);
    // One that can't be read is left out, and the notification is still told.
    calls.keepBuddies(jsonEncode([
      {'u': 'bee', 'i': 'b' * 32, 'k': 'x', 'n': 'Bee', 'b': '', 's': 'yes', 'a': 0, 'p': '%%%'},
    ]));
    await comes('again', 9100);
    expect(phone.notices.last['body'], 'again');
    expect(phone.notices.last.containsKey('picture'), isFalse);
  });

  test('where the conversations with friends can\'t be opened the texts go on, nothing is taken in, and they are opened later', () async {
    await calls.chats.textIn('@bee', 'kept', 1000);
    await calls.chats.close();
    // A folder is in the place of their database.
    final path = '${root.path}/chats.db', away = File(path).renameSync('${root.path}/away'), block = Directory(path)..createSync();
    final again = OverlayCalls(phone, file());
    addTearDown(again.chats.close);
    expect([await again.load(), again.chats.isOpen], [false, false]);
    final page = (await again.invokeMethod<Map>('conversationsPage', {'archived': false, 'after': null, 'limit': 20}))!;
    expect([for (final row in page['items'] as List) row['id']], [7]);
    await expectLater(again.chats.textIn('@bee', 'later', 2000), throwsA(anything), reason: 'its sender tries again');

    block.deleteSync();
    away.renameSync(path);
    expect([await again.load(), again.chats.isOpen], [true, true]);
    await again.chats.textIn('@bee', 'later', 2000);
    expect(await wordsWith(again.chats, '@bee'), ['kept', 'later']);
  });
}
