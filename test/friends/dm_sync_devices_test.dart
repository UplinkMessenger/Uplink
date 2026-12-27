//
// What one device of an account says and hears reaches the others two ways (native/core/src/friends): a copy of each
// message as it goes ([Own.copy]), and a catching up each time a device comes back ([Own.since]). Each
// had a way to lose a message for good, and the tests' stand-in for the relay (test/support/fake_friends.dart) could
// show none of them: it handed every copy straight to the other device. Here it keeps a mailbox for a device that is
// away ([FakePort.twinAway]) and has connections that die without closing ([FakePort.mineLost]), as the relay does.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/call_sign.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:uplink_crypto/packet.dart';

import '../support/fake_friends.dart';
import '../support/given_time.dart';

/// Waits until [done], for a quarter of an hour at most: longer than the devices leave between one asking and the next.
Future<void> until(bool Function() done) async {
  for (var i = 0; i < 9000 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

Future<void> settle([int ms = 300]) => Future<void>.delayed(Duration(milliseconds: ms));

typedef World = ({FakePort phone, FakePort mac, Friends onPhone, Friends onMac, AppState phoneApp, AppState macApp});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null);
  });

  final now = DateTime.now().millisecondsSinceEpoch;
  const hour = 60 * 60 * 1000;

  /// The phone, holding [held], and the Mac of the same account, each with choices that outlive a restart. Both have
  /// had their history long ago: only the copies and the catching up are in question. [macStarts] false leaves the Mac
  /// closed, for a test that sets the relay up first.
  /// [late]: when the phone kept a message of them, where that is not when it was written (FakePort.pastHeldLate).
  Future<World> world({Map<String, List<PastRow>> held = const {}, Map<String, int> late = const {}, bool macStarts = true, int? macLast}) async {
    final phone = FakePort('@matt'), mac = FakePort('@matt'), ben = FakePort('@ben');
    for (final p in [phone, mac]) {
      p.other = ben;
      p.stand('@ben', friend: 'yes');
    }
    ben.other = phone;
    phone
      ..pastHeld.addAll(held)
      ..pastHeldLate.addAll(late);
    phone.twin = mac;
    mac.twin = phone;
    final phoneApp = AppState()..setFlag('history_done', true), macApp = AppState()..setFlag('history_done', true);
    if (macLast != null) macApp.set('since_last', '$macLast');
    final onPhone = Friends(phone), onMac = Friends(mac);
    addTearDown(onPhone.shutdown);
    addTearDown(onMac.shutdown);
    await onPhone.start(phoneApp);
    if (macStarts) await onMac.start(macApp);
    return (phone: phone, mac: mac, onPhone: onPhone, onMac: onMac, phoneApp: phoneApp, macApp: macApp);
  }

  int asks(FakePort p) => p.mineSent.where((e) => e.kind == Own.since).length;
  int copies(FakePort p) => p.mineSent.where((e) => e.kind == Own.copy).length;

  /// What [p] sent in answer to the asking named [n]: its parts, and its ends.
  Iterable<Envelope> partsFor(FakePort p, Object? n) => p.mineSent.where((e) => e.kind == Own.past && e.body['n'] == n);
  Iterable<Envelope> endsFor(FakePort p, Object? n) => p.mineSent.where((e) => e.kind == Own.end && e.body['n'] == n);

  /// A copy as the app keeps one it has yet to hear back about (`copies_out`).
  Map<String, Object?> waiting(String words, String id, {int? taken, bool out = true}) => {
        'e': Envelope(kind: Own.copy).id,
        'b': {'a': '@ben', 't': words, 'i': id, 'at': now - 60000, 'o': out},
        'f': now - 60000,
        'n': taken == null ? 0 : 3,
        'x': 0,
        'h': ?taken,
      };
  Iterable<String> keptFrom(FakePort p, String address) => (p.pastKept[address] ?? const <PastRow>[]).map((r) => r.t);

  timedTest('a DM carries only its callsign score through retries and the recipient’s device copies', () async {
    final w = await world();
    final ben = w.phone.other..stand('@matt', friend: 'yes');
    final sender = Friends(ben);
    addTearDown(sender.shutdown);
    await sender.start();
    final me = Me.instance;
    await me.start(MemoryMeStore()..set('acct_address', 'BEN-ACCOUNT'), ValueNotifier(0), () => null);
    addTearDown(() => me.start(MemoryMeStore(), ValueNotifier(0), () => null));
    final original = CallSign('ben-account').score;
    ben.otherHere = false;
    expect(await sender.sendText('@matt', 'hello'), isTrue);
    final sent = ben.held.singleWhere((e) => e.kind == 'text');
    expect(sent.body, {'t': 'hello', 'cs': original});
    me.setCallsignKey(me.callsignOwner, 'orbit-61');
    expect(await sender.heldFor('another-device', sent.id), isNull);
    expect((await sender.heldFor(sender.idOf('@matt')!, sent.id))!.body, sent.body);
    ben.otherBack();
    await until(() => w.mac.cameScores.isNotEmpty);
    expect(w.phone.cameScores, [original]);
    expect(w.mac.cameScores, [original]);
    expect(await sender.sendText('@matt', 'again'), isTrue);
    await until(() => w.mac.cameScores.length == 2);
    expect(w.mac.cameScores.last, CallSign('orbit-61').score);
    w.phone.arriveAgain('@ben', Envelope(kind: 'text', body: {'t': 'still readable', 'cs': 'bad data'}));
    await until(() => w.phone.cameScores.length == 3);
    expect(w.phone.cameScores.last, isNull);
    expect(w.phone.came.last.words, 'still readable');
  });

  timedTest('a friend coming back leaves the account’s other device’s copies in its mailbox', () async {
    final w = await world();
    final ben = w.phone.other..stand('@matt', friend: 'yes');
    final onBen = Friends(ben);
    addTearDown(onBen.shutdown);
    await onBen.start();
    await settle();
    w.phone
      ..otherHere = false
      ..twinAway = true;
    expect(await w.onPhone.sendText('@ben', 'see you tomorrow'), isTrue);
    await until(() => w.phone.mineHeld.any((e) => e.kind == Own.copy));
    expect(w.phone.held.any((e) => e.kind == 'text'), isTrue);
    w.phone.otherBack();
    await until(() => ben.came.isNotEmpty);
    expect(ben.came.single.words, 'see you tomorrow');
    expect(w.phone.mineHeld.any((e) => e.kind == Own.copy), isTrue);
    expect(w.mac.rows, isEmpty);
    w.phone.twinBack();
    await until(() => w.mac.rows.isNotEmpty);
    expect(w.mac.rows.values.single.words, 'see you tomorrow');
    expect(w.phone.mineHeld, isEmpty);
  });

  group('a copy the relay handed to a connection that had died', () {
    timedTest('of what Matt wrote on the phone goes again, and the computer has it', () async {
      final w = await world();
      await settle();
      // The Mac's lid has just closed: its connection reads open on the relay for up to a minute more.
      w.phone.mineLost = true;
      expect(await w.onPhone.sendText('@ben', 'on my way'), isTrue);
      await settle();
      expect(w.mac.rows.values.map((r) => r.words), isNot(contains('on my way')), reason: 'the relay wrote it into the dead connection');
      // The relay has let the dead connection go; the Mac is back on a new one.
      w.phone.mineLost = false;
      w.phone.bump();
      await until(() => w.mac.rows.values.any((r) => r.words == 'on my way'));
      expect(w.mac.rows.values.map((r) => r.words), contains('on my way'), reason: 'a copy nobody answered is sent again');
    });

    timedTest('of what a friend wrote to the phone goes again, and the computer has it', () async {
      final w = await world();
      await settle();
      w.phone.mineLost = true;
      w.phone.arriveFrom(FakePort.idAt('@ben'), '@ben', Envelope(kind: 'text', body: {'t': 'are you there?'}));
      await until(() => w.phone.came.isNotEmpty);
      await settle();
      expect(w.mac.came, isEmpty);
      w.phone.mineLost = false;
      w.phone.bump();
      await until(() => w.mac.came.isNotEmpty);
      expect(w.mac.came.map((c) => c.words), ['are you there?']);
    });

    timedTest('is kept across the app closing, and goes when it opens again', () async {
      final w = await world();
      await settle();
      w.phone.mineLost = true;
      expect(await w.onPhone.sendText('@ben', 'see you at eight'), isTrue);
      await settle();
      await w.onPhone.shutdown();
      w.phone.mineLost = false;
      final again = Friends(w.phone);
      addTearDown(again.shutdown);
      await again.start(w.phoneApp);
      await until(() => w.mac.rows.values.any((r) => r.words == 'see you at eight'));
      expect(w.mac.rows.values.map((r) => r.words), contains('see you at eight'));
    });

    timedTest('is not sent again once the computer has said it has it, however late it says so', () async {
      final w = await world();
      await settle();
      w.phone.mineLost = true;
      expect(await w.onPhone.sendText('@ben', 'on my way'), isTrue);
      await settle();
      final copy = w.phone.mineSent.lastWhere((e) => e.kind == Own.copy);
      expect(w.phoneApp.choice('copies_out', ''), contains(copy.id), reason: 'written down until a device says it has it');
      // The connection was slow, not dead: its answer comes after the route had given up waiting for one.
      w.phone.arriveFrom('mine', '', Envelope(kind: 'ack', body: {'i': copy.id}, ack: false));
      await settle(100);
      expect(w.phoneApp.choice('copies_out', ''), isEmpty);
      w.phone.mineLost = false;
      final before = copies(w.phone);
      w.phone.bump();
      await settle();
      expect(copies(w.phone), before);
    });

    timedTest('goes again under the same name, so the computer keeps the message once', () async {
      final w = await world();
      await settle();
      // It arrives, and the answer to it is what is lost.
      w.mac.mineDrops = (e) => e.kind == 'ack';
      expect(await w.onPhone.sendText('@ben', 'only once'), isTrue);
      await until(() => w.mac.rows.isNotEmpty);
      expect(w.phoneApp.choice('copies_out', ''), isNotEmpty, reason: 'the answer was lost');
      w.mac.mineDrops = null;
      w.phone.bump();
      await until(() => copies(w.phone) >= 2);
      await settle();
      final sent = w.phone.mineSent.where((e) => e.kind == Own.copy).toList();
      expect(sent.map((e) => e.id).toSet(), hasLength(1));
      expect(sent.map((e) => e.at).toSet(), hasLength(1), reason: 'at the time it was first made: a copy that comes late is news to nobody');
      expect(w.mac.rows.values.map((r) => r.words), ['only once']);
      expect(w.phoneApp.choice('copies_out', ''), isEmpty);
    });

    // The app may have been asleep or closed all that half hour (found in review, 2026-12-07): a copy the room never
    // kept was let go then without going again.
    timedTest('half an hour after a route first took it, goes once more and is let go, whatever became of it; one from a moment ago goes as ever', () async {
      final w = await world();
      await settle();
      await w.onPhone.shutdown();
      w.phoneApp.set('copies_out', jsonEncode([waiting('from this morning', 'm-old', taken: now - 31 * 60 * 1000), waiting('from a moment ago', 'm-new', taken: now - 30000)]));
      final again = Friends(w.phone);
      addTearDown(again.shutdown);
      await again.start(w.phoneApp);
      await until(() => w.mac.rows.values.any((r) => r.words == 'from a moment ago') && w.mac.rows.values.any((r) => r.words == 'from this morning'));
      await settle();
      expect(w.mac.rows.values.map((r) => r.words), unorderedEquals(['from this morning', 'from a moment ago']));
      expect(w.phoneApp.choice('copies_out', ''), isEmpty);

      // Gone into a connection that had died that last time: let go all the same, once it has gone.
      await again.shutdown();
      w.phone.mineLost = true;
      w.phoneApp.set('copies_out', jsonEncode([waiting('from last night', 'm-night', taken: now - 40 * 60 * 1000)]));
      final third = Friends(w.phone);
      addTearDown(third.shutdown);
      final sent = copies(w.phone);
      await third.start(w.phoneApp);
      await until(() => copies(w.phone) > sent);
      // The relay's word is that it went; that nobody answers is seen some seconds later.
      await settle(5000);
      expect(w.phone.mineSent.where((e) => e.kind == Own.copy && e.body['i'] == 'm-night'), hasLength(1));
      expect(w.phoneApp.choice('copies_out', ''), isEmpty);
    });

    timedTest('that no route takes holds none of the others back', () async {
      final w = await world();
      await settle();
      await w.onPhone.shutdown();
      w.phoneApp.set('copies_out', jsonEncode([waiting('refused', 'm-1'), waiting('second', 'm-2'), waiting('third', 'm-3'), waiting('fourth', 'm-4')]));
      w.phone.mineRefuses = (e) => e.kind == Own.copy && e.body['i'] == 'm-1';
      final again = Friends(w.phone);
      addTearDown(again.shutdown);
      await again.start(w.phoneApp);
      await until(() => w.mac.rows.length >= 3);
      expect(w.mac.rows.values.map((r) => r.words), ['second', 'third', 'fourth']);
      expect(w.phoneApp.choice('copies_out', ''), allOf(contains('m-1'), isNot(contains('m-2'))), reason: 'it waits, alone');
      // Refused each time while others go, it still waits: a refusal says nothing of the copy itself (the relay's
      // mailbox full, or the route gone down after the last copy went), and letting it go lost copies that had never
      // left the phone. It goes once the route takes it.
      for (var i = 0; i < 3; i++) {
        await again.sendText('@ben', 'more $i');
        w.phone.mineLost = true;
        await again.sendText('@ben', 'and more $i');
        w.phone.mineLost = false;
        w.phone.bump();
        await until(() => w.mac.rows.values.any((r) => r.words == 'and more $i'));
        await settle();
      }
      expect(w.phoneApp.choice('copies_out', ''), contains('m-1'));
      w.phone.mineRefuses = null;
      w.phone.bump();
      await until(() => w.mac.rows.values.any((r) => r.words == 'refused'));
      await until(() => w.phoneApp.choice('copies_out', '').isEmpty);
      expect(w.phoneApp.choice('copies_out', ''), isEmpty);
    });

    timedTest('too long for any route is let go at once', () async {
      final w = await world();
      await settle();
      // The message itself just fits, and its copy says more.
      expect(await w.onPhone.sendText('@ben', 'z' * (FakePort.routeMost - 1000)), isTrue);
      expect(await w.onPhone.sendText('@ben', 'short one'), isTrue);
      await until(() => w.mac.rows.values.any((r) => r.words == 'short one'));
      expect(w.mac.rows.values.map((r) => r.words), ['short one']);
      expect(w.phoneApp.choice('copies_out', ''), isEmpty, reason: 'nothing is kept to send again that never can go');
    });

    timedTest('kept by the build before, which wrote down no name for it, goes all the same', () async {
      final w = await world();
      await settle();
      await w.onPhone.shutdown();
      w.phoneApp.set('copies_out', jsonEncode([{'a': '@ben', 't': 'kept by the build before', 'i': 'm-1', 'at': now - 5000, 'o': true}]));
      final again = Friends(w.phone);
      addTearDown(again.shutdown);
      await again.start(w.phoneApp);
      await until(() => w.mac.rows.isNotEmpty);
      expect(w.mac.rows.values.map((r) => r.words), ['kept by the build before']);
    });

    timedTest('is passed on by the computer once, and a copy passed on never again', () async {
      final w = await world();
      await settle();
      expect(await w.onPhone.sendText('@ben', 'pass it on'), isTrue);
      await until(() => copies(w.mac) >= 1);
      await settle();
      final passed = w.mac.mineSent.where((e) => e.kind == Own.copy).toList();
      expect(passed, hasLength(1));
      expect(passed.single.body, containsPair('p', 1));
      expect(copies(w.phone), 1, reason: 'the phone passes nothing back');
    });
  });

  group('what was read on the phone', () {
    timedTest('is said again when the routes change, where the relay handed it to a connection that had died', () async {
      final w = await world();
      // What each asked as it opened is answered.
      await settle(5000);
      final at = now - 1000;
      w.phone.mineLost = true;
      unawaited(w.phone.read('@ben', at));
      await settle(700);
      expect(w.mac.readAt['@ben'], isNull);
      expect(w.phoneApp.choice('read_out', ''), contains('@ben'), reason: 'kept until a device says it has it');
      w.phone.mineLost = false;
      w.phone.bump();
      await until(() => w.mac.readAt['@ben'] != null);
      expect(w.mac.readAt['@ben'], at);
      await settle(100);
      expect(w.phoneApp.choice('read_out', ''), isEmpty);
    });

    timedTest('and never answered before the app closed is said the next time it opens', () async {
      final w = await world();
      await settle();
      final at = now - 1000;
      w.phone.mineLost = true;
      unawaited(w.phone.read('@ben', at));
      await settle(700);
      await w.onPhone.shutdown();
      w.phone.mineLost = false;
      final again = Friends(w.phone);
      addTearDown(again.shutdown);
      await again.start(w.phoneApp);
      await until(() => w.mac.readAt['@ben'] != null);
      expect(w.mac.readAt['@ben'], at);
    });
  });

  group('catching up', () {
    timedTest('an asking the phone was away for is answered when it comes back, though the computer has asked again since', () async {
      final w = await world(held: {
        '@ben': <PastRow>[(t: 'while you were closed', at: now - hour, o: false)],
      }, macStarts: false);
      // The phone's app is closed: the relay keeps what the Mac sends the account's own name.
      w.mac.twinAway = true;
      await w.onMac.start(w.macApp);
      await until(() => asks(w.mac) >= 1);
      // The Mac stays open; its routes change (Wi-Fi comes and goes) and it asks again.
      await settle(11 * 60 * 1000);
      w.mac.bump();
      await settle(400);
      // The phone's app opens, and is handed everything the relay kept, oldest first.
      w.mac.twinBack();
      await until(() => w.mac.pastKept.isNotEmpty);
      expect(keptFrom(w.mac, '@ben'), ['while you were closed']);
    });

    timedTest('an asking the phone was away for is answered though the computer\'s app was closed and opened meanwhile', () async {
      final w = await world(held: {
        '@ben': <PastRow>[(t: 'while you were closed', at: now - hour, o: false)],
      }, macStarts: false, macLast: now - 3 * hour);
      w.mac.twinAway = true;
      await w.onMac.start(w.macApp);
      await until(() => asks(w.mac) >= 1);
      await w.onMac.shutdown();
      // An update, a quit: a new run of the app over the same choices, a minute later.
      final again = Friends(w.mac);
      addTearDown(again.shutdown);
      await again.start(w.macApp);
      await settle(400);
      w.mac.twinBack();
      await until(() => w.mac.pastKept.isNotEmpty);
      expect(keptFrom(w.mac, '@ben'), ['while you were closed']);
    });

    timedTest('an asking nobody answered leaves the time to ask from where it was', () async {
      final last = now - 3 * hour;
      final w = await world(held: {
        '@ben': <PastRow>[(t: 'while you were closed', at: now - hour, o: false)],
      }, macStarts: false, macLast: last);
      w.mac.twinAway = true;
      await w.onMac.start(w.macApp);
      await until(() => asks(w.mac) >= 1);
      await settle();
      expect(w.macApp.choice('since_last', ''), '$last', reason: 'the relay took the asking; nobody has answered it');
      // Nobody ever collects it: it sits on a relay the phone does not sign in on, or one that started again.
      expect(w.mac.mineHeld.any((e) => e.kind == Own.since), isTrue);
      w.mac.loseMine();
      expect(w.mac.mineHeld, isEmpty);
      w.mac.twinAway = false;
      await w.onMac.shutdown();
      final again = Friends(w.mac);
      addTearDown(again.shutdown);
      await again.start(w.macApp);
      await until(() => w.mac.pastKept.isNotEmpty);
      expect(keptFrom(w.mac, '@ben'), ['while you were closed'], reason: 'asked again from the same time, and answered');
    });

    timedTest('an answer longer than twelve parts is carried on until all of it has come', () async {
      final w = await world(held: {
        for (var i = 0; i < 15; i++) '@friend$i': <PastRow>[(t: 'said by $i', at: now - hour + i * 1000, o: false)],
      });
      await until(() => w.mac.pastKept.length >= 15);
      expect(w.mac.pastKept.length, 15, reason: 'every conversation spoken in while the Mac was away');
    });

    timedTest('a message that reached the phone late is handed over at the next catching up, whenever it was written', () async {
      final w = await world(held: {
        '@ben': <PastRow>[(t: 'first', at: now - hour, o: false)],
      });
      await until(() => w.mac.pastKept.isNotEmpty);
      // Ben wrote two hours ago with no signal; it reaches the phone only now, kept at his stamp, and its copy to the
      // Mac is lost.
      await w.phone.hold('@ben', [(t: 'written with no signal', at: now - 2 * hour, o: false)]);
      // Both apps run again later: the Mac's next asking.
      await w.onMac.shutdown();
      await w.onPhone.shutdown();
      final onPhone = Friends(w.phone), onMac = Friends(w.mac);
      addTearDown(onPhone.shutdown);
      addTearDown(onMac.shutdown);
      await onPhone.start(w.phoneApp);
      await onMac.start(w.macApp);
      await until(() => keptFrom(w.mac, '@ben').length >= 2);
      expect(keptFrom(w.mac, '@ben'), contains('written with no signal'));
    });

    timedTest('from the start again, straight after an answer, is answered too', () async {
      final w = await world(held: {
        '@ben': <PastRow>[(t: 'ten days ago', at: now - 10 * 24 * hour, o: false), (t: 'an hour ago', at: now - hour, o: false)],
      }, macLast: now - 2 * hour);
      await until(() => w.mac.pastKept.isNotEmpty);
      // A friend was just taken in from the account's kept copy (lib/account/account.dart takeIn): what they said was
      // passed over while they were nobody here, so the Mac asks from the start, seconds after its ordinary asking.
      w.onMac.catchUpAgain();
      await until(() => keptFrom(w.mac, '@ben').length >= 2);
      expect(keptFrom(w.mac, '@ben'), containsAll(['ten days ago', 'an hour ago']));
    });

    timedTest('of many askings the phone is handed at once, the newest is the one answered: the computer still takes that one', () async {
      final w = await world(held: {
        '@ben': <PastRow>[(t: 'while you were closed', at: now - hour, o: false)],
      }, macStarts: false);
      w.mac.twinAway = true;
      // The phone's app is closed for a week; the computer is opened eight times, and asks each time.
      var onMac = w.onMac;
      for (var run = 0; run < 8; run++) {
        if (run > 0) {
          await onMac.shutdown();
          onMac = Friends(w.mac);
          addTearDown(onMac.shutdown);
        }
        await onMac.start(w.macApp);
        await until(() => asks(w.mac) > run);
      }
      final all = w.mac.mineSent.where((e) => e.kind == Own.since).toList();
      expect(all.map((e) => e.body['n']).toSet(), hasLength(8));
      w.mac.twinBack();
      await until(() => w.mac.pastKept.isNotEmpty);
      await settle();
      expect(keptFrom(w.mac, '@ben'), ['while you were closed']);
      final ends = w.phone.mineSent.where((e) => e.kind == Own.end).toList();
      expect(ends.map((e) => e.body['n']), [all.last.body['n']], reason: 'answered once, under the newest');
      expect(w.macApp.choice('since_last', ''), '${all.last.at}');
    });

    timedTest('an asking a route took and nobody answered goes again as the routes change, the same one', () async {
      final w = await world(held: {
        '@ben': <PastRow>[(t: 'while you were closed', at: now - hour, o: false)],
      }, macStarts: false);
      // The phone's connection has died without closing: the relay writes the asking into it.
      w.mac.mineLost = true;
      await w.onMac.start(w.macApp);
      await until(() => asks(w.mac) >= 1);
      await settle();
      expect(w.mac.pastKept, isEmpty);
      w.mac.mineLost = false;
      w.mac.bump();
      await until(() => w.mac.pastKept.isNotEmpty);
      final sent = w.mac.mineSent.where((e) => e.kind == Own.since).toList();
      expect(sent, hasLength(2));
      expect(sent.map((e) => e.id).toSet(), hasLength(1));
      expect(sent.map((e) => e.body['n']).toSet(), hasLength(1));
      await settle();
      expect(endsFor(w.phone, sent.first.body['n']), hasLength(1), reason: 'and answered once');
    });

    timedTest('an asking the relay kept and then lost goes again when the phone shows itself, though the computer stayed open', () async {
      final w = await world(held: {
        '@ben': <PastRow>[(t: 'while you were closed', at: now - hour, o: false)],
      }, macStarts: false);
      await w.onPhone.shutdown();
      w.mac.twinAway = true;
      await w.onMac.start(w.macApp);
      await until(() => asks(w.mac) >= 1);
      await settle();
      // The phone is woken in the background: the relay hands over what it kept, into a connection that dies.
      expect(w.mac.mineHeld.any((e) => e.kind == Own.since), isTrue);
      w.mac.loseMine();
      expect(w.mac.mineHeld, isEmpty);
      w.mac.twinAway = false;
      // Later the phone's app is opened, and asks for what it missed itself.
      final onPhone = Friends(w.phone);
      addTearDown(onPhone.shutdown);
      await onPhone.start(w.phoneApp);
      await until(() => w.mac.pastKept.isNotEmpty);
      expect(keptFrom(w.mac, '@ben'), ['while you were closed']);
      final sent = w.mac.mineSent.where((e) => e.kind == Own.since).toList();
      expect(sent.map((e) => e.id).toSet(), hasLength(1), reason: 'the same asking, sent again');
      expect(sent, hasLength(2));
    });

    timedTest('an answer that came short of what its end counted moves nothing, and the next asking has it all', () async {
      final w = await world(held: {
        '@ben': <PastRow>[(t: 'while you were closed', at: now - hour, o: false)],
      }, macStarts: false);
      // The part goes into a connection that died; the end, sent a moment later, comes by the new one.
      w.phone.mineDrops = (e) => e.kind == Own.past;
      await w.onMac.start(w.macApp);
      await until(() => w.phone.mineSent.any((e) => e.kind == Own.end));
      await settle(3000 + 600);
      expect(w.mac.pastKept, isEmpty);
      expect(w.macApp.choice('since_last', ''), isEmpty, reason: 'not in step: a part its end counted never came');
      expect(w.macApp.choice('since_by', ''), isEmpty);
      w.phone.mineDrops = null;
      await w.onMac.shutdown();
      final again = Friends(w.mac);
      addTearDown(again.shutdown);
      await again.start(w.macApp);
      await until(() => w.mac.pastKept.isNotEmpty);
      expect(keptFrom(w.mac, '@ben'), ['while you were closed']);
      await until(() => w.macApp.choice('since_last', '').isNotEmpty);
      expect(w.mac.mineSent.where((e) => e.kind == Own.since).last.body, isNot(contains('by')), reason: 'asked from as far back as the first time');
    });

    timedTest('a long conversation of short messages comes whole, no part with more messages than a device keeps at a time', () async {
      final w = await world(held: {
        '@ben': <PastRow>[for (var i = 0; i < 1000; i++) (t: 'ok $i', at: now - hour + i * 1000, o: i.isEven)],
      });
      await until(() => (w.mac.pastKept['@ben']?.length ?? 0) >= 1000);
      expect(w.mac.pastKept['@ben']!.map((r) => r.t).toSet(), {for (var i = 0; i < 1000; i++) 'ok $i'});
      final ask = w.mac.mineSent.firstWhere((e) => e.kind == Own.since);
      final parts = partsFor(w.phone, ask.body['n']).toList();
      expect(parts.length, 4);
      expect([for (final p in parts) (p.body['r'] as List).length], everyElement(lessThanOrEqualTo(300)));
    });

    timedTest('carried on, a round ends before messages kept in one moment, so the next has all of them', () async {
      const base = 2 * hour;
      final w = await world(held: {
        for (var i = 0; i < 66; i++) '@friend$i': <PastRow>[(t: 'said by $i', at: now - base + i * 1000, o: false)],
        // The sixty-fourth and sixty-fifth newest reached the phone in the same moment (a round holds 64 conversations).
      }, late: {'@friend1|said by 1': now - base + 2000}, macStarts: false);
      await w.onMac.start(w.macApp);
      await until(() => w.mac.pastKept.length >= 66);
      expect(w.mac.pastKept.keys.toSet(), {for (var i = 0; i < 66; i++) '@friend$i'});
      await settle();
      final ask = w.mac.mineSent.firstWhere((e) => e.kind == Own.since);
      final ends = endsFor(w.phone, ask.body['n']).toList();
      expect(ends.map((e) => (e.body['e'], e.body['c'], e.body['k'])), [(2, 64 - 1, 0), (1, 3, 1)]);
      expect(ends.first.body['u'], now - base + 3000, reason: 'everything kept at or after this has gone');
      final more = w.mac.mineSent.singleWhere((e) => e.kind == Own.more);
      expect(more.body, allOf(containsPair('to', w.phone.device), containsPair('k', 1), containsPair('u', now - base + 3000), containsPair('n', ask.body['n'])));
      expect(w.macApp.choice('since_last', ''), '${ask.at}');
    });

    timedTest('asked for from the start before the friends were started, the first asking is that', () async {
      final w = await world(macStarts: false);
      w.onMac.catchUpAgain();
      await w.onMac.start(w.macApp);
      await until(() => asks(w.mac) >= 1);
      await settle();
      final sent = w.mac.mineSent.where((e) => e.kind == Own.since).toList();
      expect(sent, hasLength(1));
      expect(sent.single.body, containsPair('g', 1));
    });
  });

  group('a device catching up is answered', () {
    /// An asking as the Mac's own app would make one, handed to the phone as the relay hands it.
    void asked(World w, String n, {int? at, bool again = false, Map<String, int>? by, int? from}) {
      final first = w.mac.mineSent.firstWhere((e) => e.kind == Own.since);
      w.phone.arriveFrom(
        'mine',
        '',
        Envelope(kind: Own.since, at: at ?? first.at, body: {'n': n, 'd': w.mac.device, 's': from ?? first.body['s'], 'v': 2, 's0': from ?? first.body['s0'], 'by': ?by, if (again) 'g': 1}),
        device: w.mac.hubDevice,
      );
    }

    Future<World> answeredOnce() async {
      final w = await world(held: {
        '@ben': <PastRow>[(t: 'hi', at: now - hour, o: false)],
      });
      await until(() => w.phone.mineSent.any((e) => e.kind == Own.end));
      await until(() => w.macApp.choice('since_last', '').isNotEmpty);
      return w;
    }

    timedTest('again when its turn comes, where it asks straight after an answer: never dropped', () async {
      final w = await answeredOnce();
      final first = w.mac.mineSent.firstWhere((e) => e.kind == Own.since);
      // A newer asking, of all it asked the first time.
      asked(w, 'later', at: first.at + 5000);
      await settle(300);
      expect(endsFor(w.phone, 'later'), isEmpty, reason: 'one device is not answered twice at once');
      await until(() => endsFor(w.phone, 'later').isNotEmpty);
      expect(partsFor(w.phone, 'later'), hasLength(1));
    });

    timedTest('not at all where an asking made no later asks for what it has just been given whole', () async {
      final w = await answeredOnce();
      final first = w.mac.mineSent.firstWhere((e) => e.kind == Own.since);
      // One it made before, which the relay hands over late.
      asked(w, 'earlier', at: first.at - 5000);
      await settle(3 * 60 * 1000);
      expect(endsFor(w.phone, 'earlier'), isEmpty);
      expect(partsFor(w.phone, 'earlier'), isEmpty);
    });

    timedTest('at once where it asks from the start again, and not a second time at once', () async {
      final w = await answeredOnce();
      final first = w.mac.mineSent.firstWhere((e) => e.kind == Own.since);
      asked(w, 'again-1', at: first.at + 1000, again: true);
      await until(() => endsFor(w.phone, 'again-1').isNotEmpty);
      asked(w, 'again-2', at: first.at + 2000, again: true);
      await settle(400);
      expect(endsFor(w.phone, 'again-2'), isEmpty);
    });

    timedTest('from the time it says this device gave it; from as far back as it asks where that time is ahead of this device\'s clock', () async {
      final w = await world(held: {
        '@ben': <PastRow>[(t: 'two hours ago', at: now - 2 * hour, o: false), (t: 'a minute ago', at: now - 60000, o: false)],
      });
      await until(() => w.macApp.choice('since_last', '').isNotEmpty);
      final first = w.mac.mineSent.firstWhere((e) => e.kind == Own.since);
      asked(w, 'from-then', at: first.at + 1000, by: {w.phone.device: now - hour});
      await until(() => endsFor(w.phone, 'from-then').isNotEmpty);
      expect([for (final p in partsFor(w.phone, 'from-then')) for (final r in p.body['r'] as List) (r as List)[0]], ['a minute ago']);
      // A time this device never gave (its clock was put back since): everything asked for.
      asked(w, 'from-ahead', at: first.at + 2000, by: {w.phone.device: now + 24 * hour}, from: now - 3 * hour);
      await until(() => endsFor(w.phone, 'from-ahead').isNotEmpty);
      expect([for (final p in partsFor(w.phone, 'from-ahead')) for (final r in p.body['r'] as List) (r as List)[0]], ['two hours ago', 'a minute ago']);
      // A time another device gave says nothing here.
      asked(w, 'from-another', at: first.at + 3000, by: {'device-other': now - 1000}, from: now - 3 * hour);
      await until(() => endsFor(w.phone, 'from-another').isNotEmpty);
      expect([for (final p in partsFor(w.phone, 'from-another')) for (final r in p.body['r'] as List) (r as List)[0]], ['two hours ago', 'a minute ago']);
    });

    timedTest('once for an asking the relay hands over twice', () async {
      final w = await answeredOnce();
      final first = w.mac.mineSent.firstWhere((e) => e.kind == Own.since);
      w.phone.arriveFrom('mine', '', first, device: w.mac.hubDevice);
      await settle(3 * 60 * 1000);
      expect(endsFor(w.phone, first.body['n']), hasLength(1));
    });
  });

  group('beside a build from before', () {
    timedTest('which says no end: its answer is taken to be whole once no part has come for a while', () async {
      final w = await world(macStarts: false);
      // The phone runs the build before: it takes the asking and answers in parts, with no device, round or end.
      await w.onPhone.shutdown();
      await w.onMac.start(w.macApp);
      await until(() => asks(w.mac) >= 1);
      final ask = w.mac.mineSent.firstWhere((e) => e.kind == Own.since);
      expect(ask.body['s'], isA<int>(), reason: 'what a build from before answers from');
      w.mac.arriveFrom('mine', '', Envelope(kind: Own.past, body: {'n': ask.body['n'], 'a': '@ben', 'r': [['from the phone before', now - hour, 0]]}), device: w.phone.hubDevice);
      await until(() => w.mac.pastKept.isNotEmpty);
      expect(keptFrom(w.mac, '@ben'), ['from the phone before']);
      expect(w.macApp.choice('since_last', ''), isEmpty, reason: 'more may be coming');
      await until(() => w.macApp.choice('since_last', '').isNotEmpty);
      expect(w.macApp.choice('since_last', ''), '${ask.at}');
      expect(w.macApp.choice('since_by', ''), isEmpty, reason: 'it said nothing of its own clock');
    });

    timedTest('which cuts its parts by their size alone: a thousand short messages in one part are all kept', () async {
      final w = await world(macStarts: false);
      await w.onPhone.shutdown();
      await w.onMac.start(w.macApp);
      await until(() => asks(w.mac) >= 1);
      final ask = w.mac.mineSent.firstWhere((e) => e.kind == Own.since);
      // A device keeps three hundred of one handover (lib/standalone/chats.dart keepHistory): all but the oldest three
      // hundred of such a part were dropped.
      final rows = [for (var i = 0; i < 1000; i++) ['line $i', now - hour + i * 1000, i.isEven ? 1 : 0]];
      w.mac.arriveFrom('mine', '', Envelope(kind: Own.past, body: {'n': ask.body['n'], 'a': '@ben', 'r': rows}), device: w.phone.hubDevice);
      await until(() => (w.mac.pastKept['@ben'] ?? const []).length >= 1000);
      expect(keptFrom(w.mac, '@ben'), [for (var i = 0; i < 1000; i++) 'line $i']);
    });

    timedTest('which asks by when a message was written: answered so, with an end it passes over; asked again at once, as far back as both', () async {
      final w = await world(held: {
        '@ben': <PastRow>[(t: 'ninety minutes ago', at: now - 90 * 60 * 1000, o: false)],
      });
      await settle();
      void old(String n, int s) => w.phone.arriveFrom('mine', '', Envelope(kind: Own.since, body: {'n': n, 'd': 'device-old-pc', 's': s}), device: 'hub-device-old-pc');
      old('old-1', now - 2 * hour);
      await until(() => endsFor(w.phone, 'old-1').isNotEmpty);
      expect(partsFor(w.phone, 'old-1'), hasLength(1));
      // It takes parts for its newest asking alone: what went under the older one a moment ago goes again with this.
      old('old-2', now - hour);
      await until(() => endsFor(w.phone, 'old-2').isNotEmpty);
      expect([for (final p in partsFor(w.phone, 'old-2')) for (final r in p.body['r'] as List) (r as List)[0]], ['ninety minutes ago']);
    });
  });

  group('found in review', () {
    timedTest('copies the route took one of in each look, before it went down again, all go once it stays up', () async {
      final w = await world();
      await settle();
      await w.onPhone.shutdown();
      w.phoneApp.set('copies_out', jsonEncode([for (var i = 1; i <= 5; i++) waiting('message $i', 'm-$i')]));
      // The route carries one copy a look, then is down for the rest of it.
      var room = 1;
      w.phone.mineRefuses = (e) => e.kind == Own.copy && room-- <= 0;
      final again = Friends(w.phone);
      addTearDown(again.shutdown);
      await again.start(w.phoneApp);
      for (var look = 0; look < 3; look++) {
        await settle();
        room = 1;
        w.phone.bump();
      }
      await settle();
      w.phone.mineRefuses = null;
      w.phone.bump();
      await until(() => w.mac.rows.length >= 5);
      expect(w.mac.rows.values.map((r) => r.words).toSet(), {for (var i = 1; i <= 5; i++) 'message $i'}, reason: 'none was let go for the route going down');
    });

    timedTest('asked for from the start with no route up, and closed before one came, the next run asks from the start', () async {
      final w = await world(macStarts: false);
      w.mac.up = false;
      await w.onMac.start(w.macApp);
      w.onMac.catchUpAgain();
      await settle();
      expect(asks(w.mac), 0);
      await w.onMac.shutdown();
      w.mac.up = true;
      final again = Friends(w.mac);
      addTearDown(again.shutdown);
      await again.start(w.macApp);
      await until(() => asks(w.mac) >= 1);
      expect(w.mac.mineSent.firstWhere((e) => e.kind == Own.since).body, containsPair('g', 1));
      await settle(100);
      expect(w.macApp.choice('since_again', ''), isEmpty, reason: 'asked, it is done');
    });

    timedTest('a part of an answer the store could not keep moves nothing', () async {
      final w = await world(held: {
        '@ben': <PastRow>[(t: 'kept nowhere', at: now - hour, o: false)],
      }, macStarts: false);
      // Hold the reply until the store is closed, even when both devices run in the same turn.
      w.phone.twinAway = true;
      await w.onMac.start(w.macApp);
      await until(() => asks(w.mac) >= 1);
      final ask = w.mac.mineSent.firstWhere((e) => e.kind == Own.since);
      await until(() => endsFor(w.phone, ask.body['n']).isNotEmpty);
      expect(w.phone.mineHeld.any((e) => e.kind == Own.past), isTrue);
      await w.mac.chats.close();
      w.phone.twinBack();
      await settle(600);
      expect(w.macApp.choice('since_by', ''), isEmpty, reason: 'in step with the phone it is not');
      expect(w.macApp.choice('since_last', ''), isEmpty);
    });

    timedTest('the rest of an answer is given only where this device cut one for that device', () async {
      final w = await world(held: {
        '@ben': <PastRow>[(t: 'anything', at: now - hour, o: false)],
      });
      await settle(5000);
      final before = w.phone.mineSent.length;
      await w.mac.sendMine(Envelope(kind: Own.more, body: {'n': 'made up', 'd': w.mac.device, 'to': w.phone.device, 'k': 1, 'u': now, 'v': 2, 's': now - hour, 's0': now - hour}));
      await settle(5000);
      expect(partsFor(w.phone, 'made up'), isEmpty);
      expect(endsFor(w.phone, 'made up'), isEmpty);
      expect(w.phone.mineSent.skip(before).where((e) => e.kind == Own.past || e.kind == Own.end), isEmpty);
    });

    // Found in review, 2026-12-07: a computer that stays open, in the room all along, asked again only as its own
    // routes changed; what the phone let go of while it was away, or sent while the room could not keep it, reached it
    // hours later.
    timedTest('a device that asks to catch up is asked in turn: a computer that stayed open learns what the phone holds', () async {
      final w = await world();
      await settle(5000);
      // What the phone holds that never went to the computer as it was said: sent while the room could not keep it.
      await w.phone.hold('@ben', [(t: 'while the room could not keep it', at: now, o: false)]);
      // Each asked as it started; a while on, each may ask again, and is answered at once.
      await settle(15 * 60 * 1000);
      final before = asks(w.mac);
      // The phone comes back from away and asks; the computer, open all along, asks it in turn, and is answered.
      w.phone.bump();
      await until(() => keptFrom(w.mac, '@ben').contains('while the room could not keep it'));
      expect(asks(w.mac), greaterThan(before));
      expect(keptFrom(w.mac, '@ben'), contains('while the room could not keep it'));
      // Made in turn, which the phone does not ask back: once each, not back and forth.
      expect(w.mac.mineSent.lastWhere((e) => e.kind == Own.since).body['b'], 1);
      await settle(500);
      expect(asks(w.mac), before + 1);
    });

    // Asked back as often as they may ask at all, two devices asked each other on and on.
    timedTest('an asking made in turn is answered, and not asked back; one that was not is', () async {
      final w = await world();
      await settle(11 * 60 * 1000);
      // What the computer asks is kept for the phone: nothing goes between the two here but what the test hands it.
      w.mac.twinAway = true;
      final before = asks(w.mac);
      Envelope asking(String n, {bool turn = false}) => Envelope(kind: Own.since, body: {'n': n, 'd': w.phone.device, 's': now - hour, 'v': 2, if (turn) 'b': 1});
      w.mac.arriveFrom('mine', '@matt', asking('made in turn', turn: true), device: w.phone.hubDevice);
      await until(() => endsFor(w.mac, 'made in turn').isNotEmpty);
      expect(endsFor(w.mac, 'made in turn'), isNotEmpty, reason: 'answered as any asking is');
      await settle();
      expect(asks(w.mac), before, reason: 'and not asked back');
      w.mac.arriveFrom('mine', '@matt', asking('the phone back'), device: w.phone.hubDevice);
      await until(() => asks(w.mac) > before);
      await settle();
      expect(asks(w.mac), before + 1);
      expect(w.mac.mineSent.lastWhere((e) => e.kind == Own.since).body['b'], 1);
    });

    // Found in review, 2026-12-07: a copy sent again (the room could not keep it the first time) came after the mark
    // of the device the message was read on, was taken as news, put after this device's mark, unread, with a
    // notification, for a message already read.
    timedTest('a copy of a friend\'s message that comes after the mark of the device it was read on is no news; one before any mark is', () async {
      final w = await world();
      await settle();
      final at = DateTime.now().millisecondsSinceEpoch - 5000;
      w.mac.arriveFrom('mine', '@matt', Envelope(kind: Own.read, body: {'r': {'@ben': at}}), device: 'phone');
      await settle(100);
      w.mac.arriveFrom('mine', '@matt', Envelope(kind: Own.copy, body: {'a': '@ben', 't': 'are you there?', 'i': 'm-read', 'at': at, 'n': 1}), device: 'phone');
      await until(() => w.mac.came.any((c) => c.words == 'are you there?'));
      expect(w.mac.cameFresh.last, isFalse, reason: 'read on the phone already: not unread here, and no notification');
      w.mac.arriveFrom('mine', '@matt', Envelope(kind: Own.copy, body: {'a': '@ben', 't': 'and now?', 'i': 'm-new', 'at': at + 1000, 'n': 1}), device: 'phone');
      await until(() => w.mac.came.any((c) => c.words == 'and now?'));
      expect(w.mac.cameFresh.last, isTrue);
    });
  });
}
