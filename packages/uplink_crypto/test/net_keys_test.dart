import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';
import 'package:test/test.dart';
import 'package:uplink_crypto/crypto.dart';

/// NetKeys' public half, worked out when it is first asked for (the sixth performance audit, crypto1): the same bytes as
/// when every pair made from a scalar worked its own out at once.
void main() {
  final curve = ECCurve_secp256r1();
  Uint8List bytesOf(BigInt d) => NetCrypto.unhex(d.toRadixString(16).padLeft(64, '0'));

  test('the public half of a scalar is the generator times it, edges and all', () {
    final r = Random(20261221);
    final n = curve.n;
    for (final d in [
      BigInt.one, BigInt.two, n - BigInt.one, n + BigInt.one, (BigInt.one << 256) - BigInt.one,
      for (var i = 0; i < 8; i++) BigInt.parse([for (var j = 0; j < 64; j++) r.nextInt(16).toRadixString(16)].join(), radix: 16),
    ]) {
      final keys = NetKeys.fromScalar(bytesOf(d));
      expect(keys.public, (curve.G * d)!.getEncoded(true), reason: 'of $d');
      expect(keys.id, NetCrypto.idOf(keys.public));
      expect(keys.scalar, bytesOf(d));
    }
    // No number at all, and one that comes round to it: the point at infinity's single byte, and nothing thrown.
    expect(NetKeys.fromScalar(Uint8List(32)).public, [1]);
    expect(NetKeys.fromScalar(bytesOf(n)).public, [1]);
    // What was refused as the pair was made still is.
    expect(() => NetKeys.fromScalar(const []), throwsFormatException);
    expect(() => NetKeys.fromScalar(const [-1, 2, 3]), throwsArgumentError);
  });

  test('worked out once, and not at all for a pair just generated', () {
    final made = NetKeys.generate();
    var from = NetKeys.multiplications;
    expect(made.public, hasLength(33));
    expect(NetKeys.multiplications - from, 0);
    final again = NetKeys.fromScalar(made.scalar);
    expect(NetKeys.multiplications - from, 0, reason: 'nothing until it is asked for');
    // Signing and agreeing need the private half alone.
    from = NetKeys.multiplications;
    expect(NetCrypto.verify(made.public, [1, 2, 3], NetCrypto.sign(again, [1, 2, 3])), isTrue);
    final other = NetKeys.generate();
    expect(NetCrypto.agree(again, other.public), NetCrypto.agree(other, made.public));
    expect(NetKeys.multiplications - from, 0);
    expect(again.public, made.public);
    expect(identical(again.public, again.public), isTrue);
    expect(again.id, made.id);
    expect(NetKeys.multiplications - from, 1);
  });

  test('a pair goes to another isolate and back, whether its public half has been asked for or not', () async {
    final asked = NetKeys.generate(), unasked = NetKeys.fromScalar(asked.scalar);
    expect(await Isolate.run(() => unasked.public), asked.public);
    final back = await Isolate.run(() => NetKeys.fromScalar(asked.scalar));
    expect(back.public, asked.public);
    expect(await Isolate.run(() => asked.id), asked.id);
  });
}
