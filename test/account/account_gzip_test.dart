import 'dart:convert';
import 'dart:io' as io;
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/account_crypto.dart';
import 'package:uplink_crypto/crypto.dart';

/// gzip for the account's backup, by the core: held to dart:io's own, which packed every backup made before it.
void main() {
  final rnd = Random(7);
  final samples = <String, List<int>>{
    'nothing': const [],
    'one byte': const [0x7b],
    'a little JSON': utf8.encode(jsonEncode({'v': 1, 'w': 'abandon ability able', 'f': []})),
    'friends and circles that pack well': utf8.encode(jsonEncode({'f': [for (var i = 0; i < 4000; i++) {'u': 'friend$i', 'k': 'ab' * 33, 'n': 'Friend number $i'}]})),
    'what does not pack at all': [for (var i = 0; i < 70000; i++) rnd.nextInt(256)],
    'one byte over and over': List<int>.filled(300000, 0x61),
  };

  for (final MapEntry(key: name, value: said) in samples.entries) {
    test('each opens what the other packed: $name', () {
      final clear = Uint8List.fromList(said), theirs = Uint8List.fromList(io.gzip.encode(clear)), ours = core.gzip(clear);
      expect(ours.sublist(0, 3), [0x1f, 0x8b, 8]);
      expect(core.gunzip(theirs), clear);
      expect(core.gunzip(ours), clear);
      expect(io.gzip.decode(ours), clear);
      // And it is no worse a packer by much: the relay keeps a limited size.
      expect(ours.length, lessThan(theirs.length * 1.1 + 32));
    });
  }

  test('one that was changed or cut short is refused', () {
    final packed = core.gzip(Uint8List.fromList(samples['friends and circles that pack well']!));
    for (final at in [packed.length ~/ 2, packed.length - 6, packed.length - 2]) {
      expect(core.gunzip(Uint8List.fromList(packed)..[at] ^= 1), isNull, reason: 'changed at $at');
    }
    for (final length in [0, 5, packed.length ~/ 2, packed.length - 3]) {
      expect(core.gunzip(packed.sublist(0, length)), isNull, reason: 'cut to $length');
    }
  });

  test('a backup packed before opens now, and what can\'t be read is no backup', () {
    final backup = AccountBackup(
      words: 'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about'.split(' '),
      identity: NetCrypto.hex(NetKeys.generate().scalar),
      mode: 'bound',
      username: 'maya',
      displayName: 'Maya Chen',
      bio: 'hi',
      keptKey: 'ab' * 32,
      friends: const [{'u': 'sam', 'k': 'cd'}],
      circles: const [{'s': 'seed', 'n': 'Family'}],
      at: DateTime.fromMillisecondsSinceEpoch(1790000000000),
    );
    expect(AccountBackup.unpack(Uint8List.fromList(io.gzip.encode(utf8.encode(jsonEncode(backup.toJson())))))?.toJson(), backup.toJson());
    expect(jsonDecode(utf8.decode(io.gzip.decode(backup.pack()))), backup.toJson());
    expect(AccountBackup.unpack(utf8.encode('not gzip at all')), isNull);
  });
}
