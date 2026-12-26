// A conversation has a read mark that only moves forward (ChatLine.readAt). Every device of the account is told when it
// moves (Own.read), and one coming back is told every mark (test/friends/read_sync_test.dart). Here: the marks
// themselves, as the conversations keep them.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:uplink_core/uplink_core.dart';

import '../support/chat_words.dart';

Buddy friend(String username) => Buddy.fromJson({'u': username, 'i': 'id-$username', 'k': base64Encode(List.filled(65, 4)), 's': 'yes'})!;

typedef Device = ({UsernameChats chats, List<({String address, int at})> told});

/// A message as another device hands it over.
PastRow past(String body, int at, {bool mine = false}) => (body: body, at: at, out: mine, mid: '', kept: 0);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null));

  final friends = [friend('ben'), friend('amy')];

  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('read-marks'));
  tearDown(() => folder.deleteSync(recursive: true));

  /// A device's conversations, with every mark it told the account's other devices in [told]. They begin with what a
  /// build from before had, [old], and are there for [again] where they are [kept].
  Future<Device> device({bool kept = false, Map<String, Object?> old = const {}}) async {
    final told = <({String address, int at})>[];
    final chats = UsernameChats(buddies: () => friends);
    addTearDown(chats.close);
    await chats.open(file: kept ? '${folder.path}/chats.db' : null, record: utf8.encode(jsonEncode(old)));
    // No route is up, so what the others are to be told is kept until one is.
    final said = <String, Object?>{};
    chats.seat.running.add(CorePart(
      kept: {'read_out': ''},
      keep: (_, value) {
        for (final MapEntry(key: address, value: at) in (jsonDecode(value) as Map<String, Object?>).entries) {
          if (said[address] != at) told.add((address: address, at: (said[address] = at)! as int));
        }
      },
      begin: (core) => core.friendsBegin(false, (up: false, relay: '', device: null)).ignore(),
    ));
    return (chats: chats, told: told);
  }

  /// [d] once the app is started again there.
  Future<Device> again(Device d) async {
    await d.chats.close();
    return device(kept: true);
  }

  ChatLine chat(UsernameChats c, String address) => c.withAddress(address)!;
  bool unread(UsernameChats c, String address) => chat(c, address).unread;

  /// What is written in the conversation with [address] and when, the oldest first.
  Future<List<(Object?, Object?)>> rows(UsernameChats c, String address) async =>
      [for (final m in (await c.messages(chat(c, address).id, 0)).reversed) (m['body'], m['date'])];

  group('on one device', () {
    test('what a friend writes is unread; read, the mark is its time and the other devices are told once', () async {
      final d = await device();
      await d.chats.textIn('@ben', 'are you coming?', 1000);
      await d.chats.textIn('@ben', 'hello?', 2000);
      expect(unread(d.chats, '@ben'), isTrue);
      final ben = chat(d.chats, '@ben').id;
      await d.chats.markRead(ben);
      expect(unread(d.chats, '@ben'), isFalse);
      expect(chat(d.chats, '@ben').readAt, 2000);
      expect(d.told, [(address: '@ben', at: 2000)]);
      // Read again with nothing new (the conversation's page asks at every change): nothing is said twice.
      await d.chats.markRead(ben);
      await d.chats.markRead(ben);
      expect(d.told.length, 1);
    });

    test('answered, what came before the answer is read', () async {
      final d = await device();
      await d.chats.textIn('@ben', 'are you coming?', 1000);
      expect(unread(d.chats, '@ben'), isTrue);
      await d.chats.textOut('@ben', 'on my way', at: 3000);
      expect(unread(d.chats, '@ben'), isFalse);
      expect(chat(d.chats, '@ben').readAt, 3000);
    });

    test('open in front of the person, what comes is read as it comes and the other devices are told', () async {
      final d = await device();
      await d.chats.setOpen(await d.chats.threadWith('@ben'));
      await d.chats.textIn('@ben', 'look at this', 5000);
      expect(unread(d.chats, '@ben'), isFalse);
      expect(d.told, [(address: '@ben', at: 5000)]);
      // No longer in front (the conversation's page says so as the app is left): what comes now is unread.
      await d.chats.setOpen(-1);
      await d.chats.textIn('@ben', 'did you see it?', 6000);
      expect(unread(d.chats, '@ben'), isTrue);
      expect(d.told.length, 1);
    });

    test('a friend whose clock runs behind is still news: what has just come is kept just after what was read', () async {
      final d = await device();
      await d.chats.textOut('@ben', 'ping', at: 10000);
      expect(chat(d.chats, '@ben').readAt, 10000);
      // Their phone says it is a minute and a half ago.
      await d.chats.textIn('@ben', 'pong', 8500);
      expect(unread(d.chats, '@ben'), isTrue);
      expect(await rows(d.chats, '@ben'), [('ping', 10000), ('pong', 10001)], reason: 'under the message it answers, not over it');
      // The mark that read "ping" comes again from another device (it passes on what moved it, and a device coming
      // back is told every mark): it read nothing of "pong" the first time, and reads nothing of it now.
      expect(await d.chats.readUpTo('@ben', 10000), isFalse);
      expect(await d.chats.readUpTo('@ben', 9000), isFalse);
      expect(unread(d.chats, '@ben'), isTrue);
      // Read here: the mark moves past it, and the other devices are told a mark that reads it there too.
      await d.chats.markRead(chat(d.chats, '@ben').id);
      expect(unread(d.chats, '@ben'), isFalse);
      expect(chat(d.chats, '@ben').readAt, 10001);
      expect(d.told, [(address: '@ben', at: 10001)]);
      // The same on the device that was told: its copy of "pong" is kept at the same moment, and the mark reads it.
      final other = await device();
      await other.chats.textOut('@ben', 'ping', at: 10000);
      await other.chats.textIn('@ben', 'pong', 8500);
      expect(unread(other.chats, '@ben'), isTrue);
      expect(await other.chats.readUpTo('@ben', 10001), isTrue);
      expect(unread(other.chats, '@ben'), isFalse);
    });

    test('unread is exactly: something from the friend is newer than the mark, whatever came in whatever order', () async {
      final rnd = Random(11);
      for (var round = 0; round < 300; round++) {
        final d = await device();
        final ben = await d.chats.threadWith('@ben');
        for (var step = 0; step < 30; step++) {
          final at = 1000 + rnd.nextInt(5000);
          switch (rnd.nextInt(6)) {
            case 0:
              await d.chats.textIn('@ben', 'live $step', at);
            case 1:
              await d.chats.textIn('@ben', 'copy $step', at, fresh: false);
            case 2:
              await d.chats.textOut('@ben', 'mine $step', at: at);
            case 3:
              await d.chats.readUpTo('@ben', at);
            case 4:
              await d.chats.markRead(ben);
            case 5:
              await d.chats.keepHistory('@ben', [past('past $step', at, mine: rnd.nextBool())], readAt: rnd.nextBool() ? 1000 + rnd.nextInt(5000) : 0);
          }
          final newest = [for (final m in await d.chats.messages(ben, 0)) if (m['outgoing'] == false) m['date']! as int].fold(0, max);
          final now = d.chats[ben]!;
          expect(now.unread, newest > now.readAt, reason: 'round $round step $step: newest from them $newest, read to ${now.readAt}');
        }
      }
    });

    test('a missed call is unread; a call one made is not', () async {
      final d = await device();
      await d.chats.callNote('@amy', 'Missed call', 4000, out: false);
      expect(unread(d.chats, '@amy'), isTrue);
      await d.chats.markRead(chat(d.chats, '@amy').id);
      await d.chats.callNote('@amy', 'No answer', 5000, out: true);
      expect(unread(d.chats, '@amy'), isFalse);
    });

    test('a friend whose clock runs ahead does not stand over everything until then', () async {
      final d = await device();
      final tomorrow = DateTime.now().add(const Duration(days: 1)).millisecondsSinceEpoch;
      await d.chats.textIn('@ben', 'from the future', tomorrow);
      final date = d.chats.conversation(chat(d.chats, '@ben'))['date'] as int;
      expect(date <= DateTime.now().millisecondsSinceEpoch, isTrue);
      // Kept as it was written all the same: the account's other devices know the message by its time.
      expect(await rows(d.chats, '@ben'), [('from the future', tomorrow)]);
    });
  });

  group('from another device of the account', () {
    test('a mark moves the one here forward, never back, and reads what it covers', () async {
      final d = await device();
      await d.chats.textIn('@ben', 'one', 1000);
      await d.chats.textIn('@ben', 'two', 2000);
      expect(await d.chats.readUpTo('@ben', 1000), isTrue);
      expect(unread(d.chats, '@ben'), isTrue, reason: 'the second has not been read anywhere');
      expect(await d.chats.readUpTo('@ben', 2000), isTrue);
      expect(unread(d.chats, '@ben'), isFalse);
      // An older mark, late: nothing.
      expect(await d.chats.readUpTo('@ben', 1500), isFalse);
      expect(chat(d.chats, '@ben').readAt, 2000);
      // The same one again: nothing.
      expect(await d.chats.readUpTo('@ben', 2000), isFalse);
      // What came from another device is never told back as this device's own reading.
      expect(d.told, isEmpty);
    });

    test('a copy of something the account has read arrives read; one that is newer arrives unread', () async {
      final d = await device();
      await d.chats.readUpTo('@ben', 5000);
      // Passed on by another device, days late: it was read there long ago.
      await d.chats.textIn('@ben', 'read on the phone on Monday', 4000, fresh: false);
      expect(unread(d.chats, '@ben'), isFalse);
      await d.chats.textIn('@ben', 'and this came after', 6000, fresh: false);
      expect(unread(d.chats, '@ben'), isTrue);
    });

    test('the answer written on another device reads the conversation here', () async {
      final d = await device();
      await d.chats.textIn('@ben', 'are you coming?', 1000);
      expect(unread(d.chats, '@ben'), isTrue);
      // The copy of what was answered on the phone.
      await d.chats.textOut('@ben', 'on my way', at: 1500);
      expect(unread(d.chats, '@ben'), isFalse);
    });

    test('a mark for someone who is no friend of this account makes no conversation', () async {
      final d = await device();
      expect(await d.chats.readUpTo('@stranger', 5000), isFalse);
      expect(await d.chats.readUpTo('+15551230000', 5000), isFalse);
      expect(await d.chats.readUpTo('@ben', 0), isFalse);
      expect(d.chats.all, isEmpty);
      // A friend with nothing said yet: the mark is kept for when the messages come.
      expect(await d.chats.readUpTo('@ben', 5000), isTrue);
      await d.chats.textIn('@ben', 'read on the phone', 4000, fresh: false);
      expect(unread(d.chats, '@ben'), isFalse);
      expect((await d.chats.sorted()).map((it) => it.address), ['@ben']);
    });

    test('marks in any order, any number of times, end at the same one on every device', () async {
      final rnd = Random(7);
      for (var round = 0; round < 200; round++) {
        final marks = [for (var i = 0; i < 12; i++) 1000 + rnd.nextInt(9000)];
        final messages = [for (var i = 0; i < 8; i++) 1000 + rnd.nextInt(9000)];
        final ends = <(int, bool)>{};
        for (var deviceNo = 0; deviceNo < 4; deviceNo++) {
          final d = await device();
          final work = <Future<void> Function()>[
            for (final m in marks) () => d.chats.readUpTo('@ben', m),
            for (final m in marks.take(4)) () => d.chats.readUpTo('@ben', m),
            for (final m in messages) () => d.chats.textIn('@ben', 'm$m', m, fresh: false),
          ]..shuffle(rnd);
          for (final w in work) {
            await w();
          }
          // Every mark that was sent has been heard by now: one more hearing of the newest settles what came after it.
          await d.chats.readUpTo('@ben', marks.reduce(max));
          ends.add((chat(d.chats, '@ben').readAt, unread(d.chats, '@ben')));
        }
        expect(ends.length, 1, reason: 'every device ends the same: $ends');
        expect(ends.single.$1, marks.reduce(max));
        expect(ends.single.$2, messages.reduce(max) > marks.reduce(max));
      }
    });
  });

  group('handed over to a device coming back', () {
    test('with marks: what was read there is read here, and what was read nowhere is unread here too', () async {
      final d = await device();
      final handed = [past('read on the phone', 1000), past('my answer there', 2000, mine: true), past('came after, read nowhere', 3000)];
      expect(await d.chats.keepHistory('@ben', handed, readAt: 2000), 3);
      expect(unread(d.chats, '@ben'), isTrue);
      expect(chat(d.chats, '@ben').readAt, 2000);
      // Read there since: its mark comes.
      await d.chats.readUpTo('@ben', 3000);
      expect(unread(d.chats, '@ben'), isFalse);

      final e = await device();
      expect(await e.chats.keepHistory('@amy', [past('all read there', 1000)], readAt: 1000), 1);
      expect(unread(e.chats, '@amy'), isFalse);
    });

    test('never read on the device that hands it over (its mark is 0): unread here too', () async {
      final d = await device();
      expect(await d.chats.keepHistory('@ben', [past('hello?', 1000)], readAt: 0), 1);
      expect(unread(d.chats, '@ben'), isTrue);
      expect(chat(d.chats, '@ben').readAt, 0);
    });

    test('read here further than the device that hands it over knows: what it hands over is read', () async {
      final d = await device();
      await d.chats.readUpTo('@ben', 5000);
      expect(await d.chats.keepHistory('@ben', [past('read on a third device', 4000)], readAt: 1000), 1);
      expect(unread(d.chats, '@ben'), isFalse);
      expect(chat(d.chats, '@ben').readAt, 5000);
    });

    test('a mark alone, with nothing new: the conversation read on the other device is read here', () async {
      final d = await device();
      await d.chats.textIn('@ben', 'came to both', 1000);
      expect(unread(d.chats, '@ben'), isTrue);
      expect(await d.chats.keepHistory('@ben', [past('came to both', 1000)], readAt: 1000), 0);
      expect(unread(d.chats, '@ben'), isFalse);
    });

    test('from a build that says no mark, nothing is made unread and nothing is read, as before', () async {
      final d = await device();
      expect(await d.chats.keepHistory('@ben', [past('old', 1000)]), 1);
      expect(unread(d.chats, '@ben'), isFalse);
      await d.chats.textIn('@ben', 'new', 5000);
      expect(await d.chats.keepHistory('@ben', [past('older still', 500)]), 1);
      expect(unread(d.chats, '@ben'), isTrue);
    });

    test('open in front of the person as it arrives: read, and the other devices told', () async {
      final d = await device();
      await d.chats.setOpen(await d.chats.threadWith('@ben'));
      await d.chats.keepHistory('@ben', [past('while you were away', 3000)], readAt: 1000);
      expect(unread(d.chats, '@ben'), isFalse);
      expect(d.told, [(address: '@ben', at: 3000)]);
    });
  });

  // As on a phone, where a text brings its conversation back (Store.setArchived in Messaging.kt, Store.backFromArchive
  // beside Google Messages).
  group('news brings an archived conversation back', () {
    bool archived(UsernameChats c, String address) => chat(c, address).archived;

    /// A conversation with [address] that has been read up to 2000 and put in the archive.
    Future<Device> put(String address, {bool kept = false}) async {
      final d = await device(kept: kept);
      await d.chats.textIn(address, 'see you there', 1000);
      await d.chats.textOut(address, 'see you', at: 2000);
      await d.chats.archive(chat(d.chats, address).id, true);
      expect(archived(d.chats, address), isTrue);
      expect((await d.chats.sorted()).map((it) => it.address), isNot(contains(address)));
      expect((await d.chats.sorted(archived: true)).map((it) => it.address), contains(address));
      return d;
    }

    test('what the friend writes next: back in the list, unread', () async {
      final d = await put('@ben');
      await d.chats.textIn('@ben', 'running late', 3000);
      expect(archived(d.chats, '@ben'), isFalse);
      expect(unread(d.chats, '@ben'), isTrue);
      expect((await d.chats.sorted()).map((it) => it.address), contains('@ben'));
      expect(await d.chats.sorted(archived: true), isEmpty);
    });

    test('whatever their clock says: what has just come is news', () async {
      final d = await put('@ben');
      // Stamped before what was read here (their clock runs behind): kept just after it, and news all the same.
      await d.chats.textIn('@ben', 'running late', 1500);
      expect(archived(d.chats, '@ben'), isFalse);
      expect(unread(d.chats, '@ben'), isTrue);
    });

    test('a call missed from them: back in the list; a call one made leaves it put away', () async {
      final d = await put('@ben');
      await d.chats.callNote('@ben', 'Called', 2500, out: true);
      expect(archived(d.chats, '@ben'), isTrue);
      await d.chats.callNote('@ben', 'Missed call', 3000, out: false);
      expect(archived(d.chats, '@ben'), isFalse);
      expect(unread(d.chats, '@ben'), isTrue);
    });

    test('open in front of the person as it comes: read, and back in the list', () async {
      final d = await put('@ben');
      await d.chats.setOpen(chat(d.chats, '@ben').id);
      await d.chats.textIn('@ben', 'running late', 3000);
      expect(archived(d.chats, '@ben'), isFalse);
      expect(unread(d.chats, '@ben'), isFalse);
    });

    test('a copy of what the account has read already leaves it put away', () async {
      final d = await put('@ben');
      await d.chats.textIn('@ben', 'from last week', 500, fresh: false);
      await d.chats.textIn('@ben', 'see you there', 2000, fresh: false);
      expect(archived(d.chats, '@ben'), isTrue);
      expect(unread(d.chats, '@ben'), isFalse);
      // A copy of something newer than anything read is news here too.
      await d.chats.textIn('@ben', 'running late', 3000, fresh: false);
      expect(archived(d.chats, '@ben'), isFalse);
      expect(unread(d.chats, '@ben'), isTrue);
    });

    test('what one writes oneself, here or on another device, leaves it put away', () async {
      final d = await put('@ben');
      await d.chats.textOut('@ben', 'on my way');
      await d.chats.textOut('@ben', 'nearly there', at: 4000);
      expect(archived(d.chats, '@ben'), isTrue);
    });

    test('handed over by a device coming back: what was read nowhere brings it back, what was read does not', () async {
      final read = await put('@ben');
      await read.chats.keepHistory('@ben', [past('an old one', 1500)], readAt: 2000);
      expect(archived(read.chats, '@ben'), isTrue, reason: 'older than what the account has read');
      await read.chats.keepHistory('@ben', [past('running late', 3000)], readAt: 3000);
      expect(archived(read.chats, '@ben'), isTrue, reason: 'read on the device that hands it over');
      expect(unread(read.chats, '@ben'), isFalse);

      final news = await put('@amy');
      await news.chats.keepHistory('@amy', [past('running late', 3000)], readAt: 2000);
      expect(archived(news.chats, '@amy'), isFalse, reason: 'read nowhere');
      expect(unread(news.chats, '@amy'), isTrue);
    });

    test('archived on another device, where it was to be seen: what is handed over after leaves it there', () async {
      final d = await device();
      await d.chats.takeMarks({'archived:@ben': 9000});
      await d.chats.keepHistory('@ben', [past('running late', 3000)], readAt: 2000);
      expect(archived(d.chats, '@ben'), isTrue);
      expect(unread(d.chats, '@ben'), isTrue);
      await d.chats.keepHistory('@ben', [past('here now', 9500)], readAt: 2000);
      expect(archived(d.chats, '@ben'), isFalse, reason: 'written after it was archived');
    });

    test('a mark from another device moves nothing out of the archive', () async {
      final d = await put('@ben');
      await d.chats.readUpTo('@ben', 5000);
      expect(archived(d.chats, '@ben'), isTrue);
    });

    test('kept: back in the list after the app is opened again', () async {
      final d = await put('@ben', kept: true);
      await d.chats.textIn('@ben', 'running late', 3000);
      final after = await again(d);
      expect(archived(after.chats, '@ben'), isFalse);
      expect(unread(after.chats, '@ben'), isTrue);
    });
  });

  group('kept', () {
    test('a mark is written with the conversation and read back', () async {
      final d = await device(kept: true);
      await d.chats.textIn('@ben', 'one', 1000);
      await d.chats.markRead(chat(d.chats, '@ben').id);
      await d.chats.textIn('@amy', 'two', 2000);
      final after = await again(d);
      expect(chat(after.chats, '@ben').readAt, 1000);
      expect(unread(after.chats, '@ben'), isFalse);
      expect(unread(after.chats, '@amy'), isTrue);
      expect(after.chats.readMarks(), {'@ben': 1000}, reason: 'one never read has no mark to tell');
    });

    test('what a build from before read marks kept: read conversations are read up to their newest, unread ones stay unread', () async {
      final old = {
        'next': 9,
        'threads': [
          {'id': 3, 'a': '@ben', 'm': 100, 'u': false, 'rows': [{'i': 1, 'b': 'hi', 't': 1000, 'o': false, 's': 'received'}, {'i': 2, 'b': 'yo', 't': 2000, 'o': true, 's': 'sent'}]},
          {'id': 5, 'a': '@amy', 'm': 100, 'u': true, 'rows': [{'i': 3, 'b': 'hello?', 't': 3000, 'o': false, 's': 'received'}]},
        ],
      };
      final d = await device(old: old);
      expect((d.chats[3]!.readAt, d.chats[5]!.readAt), (2000, 0));
      expect(unread(d.chats, '@amy'), isTrue);
      // A copy of something old that the phone passes on is not news in the conversation that was read.
      await d.chats.textIn('@ben', 'from last week', 500, fresh: false);
      expect(unread(d.chats, '@ben'), isFalse);
    });
  });
}
