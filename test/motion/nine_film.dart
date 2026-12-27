// The nine ideas Matt picked, on film from the app's own screens.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/chat/here.dart';
import 'package:ghost_messaging/chat/typing.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:uplink_crypto/crypto.dart' show NetCrypto;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/souls/souls_send.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;

import '../studio/fixtures.dart';
import 'film.dart';
import '../support/space_store.dart';

/// The studio's phone, with a photo in one of its messages.
class _Phone implements SmsCalls, CapableCalls {
  _Phone(this.phone);
  final StudioPhone phone;

  /// A photo to look at: one put beside the films, or a face from the design studio.
  static final cover = [File('build/motion/in/cabin-tall.png'), File('tool/design-studio/faces/3.jpg')].firstWhere((f) => f.existsSync()).readAsBytesSync();

  @override
  Set<String> get caps => phone.caps;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async => method == 'part' ? cover as T : phone.invokeMethod<T>(method, arguments);
}

class _Receipts extends SoulsReceipts {
  final known = <String>{};
  void know(String id) {
    known.add(id);
    notifyListeners();
  }

  @override
  SoulsCardState stateOf(SoulsCard card, {required String from, required String to}) => known.contains(card.id) ? SoulsCardState.confirmed : SoulsCardState.unknown;
  @override
  Future<bool> check(SoulsCard card, {required String from, required String to, SoulsApi? api}) async => known.contains(card.id);
  @override
  void keep(SoulsReceipt r) {}
}

/// The studio's own line, on which others can be heard.
class _Line extends LocalRoute {
  _Line(super.me);
  final heard = StreamController<({String room, String from, Uint8List bytes})>.broadcast(sync: true);
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => heard.stream;
}

/// Friends who take whatever is sent.
class _Sends extends Friends {
  _Sends(this.sent) : super(_NoPort());
  final void Function(String words) sent;
  @override
  bool isFriend(String address) => address.startsWith('@');
  @override
  bool get available => true;
  @override
  Future<void> look() async {}
  @override
  Future<void> sendTyping(String address, bool on) async {}
  @override
  Future<bool> sendText(String address, String words) async {
    sent(words);
    return true;
  }
}

class _NoPort extends Fake implements FriendsPort {
  @override
  bool get internet => true;
}

const stage = Rect.fromLTWH(0, 0, 1180, 760);

void main() {
  late StudioData data;
  var id = 0;
  Map<String, Object?> said(int? who, String words, int minutes, {int? photo}) => {
    'id': 5000 + ++id, 'kind': photo != null ? 'mms' : 'sms', 'address': who == null ? '' : number(who), 'body': words, 'date': ago(minutes), 'outgoing': who == null, 'state': who == null ? 'delivered' : 'received',
    if (photo != null) 'parts': [{'id': photo, 'type': 'image/png', 'name': 'evening.png'}],
  };
  setUpAll(() async {
    data = await filmSet();
    Sms.calls = _Phone(data.phone);
    await Sms.instance.part(77);
  });

  Future<void> chat(Film f, int i, {Size size = const Size(1180, 760), String? address}) async {
    await f.open(size: size);
    f.app.openThread(i + 1, [Person.from({...person(i), 'address': ?address})]);
    await f.rest();
  }

  film('photo-light', 'A photo lights the dark round it', (f) async {
    data.phone.history[1] = [
      said(0, 'Two nights, and there is a fire pit', 3),
      said(0, 'Tonight, from the porch', 4, photo: 77),
      said(null, 'Tell me you found somewhere', 9),
    ];
    await chat(f, 0);
    f.place(const Offset(760, 700));
    final photo = find.byElementPredicate((e) => e.widget is RawImage && (e.size?.width ?? 0) > 160 && (e.size?.height ?? 0) > 100);
    await f.shoot('photo-light', stage, () async {
      await f.roll(260);
      await f.click(photo.last, ms: 420);
      for (var i = 0; i < 6; i++) {
        await f.tester.pump(const Duration(milliseconds: 4));
        await f.real(60);
      }
      await f.roll(1700);
    });
  }, () => data);

  film('engraved', 'Money sent, engraved as a note is once it has gone through', (f) async {
    final sam = Buddy(username: 'samrivera', id: 'sam', key: '', name: names[1], picture: base64Encode(studioFace(1)!), state: 'yes');
    Buddies.instance.all = [sam];
    final row = data.phone.rows.firstWhere((r) => r['id'] == 2), was = row['people'], had = SoulsReceipts.instance;
    final receipts = SoulsReceipts.instance = _Receipts();
    row['people'] = [{...person(1), 'address': '@samrivera'}];
    addTearDown(() {
      Buddies.instance.all = [];
      SoulsReceipts.instance = had;
      row['people'] = was;
    });
    final one = SoulsCard(souls: 5, id: 'a1' * 16, note: 'for the coffee'), two = SoulsCard(souls: 40, id: 'c7' * 16);
    receipts.know(one.id);
    data.phone.history[2] = [said(null, two.words, 1), said(1, 'The long table is paid for. Forty each', 5), said(1, one.words, 60), said(null, 'You owe me a coffee for that', 62)];
    await chat(f, 1, address: '@samrivera');
    f.hideHand();
    await f.shoot('engraved', stage, () async {
      await f.roll(500);
      receipts.know(two.id);
      await f.roll(1900);
    });
  }, () => data);

  /// A message at a time of day, [back] days ago.
  Map<String, Object?> at(int back, int hour, int minute, int? who, String words, {int? photo}) {
    final now = DateTime.now();
    return {...said(who, words, 0, photo: photo), 'date': DateTime(now.year, now.month, now.day - back, hour, minute).millisecondsSinceEpoch};
  }

  const talk = [
    'Did the boat come back on time?', 'Twenty minutes early, somehow', 'That never happens', 'The captain had a train to catch', 'How was the crossing?', 'Flat as glass. I stood outside the whole way',
    'Jealous', 'You would have liked the lighthouse', 'Send me the one with the birds', 'When I find a signal', 'Are you eating properly', 'Soup. Bread. More soup', 'Good', 'Home on Thursday',
    'I moved the reading to eight', 'Perfect, I can make eight', 'Lee is bringing the lamp', 'The good one or the loud one', 'The good one', 'Then I am definitely coming',
  ];

  film('day-chapter', 'A day of talk opens as a chapter', (f) async {
    final hours = [8, 8, 9, 12, 12, 12, 12, 13, 15, 18, 18, 19, 19, 19, 20, 20, 21, 21, 21, 22];
    data.phone.history[1] = [
      for (var i = 5; i >= 0; i--) at(1, hours[i], i * 7, i.isEven ? 0 : null, talk[14 + i]),
      for (var i = 13; i >= 0; i--) at(2, hours[i + 3], (i * 11) % 60, i.isEven ? 0 : null, talk[i]),
      at(4, 17, 2, null, 'Call me when you land'),
      for (var i = 9; i >= 0; i--) at(6, hours[i + 8], (i * 13) % 60, i.isOdd ? 0 : null, talk[(i * 3) % 20]),
    ]..sort((a, b) => (b['date']! as int).compareTo(a['date']! as int));
    await chat(f, 0);
    f.place(const Offset(760, 400));
    await f.shoot('day-chapter', stage, () async {
      await f.roll(300);
      for (final by in [330.0, 420.0, 330.0]) {
        await f.wheel(-by);
        await f.roll(900);
      }
    });
  }, () => data);

  film('spine', 'A long chat, held by its spine', (f) async {
    final now = DateTime.now();
    final all = <Map<String, Object?>>[];
    for (var day = 0; day < 420; day++) {
      final much = (day * 7) % 11 < 4 ? 0 : [3, 1, 6, 0, 2, 9, 1][(day ~/ 9) % 7];
      for (var k = 0; k < much; k++) {
        all.add({
          ...said((day + k).isEven ? 0 : null, talk[(day * 3 + k) % 20], 0, photo: k == 2 && day % 37 < 6 ? 77 : null),
          'date': DateTime(now.year, now.month, now.day - day - 1, 21 - k, (day * 7) % 60).millisecondsSinceEpoch,
        });
      }
    }
    data.phone.history[1] = all;
    await chat(f, 0);
    f.place(const Offset(900, 420));
    await f.shoot('spine', stage, () async {
      await f.roll(400);
      await f.moveTo(const Offset(1172, 560), ms: 420);
      await f.roll(700);
      await f.moveTo(const Offset(1150, 250), ms: 900);
      await f.roll(500);
      await f.press();
      await f.roll(700);
      await f.moveTo(const Offset(760, 420), ms: 420);
      await f.roll(700);
    });
  }, () => data);

  /// The launch room, with [said] at its end and [votes] in, and a way for someone to vote.
  Future<void Function(String who, String poll, List<int> choices)> launch(Film f, List<HangoutMessage> said, Map<String, Map<String, (List<int>, int)>> votes) async {
    final was = data.room, ch = was.channel, line = _Line(data.keys.id);
    final store = MemoryHangoutStore()
      ..keepRoster(ch.chatRoom, Roster.first(ch.owner, kind: ch.kind))
      ..keepMessages(ch.chatRoom, [for (final m in was.messages) if (m.thread == null) m, ...said])
      ..keepVotes(ch.chatRoom, jsonEncode({for (final p in votes.entries) p.key: {for (final v in p.value.entries) v.key: [v.value.$1, v.value.$2]}}));
    final room = HangoutRoom(channel: ch, route: line, name: names[3], signer: KeysSigner(data.keys), store: store);
    for (final it in was.present.values) {
      await room.greets(it);
    }
    Voice.instance.putHangout(room);
    addTearDown(() => Voice.instance.putHangout(was));
    await f.open(size: const Size(1180, 760));
    await f.tester.runAsync(room.open);
    f.app.openSpace(ch);
    await f.rest();
    return (who, poll, choices) => line.heard.add((room: ch.chatRoom, from: who, bytes: NetCrypto.seal(ch.key, utf8.encode(jsonEncode({'t': 'vote', 'p': poll, 'c': choices, 'at': DateTime.now().millisecondsSinceEpoch})))));
  }

  (List<int>, int) ago3(int choice, int seconds) => ([choice], DateTime.now().millisecondsSinceEpoch - seconds * 1000);

  film('votes', 'A poll whose bars are the people in it', (f) async {
    final vote = await launch(f, [
      HangoutMessage(id: 'where', from: 'p0', name: names[0], text: 'Where do we read on Thursday?', at: ago(1), poll: PollSpec.of(['The long table, upstairs', 'Lee’s kitchen', 'The library steps'], shown: true)),
    ], {'where': {'p0': ago3(0, 50), 'p2': ago3(0, 40), 'p1': ago3(1, 30), data.keys.id: ago3(1, 12), 'p4': ago3(1, 20)}});
    f.place(const Offset(900, 640));
    await f.shoot('votes', stage, () async {
      await f.roll(500);
      await f.click(find.byKey(const ValueKey('poll-where-option-0')), ms: 500);
      await f.moveTo(const Offset(900, 680), ms: 300);
      await f.roll(700);
      vote('p5', 'where', [2]);
      await f.roll(800);
      vote('p4', 'where', [0]);
      await f.roll(1100);
    });
  }, () => data);

  film('poster', 'A gathering is a poster, filled by those who are in', (f) async {
    final until = DateTime.now().millisecondsSinceEpoch + 25 * 60000;
    final vote = await launch(f, [
      HangoutMessage(id: 'plan', from: 'p0', name: names[0], text: 'Reading group on the long table, soup first', at: ago(2), poll: PollSpec(options: PollSpec.gatheringOptions, gathering: (needed: 5, until: until))),
    ], {'plan': {'p0': ago3(0, 100), 'p2': ago3(0, 60)}});
    f.place(const Offset(900, 660));
    await f.shoot('poster', stage, () async {
      await f.roll(500);
      vote('p1', 'plan', [0]);
      await f.roll(900);
      await f.click(find.text('Count me in'), ms: 500);
      await f.roll(900);
      vote('p4', 'plan', [0]);
      await f.roll(1300);
    });
  }, () => data);

  /// The second chat as one with a friend by username, who takes whatever is sent.
  void friendly() {
    Buddies.instance.all = [Buddy(username: 'samrivera', id: 'sam', key: '', name: names[1], picture: base64Encode(studioFace(1)!), state: 'yes')];
    final row = data.phone.rows.firstWhere((r) => r['id'] == 2), was = row['people'];
    row['people'] = [{...person(1), 'address': '@samrivera'}];
    Friends.instance = _Sends((words) => data.phone.history[2]!.insert(0, said(null, words, 0)));
    addTearDown(() {
      Buddies.instance.all = [];
      Friends.instance = null;
      row['people'] = was;
    });
  }

  film('loud', 'Held down, Send says it louder', (f) async {
    friendly();
    data.phone.history[2] = [said(1, 'They put the result up. Go and look', 1), said(null, 'I can not look', 2), said(1, 'Look!', 3), said(null, 'Any news?', 40)];
    await chat(f, 1, address: '@samrivera');
    await f.click(find.byType(EditableText).last);
    await f.tester.enterText(find.byType(EditableText).last, 'We got it!');
    await f.rest();
    await f.shoot('loud', stage, () async {
      await f.moveTo(f.tester.getCenter(find.byKey(const ValueKey('composer-send'))), ms: 420);
      await f.hold(1500);
      await f.roll(1300);
    });
  }, () => data);

  film('thread', 'A thread is as thick as it is long', (f) async {
    HangoutMessage says(String id, int who, String words, int minutes, {String? thread}) => HangoutMessage(id: id, from: 'p$who', name: names[who], text: words, at: ago(minutes), thread: thread);
    await launch(f, [
      says('soup', 0, 'Soup on Thursday: lentil, or the green one?', 34),
      for (var i = 0; i < 3; i++) says('soup$i', i + 1, ['Green', 'The green one', 'Green, with the bread'][i], 30 - i, thread: 'soup'),
      says('lamp', 2, 'Who has the good lamp?', 20),
      for (var i = 0; i < 34; i++) says('lamp$i', [0, 1, 4, 2][i % 4], i == 33 ? 'It was in the boat the whole time' : talk[i % 20], 18 - i ~/ 3, thread: 'lamp'),
    ], {});
    f.place(const Offset(1000, 300));
    await f.shoot('thread', stage, () async {
      await f.roll(400);
      final lines = find.byKey(const ValueKey('thread-sheets'));
      await f.moveTo(f.tester.getCenter(lines.last), ms: 500);
      await f.roll(700);
      await f.moveTo(f.tester.getCenter(lines.at(lines.evaluate().length - 2)), ms: 420);
      await f.roll(600);
      await f.moveTo(const Offset(1000, 300), ms: 420);
      await f.roll(500);
    });
  }, () => data);

  film('both-here', 'Both of you have the chat open', (f) async {
    friendly();
    data.phone.history[2] = [said(1, 'Then I am definitely coming', 1), said(null, 'The good one', 2), said(1, 'The good one or the loud one?', 3), said(null, 'Lee is bringing the lamp', 4), said(1, 'Perfect, I can make eight', 9), said(null, 'I moved the reading to eight', 10)];
    await chat(f, 1, address: '@samrivera');
    f.hideHand();
    final room = Typing.friendChat('@samrivera');
    await f.shoot('both-here', stage, () async {
      await f.roll(500);
      Here.open.heard(room, 'sam', on: true);
      await f.roll(2200);
      Typing.instance.heard(room, 'sam', on: true);
      await f.roll(1700);
      Typing.instance.heard(room, 'sam', on: false);
      await f.roll(1300);
      Here.open.heard(room, 'sam', on: false);
      await f.roll(1200);
    });
    Here.open.clear();
    Typing.instance.clear();
  }, () => data);
}
