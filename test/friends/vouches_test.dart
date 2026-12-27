import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_crypto/packet.dart';

import '../support/vouch_world.dart';

class _Unlocking extends VouchPort {
  _Unlocking(super.world, super.name);

  Completer<void>? held;
  int reads = 0;

  @override
  Future<({String id, String key})> me() async {
    reads++;
    if (held case final wait?) await wait.future;
    return super.me();
  }
}

/// Vouches, from one install to the next (test/support/vouch_world.dart): a friend's signed word that an account is who
/// they say, sent sealed to them, carried with their profile to their friends, and counted by a viewer only for the
/// viewer's own friends. What a word is worth, and for how long, is tested with the rules (native/core/src/signed/tests.rs).
void main() {
  test('a vouch reaches the friend, travels with their profile, and counts for a viewer whose friend gave it; taking it back is newest and stands against the old one sent again', () async {
    final w = VouchWorld();
    final maya = VouchPort(w, 'maya'), sam = VouchPort(w, 'sam'), theo = VouchPort(w, 'theo');
    final b = await makeFriends([(maya, sam), (maya, theo), (sam, theo)]);
    final mayaAtSam = b[sam]!.byId(maya.keys.id)!, mayaAtTheo = b[theo]!.byId(maya.keys.id)!;
    expect(await vouchersOf(b[theo]!, mayaAtTheo), isEmpty);

    await b[sam]!.vouch(mayaAtSam);
    await w.carry();
    expect(await vouchRunsOut(b[sam]!, mayaAtSam), isNotNull);
    expect(await vouchersOf(b[maya]!), ['sam'], reason: 'Maya holds Sam\'s vouch for her');
    expect(await vouchersOf(b[theo]!, mayaAtTheo), ['sam'], reason: 'carried to Theo, whose friend Sam is');
    final sent = sam.sent.where((s) => s.envelope.kind == 'vouch').single;
    expect([sent.to, sent.sealed], [maya.keys.id, true]);
    // What Maya carried went sealed, and never in a request in the clear.
    expect(maya.sent.where((s) => s.envelope.body.containsKey('vo')).every((s) => s.sealed), isTrue);
    final oldVouch = sent.envelope;
    final oldCarried = maya.sent.lastWhere((s) => s.to == theo.keys.id && s.envelope.body['s'] == 'vo').envelope;

    await b[sam]!.vouch(mayaAtSam, on: false);
    await w.carry();
    expect([await vouchersOf(b[maya]!), await vouchersOf(b[theo]!, mayaAtTheo)], [isEmpty, isEmpty]);
    expect(await vouchRunsOut(b[sam]!, mayaAtSam), isNull);

    // Replays of the vouch from before it was taken back: Sam's own envelope to Maya, and Maya's old profile to Theo.
    sam.deliver(maya, oldVouch);
    maya.deliver(theo, oldCarried);
    await pumpEventQueue();
    expect(await vouchersOf(b[maya]!), isEmpty, reason: 'the old vouch is older than its withdrawal');
    expect(await vouchersOf(b[theo]!, mayaAtTheo), isEmpty, reason: 'Theo saw the withdrawal, and keeps it');
    for (final x in b.values) {
      x.dispose();
    }
  });

  test('a vouch is for a key: someone under the same name with a new key carries none of it, and one by nobody Theo knows counts for nothing', () async {
    final w = VouchWorld();
    // Maya, and Maya's new install: the same username, another key, friends with Theo too.
    final maya = VouchPort(w, 'maya'), maya2 = VouchPort(w, 'maya'), sam = VouchPort(w, 'sam'), theo = VouchPort(w, 'theo'), mallory = VouchPort(w, 'mallory');
    final b = await makeFriends([(maya, sam), (maya, theo), (sam, theo), (maya2, theo), (maya, mallory)]);
    await b[sam]!.vouch(b[sam]!.byId(maya.keys.id)!);
    await b[mallory]!.vouch(b[mallory]!.byId(maya.keys.id)!);
    await w.carry();
    expect((await vouchersOf(b[maya]!))..sort(), ['mallory', 'sam']);
    final carried = maya.sent.lastWhere((s) => s.to == theo.keys.id && s.envelope.body['s'] == 'vo').envelope;
    // The new install says it holds the old key's vouches.
    maya2.deliver(theo, carried);
    await pumpEventQueue();
    expect(await vouchersOf(b[theo]!, b[theo]!.byId(maya2.keys.id)), isEmpty);
    expect(await vouchersOf(b[theo]!, b[theo]!.byId(maya.keys.id)), ['sam'], reason: 'the old key still has it, and Theo doesn\'t know Mallory');
    for (final x in b.values) {
      x.dispose();
    }
  });

  test('hidden, the vouches go from friends\' view; removing a friend drops their vouch', () async {
    final w = VouchWorld();
    final maya = VouchPort(w, 'maya'), sam = VouchPort(w, 'sam'), theo = VouchPort(w, 'theo');
    final b = await makeFriends([(maya, sam), (maya, theo), (sam, theo)]);
    final mayaAtTheo = b[theo]!.byId(maya.keys.id)!, mayaAtSam = b[sam]!.byId(maya.keys.id)!;
    await b[sam]!.vouch(mayaAtSam);
    await w.carry();
    expect(await vouchersOf(b[theo]!, mayaAtTheo), hasLength(1));
    await b[maya]!.hideVouches(true);
    await w.carry();
    expect(await vouchersOf(b[theo]!, mayaAtTheo), isEmpty);
    expect(await vouchersOf(b[maya]!), hasLength(1), reason: 'still hers to see');
    await b[maya]!.hideVouches(false);
    await w.carry();
    expect(await vouchersOf(b[theo]!, mayaAtTheo), hasLength(1));

    await b[maya]!.remove(b[maya]!.byId(sam.keys.id)!);
    await w.carry();
    expect(await vouchersOf(b[maya]!), isEmpty);
    expect(await vouchersOf(b[theo]!, mayaAtTheo), isEmpty, reason: 'her friends are told she holds it no more');
    expect(await vouchRunsOut(b[sam]!, mayaAtSam), isNull, reason: 'she ended it with Sam, who forgets his vouch');
    for (final x in b.values) {
      x.dispose();
    }
  });

  test('the friends list the phone keeps is unchanged by vouches, and an envelope of a kind or step it doesn\'t know changes nothing', () async {
    final w = VouchWorld();
    final maya = VouchPort(w, 'maya'), sam = VouchPort(w, 'sam');
    final b = await makeFriends([(maya, sam)]);
    await pumpEventQueue();
    final before = maya.list;
    await b[sam]!.vouch(b[sam]!.byId(maya.keys.id)!);
    await w.carry();
    expect(maya.list, before, reason: 'held apart, so the phone\'s list (and every build that reads it) is the same');
    // A build from before carried no `vo`: what is held of them stays as it was.
    sam.deliver(maya, Envelope(kind: 'buddy', body: {'s': 'me', 'n': 'Sam'}));
    sam.deliver(maya, Envelope(kind: 'buddy', body: {'s': 'whatever'}));
    await pumpEventQueue();
    expect(await vouchersOf(b[maya]!), hasLength(1));
    expect(b[maya]!.friends.single.name, 'Sam');
    for (final x in b.values) {
      x.dispose();
    }
  });

  test('a card that is open says a vouch has run out the moment it does', () async {
    final w = VouchWorld();
    final maya = VouchPort(w, 'maya'), sam = VouchPort(w, 'sam'), theo = VouchPort(w, 'theo');
    final b = await makeFriends([(maya, sam), (maya, theo), (sam, theo)]);
    final mayaAtTheo = b[theo]!.byId(maya.keys.id)!, mayaAtSam = b[sam]!.byId(maya.keys.id)!;
    await b[sam]!.vouch(mayaAtSam);
    await w.carry();
    expect(await vouchersOf(b[theo]!, mayaAtTheo), ['sam']);
    var told = 0;
    b[theo]!.addListener(() => told++);
    await w.clock.jump(const Duration(days: 365));
    expect(b[theo]!.vouchersOf(mayaAtTheo), isEmpty);
    expect(told, greaterThan(0));
    expect(await vouchRunsOut(b[sam]!, mayaAtSam), isNull, reason: 'Sam is offered Vouch for again');
    for (final x in b.values) {
      x.dispose();
    }
  });

  test('a carrying the app closed before making is made after its next start, and once told, not again', () async {
    final w = VouchWorld();
    final maya = VouchPort(w, 'maya'), sam = VouchPort(w, 'sam'), theo = VouchPort(w, 'theo');
    final b = await makeFriends([(maya, sam), (maya, theo), (sam, theo)]);
    int carried() => maya.sent.where((s) => s.envelope.body['s'] == 'vo').length;
    await w.carry();
    expect(carried(), 0, reason: 'a first start with no vouches at all tells nobody anything');
    await b[sam]!.vouch(b[sam]!.byId(maya.keys.id)!);
    await pumpEventQueue();
    b[maya]!.dispose(); // closed well inside the wait
    final again = maya.open();
    await again.start();
    await w.carry();
    expect(await vouchersOf(b[theo]!, b[theo]!.byId(maya.keys.id)), hasLength(1));
    again.dispose();
    final sent = carried();
    final third = maya.open();
    await third.start();
    await w.carry();
    expect(carried(), sent);
    third.dispose();
    for (final x in [b[sam]!, b[theo]!]) {
      x.dispose();
    }
  });

  test('a vouch made on one device is known on the others, its taking back too, and a device that was closed is told as it asks', () async {
    final w = VouchWorld();
    final maya = VouchPort(w, 'maya');
    final phone = VouchDevice(w, 'sam'), mac = VouchDevice(w, 'sam', keys: phone.keys, device: 'mac');
    final b = await makeFriends([(maya, phone)]);
    mac.list = phone.list;
    final onMac = mac.open();
    await onMac.start();
    // Maya shows nobody her vouches, so nothing comes back to Sam's devices in her profile.
    await b[maya]!.hideVouches(true);
    await w.carry();
    final mayaOnPhone = b[phone]!.byId(maya.keys.id)!, mayaOnMac = onMac.byId(maya.keys.id)!;

    phone.went.clear();
    await b[phone]!.vouch(mayaOnPhone);
    await pumpEventQueue();
    expect(await vouchRunsOut(onMac, mayaOnMac), await vouchRunsOut(b[phone]!, mayaOnPhone), reason: 'the Mac knows what the phone gave');
    expect(await vouchRunsOut(onMac, mayaOnMac), isNotNull);
    final told = phone.told.single;
    expect(told.kind, 'vouch-mine');

    // Taken back on the Mac: the phone stops saying it vouches.
    await onMac.vouch(mayaOnMac, on: false);
    await pumpEventQueue();
    expect(await vouchRunsOut(b[phone]!, mayaOnPhone), isNull, reason: 'the phone has the Mac’s withdrawal');
    // The phone's old telling, come again, does not bring the vouch back.
    phone.deliver(mac, told);
    await pumpEventQueue();
    expect(await vouchRunsOut(onMac, mayaOnMac), isNull, reason: 'a replay cannot undo a withdrawal');

    // A friend's envelope of that kind is not from Sam's devices.
    maya.deliver(mac, told);
    await pumpEventQueue();
    expect(await vouchRunsOut(onMac, mayaOnMac), isNull, reason: 'a friend cannot speak for our device');

    // A tablet that was closed through all of it asks a little after it starts, and is told.
    await b[phone]!.vouch(mayaOnPhone);
    await pumpEventQueue();
    // A device on the relay alone has no backlog from the room. With the room open the signed vouch is already
    // handed over as it joins, before the tablet can exercise the catch-up request.
    final tablet = VouchPort(w, 'sam', keys: phone.keys, mine: phone.mine, device: 'tablet')..list = phone.list;
    final onTablet = tablet.open();
    await onTablet.start();
    final mayaOnTablet = onTablet.byId(maya.keys.id)!;
    expect(await vouchRunsOut(onTablet, mayaOnTablet), isNull, reason: 'the tablet has yet to ask');
    await w.clock.pass(const Duration(seconds: 20));
    expect(await vouchRunsOut(onTablet, mayaOnTablet), isNotNull);
    expect(tablet.told.any((it) => it.kind == 'vouch-mine' && it.body['q'] == 1), isTrue);
    // An answer asks nothing, so nobody goes on answering.
    final before = phone.told.length + mac.told.length + tablet.told.length;
    await w.clock.pass(const Duration(seconds: 20));
    expect(phone.told.length + mac.told.length + tablet.told.length, before);
    for (final x in [...b.values, onMac, onTablet]) {
      x.dispose();
    }
  });

  test('cards opened together wait on one identity read and closing them releases the list', () async {
    final maya = _Unlocking(VouchWorld(), 'maya')..locked = true;
    final book = await maya.start();
    await pumpEventQueue();
    final wait = maya.held = Completer<void>();
    maya
      ..locked = false
      ..reads = 0;
    for (var i = 0; i < 20; i++) {
      book.vouchersOf(null);
    }
    await pumpEventQueue();
    expect(maya.reads, 1);
    book.dispose();
    wait.complete();
    await pumpEventQueue();
    expect(book.me, isNull);
    expect(maya.core.people, isNull);
  });

  test('an app that starts before its key can be read still has the vouches it was given, and keeps the next', () async {
    final w = VouchWorld();
    final maya = VouchPort(w, 'maya'), sam = VouchPort(w, 'sam'), theo = VouchPort(w, 'theo');
    final b = await makeFriends([(maya, sam), (maya, theo), (sam, theo)]);
    await b[sam]!.vouch(friendOf(maya));
    await pumpEventQueue();
    expect(await vouchersOf(b[maya]!), ['sam']);
    b[maya]!.dispose();

    maya.locked = true;
    var again = maya.open();
    await again.start();
    maya.locked = false;
    await b[theo]!.vouch(friendOf(maya));
    await pumpEventQueue();
    expect((await vouchersOf(again))..sort(), ['sam', 'theo']);
    again.dispose();
    again = maya.open();
    await again.start();
    expect((await vouchersOf(again))..sort(), ['sam', 'theo']);
    for (final x in [again, b[sam]!, b[theo]!]) {
      x.dispose();
    }
  });
}
