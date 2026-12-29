import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/chat/conversation_feed.dart';
import 'package:ghost_messaging/desktop/link/link.dart';
import 'package:ghost_messaging/desktop/link/session.dart' show LinkDown;
import 'package:ghost_messaging/desktop/own_calls.dart';
import 'package:ghost_messaging/desktop/remote.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/chat_notice.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/standalone/overlay.dart';

import '../support/chat_words.dart';
import '../support/fake_friends.dart';
import '../support/still_clock.dart';
import '../support/version_before.dart';

/// A computer paired with a phone, with friends and circles of its own (lib/desktop/own_calls.dart): the phone's
/// identity taken on here, friends by username kept and written to here, texts
/// still the phone's.
class _Store implements LinkStore {
  @override
  Future<PairedPhone?> load() async => null;
  @override
  Future<void> save(PairedPhone phone) async {}
  @override
  Future<void> clear() async {}
}

/// The phone, across the link: what it was asked, and a texts' conversation of its own.
class _Phone extends LinkCalls {
  _Phone(Directory dir) : super(PhoneLink(store: _Store(), name: 'Test Mac', app: '0.9.7'), DeskStore(dir, keychain: false));
  final asked = <String>[];
  bool away = false;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    asked.add(method);
    if (away) throw const LinkDown();
    final Object? answer = switch (method) {
      'conversationsPage' => {
          'items': [
            {'id': 7, 'date': 1, 'people': [{'address': '+15550001', 'name': 'Mom'}], 'snippet': 'hi', 'unread': false, 'error': false, 'archived': false},
          ],
          'next': null,
        },
      'e2eList' => const [],
      'send' => 99,
      _ => null,
    };
    return answer as T?;
  }
}

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('ghost-desk-own'));
  tearDown(() {
    Sms.calls = _Phone(root);
    root.deleteSync(recursive: true);
  });

  test('the phone\'s identity, friends and conversations are taken on; friends are this computer\'s, texts the phone\'s', () async {
    final keys = NetKeys.generate();
    final onPhone = UsernameChats(base: UsernameOverlay.base, buddies: () => const []);
    await onPhone.open();
    await onPhone.textOut('@kevin', 'Hello', at: 1);
    final dir = Directory('${root.path}/own');
    expect(DeskOwnCalls.adoptedIn(dir), isFalse);
    await DeskOwnCalls.adopt(
      dir,
      {
        'scalar': NetCrypto.hex(keys.scalar),
        'buddies': jsonEncode([
          {'u': 'kevin', 'i': 'k1', 'k': base64Encode(NetKeys.generate().public), 'n': 'Kevin', 'b': '', 's': 'yes', 'a': 0},
        ]),
        'chats': jsonDecode(utf8.decode(await onPhone.oldForm())),
      },
      keychain: false,
    );
    expect(DeskOwnCalls.adoptedIn(dir), isTrue);
    final phone = _Phone(root);
    final own = DeskOwnCalls(phone, dir, keychain: false);
    await own.load();
    Sms.calls = own;
    expect(Sms.paired, isTrue, reason: 'texts are still the phone\'s');
    expect(Sms.ownNetwork, isTrue);
    expect(Sms.followsPhone, isFalse);

    // Who this computer is on the routes: the phone's identity.
    final me = (await own.invokeMethod<Map>('netIdentity'))!;
    expect(me['id'], keys.id);
    expect(own.buddyList.single.username, 'kevin');
    expect(phone.asked, isNot(contains('netIdentity')));

    // Kevin's conversation is kept here, beside the phone's texts.
    expect(await wordsWith(own.chats, '@kevin'), ['Hello']);
    final thread = (await own.invokeMethod<int>('threadFor', {'addresses': ['@kevin']}))!;
    expect(thread, greaterThanOrEqualTo(UsernameOverlay.base));
    await own.chats.textIn('@kevin', 'You there?', 5);
    final page = (await own.invokeMethod<Map>('conversationsPage', {'offset': 0, 'limit': 50}))!;
    final items = page['items'] as List;
    expect(items.length, 2, reason: 'the phone\'s conversation, and Kevin\'s kept here');
    expect(phone.asked, isNot(contains('netTextIn')));
    // A text to a number is the phone's.
    expect(await own.invokeMethod<int>('send', {'addresses': ['+15550001'], 'body': 'hi'}), 99);
    expect(phone.asked, contains('send'));
  });

  test('a paired desktop without a phone cache still lists its own DMs when the link is down', () async {
    final phone = _Phone(root);
    final own = DeskOwnCalls(phone, Directory('${root.path}/own'), keychain: false);
    expect(await own.load(), isTrue);
    Sms.calls = own;
    final feed = ConversationFeed(running: own.chats.seat.running);
    addTearDown(() async {
      feed.dispose();
      await own.chats.close();
      await own.chats.seat.end();
    });
    final archived = await own.chats.textIn('@sam', 'Older', 50);
    await own.chats.archive(archived.thread, true);
    final dm = await own.chats.textIn('@maya', 'Hello', 100);
    phone.away = true;
    await feed.load();
    expect(feed.items!.map((c) => c.id), [dm.thread]);
    expect(feed.items!.single.unread, isTrue);
    expect(feed.error, isNull);
    expect(await Sms.instance.archivedCount(), 1);
    expect((await Sms.instance.conversationsPage(archived: true)).items.single.id, archived.thread);
    expect((await own.invokeMethod<List>('conversations'))!.single['id'], dm.thread);
    // A page of older SMS and a phone-only operation still report a lost link.
    await expectLater(Sms.instance.conversationsPage(offset: 50), throwsA(isA<LinkDown>()));
    await expectLater(own.invokeMethod('send', {'addresses': ['+15550001'], 'body': 'hi'}), throwsA(isA<LinkDown>()));
    phone.away = false;
    await feed.load();
    expect(feed.items!.map((c) => c.id), [dm.thread, 7]);
  });

  test('where its folder can\'t be made it says that they are not open', () async {
    final inTheWay = File('${root.path}/own')..createSync();
    final own = DeskOwnCalls(_Phone(root), Directory(inTheWay.path), keychain: false);
    expect(await own.load(), isFalse);
    expect(own.shut, isA<FileSystemException>());
  });

  for (final connected in [false, true]) {
    test('a delayed preview never crosses desktop notification sessions (connected $connected)', () async {
      final original = ChatNotice.onComputer;
      addTearDown(() => ChatNotice.onComputer = original);
      final old = <String>[], next = <String>[];
      ChatNotice.onComputer = connected ? (notice) => old.add(notice['body'] as String) : null;
      // The timer and the time the native session reads must advance together.
      final clock = StillClock();
      final chats = UsernameChats(buddies: () => const [], seat: clock.core());
      await chats.open();
      addTearDown(() async {
        await chats.close();
        await chats.seat.end();
      });
      final notices = ChatNotice(chats, say: (notice) => ChatNotice.onComputer?.call(notice));
      Future<void> comes(String address, String words) async {
        final kept = await chats.textIn(address, words, 5);
        notices.soon(kept.thread, words);
        await chats.seat.running.settled;
      }

      await comes('@alex', 'Earlier session');
      ChatNotice.onComputer = (notice) => next.add(notice['body'] as String);
      await clock.pass(ChatNotice.after);
      await chats.seat.running.settled;
      expect(old, isEmpty);
      expect(next, isEmpty);

      await comes('@riley', 'Current session');
      await clock.pass(ChatNotice.after - const Duration(milliseconds: 1));
      expect(next, isEmpty);
      await clock.pass(const Duration(milliseconds: 1));
      await chats.seat.running.settled;
      expect(old, isEmpty);
      expect(next, ['Current session']);
    });
  }

  // A paired computer keeps its friends'
  // conversations itself, so their notifications are its own to say (lib/desktop/notices.dart), never the phone's:
  // `notifyChat` was asked of the link to the phone, which refuses it, and nothing was shown anywhere.
  test('a friend\'s message is said by this computer\'s own notifications, a text\'s read by the phone\'s', () async {
    final said = <Map<String, Object?>>[], gone = <int>[];
    ChatNotice.after = Duration.zero;
    ChatNotice.onComputer = said.add;
    ChatNotice.offComputer = gone.add;
    addTearDown(() {
      ChatNotice.resetTiming();
      ChatNotice.onComputer = null;
      ChatNotice.offComputer = null;
    });
    final dir = Directory('${root.path}/own');
    await DeskOwnCalls.adopt(
      dir,
      {
        'scalar': NetCrypto.hex(NetKeys.generate().scalar),
        'buddies': jsonEncode([
          {'u': 'kevin', 'i': 'k1', 'k': base64Encode(NetKeys.generate().public), 'n': 'Kevin', 'b': '', 's': 'yes', 'a': 0},
        ]),
      },
      keychain: false,
    );
    final phone = _Phone(root);
    final own = DeskOwnCalls(phone, dir, keychain: false);
    await own.load();
    final port = FakePort('@matt', chats: own.chats)..stand('@kevin', friend: 'yes');
    final friends = Friends(port);
    addTearDown(friends.shutdown);
    await friends.start();
    port.arriveAgain('@kevin', Envelope(kind: 'text', body: {'t': 'You there?'}));
    await pumpEventQueue();
    final thread = (await own.invokeMethod<int>('threadFor', {'addresses': ['@kevin']}))!;
    expect(said.single['thread'], thread);
    expect(said.single['who'], 'Kevin');
    expect([for (final l in said.single['lines'] as List) (l as Map)['body']], ['You there?']);
    expect(phone.asked, isNot(contains('notifyChat')));

    await own.invokeMethod('markRead', {'thread': thread});
    expect(gone, [thread]);
    expect(phone.asked, isNot(contains('cancelChat')));
    expect(phone.asked, isNot(contains('markRead')), reason: 'a friend\'s conversation is this computer\'s');
    // A text's conversation is the phone's to mark read.
    await own.invokeMethod('markRead', {'thread': 7});
    expect(phone.asked, contains('markRead'));
  });
}
