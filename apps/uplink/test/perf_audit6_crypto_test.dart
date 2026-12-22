import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/automod/automod.dart';
import 'package:ghost_messaging/automod/automod_signed.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/net/fast_gcm.dart';
import 'package:ghost_messaging/net/forward_secrecy.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/net/ml_kem.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';

import 'support/open_space_fakes.dart' show FakeHub, FakeRoute;

/// The sixth performance audit's crypto batch (packages/uplink_crypto): what the cipher, the hash and the signature
/// checks cost the screens' isolate, counted.
///
/// Each measurement prints one line, `PERF|<finding>|<what>|<number>|<unit>`.

void _perf(String id, String what, Object n, String unit) {
  // ignore: avoid_print
  print('PERF|$id|$what|$n|$unit');
}

Future<void> _until(bool Function() ok, String what, {int seconds = 30}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('waited too long: $what');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// [n] bytes that are the same at every run.
Uint8List _bytes(math.Random random, int n) => Uint8List.fromList([for (var i = 0; i < n; i++) random.nextInt(256)]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  CircleKeys.enabled = true;
  CircleKeys.makes = true;
  CircleKeys.offThread = false;
  final random = math.Random(6);

  group('crypto1: the prekeys kept, read at the start', () {
    // 150 prekeys, one every six hours: what a computer in use keeps after 38 days. The newest is an hour old, so none is due.
    const count = 150;
    final now = DateTime.now();
    final device = NetCrypto.hex(_bytes(random, 16));
    final scalars = [for (var i = 0; i < count; i++) _bytes(random, 32)];
    final entries = [
      for (var i = 0; i < count; i++)
        {
          'i': NetCrypto.hex([0, 0, i >> 8, i & 0xff]),
          's': NetCrypto.hex(scalars[i]),
          'm': now.subtract(Duration(hours: 1 + 6 * (count - 1 - i))).millisecondsSinceEpoch,
          'q': NetCrypto.hex(_bytes(random, MlKem768.seedBytes)),
        },
    ];

    test('150 kept prekeys read, the newest offered, and a packet to the oldest opened', () async {
      final text = jsonEncode(entries);
      final secrets = MemoryFsStore()..kept[ForwardSecrecy.secretsName] = text;
      final fs = ForwardSecrecy(device: device, secrets: secrets, plain: MemoryFsStore(), now: () => now);
      // What each public half is, worked out before anything is counted.
      final newest = NetKeys.fromScalar(scalars.last).public, oldest = NetKeys.fromScalar(scalars.first).public;

      var from = NetKeys.multiplications;
      await fs.load();
      _perf('crypto1', 'public keys worked out as 150 kept prekeys are read at the start', NetKeys.multiplications - from, 'P-256 multiplications');
      expect(NetKeys.multiplications - from, 0, reason: 'none is asked for yet');

      from = NetKeys.multiplications;
      final bundle = fs.bundle!;
      _perf('crypto1', 'public keys worked out as the newest is then offered', NetKeys.multiplications - from, 'P-256 multiplications');
      expect(NetKeys.multiplications - from, 1, reason: 'the newest one\'s alone');
      expect(bundle.prekey, entries.last['i']);
      expect(bundle.key, newest, reason: 'the same key as ever');

      // A packet sealed to the oldest one kept still opens.
      final a = NetCrypto.hex(_bytes(random, 16)), b = NetCrypto.hex(_bytes(random, 16));
      final pair = _bytes(random, 32), clear = utf8.encode('to the oldest prekey');
      final packet = ForwardSecrecy.seal(from: a, to: b, pairKey: pair, clear: clear, targets: [FsBundle(device: device, prekey: entries.first['i'] as String, key: oldest, made: entries.first['m'] as int)]);
      final opened = fs.open(from: a, to: b, pairKey: pair, payload: packet);
      expect(opened.result, FsResult.opened);
      expect(opened.clear, clear);

      // The secrets are as they were: nothing written, nothing added.
      expect(secrets.writes, 0);
      expect(secrets.kept[ForwardSecrecy.secretsName], text);
    });

    test('a circle inbox and six old ones read', () async {
      final kept = {
        'd': device,
        'i': NetCrypto.hex(_bytes(random, 32)),
        'iq': NetCrypto.hex(_bytes(random, MlKem768.seedBytes)),
        'im': now.millisecondsSinceEpoch,
        'io': [
          for (var i = 0; i < 6; i++) {'s': NetCrypto.hex(_bytes(random, 32)), 'q': NetCrypto.hex(_bytes(random, MlKem768.seedBytes)), 'r': now.millisecondsSinceEpoch},
        ],
      };
      final secrets = MemoryFsStore()..kept[CircleKeys.secretsName] = jsonEncode(kept);
      final keys = CircleKeys(secrets: secrets)..clock = () => now.millisecondsSinceEpoch;
      final from = NetKeys.multiplications;
      await keys.load();
      _perf('crypto1', 'public keys worked out as a circle inbox and six old ones are read', NetKeys.multiplications - from, 'P-256 multiplications');
      expect(NetKeys.multiplications - from, 0);
      expect(keys.inboxKey, NetKeys.fromScalar(NetCrypto.unhex(kept['i'] as String)).public);
      expect(secrets.writes, 0);
    });
  });

  group('crypto2: pointycastle\'s AES, block by block', () {
    test('a megabyte sealed, and a packet of 256 bytes', () {
      final key = _bytes(random, 32), nonce = _bytes(random, 12), aad = utf8.encode('ghost-net-v1');
      final file = Uint8List(1024 * 1024), packet = _bytes(random, 256);

      var from = FastGcm.aesCalls;
      final sealed = FastGcm(key).seal(nonce, aad, file);
      _perf('crypto2', 'calls into pointycastle\'s AES to seal 1 MB', FastGcm.aesCalls - from, 'calls');
      expect(FastGcm.aesCalls - from, 1, reason: 'the key\'s schedule, and no block');

      from = FastGcm.aesCalls;
      final small = NetCrypto.seal(key, packet);
      _perf('crypto2', 'calls into pointycastle\'s AES to seal a packet of 256 bytes', FastGcm.aesCalls - from, 'calls');
      expect(FastGcm.aesCalls - from, 1);

      expect(FastGcm(key).open(nonce, aad, sealed), file);
      expect(NetCrypto.open(key, small), packet);
    });
  });

  group('crypto3: signatures checked', () {
    test('50 spaces with a signed description made, then a new roster taken in each', () async {
      final hub = FakeHub();
      final owner = NetKeys.generate(), bob = NetKeys.generate();
      final ownerKey = NetCrypto.hex(owner.public);
      final signer = KeysSigner(owner);
      final store = MemoryHangoutStore();
      final said = FakeRoute(hub, owner.id);
      final channels = [for (var i = 0; i < 50; i++) VoiceChannel.make('Space $i', owner: ownerKey, kind: SpaceKind.text)];
      for (final (i, c) in channels.indexed) {
        store.keepAbout(c.chatRoom, jsonEncode((await SpaceAbout.sign(c.chatRoom, 'What space $i is for', 1, owner.id, owner.public, signer.sign)).toJson()));
      }

      var from = NetCrypto.verifications;
      final rooms = [for (final c in channels) HangoutRoom(channel: c, route: FakeRoute(hub, bob.id), name: 'Bob', store: store)];
      expect([for (final r in rooms) r.about], [for (var i = 0; i < 50; i++) 'What space $i is for']);
      final made = NetCrypto.verifications - from;
      _perf('crypto3', 'signatures checked as 50 spaces with a description are made', made, 'signature checks');
      expect(made, 50, reason: 'each description, once, as it is first asked for');

      for (final r in rooms) {
        await r.open();
      }
      final next = [for (final r in rooms) await r.roster.next(newcomer: r.roster.newcomer).signedBy(owner.id, owner.public, signer.sign)];
      from = NetCrypto.verifications;
      for (final (i, c) in channels.indexed) {
        said.send(c.chatRoom, NetCrypto.seal(c.key, utf8.encode(jsonEncode({'t': 'roster', 'r': next[i].toJson()}))));
      }
      await _until(() => rooms.every((r) => r.roster.version == next.first.version), 'the new rosters');
      _perf('crypto3', 'signatures checked as each of them hears a new roster', NetCrypto.verifications - from, 'signature checks');
      expect(NetCrypto.verifications - from, 50, reason: 'the rosters\' own: the descriptions\' answers are remembered');
      expect([for (final r in rooms) r.about], [for (var i = 0; i < 50; i++) 'What space $i is for'], reason: 'still by the owner');
      for (final r in rooms) {
        await r.close();
      }
    });

    test('20 spaces with a description, a pin and automod rules made, then a new roster taken in each', () async {
      final hub = FakeHub();
      final owner = NetKeys.generate(), bob = NetKeys.generate();
      final ownerKey = NetCrypto.hex(owner.public);
      final signer = KeysSigner(owner);
      final store = MemoryHangoutStore();
      final said = FakeRoute(hub, owner.id);
      final channels = [for (var i = 0; i < 20; i++) VoiceChannel.make('Space $i', owner: ownerKey, kind: SpaceKind.text)];
      for (final (i, c) in channels.indexed) {
        store
          ..keepAbout(c.chatRoom, jsonEncode((await SpaceAbout.sign(c.chatRoom, 'Space $i', 1, owner.id, owner.public, signer.sign)).toJson()))
          ..keepPin(c.chatRoom, jsonEncode((await SpacePin.sign(c.chatRoom, 'message $i', 1, owner.id, owner.public, signer.sign)).toJson()))
          ..keepAutomod(c.chatRoom, 'r', jsonEncode((await SpaceAutomod.sign(c.chatRoom, AutomodRules.defaults, 1, owner.id, owner.public, signer.sign)).toJson()));
      }

      var from = NetCrypto.verifications;
      final rooms = [for (final c in channels) HangoutRoom(channel: c, route: FakeRoute(hub, bob.id), name: 'Bob', store: store)];
      _perf('crypto3', 'signatures checked as 20 spaces with a description, a pin and rules are made', NetCrypto.verifications - from, 'signature checks');
      for (final r in rooms) {
        await r.open();
      }
      final next = [for (final r in rooms) await r.roster.next(newcomer: r.roster.newcomer).signedBy(owner.id, owner.public, signer.sign)];
      from = NetCrypto.verifications;
      for (final (i, c) in channels.indexed) {
        said.send(c.chatRoom, NetCrypto.seal(c.key, utf8.encode(jsonEncode({'t': 'roster', 'r': next[i].toJson()}))));
      }
      await _until(() => rooms.every((r) => r.roster.version == next.first.version), 'the new rosters');
      _perf('crypto3', 'signatures checked as each of the 20 hears a new roster', NetCrypto.verifications - from, 'signature checks');
      expect(NetCrypto.verifications - from, 20, reason: 'the rosters\' own');
      expect([for (final r in rooms) r.pinned], [for (var i = 0; i < 20; i++) 'message $i']);
      for (final r in rooms) {
        await r.close();
      }
    });

    test('40 devices\' inboxes heard by a member, who is then made an admin and changes the circle\'s key', () async {
      const devices = 40;
      final hub = FakeHub();
      final owner = NetKeys.generate(), maya = NetKeys.generate();
      final mine = Circles.forTest(signer: KeysSigner(owner), route: FakeRoute(hub, owner.id));
      final hers = Circles.forTest(signer: KeysSigner(maya), route: FakeRoute(hub, maya.id));
      addTearDown(() async {
        await mine.clear();
        await hers.clear();
      });
      final c = (await mine.make(name: 'Book club'))!;
      hers.join(Circle.fromJson(jsonDecode(jsonEncode(mine.bySeed(c.seed)!.toJson())))!);
      await _until(() => hers.roomOf(c)?.present.contains(owner.id) ?? false, 'Maya in the room');
      await _until(() => mine.roomOf(c)!.inboxes.length == 1, 'the owner hearing Maya\'s inbox');

      // Forty members' devices: each says it came, and its inbox. One more says an inbox whose signature is not its own.
      final people = [for (var i = 0; i <= devices; i++) NetKeys.generate()];
      final routes = [for (final p in people) FakeRoute(hub, p.id)];
      final inboxes = [for (final p in people) await CircleKeys.fresh().inboxSaid(c.seed, KeysSigner(p))];
      final bent = Map.of(inboxes.last);
      bent['sig'] = '${(bent['sig'] as String).substring(0, 127)}${(bent['sig'] as String).endsWith('0') ? '1' : '0'}';
      inboxes[devices] = bent;
      void say(int i, Map<String, Object?> what) => routes[i].send(c.room, NetCrypto.seal(c.key, utf8.encode(jsonEncode(what))));
      final heardBy = [hers.roomOf(c)!, mine.roomOf(c)!];
      for (var i = 0; i <= devices; i++) {
        say(i, {'t': 'joined', 'n': 'Person $i', 'at': DateTime.now().millisecondsSinceEpoch});
      }
      await _until(() => people.every((p) => hers.mayHaveKey(c.seed, p.id) && mine.mayHaveKey(c.seed, p.id)), 'everyone seen coming in');

      // Heard by Maya's device alone: the owner's room is off the route meanwhile.
      await heardBy.last.close();
      final from = NetCrypto.verifications;
      for (var i = 0; i <= devices; i++) {
        say(i, inboxes[i]);
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
      _perf('crypto3', 'signatures checked as a member hears 40 devices\' inboxes (and one bent one)', NetCrypto.verifications - from, 'signature checks');
      expect(NetCrypto.verifications - from, 0, reason: 'she can\'t change the key, so seals to none of them');
      // The owner's own may wait among them: it is said as the owner's room opens, which may be just before Maya comes in
      // or just after.
      final waiting = [for (final i in heardBy.first.unchecked.values) i.id], theirs = {for (final p in people) p.id};
      expect(waiting.where(theirs.contains), hasLength(devices + 1));
      expect(waiting.where((id) => !theirs.contains(id)), everyElement(owner.id));
      expect(heardBy.first.inboxes, isEmpty);
      await heardBy.last.open();

      // Made an admin, she changes the key: a box for each of the forty, and none for the bent one.
      final boxed = <String>{};
      final ear = FakeRoute(hub, NetKeys.generate().id);
      ear.packets.listen((p) {
        final m = jsonDecode(utf8.decode(NetCrypto.open(c.key, p.bytes) ?? utf8.encode('{}'))) as Map;
        if (p.from == maya.id && (m['t'] == 'rk' || m['t'] == 'kb')) boxed.addAll([for (final b in m['x'] as List) '${(b as Map)['i']}:${b['d']}']);
      });
      await ear.join(c.room, c.token);
      expect(await mine.grantAdmin(mine.bySeed(c.seed)!, maya.id), isTrue);
      await _until(() => hers.bySeed(c.seed)!.manifest.canSign(maya.id), 'Maya made an admin');
      expect(await hers.rotateKey(hers.bySeed(c.seed)!), isTrue);
      await _until(() => boxed.length >= devices, 'the boxes');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      for (var i = 0; i < devices; i++) {
        expect(boxed, contains('${people[i].id}:${inboxes[i]['d']}'), reason: 'device $i is handed the key');
      }
      expect(boxed.any((b) => b.startsWith(people.last.id)), isFalse, reason: 'nothing is ever sealed to an inbox whose signature does not hold');
    });
  });
}
