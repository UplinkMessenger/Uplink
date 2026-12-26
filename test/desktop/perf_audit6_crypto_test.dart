import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/automod/automod.dart';
import 'package:ghost_messaging/automod/automod_signed.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/open_space_fakes.dart' show FakeHub, FakeRoute;

/// The sixth performance audit's crypto batch : how many signatures are checked in the screens' isolate, counted.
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  CircleKeys.enabled = true;
  CircleKeys.makes = true;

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
