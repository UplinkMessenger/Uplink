import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:ghost_messaging/net/switchboard.dart';

import '../friends/forward_secrecy_test.dart' show Account, Bus, Clock, FlakyStore, OldPhone, Phone;

Future<void> _until(bool Function() ok) async {
  final end = DateTime.now().add(const Duration(seconds: 10));
  while (!ok() && DateTime.now().isBefore(end)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

Future<void> _tick([int ms = 80]) => Future<void>.delayed(Duration(milliseconds: ms));

/// The audit of crypto of 2026-12-11, as the app meets it: what a relay could do with packets it carried.
void main() {
  late Clock clock;
  late Bus bus;
  late Account alice, bob;
  setUp(() {
    clock = Clock();
    bus = Bus();
    alice = Account('Alice');
    bob = Account('Bob');
  });

  Future<Phone> phone(Account who, Account friend) => (Phone(who, bus, clock)..befriend(friend)).up();

  /// One that can't read its own keys, and so seals with the key of the pair.
  Future<Phone> locked(Account who, Account friend) => (Phone(who, bus, clock, secrets: FlakyStore()..failReads = true)..befriend(friend)).up();

  /// [packet], a whole one, with its sender's name written over by [as]'s: what a relay does to hand it back.
  Uint8List renamed(Uint8List packet, Account as) => Uint8List.fromList([packet[0], ...NetCrypto.unhex(as.id), ...packet.sublist(Packet.head)]);

  group('M1: a packet handed back to its sender as the other\'s', () {
    test('sealed the old way for a build from before, it is known for this device\'s own when handed back', () async {
      final a = await locked(alice, bob), b = await locked(bob, alice);
      await a.say(bob, 'lend me your keys');
      await _until(() => b.words.isNotEmpty);
      final sent = bus.carried.firstWhere((p) => !Packet.parse(p)!.fs && Packet.parse(p)!.from == alice.id);
      expect(Packet.parse(sent)!.directed, isFalse, reason: 'the old seal is all a build from before reads');
      // It does open under the pair's key, whoever it is said to be from: that is what was found.
      expect(NetCrypto.open(a.book.all[bob.id]!.key!, Packet.parse(sent)!.payload), isNotNull);
      final before = bus.carried.length;
      a.hub.take(renamed(sent, bob), from: bob.id);
      await _tick(250);
      expect(a.words, isEmpty, reason: 'her own words are not Bob\'s (second audit, 2026-12-12)');
      expect(bus.carried.length, before, reason: 'and nothing is answered');
    });

    test('between two that read it, what goes the old way goes under the key of its direction, and does not open handed back', () async {
      final a = await phone(alice, bob), b = await phone(bob, alice);
      // Each hears the other's prekey, and with it that the other reads the new seal.
      await a.say(bob, 'one');
      await _until(() => b.words.length == 1);
      await b.say(alice, 'two');
      await _until(() => a.words.length == 1);
      await _tick();
      final before = bus.carried.length;
      await a.say(bob, 'three');
      await _until(() => b.words.length == 2);
      await _tick();
      // The answer (an ack) goes the old way: now directed, and Alice takes it.
      final acks = [for (final p in bus.carried.skip(before)) if (Packet.parse(p)!.from == bob.id && !Packet.parse(p)!.fs) p];
      expect(acks, isNotEmpty);
      expect(acks.every((p) => Packet.parse(p)!.directed), isTrue);
      // Handed back to Bob as Alice's, it opens nothing.
      final key = b.book.all[alice.id]!.key!;
      final payload = Packet.parse(acks.first)!.payload;
      expect(NetCrypto.openFrom(key, payload, from: bob.id, to: alice.id), isNotNull);
      expect(NetCrypto.openFrom(key, payload, from: alice.id, to: bob.id), isNull);
      expect(NetCrypto.open(key, payload), isNull);
      final had = b.got.length;
      b.hub.take(renamed(acks.first, alice), from: alice.id);
      await _tick();
      expect(b.got.length, had);
    });
  });

  group('second audit, 2026-12-12: M1\'s rest, a packet under the pair\'s key handed back', () {
    test('the first words to a new friend, sealed before either heard the other\'s prekey, are not taken back as theirs', () async {
      final a = await phone(alice, bob), b = await phone(bob, alice);
      await a.say(bob, 'the first words');
      await _until(() => b.words.length == 1);
      await b.say(alice, 'two');
      await _until(() => a.words.length == 1);
      await a.say(bob, 'three');
      await _until(() => b.words.length == 2);
      await _tick(250);
      final first = bus.carried.firstWhere((p) => Packet.parse(p)!.from == alice.id && !Packet.parse(p)!.fs);
      expect(Packet.parse(first)!.directed, isFalse, reason: 'the first words go the old way: nothing was known of Bob\'s devices');
      // Twenty days on, the relay hands Alice her first packet with Bob's name on it.
      clock.t = clock.t.add(const Duration(days: 20));
      final carried = bus.carried.length;
      a.hub.take(renamed(first, bob), from: bob.id);
      await _tick(250);
      expect(a.words, ['two'], reason: 'only what Bob said');
      expect(bus.carried.length, carried, reason: 'nothing is answered');
      // Nor after she starts again: what she sealed so is kept with the envelopes seen.
      await a.restart();
      a.hub.take(renamed(first, bob), from: bob.id);
      await _tick(250);
      expect(a.words, isEmpty);
      // And Bob, who did get it, doesn't take it twice (M2, as before).
      final had = b.words.length;
      b.hub.take(first, from: alice.id);
      await _tick(250);
      expect(b.words.length, had);
    });

    test('an old build and a new one still talk, both ways, and the new one doesn\'t take its own back', () async {
      final a = await phone(alice, bob), b = OldPhone(bob, bus)..befriend(alice);
      await b.say(alice, 'from the old one');
      await _until(() => a.words.length == 1);
      await a.say(bob, 'from the new one');
      await _until(() => b.words.length == 1);
      await a.say(bob, 'and again');
      await _until(() => b.words.length == 2);
      await b.say(alice, 'still here');
      await _until(() => a.words.length == 2);
      await _tick(250);
      expect(a.words, ['from the old one', 'still here']);
      expect(b.words, ['from the new one', 'and again']);
      // Every old-sealed packet of Alice's handed back to her as Bob's.
      final hers = [for (final p in bus.carried) if (Packet.parse(p)!.from == alice.id && !Packet.parse(p)!.fs && !Packet.parse(p)!.directed) p];
      expect(hers, isNotEmpty);
      final carried = bus.carried.length;
      for (final p in hers) {
        a.hub.take(renamed(p, bob), from: bob.id);
      }
      await _tick(400);
      expect(a.words, ['from the old one', 'still here']);
      expect(bus.carried.length, carried, reason: 'nothing handed back is answered');
    });

    test('what nobody wrote is not taken back either: her own "typing" is not Bob\'s', () async {
      final a = await locked(alice, bob), b = await locked(bob, alice);
      await a.board.send(a.book.all[bob.id]!, Envelope(kind: 'typing', body: const {}, ack: false));
      await _until(() => b.got.any((r) => r.envelope.kind == 'typing'));
      final sent = bus.carried.firstWhere((p) => Packet.parse(p)!.from == alice.id);
      a.hub.take(renamed(sent, bob), from: bob.id);
      await _tick(250);
      expect(a.got, isEmpty);
      // Nor from longer ago than she remembers sealing it: under the pair's key it is held to its date.
      await a.board.forget();
      await a.restart();
      clock.t = clock.t.add(const Duration(days: 45));
      a.hub.take(renamed(sent, bob), from: bob.id);
      await _tick(250);
      expect(a.got, isEmpty);
    });
  });

  group('second audit, 2026-12-12: N1, a date out of range', () {
    test('sealed the old way and dated too long ago or too far ahead, it is dropped and not answered', () async {
      final a = await locked(alice, bob), b = await phone(bob, alice);
      for (final off in const [Duration(days: -32), Duration(days: 2)]) {
        final before = bus.carried.length;
        final e = Envelope(kind: 'words', body: {'t': 'dated ${off.inDays}'}, at: clock.t.add(off).millisecondsSinceEpoch);
        unawaited(a.board.send(a.book.all[bob.id]!, e).catchError((_) => Delivery(e.id)));
        await _tick(400);
        expect(b.words, isEmpty, reason: 'dated ${off.inDays} days: dropped');
        final answers = [for (final p in bus.carried.skip(before)) if (Packet.parse(p)!.from == bob.id) p];
        expect(answers, isEmpty, reason: 'dated ${off.inDays} days: and its sender is not told it arrived');
      }
      // One of now is taken and answered, as ever.
      final d = await a.say(bob, 'of now');
      await _until(() => b.words.length == 1);
      expect(b.words, ['of now']);
      expect(d.acked, isTrue);
    });
  });

  group('second audit, 2026-12-12: L7\'s rest, a forged piece that fills the last place', () {
    test('a packet in parts still arrives, sealed either way, and once', () async {
      final b = await phone(bob, alice);
      final key = b.book.all[alice.id]!.key!;
      var n = 0;
      for (final directed in const [false, true]) {
        final words = 'in parts, ${directed ? 'directed' : 'the old seal'}: ${'x' * 300}';
        final clear = Envelope(kind: 'words', body: {'t': words}, ack: false).encode();
        final whole = directed
            ? Packet.wrap(from: alice.id, sealed: true, directed: true, payload: NetCrypto.sealFrom(key, clear, from: alice.id, to: bob.id))
            : Packet.wrap(from: alice.id, sealed: true, payload: NetCrypto.seal(key, clear));
        final pieces = Packet.split(whole, 133, maxParts: 8)!;
        expect(pieces.length, greaterThan(2));
        // A forged last piece comes first, and one that says the packet is forward secret; then the real ones.
        final forged = Uint8List.fromList(pieces.last)..[pieces.last.length - 1] ^= 1;
        final lying = Uint8List.fromList(pieces.last)..[0] ^= 4;
        for (final p in [forged, lying, ...pieces, ...pieces]) {
          b.hub.take(p, from: alice.id);
        }
        n++;
        await _until(() => b.words.length == n);
        await _tick(250);
        expect(b.words.last, words);
        expect(b.words.length, n, reason: 'once');
      }
    });
  });

  group('M2: a packet sent again by whoever carried it', () {
    test('forward secret: taken once, also when forward secrecy has forgotten it and the app started again', () async {
      final a = await phone(alice, bob), b = await phone(bob, alice);
      await b.say(alice, 'hello');
      await _until(() => a.words.length == 1);
      await a.say(bob, 'pay Sam 50');
      await _until(() => b.words.length == 1);
      final sent = bus.carried.lastWhere((p) => Packet.parse(p)!.fs && Packet.parse(p)!.from == alice.id);
      // What forward secrecy itself remembers is gone, as when its last 5,000 one-off keys have rolled over, and the app
      // starts again.
      await b.board.save();
      expect('${b.kept.remove('fs_seen')}${b.kept.remove('seen_env_tail_fs')}', contains(b.prekey.id));
      await b.restart();
      b.hub.take(sent, from: alice.id);
      await _tick(200);
      expect(b.words, isEmpty, reason: 'the envelope is remembered');
    });

    test('sealed the old way: taken once across a restart, and not at all once it is more than a month old', () async {
      final a = await locked(alice, bob), b = await locked(bob, alice);
      await a.say(bob, 'pay Sam 50');
      await _until(() => b.words.length == 1);
      final sent = bus.carried.firstWhere((p) => Packet.parse(p)!.from == alice.id);
      await b.restart();
      b.hub.take(sent, from: alice.id);
      await _tick(200);
      expect(b.words, isEmpty);
      // Forty-one days on the list has let it go, and its date keeps it out.
      clock.t = clock.t.add(const Duration(days: 41));
      await b.restart();
      b.hub.take(sent, from: alice.id);
      await _tick(200);
      expect(b.words, isEmpty);
    });
  });
}
