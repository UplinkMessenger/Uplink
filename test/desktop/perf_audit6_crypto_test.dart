import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_relay/automod/automod.dart';
import 'package:ghost_messaging/automod/automod_signed.dart';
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
  });
}
