// Matt, 2026-12-07: "often times when i chat on mobile and then switch to desktop a bunch of the messages are missing
// and the sidebar of chats don't match up 1 to 1".
//
// What one device of an account says and hears reaches the others two ways (lib/friends/friends.dart): a copy of each
// message as it goes ([Friends.copyKind]), and a catching up each time a device comes back ([Friends.sinceAsk]). Each
// had a way to lose a message for good, and the tests' stand-in for the relay (test/support/fake_friends.dart) could
// show none of them: it handed every copy straight to the other device. Here it keeps a mailbox for a device that is
// away ([FakePort.twinAway]) and has connections that die without closing ([FakePort.mineLost]), as the relay does.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/net/packet.dart';

import 'support/fake_friends.dart';

Future<void> until(bool Function() done, {int tries = 150}) async {
  for (var i = 0; i < tries && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<void> settle([int ms = 300]) => Future<void>.delayed(Duration(milliseconds: ms));

typedef World = ({FakePort phone, FakePort mac, Friends onPhone, Friends onMac, AppState phoneApp, AppState macApp});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    Friends.historyPace = Duration.zero;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null);
  });
  tearDown(() => Friends.sinceEvery = const Duration(minutes: 10));

  final now = DateTime.now().millisecondsSinceEpoch;
  const hour = 60 * 60 * 1000;

  /// The phone, holding [held], and the Mac of the same account, each with choices that outlive a restart. Both have
  /// had their history long ago: only the copies and the catching up are in question. [macStarts] false leaves the Mac
  /// closed, for a test that sets the relay up first.
  Future<World> world({Map<String, List<PastRow>> held = const {}, bool macStarts = true, int? macLast}) async {
    final phone = FakePort('@matt'), mac = FakePort('@matt'), ben = FakePort('@ben');
    for (final p in [phone, mac]) {
      p.other = ben;
      p.stand('@ben', friend: 'yes');
    }
    ben.other = phone;
    phone.pastHeld.addAll({for (final e in held.entries) e.key: List.of(e.value)});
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

  int asks(FakePort p) => p.mineSent.where((e) => e.kind == Friends.sinceAsk).length;
  Iterable<String> keptFrom(FakePort p, String address) => (p.pastKept[address] ?? const <PastRow>[]).map((r) => r.t);

  group('a copy the relay handed to a connection that had died', () {
    test('of what Matt wrote on the phone goes again, and the computer has it', () async {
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

    test('of what a friend wrote to the phone goes again, and the computer has it', () async {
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

    test('is kept across the app closing, and goes when it opens again', () async {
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
  });

  group('catching up', () {
    test('an asking the phone was away for is answered when it comes back, though the computer has asked again since', () async {
      Friends.sinceEvery = Duration.zero;
      final w = await world(held: {
        '@ben': <PastRow>[(t: 'while you were closed', at: now - hour, o: false)],
      }, macStarts: false);
      // The phone's app is closed: the relay keeps what the Mac sends the account's own name.
      w.mac.twinAway = true;
      await w.onMac.start(w.macApp);
      await until(() => asks(w.mac) >= 1);
      // The Mac stays open; its routes change (Wi-Fi comes and goes) and it asks again.
      w.mac.bump();
      await settle(400);
      // The phone's app opens, and is handed everything the relay kept, oldest first.
      w.mac.twinBack();
      await until(() => w.mac.pastKept.isNotEmpty);
      expect(keptFrom(w.mac, '@ben'), ['while you were closed']);
    });

    test('an asking the phone was away for is answered though the computer\'s app was closed and opened meanwhile', () async {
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

    test('an asking nobody answered leaves the time to ask from where it was', () async {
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
      w.mac.mineHeld.clear();
      w.mac.twinAway = false;
      await w.onMac.shutdown();
      final again = Friends(w.mac);
      addTearDown(again.shutdown);
      await again.start(w.macApp);
      await until(() => w.mac.pastKept.isNotEmpty);
      expect(keptFrom(w.mac, '@ben'), ['while you were closed'], reason: 'asked again from the same time, and answered');
    });

    test('an answer longer than twelve parts is carried on until all of it has come', () async {
      final w = await world(held: {
        for (var i = 0; i < 15; i++) '@friend$i': <PastRow>[(t: 'said by $i', at: now - hour + i * 1000, o: false)],
      });
      await until(() => w.mac.pastKept.length >= 15);
      expect(w.mac.pastKept.length, 15, reason: 'every conversation spoken in while the Mac was away');
    });

    test('a message that reached the phone late is handed over at the next catching up, whenever it was written', () async {
      final w = await world(held: {
        '@ben': <PastRow>[(t: 'first', at: now - hour, o: false)],
      });
      await until(() => w.mac.pastKept.isNotEmpty);
      // Ben wrote two hours ago with no signal; it reaches the phone only now, kept at his stamp, and its copy to the
      // Mac is lost.
      w.phone.pastHeld['@ben']!.add((t: 'written with no signal', at: now - 2 * hour, o: false));
      w.phone.pastHeldLate['@ben|written with no signal'] = DateTime.now().millisecondsSinceEpoch;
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

    test('from the start again, straight after an answer, is answered too', () async {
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
  });
}
