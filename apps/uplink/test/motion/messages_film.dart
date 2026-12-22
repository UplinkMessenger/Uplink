// The conversation list and the thread, on film.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/chat/snooze.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/thread.dart' show ThreadScreen;

import '../studio/fixtures.dart';
import 'film.dart';

void main() {
  late StudioData data;
  const box = Rect.fromLTWH(386, 360, 624, 400);
  Finder key(String k) => find.byKey(ValueKey(k));
  var f1 = 1;
  setUpAll(() async => data = await filmSet());

  Future<void> chat(Film f, {int id = 1, Size size = const Size(1180, 760)}) async {
    f1 = id;
    await f.open(size: size);
    f.app.openThread(id, [Person.from(person((id - 1) % names.length))]);
    await f.rest();
    // The sample lists hold no nulls by type; what is said on film does.
    data.phone.history[id] = [for (final m in data.phone.history[id] ?? const []) <String, Object?>{...m}];
  }

  /// Someone says something: it is in their chat, and the chat at the head of the list.
  void say(int id, String text) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final phone = data.phone, line = phone.rows.firstWhere((r) => r['id'] == id);
    phone.history[id] = [
      {'id': now, 'kind': 'sms', 'address': number((id - 1) % names.length), 'body': text, 'date': now, 'outgoing': false, 'state': 'received'},
      ...?phone.history[id],
    ];
    line
      ..['snippet'] = text
      ..['date'] = now
      ..['unread'] = f1 != id;
    phone.rows.sort((a, b) => (b['date']! as int).compareTo(a['date']! as int));
    Sms.instance.changes.add(id);
  }

  Finder row(int id) => find.byKey(ValueKey('swipe-$id'));

  film('travel-chats', 'Travel: the open chat', (f) async {
    await chat(f);
    f.place(f.tester.getCenter(row(6)) + const Offset(40, 40));
    await f.shoot('travel-chats', const Rect.fromLTWH(70, 150, 316, 420), () async {
      await f.roll(200);
      await f.click(row(5), ms: 360);
      await f.roll(700);
      await f.click(row(1), ms: 300);
      await f.roll(700);
    });
  }, () => data);

  film('list-settle', 'Settle: a chat moves up the list', (f) async {
    await chat(f, id: 2);
    f.place(f.tester.getCenter(row(6)) + const Offset(420, 60));
    await f.shoot('list-settle', const Rect.fromLTWH(70, 150, 316, 460), () async {
      await f.roll(300);
      say(7, 'Notes are in the thread, have a look.');
      await f.roll(1100);
      say(4, 'Uploaded. All yours.');
      await f.roll(1000);
    });
  }, () => data);

  film('home-count', 'Roll: what is waiting', (f) async {
    await chat(f, id: 2);
    f.place(f.tester.getCenter(row(6)) + const Offset(420, 60));
    await f.shoot('home-count', const Rect.fromLTWH(0, 0, 386, 330), () async {
      await f.roll(300);
      for (final (i, id) in [7, 4, 6].indexed) {
        say(id, const ['Notes are in the thread.', 'Uploaded. All yours.', 'See you there!'][i]);
        await f.roll(800);
      }
    });
  }, () => data);

  film('message-arrives', 'Settle: a message arrives', (f) async {
    await chat(f, size: const Size(1010, 760));
    f.place(const Offset(700, 420));
    await f.shoot('message-arrives', box, () async {
      await f.roll(300);
      say(1, 'The mobile crop is in there as well.');
      await f.roll(1100);
      say(1, 'Tell me what you think.');
      await f.roll(1000);
    });
  }, () => data);

  film('reply-bar', 'Unfold: the message being answered', (f) async {
    await chat(f, size: const Size(1010, 760));
    f.place(const Offset(700, 560));
    final words = find.descendant(of: find.byType(ThreadScreen), matching: find.textContaining('The desktop version is ready.')).first;
    await f.shoot('reply-bar', box, () async {
      await f.roll(100);
      await f.moveTo(f.tester.getCenter(words), ms: 300);
      await f.roll(200);
      await f.click(key('hover-reply'), ms: 260);
      await f.moveTo(const Offset(720, 600), ms: 300);
      await f.roll(500);
      await f.click(key('thread-replying-stop'), ms: 300);
      await f.roll(600);
    });
  }, () => data);

  film('send-wakes', 'Send wakes when there is something to send', (f) async {
    await chat(f, size: const Size(1010, 760));
    f.place(const Offset(760, 600));
    final field = find.byType(EditableText).last;
    await f.shoot('send-wakes', const Rect.fromLTWH(590, 560, 420, 200), () async {
      await f.roll(200);
      await f.click(field, ms: 300);
      for (final (i, _) in 'On it.'.characters.indexed) {
        await f.tester.enterText(field, 'On it.'.substring(0, i + 1));
        await f.roll(i == 0 ? 400 : 60);
      }
      await f.roll(200);
      await f.click(key('composer-send'), ms: 360);
      await f.roll(900);
    });
  }, () => data);

  film('sent-ticks', 'Ticks are drawn as they happen', (f) async {
    await chat(f, size: const Size(1010, 760));
    f.place(const Offset(700, 480));
    final now = DateTime.now().millisecondsSinceEpoch, phone = data.phone;
    void mine(String state) {
      phone.history[1] = [
        {'id': 190, 'kind': 'sms', 'address': '', 'body': 'Perfect, shipping it now.', 'date': now, 'outgoing': true, 'state': state},
        ...phone.history[1]!.where((m) => m['id'] != 190),
      ];
      Sms.instance.changes.add(1);
    }

    mine('sending');
    await f.rest();
    await f.shoot('sent-ticks', const Rect.fromLTWH(700, 520, 310, 180), () async {
      await f.roll(300);
      for (final s in ['sent', 'delivered', 'read']) {
        mine(s);
        await f.roll(850);
      }
    });
  }, () => data);

  film('reaction', 'Reactions: the chat makes room', (f) async {
    await chat(f, size: const Size(1010, 760));
    f.place(const Offset(700, 470));
    void react(String emoji, String quote, int id) {
      final phone = data.phone;
      phone.history[1] = [
        {'id': id, 'kind': 'sms', 'address': number(0), 'body': '$emoji to “$quote”', 'date': DateTime.now().millisecondsSinceEpoch, 'outgoing': false, 'state': 'received'},
        ...phone.history[1]!,
      ];
      Sms.instance.changes.add(1);
    }

    await f.shoot('reaction', box, () async {
      await f.roll(300);
      react('❤️', 'Yes, both sizes are in the launch folder.', 191);
      await f.roll(900);
      react('🎉', 'Yes, both sizes are in the launch folder.', 192);
      await f.roll(900);
    });
  }, () => data);

  film('jump-light', 'Light: the message you asked for', (f) async {
    final phone = data.phone, now = DateTime.now().millisecondsSinceEpoch;
    const words = ['Did the icons land?', 'They did, on Tuesday.', 'Could you check the cover once more?', 'Sure, give me ten minutes.', 'No rush at all.', 'The crop is a touch tight on phones.', 'I’ll open it up a little.', 'Thank you!'];
    phone.history[1] = [
      {'id': 199, 'kind': 'sms', 'address': '', 'body': 'Fixed the crop.', 'date': now, 'outgoing': true, 'state': 'delivered'},
      for (var i = 0; i < 24; i++)
        {'id': 180 - i, 'kind': 'sms', 'address': i.isOdd ? '' : number(0), 'body': words[i % 8], 'date': now - (i + 1) * 240000, 'outgoing': i.isOdd, 'state': i.isOdd ? 'delivered' : 'received'},
    ];
    await chat(f, size: const Size(1010, 760));
    f.place(const Offset(700, 470));
    await f.shoot('jump-light', const Rect.fromLTWH(386, 200, 624, 480), () async {
      await f.roll(250);
      Snoozed.instance.showOnOpen(Snoozed.text(1), 'sms:167');
      await f.roll(1900);
    });
  }, () => data);
}
