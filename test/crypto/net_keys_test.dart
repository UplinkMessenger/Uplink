import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_relay/p256.dart';
import 'package:uplink_crypto/crypto.dart';

/// A pair's two halves, held to the relay's own arithmetic, which shares no code with the core's.
void main() {
  Uint8List bytesOf(BigInt d) => NetCrypto.unhex(d.toRadixString(16).padLeft(64, '0'));

  test('the public half of a scalar is the generator times it, edges and all', () {
    for (final d in [BigInt.one, BigInt.two, P256.n - BigInt.one, for (var i = 1; i < 9; i++) (BigInt.one << (31 * i)) + BigInt.from(i)]) {
      final keys = NetKeys.fromScalar(bytesOf(d));
      expect(keys.public, P256.publicOf(bytesOf(d)), reason: 'of $d');
      expect(keys.id, NetCrypto.idOf(keys.public));
      expect(keys.scalar, bytesOf(d));
    }
  });

  test('what can be nobody\'s private half makes no pair', () {
    for (final none in [Uint8List(32), bytesOf(P256.n), bytesOf(P256.n + BigInt.one), Uint8List(0), Uint8List(31)..[0] = 1, Uint8List(33)..[1] = 1]) {
      expect(NetKeys.ofScalar(none), isNull);
      expect(() => NetKeys.fromScalar(none), throwsArgumentError);
    }
  });

  test('a pair goes to another isolate and back, whether its public half has been asked for or not', () async {
    final asked = NetKeys.generate(), unasked = NetKeys.fromScalar(asked.scalar);
    expect(await Isolate.run(() => unasked.public), asked.public);
    final back = await Isolate.run(() => NetKeys.fromScalar(asked.scalar));
    expect(back.public, asked.public);
    expect(await Isolate.run(() => asked.id), asked.id);
  });
}
