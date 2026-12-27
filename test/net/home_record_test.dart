import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/net/home_record.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_relay/home_record.dart' as relay;
import 'package:uplink_core/uplink_core.dart' show relayCanonical, relayIsHost, usernameSplit;
import 'package:uplink_crypto/crypto.dart';

import '../support/home_records.dart';

/// The home record as the app reads it (native/core/src/signed/home.rs; docs/network/open-network.md, section 1), held to the
/// relay's own code (services/relay/lib/home_record.dart).
///
/// test/home_record_vectors.json has the signed bytes for a few records, records that each side signed, records that are
/// wrong with why, and hubs' addresses as they are compared. The core's tests and the relay's read it too.
void main() {
  final v = jsonDecode(File('test/home_record_vectors.json').readAsStringSync()) as Map<String, dynamic>;
  final now = DateTime.fromMillisecondsSinceEpoch(v['now'] as int, isUtc: true);

  test('the core is held to the same file as the relay', () {
    expect(File('native/core/vectors/home_record_v1.json').readAsStringSync(), File('test/home_record_vectors.json').readAsStringSync());
  });

  test('a good record is taken by both, whichever signed it', () {
    for (final g in v['good'] as List) {
      final mine = HomeRecord.check(g['rec'], now: now);
      expect(mine?.toJson(), g['rec'], reason: 'the app: ${g['name']}');
      final theirs = relay.HomeRecord.read(g['rec'], now: now);
      expect([theirs.err, theirs.rec?.toJson()], [null, g['rec']], reason: 'the relay: ${g['name']}');
    }
    expect((v['good'] as List).length, 5);
  });

  test('a record that is wrong is refused by both, each for the reason written down', () {
    final whys = <String>{};
    for (final b in v['bad'] as List) {
      expect(HomeRecord.check(b['rec'], now: now), isNull, reason: 'the app: ${b['name']}');
      expect(relay.HomeRecord.read(b['rec'], now: now).err, b['why'], reason: 'the relay: ${b['name']}');
      whys.add(b['why'] as String);
    }
    expect(whys, {'shape', 'name', 'addresses', 'count', 'time', 'future', 'old', 'signature'}, reason: 'every way of being wrong is in the file');
  });

  test('of two records for one account, both believe the same one: the higher count, the later made, the greater signature', () {
    for (final o in v['order'] as List) {
      final older = HomeRecord.check(o['older'], now: now)!, newer = HomeRecord.check(o['newer'], now: now)!;
      expect([newer.newerThan(older), older.newerThan(newer)], [true, false], reason: 'the app: ${o['name']}');
      final ro = relay.HomeRecord.read(o['older'], now: now).rec!, rn = relay.HomeRecord.read(o['newer'], now: now).rec!;
      expect([rn.newerThan(ro), ro.newerThan(rn)], [true, false], reason: 'the relay: ${o['name']}');
    }
    expect((v['order'] as List).length, 3);
  });

  test('a record is good for thirty days by both, and ended after', () {
    final rec = ((v['good'] as List).first as Map)['rec'] as Map;
    final ends = DateTime.fromMillisecondsSinceEpoch(rec['t'] as int, isUtc: true).add(relay.HomeRecord.goodFor);
    expect(HomeRecord.check(rec, now: ends.subtract(const Duration(milliseconds: 1))), isNotNull);
    expect(HomeRecord.check(rec, now: ends), isNull);
    expect(relay.HomeRecord.read(rec, now: ends).err, 'old');
  });

  test('a record is held to the account it is said to be for', () {
    final rec = ((v['good'] as List)[2] as Map)['rec'] as Map;
    final other = ((v['good'] as List)[0] as Map)['rec'] as Map;
    expect(HomeRecord.check(rec, now: now, forId: rec['a'] as String, forKey: rec['k'] as String), isNotNull);
    expect(HomeRecord.check(rec, now: now, forId: other['a'] as String), isNull, reason: 'someone else\'s record is not this friend\'s');
    expect(HomeRecord.check(rec, now: now, forId: rec['a'] as String, forKey: other['k'] as String), isNull);
  });

  test('made through a signer: this account\'s name and key, the count and addresses given, and a signature both take', () async {
    final signer = KeysSigner(NetKeys.generate());
    final rec = await homeRecord(signer, addresses: ['wss://relay.example.com/hub'], count: 7, now: now);
    expect([rec.a, rec.k, rec.h, rec.n, rec.t], [signer.id, signer.publicKey, ['wss://relay.example.com/hub'], 7, now.millisecondsSinceEpoch]);
    expect(HomeRecord.check(rec.toJson(), now: now, forId: signer.id)!.n, 7);
    expect(relay.HomeRecord.read(rec.toJson(), now: now).err, isNull);
  });

  test('hubs\' addresses are compared the same way by both', () {
    for (final pair in v['hubs'] as List) {
      expect(relayCanonical(pair[0] as String), pair[1], reason: 'the app: ${pair[0]}');
      expect(relay.canonicalHub(pair[0] as String), pair[1], reason: 'the relay: ${pair[0]}');
    }
  });

  test('which relay a record names, as a person reads it', () async {
    final signer = KeysSigner(NetKeys.generate());
    Future<String> at(List<String> h) async => (await homeRecord(signer, addresses: h, count: 1, now: now)).relayHost;
    expect(await at(['wss://relay.example.com/hub']), 'relay.example.com');
    expect(await at(['wss://relay.example.com:8443/hub']), 'relay.example.com:8443');
    expect(await at(['ghost-relay://${'ab' * 16}?via=wss%3A%2F%2Fgogho.st%2Fhub']), 'gogho.st');
    expect(await at(['ghost-relay://${'ab' * 16}?n=x']), '');
    expect(await at(['gopher://x', 'wss://second.example/hub']), 'second.example');
  });

  test('a username as it is added: on this relay, or name@relay for someone on another', () {
    expect(usernameSplit('maya'), (name: 'maya', relay: null));
    expect(usernameSplit(' @Maya '), (name: 'maya', relay: null));
    expect(usernameSplit('maya@relay.example'), (name: 'maya', relay: 'relay.example'));
    expect(usernameSplit('@@Maya@Relay.Example:8443'), (name: 'maya', relay: 'relay.example:8443'));
    expect(usernameSplit('maya@'), (name: 'maya', relay: ''));
    for (final host in ['relay.example', 'gogho.st', 'a.b.c.example.org', 'relay.example:8443', '10.0.0.5:8787']) {
      expect(relayIsHost(host), isTrue, reason: host);
    }
    for (final host in ['', 'localhost', 'relay', 'relay.example/hub', 'wss://relay.example', 'relay .example', '-relay.example', 'relay.example:', 'a@b.example', 'x' * 130]) {
      expect(relayIsHost(host), isFalse, reason: host);
    }
  });
}
