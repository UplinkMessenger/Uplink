import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_routes/carrier.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:uplink_crypto/stores.dart';
import 'package:ghost_messaging/net/switchboard.dart';

import '../support/packets.dart';

/// Forward secrecy between friends and between an account's own devices (GMFB-26, docs/security/forward-secrecy.md):
/// switchboards talking over a stand-in for the relay's hub that hands a packet for an id to every device of it that is
/// connected, or keeps it for the first to come. The sealing on its own is the core's (native/core/src/packets).

/// A clock a test moves on by hand.
class Clock {
  // From now: an envelope carries the real time it was made, which freshness is judged against.
  DateTime t = DateTime.now();
  DateTime now() => t;
  void pass(Duration d) => t = t.add(d);
}

/// A secret store that can be made to fail, as an iPhone's Keychain does before its first unlock.
class FlakyStore extends MemoryFsStore {
  bool failReads = false, failWrites = false;
  @override
  Future<String?> read(String name) async {
    if (failReads) throw StateError('locked');
    return super.read(name);
  }

  @override
  Future<void> write(String name, String value) async {
    if (failWrites) throw StateError('locked');
    return super.write(name, value);
  }
}

/// The relay's hub, as far as this needs: a packet for an id goes to every connected device of that id but the one
/// that sent it, or is held for whichever device of it connects first (services/relay/lib/hub.dart).
class Bus {
  final Map<String, List<BusCarrier>> here = {};
  final Map<String, List<(String, Uint8List)>> held = {};

  /// Every packet carried, by who sent it, for a test to look at or play again.
  final List<Uint8List> carried = [];
}

class BusCarrier implements Carrier {
  BusCarrier(this.bus, this.owner, {this.id = 'hub', this.traits = const CarrierTraits(maxPacket: 64 * 1024, ackWait: Duration(milliseconds: 150))});
  final Bus bus;
  final String owner;
  @override
  final String id;
  @override
  String get name => id;
  @override
  String get about => '';
  @override
  final CarrierTraits traits;
  @override
  final ValueNotifier<CarrierState> state = ValueNotifier(CarrierState.off);
  @override
  String? problem;
  final _arrived = StreamController<Arrived>.broadcast();
  @override
  Stream<Arrived> get arrived => _arrived.stream;

  /// Whatever is sent is dropped while this is set (a packet lost on the way).
  bool lose = false;

  void take(Uint8List packet, {String? from}) => _arrived.add(Arrived(id, packet, from: from));

  @override
  Future<void> start() async {
    state.value = CarrierState.up;
    final list = bus.here[owner] ??= [];
    if (!list.contains(this)) list.add(this);
    for (final h in bus.held.remove(owner) ?? const <(String, Uint8List)>[]) {
      take(h.$2, from: h.$1);
    }
  }

  @override
  Future<void> stop() async {
    state.value = CarrierState.off;
    bus.here[owner]?.remove(this);
  }

  @override
  bool reaches(Peer peer) => true;

  @override
  Future<Handed> send(Peer peer, Uint8List packet) async {
    bus.carried.add(packet);
    if (lose) return Handed.passed;
    final there = [for (final c in bus.here[peer.id] ?? const <BusCarrier>[]) if (!identical(c, this)) c];
    if (there.isEmpty) {
      (bus.held[peer.id] ??= []).add((owner, packet));
      return Handed.held;
    }
    for (final c in there) {
      scheduleMicrotask(() => c.take(packet, from: owner));
    }
    return Handed.passed;
  }
}

class Book implements PeerBook {
  final Map<String, Peer> all = {};
  @override
  Peer? byId(String id) => all[id];
  @override
  Iterable<Peer> get people => all.values;
}

/// An account: one identity, the words' key its devices seal copies to each other with, and its devices.
class Account {
  Account(this.name);
  final String name;
  final keys = NetKeys.generate();
  final mineKey = NetCrypto.randomBytes(32);
  String get id => keys.id;
}

/// One device of an account on the bus: its switchboard, what it keeps, and what reached it.
class Phone {
  Phone(this.account, this.bus, this.clock, {this.extra = const [], MemoryFsStore? secrets, this.postQuantum = false, this.replaced}) : secrets = secrets ?? MemoryFsStore() {
    hub = BusCarrier(bus, account.id);
    book.all[account.id] = Peer(id: account.id, key: account.mineKey);
  }
  final Account account;
  final Bus bus;
  final Clock clock;
  final List<Carrier> extra;
  final bool postQuantum;

  /// The device it was restored from the backup of, and when.
  final ({String device, int at})? replaced;
  final device = NetCrypto.hex(NetCrypto.randomBytes(16));

  /// What the system's store has of it, and what is kept with the app's choices.
  final MemoryFsStore secrets;
  final kept = <String, String>{};
  late final BusCarrier hub;
  final book = Book();
  Switchboard? _board;
  Switchboard get board => _board!;
  final got = <Received>[];

  void _open() => _board = Switchboard(me: account.id, peers: book, carriers: [hub, ...extra], now: clock.now, device: device, replaced: replaced, secrets: secrets, kept: kept, keep: (name, value) => kept[name] = value)
    ..postQuantum = postQuantum
    ..received.listen(got.add);

  Future<Phone> up() async {
    _open();
    await board.unlock();
    await board.start();
    return this;
  }

  /// Knows [other] as a friend: the pair's key from the two identities.
  void befriend(Account other) {
    book.all[other.id] = Peer(id: other.id, key: NetCrypto.netKey(NetCrypto.conversationKey(account.keys, other.keys.public)!), name: other.name);
    _board?.know();
  }

  Peer peerOf(Account other) => book.all[other.id]!;
  Peer get mine => book.all[account.id]!;

  /// The newest of its prekeys.
  KeptPrekey get prekey => KeptPrekey.newest(device, secrets.kept[Switchboard.secretsName]);

  /// The devices of [other] that it keeps a key of, to seal to by themselves.
  Future<Set<String>> knows(Account other) async {
    await board.save();
    return keptDevices(kept['fs_peers'])[other.id] ?? const {};
  }

  Future<Delivery> say(Account to, String words, {String? id}) => board.send(peerOf(to), Envelope(id: id, kind: 'text', body: {'t': words}));

  List<String> get words => [for (final r in got) if (r.envelope.kind == 'text') r.envelope.body['t'] as String];

  /// Starts again, as after the app was closed: a new switchboard, with what was kept.
  Future<void> restart() async {
    await board.save();
    await board.dispose();
    got.clear();
    _open();
    await board.unlock();
  }
}

/// A device with a build from before forward secrecy: it seals with the key of the pair alone, opens nothing else, and
/// answers what it opened.
class OldPhone {
  OldPhone(this.account, this.bus) {
    _keys[account.id] = account.mineKey;
    hub
      ..arrived.listen(_came)
      ..start();
  }
  final Account account;
  final Bus bus;
  late final hub = BusCarrier(bus, account.id);
  final _keys = <String, Uint8List>{};
  final words = <String>[], answered = <String>[];

  void befriend(Account other) => _keys[other.id] = NetCrypto.netKey(NetCrypto.conversationKey(account.keys, other.keys.public)!);

  Future<String> say(Account to, String words) => _send(to.id, Envelope(kind: 'text', body: {'t': words}));

  Future<String> _send(String to, Envelope e) async {
    await hub.send(Peer(id: to), Packet.wrap(from: account.id, sealed: true, payload: NetCrypto.seal(_keys[to]!, e.encode())));
    return e.id;
  }

  void _came(Arrived it) {
    final p = Packet.parse(it.bytes)!, key = _keys[p.from];
    final e = key == null || p.fs ? null : Envelope.decode(NetCrypto.open(key, p.payload) ?? const []);
    if (e == null) return;
    if (e.kind == 'ack') answered.add(e.body['i'] as String);
    if (e.body['t'] case final String said) words.add(said);
    if (e.ack) unawaited(_send(p.from, Envelope(kind: 'ack', body: {'i': e.id}, ack: false)));
  }
}

bool _isFs(Uint8List packet) => Packet.parse(packet)!.fs;

/// The prekeys a packet was sealed to.
List<String> _prekeysOf(Uint8List packet) => [for (final it in core.packetOutside(Packet.parse(packet)!.payload)!.entries) NetCrypto.hex(it.prekey)];

Future<void> _tick([int ms = 40]) => Future<void>.delayed(Duration(milliseconds: ms));

Future<void> _until(bool Function() ok) async {
  final end = DateTime.now().add(const Duration(seconds: 10));
  while (!ok() && DateTime.now().isBefore(end)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  group('between friends, through the switchboard', () {
    late Clock clock;
    late Bus bus;
    late Account alice, bob;

    setUp(() {
      clock = Clock();
      bus = Bus();
      alice = Account('Alice');
      bob = Account('Bob');
    });

    Future<Phone> phone(Account who, List<Account> friends, {List<Carrier> extra = const []}) async {
      final p = Phone(who, bus, clock, extra: extra);
      for (final f in friends) {
        p.befriend(f);
      }
      return p.up();
    }

    test('the first message goes the old way carrying the prekey; the answer brings theirs; from then on it is forward secret', () async {
      final a = await phone(alice, [bob]), b = await phone(bob, [alice]);
      var d = await a.say(bob, 'hi bob');
      expect(d.acked, isTrue);
      expect(_isFs(bus.carried.first), isFalse, reason: 'nothing heard of Bob\'s devices yet');
      expect(await b.knows(alice), {a.device}, reason: 'Alice\'s prekey came with it');
      expect(await a.knows(bob), {b.device}, reason: 'Bob\'s came with his answer');
      final before = bus.carried.length;
      d = await a.say(bob, 'now forward secret');
      expect(d.acked, isTrue);
      expect(_isFs(bus.carried[before]), isTrue);
      await b.say(alice, 'and back');
      await _tick();
      expect(b.words, ['hi bob', 'now forward secret']);
      expect(a.words, ['and back']);
      final kinds = [for (final p in bus.carried.skip(before)) (fs: _isFs(p), ack: !_isFs(p))];
      expect(kinds.where((k) => k.fs).length, 2, reason: 'the two texts');
      expect(kinds.where((k) => !k.fs).length, 2, reason: 'the two answers go the old way: nothing in them to keep');
    });

    test('an old build on one side: everything goes the old way, both ways, and nothing is lost', () async {
      final a = await phone(alice, [bob]), b = OldPhone(bob, bus)..befriend(alice);
      for (var i = 0; i < 3; i++) {
        expect((await a.say(bob, 'new to old $i')).acked, isTrue);
        final id = await b.say(alice, 'old to new $i');
        await _tick();
        expect(b.answered, contains(id));
      }
      await _tick();
      expect(b.words, ['new to old 0', 'new to old 1', 'new to old 2']);
      expect(a.words, ['old to new 0', 'old to new 1', 'old to new 2']);
      expect(bus.carried.any(_isFs), isFalse);
      expect(await a.knows(bob), isEmpty);
    });

    test('lost and out of order: each packet opens on its own', () async {
      final a = await phone(alice, [bob]), b = await phone(bob, [alice]);
      await a.say(bob, 'warm up');
      await b.hub.stop();
      // Bob away: three are held, then the middle one is lost, and the others come last first.
      for (final w in ['one', 'two', 'three']) {
        await a.say(bob, w);
      }
      final held = bus.held.remove(bob.id)!;
      expect(held.map((h) => _isFs(h.$2)), everyElement(isTrue));
      await b.hub.start();
      b.hub.take(held[2].$2);
      b.hub.take(held[0].$2);
      await _tick();
      expect(b.words, ['warm up', 'three', 'one']);
    });

    test('a prekey rotated meanwhile: what was sealed to the old one still opens; what comes after is sealed to the new one', () async {
      final a = await phone(alice, [bob]), b = await phone(bob, [alice]);
      await a.say(bob, 'warm up');
      final old = b.prekey.id;
      await b.hub.stop();
      await a.say(bob, 'sealed to the old prekey');
      expect(_prekeysOf(bus.carried.last), [old]);
      clock.pass(const Duration(days: 2));
      await b.hub.start();
      await _tick();
      expect(b.words, contains('sealed to the old prekey'));
      await b.say(alice, 'my new prekey goes with this');
      await _tick();
      expect(b.prekey.id, isNot(old));
      final before = bus.carried.length;
      await a.say(bob, 'sealed to the new one');
      expect(_prekeysOf(bus.carried[before]), [b.prekey.id]);
    });

    test('a replayed packet is answered but not passed on, also after the app started again', () async {
      final a = await phone(alice, [bob]), b = await phone(bob, [alice]);
      await a.say(bob, 'warm up');
      final before = bus.carried.length;
      await a.say(bob, 'pay me 5');
      final packet = bus.carried[before];
      expect(_isFs(packet), isTrue);
      await _tick();
      b.hub.take(packet);
      await _tick();
      expect(b.words.where((w) => w == 'pay me 5').length, 1);
      await b.restart();
      await b.board.start();
      b.hub.take(packet);
      await _tick();
      expect(b.words, isEmpty, reason: 'the switchboard forgot it, the prekey\'s record did not');
    });

    test('silence past a week: the prekey heard is stale, so one goes the old way, and its answer makes the next forward secret', () async {
      final a = await phone(alice, [bob]), b = await phone(bob, [alice]);
      await a.say(bob, 'warm up');
      clock.pass(const Duration(days: 7, hours: 1));
      final before = bus.carried.length;
      await a.say(bob, 'after a long time');
      expect(_isFs(bus.carried[before]), isFalse);
      await a.say(bob, 'and again');
      await _tick();
      expect(bus.carried.skip(before + 2).where((p) => Packet.parse(p)!.from == alice.id).any(_isFs), isTrue);
      expect(b.words, ['warm up', 'after a long time', 'and again']);
    });

    test('a route that carries only small packets takes the old sealing, with no prekey', () async {
      final smsA = BusCarrier(bus, alice.id, id: 'sms', traits: const CarrierTraits(maxPacket: 133, maxParts: 8, metered: true, live: false));
      final smsB = BusCarrier(bus, bob.id, id: 'sms', traits: const CarrierTraits(maxPacket: 133, maxParts: 8, metered: true, live: false));
      final a = await phone(alice, [bob], extra: [smsA]);
      await phone(bob, [alice], extra: [smsB]);
      await a.say(bob, 'warm up');
      final before = bus.carried.length;
      await a.board.send(a.peerOf(bob), Envelope(kind: 'call', body: {'r': 1}), metered: true, only: {'sms'});
      final sent = [for (final p in bus.carried.skip(before)) if (Packet.parse(p)!.from == alice.id) p];
      expect(sent, hasLength(1), reason: 'one data text');
      expect(_isFs(sent.single), isFalse);
      expect(sent.single.length, lessThanOrEqualTo(133));
    });
  });

  group('one account on several devices', () {
    late Clock clock;
    late Bus bus;
    late Account alice, bob;

    setUp(() {
      clock = Clock();
      bus = Bus();
      alice = Account('Alice');
      bob = Account('Bob');
    });

    Future<Phone> phone(Account who, List<Account> friends) async {
      final p = Phone(who, bus, clock);
      for (final f in friends) {
        p.befriend(f);
      }
      return p.up();
    }

    test('a packet for an account opens on each of its devices that has offered a prekey', () async {
      final a = await phone(alice, [bob]);
      final phoneB = await phone(bob, [alice]), macB = await phone(bob, [alice]);
      await phoneB.say(alice, 'from the phone');
      await macB.say(alice, 'from the mac');
      await _tick();
      expect(await a.knows(bob), {phoneB.device, macB.device});
      final before = bus.carried.length;
      await a.say(bob, 'to both');
      await _tick();
      expect(_isFs(bus.carried[before]), isTrue);
      expect(phoneB.words, contains('to both'));
      expect(macB.words, contains('to both'));
    });

    test('held for an account while it is away: whichever of its devices comes first opens it', () async {
      final a = await phone(alice, [bob]);
      final phoneB = await phone(bob, [alice]), macB = await phone(bob, [alice]);
      await phoneB.say(alice, 'p');
      await macB.say(alice, 'm');
      await _tick();
      await phoneB.hub.stop();
      await macB.hub.stop();
      expect((await a.say(bob, 'kept for bob')).handed, Handed.held);
      await macB.hub.start();
      await _tick();
      expect(macB.words, contains('kept for bob'));
      expect(phoneB.words, isNot(contains('kept for bob')), reason: 'the relay gave it to the first device to come (GMFB-21 copies take it on)');
    });

    test('a device the sender has not heard of yet answers with its prekey, and the next try reaches it', () async {
      final a = await phone(alice, [bob]);
      final phoneB = await phone(bob, [alice]);
      await phoneB.say(alice, 'p');
      await _tick();
      await phoneB.hub.stop();
      final windowsB = await phone(bob, [alice]);
      // Sealed for the phone alone; the new device can't open it, answers with its prekey, and the switchboard sends it
      // again at once, sealed for it too: answered within the same wait.
      final first = await a.say(bob, 'are you there', id: 'aaaaaaaaaaaaaaaa');
      await _tick();
      expect(await a.knows(bob), contains(windowsB.device), reason: 'its prekey came back');
      expect(first.acked, isTrue);
      expect(windowsB.words, ['are you there']);
      expect(await a.board.held(bob.id, first.id), isNull);
    });

    test('copies to the account\'s own devices (GMFB-21) are forward secret too, once the devices have heard of each other', () async {
      final phoneB = await phone(bob, []), macB = await phone(bob, []);
      expect((await phoneB.board.send(phoneB.mine, Envelope(kind: 'mine', body: {'t': 'copy one'}))).acked, isTrue);
      await _tick();
      expect(macB.got.single.envelope.body['t'], 'copy one');
      expect(_isFs(bus.carried.first), isFalse, reason: 'nothing heard of the mac yet');
      expect(await phoneB.knows(bob), {macB.device}, reason: 'the mac\'s answer said its prekey');
      final before = bus.carried.length;
      await phoneB.board.send(phoneB.mine, Envelope(kind: 'mine', body: {'t': 'copy two'}));
      await _tick();
      expect(_isFs(bus.carried[before]), isTrue);
      expect(macB.got.map((r) => r.envelope.body['t']), ['copy one', 'copy two']);
      // Not opened by the words' key, which is what sealed copies until now.
      expect(NetCrypto.open(bob.mineKey, Packet.parse(bus.carried[before])!.payload), isNull);
    });

    test('an old build on one of the account\'s devices goes on with the old sealing for copies to it', () async {
      final phoneB = await phone(bob, []), oldMac = OldPhone(bob, bus);
      for (final t in ['one', 'two']) {
        await phoneB.board.send(phoneB.mine, Envelope(kind: 'mine', body: {'t': t}));
      }
      await _tick();
      expect(oldMac.words, ['one', 'two']);
      expect(bus.carried.any(_isFs), isFalse);
    });
    test('a call ringing (not sent again by Friends) reaches a device the sender had not heard of, the only one online', () async {
      final a = await phone(alice, [bob]);
      final phoneB = await phone(bob, [alice]);
      await phoneB.say(alice, 'p');
      await _tick();
      await phoneB.hub.stop();
      final macB = await phone(bob, [alice]);
      final d = await a.board.send(a.peerOf(bob), Envelope(kind: 'voice', body: {'t': 'call', 'i': 'c1'}), urgent: true);
      await _tick(80);
      expect(macB.got.where((r) => r.envelope.kind == 'voice').length, 1, reason: 'sent again by the switchboard, sealed for the mac too');
      expect(d.sent, isTrue);
      expect(await a.board.held(bob.id, d.id), isNull);
    });

    /// Bob's phone and Mac, each having heard of the other (a copy each way), and Alice having heard of the phone
    /// only: the Mac is new to her.
    Future<(Phone, Phone, Phone)> phoneAndNewMac() async {
      final a = await phone(alice, [bob]);
      final phoneB = await phone(bob, [alice]);
      await phoneB.say(alice, 'p');
      await _tick();
      final macB = await phone(bob, [alice]);
      await macB.board.send(macB.mine, Envelope(kind: 'mine', body: {'t': 'mac copy'}));
      await phoneB.board.send(phoneB.mine, Envelope(kind: 'mine', body: {'t': 'phone copy'}));
      await _tick();
      expect(await macB.knows(bob), {phoneB.device});
      return (a, phoneB, macB);
    }

    test('a device that can\'t open a packet passes it on, still sealed, to its own account: the sleeping phone opens it later', () async {
      final (a, phoneB, macB) = await phoneAndNewMac();
      await phoneB.hub.stop();
      // Nothing is sent again here (no answer wanted): only the passing on can bring it to the phone.
      await a.board.send(a.peerOf(bob), Envelope(kind: 'group', body: {'g': 'x', 'do': 'text', 't': 'for the group'}, ack: false));
      await _tick(80);
      expect(macB.got.where((r) => r.envelope.kind == 'group'), isEmpty);
      final held = bus.held[bob.id]!;
      expect(held, hasLength(1), reason: 'passed on to Bob\'s own name, held for his phone');
      expect(Packet.parse(held.single.$2)!.passed, isTrue, reason: 'marked as passed on');
      await phoneB.hub.start();
      await _tick(80);
      expect(phoneB.got.where((r) => r.envelope.kind == 'group').single.envelope.body['t'], 'for the group');
    });

    test('passing on: whenever another device is named, not one that names only this one, never a stranger\'s say-so, and not without limit', () async {
      final (a, phoneB, macB) = await phoneAndNewMac();
      await phoneB.hub.stop();
      final key = a.peerOf(bob).key!;
      Uint8List forged(core.Reader to, {bool passed = false}) => secretPacket(from: alice.id, to: bob.id, key: key, clear: Envelope(kind: 'x', ack: false).encode(), readers: [to], passed: passed);
      // Naming only the mac itself (under a prekey it lost): nobody else to pass it to.
      final macOnly = (device: NetCrypto.unhex(macB.device), prekey: NetCrypto.unhex('00000001'), key: NetKeys.generate().public, kem: null);
      macB.hub.take(forged(macOnly), from: alice.id);
      await _tick();
      expect(bus.held[bob.id], isNull);
      // Passed on by another device of Bob's (flag 8, from Bob): not passed on again by this one.
      macB.hub.take(forged(phoneB.prekey.reader(), passed: true), from: bob.id);
      await _tick();
      expect(bus.held[bob.id], isNull);
      // Claiming to be Alice's while the hub says someone else sent it: dropped.
      macB.hub.take(forged(phoneB.prekey.reader()), from: NetKeys.generate().id);
      await _tick();
      expect(bus.held[bob.id], isNull);
      // Naming a device the mac has never heard of (the phone, after a week away, is forgotten): still passed on.
      macB.hub.take(forged(someDevice()), from: alice.id);
      await _tick();
      expect(bus.held[bob.id], hasLength(1));
      bus.held.remove(bob.id);
      // At most 256 KB in ten minutes.
      for (var i = 0; i < 400; i++) {
        macB.hub.take(secretPacket(from: alice.id, to: bob.id, key: key, clear: List.filled(1000, i % 256), readers: [phoneB.prekey.reader()]), from: alice.id);
      }
      await _tick(300);
      final bytes = bus.held[bob.id]!.fold<int>(0, (n, h) => n + h.$2.length);
      expect(bytes, inInclusiveRange(200 * 1024, 260 * 1024));
    });

    test('handed back what it passed on (alone online, an old relay): put back on the account three times in all, across restarts', () async {
      final (a, phoneB, macB) = await phoneAndNewMac();
      await phoneB.hub.stop();
      final key = a.peerOf(bob).key!;
      final real = secretPacket(from: alice.id, to: bob.id, key: key, clear: Envelope(kind: 'x', ack: false).encode(), readers: [phoneB.prekey.reader()]);
      macB.hub.take(real, from: alice.id);
      await _tick();
      expect(bus.held[bob.id], hasLength(1));
      // The mac comes back alone three times: each time the relay hands it back, and it is put back.
      for (var i = 0; i < 2; i++) {
        await macB.restart();
        await macB.board.start();
        await _tick();
        expect(bus.held[bob.id], hasLength(1), reason: 'put back on Bob\'s name (time ${i + 2})');
      }
      await macB.restart();
      await macB.board.start();
      await _tick();
      expect(bus.held[bob.id] ?? const [], isEmpty, reason: 'three times in all, then let go');
      // The phone, had it come in time, would have opened it: the same packet passed on reaches it.
      macB.hub.take(real, from: alice.id);
      await _tick();
      expect(bus.held[bob.id] ?? const [], isEmpty, reason: 'the same packet again is not passed on again');
    });

    test('a device whose forward secrecy hasn\'t loaded says which it is: only it gets an old copy, until it offers a prekey; it passes on too', () async {
      final a = await phone(alice, [bob]);
      final phoneB = await phone(bob, [alice]);
      await phoneB.say(alice, 'p');
      await a.say(bob, 'warm');
      await _tick();
      final locked = FlakyStore()..failReads = true;
      final ipad = await Phone(bob, bus, clock, secrets: locked).up();
      ipad.befriend(alice);
      await a.board.send(a.peerOf(bob), Envelope(kind: 'voice', body: {'t': 'call', 'i': 'c7'}));
      await _tick(150);
      expect(ipad.got.where((r) => r.envelope.kind == 'voice').length, 1, reason: 'its old copy');
      expect(phoneB.got.where((r) => r.envelope.kind == 'voice').length, 1, reason: 'once, though it came twice');
      final before = bus.carried.length;
      await a.say(bob, 'still forward secret for the phone');
      final sent = bus.carried.skip(before).where((p) => Packet.parse(p)!.from == alice.id).toList();
      expect(sent.any(_isFs), isTrue, reason: 'the phone still gets it forward secret');
      expect(sent.any((p) => !_isFs(p)), isTrue, reason: 'the iPad an old copy');
      // The iPad unlocks and offers a prekey: no more old copies.
      locked.failReads = false;
      expect(await ipad.board.unlock(), isTrue);
      await ipad.say(alice, 'unlocked');
      await _tick();
      final then = bus.carried.length;
      await a.say(bob, 'to both');
      await _tick();
      expect([ipad.words.last, phoneB.words.last], ['to both', 'to both']);
      expect(bus.carried.skip(then).where((p) => Packet.parse(p)!.from == alice.id), everyElement(predicate(_isFs)));
      // And while locked, a packet it couldn't open was passed on for the phone.
      await phoneB.hub.stop();
      await ipad.hub.stop();
      locked.failReads = true;
      final ipad2 = await Phone(bob, bus, clock, secrets: locked).up();
      ipad2.befriend(alice);
      bus.held.remove(bob.id);
      final key = a.peerOf(bob).key!;
      ipad2.hub.take(secretPacket(from: alice.id, to: bob.id, key: key, clear: Envelope(kind: 'x', ack: false).encode(), readers: [phoneB.prekey.reader()]), from: alice.id);
      await _tick();
      expect(bus.held[bob.id]?.where((h) => Packet.parse(h.$2)!.passed), isNotEmpty);
    });

    test('a replayed old packet with no prekey doesn\'t pass for a device without forward secrecy there now', () async {
      final a = await phone(alice, [bob]);
      final oldTablet = OldPhone(bob, bus)..befriend(alice);
      final seen = <String>[];
      a.board.onUnnamedOld = seen.add;
      final mark = bus.carried.length;
      await oldTablet.say(alice, 'from the tablet');
      await _tick();
      expect(seen, [bob.id], reason: 'as it was sent, it does');
      final old = bus.carried[mark];
      a.hub.take(old, from: bob.id);
      await _tick();
      expect(seen, hasLength(1), reason: 'seen before');
      // Another device of Alice's, which never had it, is played it half an hour later.
      clock.pass(const Duration(minutes: 30));
      final late = await phone(alice, [bob]);
      late.board.onUnnamedOld = seen.add;
      late.hub.take(old, from: bob.id);
      await _tick();
      expect(late.words, ['from the tablet']);
      expect(seen, hasLength(1), reason: 'its time is half an hour gone: not fresh');
    });

    // D9: no old-sealed copy for a build from before forward secrecy.
    test('an old build on the account: it gets no old copy, the account\'s other devices forward secret only', () async {
      final a = await phone(alice, [bob]);
      final phoneB = await phone(bob, [alice]), oldTablet = OldPhone(bob, bus)..befriend(alice);
      await phoneB.say(alice, 'from the phone');
      await _tick();
      await oldTablet.say(alice, 'from the tablet');
      await _tick();
      expect(a.words, contains('from the tablet'), reason: 'what it sends is still read');
      final before = bus.carried.length;
      await a.say(bob, 'forward secret only');
      await _tick();
      expect(_isFs(bus.carried[before]), isTrue, reason: 'no old-sealed copy first');
      expect(phoneB.words, contains('forward secret only'));
      expect(oldTablet.words, isNot(contains('forward secret only')));
    });

    test('a friend with only a build from before, no device of theirs offering a prekey, is sent the old way', () async {
      final a = await phone(alice, [bob]);
      final oldB = OldPhone(bob, bus)..befriend(alice);
      await oldB.say(alice, 'old only');
      await _tick();
      expect(a.words, contains('old only'));
      final before = bus.carried.length;
      await a.say(bob, 'still reaches you');
      await _tick();
      expect(_isFs(bus.carried[before]), isFalse);
      expect(oldB.words, contains('still reaches you'));
    });

    test('a device of theirs gone quiet is forgotten past a week; the rest still get forward secrecy', () async {
      final a = await phone(alice, [bob]);
      final phoneB = await phone(bob, [alice]), macB = await phone(bob, [alice]);
      await phoneB.say(alice, 'p');
      await macB.say(alice, 'm');
      await _tick();
      await macB.hub.stop();
      clock.pass(const Duration(days: 4));
      await phoneB.say(alice, 'still here');
      await _tick();
      clock.pass(const Duration(days: 4));
      final before = bus.carried.length;
      await a.say(bob, 'forward secret still');
      expect(await a.knows(bob), {phoneB.device}, reason: 'the mac, silent eight days, is forgotten');
      expect(bus.carried.skip(before).where((p) => Packet.parse(p)!.from == alice.id), everyElement(predicate(_isFs)));
    });

    test('in order: what comes is handled one after another', () async {
      final a = await phone(alice, [bob]);
      final b = await phone(bob, [alice]);
      await a.say(bob, 'warm');
      await _tick();
      // A forward-secret packet then one sealed the old way: handled in the order they came.
      final key = a.peerOf(bob).key!;
      Uint8List fsText(String t) => secretPacket(from: alice.id, to: bob.id, key: key, clear: Envelope(kind: 'text', body: {'t': t}, ack: false).encode(), readers: [b.prekey.reader()]);
      Uint8List oldText(String t) => Packet.wrap(from: alice.id, sealed: true, payload: NetCrypto.seal(key, Envelope(kind: 'text', body: {'t': t}, ack: false).encode()));
      for (var i = 0; i < 10; i++) {
        b.hub.take(i.isEven ? fsText('$i') : oldText('$i'), from: alice.id);
      }
      await _until(() => b.words.length == 11);
      expect(b.words.skip(1), [for (var i = 0; i < 10; i++) '$i']);
    });

    test('a ring that has stopped ringing, or was called off, is not sent again', () async {
      final a = await phone(alice, [bob]);
      final phoneB = await phone(bob, [alice]);
      await phoneB.say(alice, 'p');
      await _tick();
      await phoneB.hub.stop();
      final macB = await phone(bob, [alice]);
      a.hub.lose = true;
      await a.board.send(a.peerOf(bob), Envelope(kind: 'voice', body: {'t': 'call', 'i': 'old'}, at: DateTime.now().millisecondsSinceEpoch - 60000));
      await a.board.send(a.peerOf(bob), Envelope(kind: 'voice', body: {'t': 'call', 'i': 'off'}));
      await a.board.send(a.peerOf(bob), Envelope(kind: 'voice', body: {'t': 'cancel', 'i': 'off'}));
      a.hub.lose = false;
      // The mac asks: only the cancel goes again.
      await macB.board.send(macB.peerOf(alice), Envelope(kind: 'fsk', ack: false));
      await _tick(100);
      expect([for (final r in macB.got) if (r.envelope.kind == 'voice') r.envelope.body['t']], ['cancel']);
    });

    test('a new prekey is never offered before the secret store has it', () async {
      final store = FlakyStore();
      final a = await phone(alice, [bob]);
      final b = await (Phone(bob, bus, clock, secrets: store)..befriend(alice)).up();
      await a.say(bob, 'warm');
      final first = b.prekey.id;
      Future<List<String>> sealedTo(String words) async {
        await b.say(alice, 'here is what I offer');
        final before = bus.carried.length;
        await a.say(bob, words);
        return _prekeysOf(bus.carried[before]);
      }

      store.failWrites = true;
      clock.pass(const Duration(days: 2));
      expect(await sealedTo('one'), [first], reason: 'the one that could not be kept is not offered');
      store.failWrites = false;
      final then = await sealedTo('two');
      expect(then, isNot([first]));
      expect(then, [b.prekey.id]);
      expect(b.words, ['warm', 'one', 'two']);
    });

    test('signing out forgets it all', () async {
      final a = await phone(alice, [bob]), b = await phone(bob, [alice]);
      await a.say(bob, 'warm');
      await a.say(bob, 'one');
      final old = b.prekey.id;
      await b.board.save();
      await b.board.forget();
      expect(await b.knows(alice), isEmpty);
      expect(b.kept.values, everyElement(''));
      expect(b.secrets.kept[Switchboard.secretsName], isNot(contains(old)));
    });
  });

  // ML-KEM-768 beside P-256 (docs/security/post-quantum.md).
  group('post-quantum', () {
    late Clock clock;
    late Bus bus;
    late Account alice, bob;

    setUp(() {
      clock = Clock();
      bus = Bus();
      alice = Account('Alice');
      bob = Account('Bob');
    });

    Future<Phone> phone(Account who, List<Account> friends, {bool pq = false}) async {
      final p = Phone(who, bus, clock, postQuantum: pq);
      for (final f in friends) {
        p.befriend(f);
      }
      return p.up();
    }

    bool isPq(Uint8List packet) {
      final p = Packet.parse(packet)!;
      return p.fs && p.payload.first == 0;
    }

    test('one side set to it: after the first exchange, messages both ways go post-quantum and arrive', () async {
      final a = await phone(alice, [bob], pq: true), b = await phone(bob, [alice]);
      expect((await a.say(bob, 'hi bob')).acked, isTrue);
      await _tick();
      expect(bus.carried.any(isPq), isFalse, reason: 'nothing heard of Bob\'s devices before');
      var before = bus.carried.length;
      expect((await a.say(bob, 'now post-quantum')).acked, isTrue);
      expect(isPq(bus.carried[before]), isTrue);
      before = bus.carried.length;
      expect((await b.say(alice, 'and back')).acked, isTrue);
      expect(isPq(bus.carried[before]), isTrue, reason: 'Bob does it with Alice, whose choice it is');
      await _tick();
      expect(b.words, ['hi bob', 'now post-quantum']);
      expect(a.words, ['and back']);
    });

    test('neither side set to it: no ML-KEM key goes anywhere and nothing is post-quantum', () async {
      final a = await phone(alice, [bob]), b = await phone(bob, [alice]);
      await a.say(bob, 'one');
      await b.say(alice, 'two');
      await a.say(bob, 'three');
      await _tick();
      expect(bus.carried.any(isPq), isFalse);
      for (final p in [a, b]) {
        await p.board.save();
        expect(p.kept['fs_peers'], isNot(contains('"q"')));
      }
      expect(b.words, ['one', 'three']);
    });

    test('a device of theirs on a build from before keeps what goes to that account on P-256 alone, and it still arrives', () async {
      final a = await phone(alice, [bob], pq: true), b = await phone(bob, [alice]);
      await a.say(bob, 'hi');
      await _tick();
      // A second device of Bob's, on a build that offers no ML-KEM key.
      a.hub.take(offerPacket(from: bob.id, key: a.peerOf(bob).key!, device: NetCrypto.hex(NetCrypto.randomBytes(16)), made: clock.now().millisecondsSinceEpoch), from: bob.id);
      await _tick();
      expect(await a.knows(bob), hasLength(2));
      final before = bus.carried.length;
      expect((await a.say(bob, 'for both his devices')).acked, isTrue);
      expect(Packet.parse(bus.carried[before])!.fs, isTrue);
      expect(isPq(bus.carried[before]), isFalse);
      await _tick();
      expect(b.words, contains('for both his devices'));
    });

    test('a message that would no longer fit the relay as post-quantum goes forward secret instead, and arrives', () async {
      final a = await phone(alice, [bob], pq: true), b = await phone(bob, [alice]);
      await a.say(bob, 'hi');
      await b.say(alice, 'hi');
      await _tick();
      // About 64.5 KB: under the stand-in relay's 64 KB as before, over it with 1,090 bytes more.
      final long = 'x' * 64500;
      final before = bus.carried.length;
      expect((await a.say(bob, long)).acked, isTrue);
      expect(Packet.parse(bus.carried[before])!.fs, isTrue);
      expect(isPq(bus.carried[before]), isFalse);
      await _tick();
      expect(b.words.last, long);
    });

  });
}
