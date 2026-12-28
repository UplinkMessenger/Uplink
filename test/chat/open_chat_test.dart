// A chat as its page has it (lib/chat/open_chat.dart): the phone is asked for its messages no more often than it must be, the
// core is handed each once, and a message that was just written keeps its row until the phone has it.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/open_chat.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:uplink_core/uplink_core.dart' show ChatKind;

import '../support/open_chat.dart';

final _start = DateTime.now();

Message _m(int id, String body, {bool out = false, bool read = true, bool sending = false, List<Attachment> files = const []}) => Message(
  id: id,
  kind: sending ? 'pending' : 'sms',
  address: out || sending ? '' : '+15550001111',
  body: body,
  date: _start.add(Duration(seconds: id.abs())),
  outgoing: out || sending,
  state: sending ? 'sending' : (out ? 'sent' : 'received'),
  read: read,
  attachments: files,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  List<String> words(ChatPhone phone) => [for (final row in phone.chat.rows) row.message.body];
  List<String> keys(ChatPhone phone) => [for (final row in phone.chat.rows) row.key];

  test('an early phone thread keeps its rows and read marks when the rest of the app starts', () async {
    final phone = ChatPhone([_m(1, 'Before')]);
    final device = AppCore.beforeStart(phone.app);
    await phone.open();
    expect(words(phone), ['Before']);
    expect(AppCore.of(phone.app), same(device));
    final row = phone.chat.rows.single;
    phone.messages.insert(0, _m(2, 'After', read: false));
    await phone.chat.look(read: true);
    expect(words(phone), ['After', 'Before']);
    expect(phone.chat.rows.last.message, same(row.message));
    expect(phone.marked, 1);
  });

  test('askings that overlap are one more look, and what came is marked read by it', () async {
    final gate = Completer<void>();
    final phone = ChatPhone([_m(1, 'Hi')])..answers = () => gate.future;
    final first = phone.open();
    unawaited(phone.chat.look(read: true));
    final last = phone.chat.look();
    expect(phone.asked, [120]);
    gate.complete();
    await Future.wait([first, last]);
    expect([phone.asked, phone.looks, phone.marked], [[120, 120], 2, 1]);
  });

  test('more that is asked for meanwhile is read in place of the less, and still marked read', () async {
    final gate = Completer<void>();
    final phone = ChatPhone([for (var i = 200; i > 0; i--) _m(i, 'No. $i')])..answers = () => gate.future;
    final first = phone.open();
    unawaited(phone.chat.look(read: true));
    unawaited(phone.chat.readOlder(300));
    gate.complete();
    await first;
    expect([phone.asked, phone.told, phone.chat.rows.length, phone.chat.older, phone.marked], [[120, 420], 1, 200, false, 1]);
  });

  test('a reading that fails is made again where another was asked for, and told otherwise', () async {
    final phone = ChatPhone([_m(1, 'Hi')]);
    var fails = 1;
    phone.answers = () async => fails-- > 0 ? throw PlatformException(code: 'busy') : null;
    final first = phone.open();
    unawaited(phone.chat.look(read: true));
    await first;
    expect([phone.asked.length, phone.marked, words(phone)], [2, 1, ['Hi']]);
    fails = 1;
    await expectLater(phone.chat.look(), throwsA(isA<PlatformException>()));
  });

  test('nothing is read or shown once it is closed', () async {
    final gate = Completer<void>();
    final phone = ChatPhone([_m(1, 'Hi')])..answers = () => gate.future;
    final first = phone.open();
    unawaited(phone.chat.look(read: true));
    phone.chat.end();
    gate.complete();
    await first;
    expect([phone.asked.length, phone.told, phone.marked], [1, 0, 0]);
  });

  test('a chat is marked read only while it is in front, and where what is new begins is noted before that', () async {
    final phone = ChatPhone([_m(2, 'Hello', read: false), _m(1, 'Hi')])..inFront = false;
    List<String> begins() => [for (final row in phone.chat.rows) if (row.look.newFrom) row.key];
    await phone.open();
    await phone.chat.look(read: true);
    expect([phone.marked, begins()], [0, isEmpty]);
    phone.inFront = true;
    await phone.chat.look(read: true);
    expect([phone.marked, begins()], [1, ['sms:2']]);
    phone.messages = [_m(3, 'And?', read: false), _m(2, 'Hello'), _m(1, 'Hi')];
    await phone.chat.look(read: true);
    expect([phone.marked, begins()], [2, ['sms:2']]);
  });

  test('a chat in which nobody has answered is not marked read', () async {
    final phone = ChatPhone([_m(1, 'Hi', out: true)]);
    await phone.open();
    await phone.chat.look(read: true);
    expect(phone.marked, 0);
  });

  test('a message that is as it was keeps its row, and a chat that is as it was is told nothing', () async {
    final phone = ChatPhone([_m(2, 'Yes'), _m(1, 'Hi')]);
    await phone.open();
    final [yes, hi] = phone.chat.rows;
    final messages = phone.chat.messages, told = phone.told;
    await phone.chat.look();
    expect(phone.told, told);
    phone.messages = [_m(3, 'Loved “Hi”'), ...phone.messages];
    await phone.chat.look();
    expect(phone.chat.messages, same(messages), reason: 'the same messages in the same order');
    expect([phone.chat.rows.first, phone.chat.rows.last.look.reactions.single.emoji], [same(yes), '❤️']);
    phone.messages = [_m(4, 'Bye'), ...phone.messages];
    await phone.chat.look();
    expect(words(phone), ['Bye', 'Yes', 'Hi']);
    expect(phone.chat.rows.last.message, same(hi.message));
  });

  test('why one was not sent, which only the page goes by, is on its row too', () async {
    Message failed(String? why) => Message(id: 1, kind: 'sms', address: '', body: 'Hi', date: _start, outgoing: true, state: 'failed', why: why);
    final phone = ChatPhone([failed(null)]);
    await phone.open();
    phone.messages = [failed('No service')];
    await phone.chat.look();
    expect([phone.chat.rows.single.message.why, phone.chat.messages!.single.why], ['No service', 'No service']);
  });

  group('a message just written', () {
    test('is not taken for one that was there, nor for one that came', () async {
      final phone = ChatPhone([_m(1, 'OK', out: true)]);
      await phone.open();
      phone.chat.send(_m(-10, 'OK', sending: true), flat: false);
      await phone.chat.look();
      expect(keys(phone), ['pending:-10', 'sms:1']);
      phone.messages = [_m(11, 'OK'), ...phone.messages];
      await phone.chat.look();
      expect(keys(phone), ['pending:-10', 'sms:11', 'sms:1']);
      phone.messages = [_m(12, '  OK  ', out: true), ...phone.messages];
      await phone.chat.look();
      expect([keys(phone), phone.chat.rows.first.message.key, phone.gone], [['pending:-10', 'sms:11', 'sms:1'], 'sms:12', ['pending:-10']]);
    });

    test('is one of two of the same words, each with a row of its own', () async {
      final phone = ChatPhone(const []);
      await phone.open();
      phone.chat
        ..send(_m(-1, 'Same words', sending: true), flat: false)
        ..send(_m(-2, 'Same words', sending: true), flat: false);
      phone.messages = [_m(3, 'Same words', out: true)];
      await phone.chat.look();
      expect([for (final it in phone.chat.rows) (it.key, it.message.key)], [('pending:-2', 'pending:-2'), ('pending:-1', 'sms:3')]);
      phone.messages = [_m(4, 'Same words', out: true), ...phone.messages];
      await phone.chat.look();
      expect([for (final it in phone.chat.rows) (it.key, it.message.key)], [('pending:-2', 'sms:4'), ('pending:-1', 'sms:3')]);
    });

    test('with a file is the one that came with a file', () async {
      final phone = ChatPhone(const []);
      await phone.open();
      phone.chat.send(_m(-1, 'look', sending: true, files: const [Attachment(id: -5, type: 'video/mp4')]), flat: false);
      phone.messages = [_m(2, 'look', out: true)];
      await phone.chat.look();
      expect(keys(phone), ['pending:-1', 'sms:2']);
      phone.messages = [_m(3, 'look', out: true, files: const [Attachment(id: 5, type: 'video/mp4')]), ...phone.messages];
      await phone.chat.look();
      expect([keys(phone), phone.gone], [['pending:-1', 'sms:2'], ['pending:-1']]);
    });

    test('that did not go is taken away, and let go of', () async {
      final phone = ChatPhone([_m(1, 'Hi')]);
      await phone.open();
      final sent = _m(-2, 'No', sending: true);
      phone.chat.send(sent, flat: false);
      await phone.chat.drop(sent);
      expect([words(phone), phone.gone], [['Hi'], ['pending:-2']]);
    });
  });

  test('a message the phone would not delete is there again at the next look', () async {
    final phone = ChatPhone([_m(2, 'Yes'), _m(1, 'Hi')]);
    await phone.open();
    await phone.chat.drop(phone.chat.rows.first.message);
    expect(words(phone), ['Hi']);
    await phone.chat.look();
    expect(words(phone), ['Yes', 'Hi']);
  });

  test('a core that failed is handed all of it again', () async {
    final phone = ChatPhone([_m(2, 'Yes'), _m(1, 'Hi')]);
    await phone.open();
    phone.chat.send(_m(-3, 'On its way', sending: true), flat: false);
    final running = AppCore.of(phone.app).running;
    await running.debugFail().catchError((_) {});
    await running.settled;
    phone.messages = [_m(4, 'More'), ...phone.messages];
    await phone.chat.look();
    expect(words(phone), ['On its way', 'More', 'Yes', 'Hi']);
  });

  test('what is taken away as the core fails is not there again', () async {
    final phone = ChatPhone([_m(2, 'Yes'), _m(1, 'Hi')]);
    await phone.open();
    final sent = _m(-3, 'On its way', sending: true);
    phone.chat.send(sent, flat: false);
    final running = AppCore.of(phone.app).running;
    await running.settled;
    final yes = phone.chat.rows[1].message;
    running.debugFail().ignore();
    await Future.wait([phone.chat.drop(sent), phone.chat.drop(yes)]);
    await running.settled;
    expect([words(phone), phone.gone], [['Hi'], ['pending:-3']]);
  });

  group('a chat with a friend by username, whose messages the core has,', () {
    late UsernameChats chats;
    late OpenChat chat;
    final gone = <String>[];
    var looks = 0;
    setUp(() async {
      chats = UsernameChats.app = UsernameChats(buddies: () => const []);
      await chats.open();
      chats.sendBy = (_, _) async => false;
      await chats.send('@maya', 'Hi');
      final thread = await chats.send('@maya', 'Yes');
      gone.clear();
      looks = 0;
      chat = OpenChat(thread, limit: 120, inFront: () => true, onLook: () => looks++, onNews: (_) {}, letGo: (m) => gone.add(m.key))
        ..open(AppState(), ChatKind.friend, folds: true, flat: false);
      await chat.look();
      await chats.seat.running.settled;
    });
    tearDown(() {
      chat.end();
      UsernameChats.app = null;
    });
    List<String> words() => [for (final row in chat.rows) row.message.body];

    test('loses one that is deleted, and one on its way that did not go', () async {
      await chat.drop(chat.rows.first.message);
      expect(words(), ['Hi']);
      final sent = _m(-3, 'No', sending: true);
      chat.send(sent, flat: false);
      await chat.drop(sent);
      expect([words(), gone], [['Hi'], ['pending:-3']]);
    });

    test('keeps a message whose row only looks otherwise', () async {
      final yes = chat.rows.first;
      await chats.send('@maya', 'Soon');
      await chats.seat.running.settled;
      expect(words(), ['Soon', 'Yes', 'Hi']);
      expect((yes.look.last, chat.rows[1].look.last), (true, false));
      expect(chat.rows[1].message, same(yes.message));
    });

    test('is looked at once more where that is asked for as it was looked at', () async {
      looks = 0;
      unawaited(chat.look());
      await chat.look(read: true);
      expect(looks, 2);
    });
  });
}
