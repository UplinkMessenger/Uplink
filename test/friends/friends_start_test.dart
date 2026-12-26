import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/sms.dart' show E2eState;
import 'package:uplink_core/uplink_core.dart' show CoreFault, Turns;
import 'package:uplink_crypto/packet.dart';

import '../support/fake_friends.dart';
import '../support/given_time.dart';

// What comes to Friends (lib/friends/friends.dart) while the core can't take it: who is whose friend is not read, the
// conversations are not open, or the core has only just failed. The routes have said that it came, so it must not be lost.

const ann = '+15550001111', ben = '+15550002222';

/// A phone that at first can't read its records, or open its conversations, or that is slow to keep a text.
class _Phone extends FakePort {
  _Phone(super.me);
  bool reads = true, opens = true, full = false;
  Duration keepsIn = Duration.zero;

  @override
  Future<List<E2eState>> states() => reads ? super.states() : throw Exception('no records yet');
  @override
  AppCore get seat => opens ? super.seat : chats.seat;
  @override
  Future<int> storeOut(String address, String words, {int? at, String? id}) async {
    await _keeps();
    return super.storeOut(address, words, at: at, id: id);
  }

  @override
  Future<void> storeIn(String address, String words, int at, {String? id, String? score}) async {
    await _keeps();
    await super.storeIn(address, words, at, id: id, score: score);
  }

  Future<void> _keeps() async {
    await Future<void>.delayed(keepsIn);
    if (full) throw Exception('no room');
  }
}

void main() {
  late _Phone phone;
  late Friends friends;

  /// Ben's, whose friend Ann is by her number and by her username. It goes by the time of the test that asks for it.
  void begin() {
    phone = _Phone(ben)..other = FakePort(ann);
    phone.stand(ann, friend: 'yes');
    phone.stand('@ann', friend: 'yes');
    friends = Friends(phone);
  }

  tearDown(() => friends.shutdown());

  void comes(String words, {String from = ann}) => phone.arriveAgain(from, Envelope(kind: 'text', body: {'t': words}));
  List<String> came() => [for (final it in phone.came) it.words];

  /// Has the core fail: nothing can be asked of conversations that are not open. They are opened again with it.
  Future<void> fails() {
    final core = friends.port.seat.running;
    core.chatsEnd().ignore();
    return core.chatWith('@ann');
  }

  timedTest('while the records can\'t be read what comes waits for them, and nobody is told that they are no friend', () async {
    begin();
    phone.reads = false;
    await friends.start();
    comes('early');
    await Future<void>.delayed(const Duration(seconds: 5));
    phone.reads = true;
    await Future<void>.delayed(const Duration(minutes: 1));
    expect(came(), ['early']);
    expect(phone.sent.where((it) => it.envelope.kind == 'friend'), isEmpty);
    expect(friends.isFriend(ann), isTrue);
  });

  timedTest('while the conversations can\'t be opened friends are known, and what comes waits', () async {
    begin();
    phone.opens = false;
    await friends.start();
    expect(friends.isFriend(ann), isTrue);
    expect(await friends.sendText('@ann', 'nowhere to keep it'), isFalse);
    expect(await friends.sendText(ann, 'the phone keeps this'), isTrue);
    comes('to the conversations', from: '@ann');
    comes('to the phone');
    await Future<void>.delayed(const Duration(minutes: 1));
    expect(came(), ['to the phone']);
    phone.opens = true;
    await phone.open();
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(came(), ['to the phone', 'to the conversations']);

    // They were opened after friends began, and are when a turn fails too.
    await expectLater(fails(), throwsA(isA<CoreFault>()));
    comes('after that', from: '@ann');
    await Future<void>.delayed(const Duration(seconds: 5));
    expect(came().last, 'after that');
  });

  timedTest('what the phone is minutes in keeping is kept once, and again only where it could not be', () async {
    begin();
    phone
      ..keepsIn = const Duration(minutes: 3)
      ..full = true;
    await friends.start();
    comes('slowly');
    await Future<void>.delayed(const Duration(minutes: 4));
    expect(came(), isEmpty);
    phone.full = false;
    await Future<void>.delayed(const Duration(hours: 1));
    expect(came(), ['slowly']);
  });

  timedTest('what the person wrote goes by the routes though the phone was over a minute in keeping it', () async {
    begin();
    phone.keepsIn = const Duration(seconds: 90);
    await friends.start();
    expect(await friends.sendText(ann, 'slept in between'), isTrue);
    await Future<void>.delayed(const Duration(seconds: 1));
    expect([for (final row in phone.rows.values) row.words], ['slept in between']);
    expect(phone.sent.where((it) => it.envelope.kind == 'text'), hasLength(1));

    phone.full = true;
    expect(await friends.sendText(ann, 'no room for this'), isFalse);
    expect(phone.rows, hasLength(1));
  });

  timedTest('what comes as the core fails, time after time, is given to it until it is taken', () async {
    begin();
    await friends.start();
    for (var i = 0; i < 20; i++) {
      fails().ignore();
      if (i == 3) comes('through all that');
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    await Future<void>.delayed(const Duration(minutes: 1));
    expect(came(), ['through all that']);
  });
}
