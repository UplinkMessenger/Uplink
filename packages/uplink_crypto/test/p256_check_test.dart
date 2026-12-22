import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';
import 'package:test/test.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/p256_check.dart';

/// NetCrypto.verify as it was until 2026-12-21, by pointycastle's ECDSA: what the quicker one ([P256]) is held to.
bool theirs(List<int> publicKey, List<int> message, List<int> signature) {
  if (signature.length != 64 || publicKey.length != 33) return false;
  try {
    final point = NetCrypto.curve.curve.decodePoint(publicKey);
    if (point == null || point.isInfinity) return false;
    final verifier = ECDSASigner(SHA256Digest())..init(false, PublicKeyParameter<ECPublicKey>(ECPublicKey(point, NetCrypto.curve)));
    final r = BigInt.parse(NetCrypto.hex(signature.sublist(0, 32)), radix: 16);
    final s = BigInt.parse(NetCrypto.hex(signature.sublist(32)), radix: 16);
    return verifier.verifySignature(Uint8List.fromList(message), ECSignature(r, s));
  } catch (_) {
    return false;
  }
}

/// NetCrypto.verify and P256 against pointycastle's ECDSA, good and bad: nothing taken that was refused, nothing refused
/// that was taken. The curve's edges are in the app's test/space_seals_test.dart.
void main() {
  final random = Random(20261221);
  Uint8List bytes(int n) => Uint8List.fromList([for (var i = 0; i < n; i++) random.nextInt(256)]);
  final n = NetCrypto.curve.n, p = BigInt.parse('ffffffff00000001000000000000000000000000ffffffffffffffffffffffff', radix: 16);
  Uint8List of(BigInt x) => NetCrypto.unhex(x.toRadixString(16).padLeft(64, '0'));
  bool same(List<int> key, List<int> message, List<int> signature, String why) {
    final was = theirs(key, message, signature);
    expect(NetCrypto.verify(key, message, signature), was, reason: why);
    expect(P256.verify(key, message, signature), was, reason: why);
    return was;
  }

  test('RFC 6979\'s answers for P-256 with SHA-256 (A.2.5) are taken, and are what signing gives', () {
    final keys = NetKeys.fromScalar(NetCrypto.unhex('c9afa9d845ba75166b5c215767b1d6934e50c3db36e89b127b8a622b120f6721'));
    expect(NetCrypto.hex(keys.public), '0360fed4ba255a9d31c961eb74c6356d68c049b8923b61fa6ce669622e60f29fb6');
    for (final (words, r, s) in [
      ('sample', 'efd48b2aacb6a8fd1140dd9cd45e81d69d2c877b56aaf991c34d0ea84eaf3716', 'f7cb1c942d657c41d436c7a1b6e29f65f3e900dbb9aff4064dc4ab2f843acda8'),
      ('test', 'f1abb023518351cd71d881567b1ea663ed3efcf6c5132b354f28d3b0b7d38367', '019f4113742a2b14bd25926b49c649155f267e60d3814b4c0cc84250e46f0083'),
    ]) {
      final message = ascii.encode(words), signature = NetCrypto.unhex('$r$s');
      expect(NetCrypto.verify(keys.public, message, signature), isTrue);
      expect(NetCrypto.sign(keys, message), signature);
      expect(NetCrypto.verify(keys.public, ascii.encode('$words '), signature), isFalse);
    }
  });

  test('good signatures, and ones with a bit bent in the signature, the message or the key', () {
    var good = 0;
    for (var i = 0; i < 40; i++) {
      final keys = NetKeys.generate(), message = bytes(random.nextInt(300)), signature = NetCrypto.sign(keys, message);
      if (same(keys.public, message, signature, 'good $i')) good++;
      same(keys.public, message, Uint8List.fromList(signature)..[random.nextInt(64)] ^= 1 << random.nextInt(8), 'signature $i');
      same(keys.public, [...message, 0], signature, 'message $i');
      same(Uint8List.fromList(keys.public)..[0] ^= 1, message, signature, 'the other root $i');
      same(Uint8List.fromList(keys.public)..[1 + random.nextInt(32)] ^= 1 << random.nextInt(8), message, signature, 'key $i');
      // r and s changed about, s for its negative (which ECDSA takes as well), and plain lists of numbers.
      final r = signature.sublist(0, 32), s = signature.sublist(32);
      same(keys.public, message, [...s, ...r], 'turned about $i');
      expect(same(keys.public, message, [...r, ...of(n - BigInt.parse(NetCrypto.hex(s), radix: 16))], 'the other s $i'), isTrue);
      expect(same(keys.public.toList(), message.toList(), signature.toList(), 'plain lists $i'), isTrue);
    }
    expect(good, 40);
  });

  test('numbers out of range, keys that are no point, and the wrong lengths are refused as they were', () {
    final keys = NetKeys.generate(), message = ascii.encode('ghost-test'), signature = NetCrypto.sign(keys, message);
    final r = BigInt.parse(NetCrypto.hex(signature.sublist(0, 32)), radix: 16), s = BigInt.parse(NetCrypto.hex(signature.sublist(32)), radix: 16);
    final edges = [BigInt.zero, BigInt.one, n - BigInt.one, n, n + BigInt.one, p, (BigInt.one << 256) - BigInt.one];
    for (final e in edges) {
      expect(same(keys.public, message, [...of(e), ...of(s)], 'r $e'), isFalse);
      expect(same(keys.public, message, [...of(r), ...of(e)], 's $e'), isFalse);
      expect(same(keys.public, message, [...of(e), ...of(e)], 'both $e'), isFalse);
    }
    for (final first in [0, 1, 4, 5, 6, 255]) {
      expect(same(Uint8List.fromList(keys.public)..[0] = first, message, signature, 'a key that starts $first'), isFalse);
    }
    // An x past the field, though what it is mod p is on the curve (5 is), and small ones, some of a point and some of none.
    expect(NetCrypto.isPoint([2, ...of(BigInt.from(5))]), isTrue);
    for (final x in [p, p + BigInt.from(5), (BigInt.one << 256) - BigInt.one, for (var i = 0; i < 12; i++) BigInt.from(i)]) {
      for (final first in [2, 3]) {
        expect(same([first, ...of(x)], message, signature, 'x $x'), isFalse);
      }
    }
    for (final (key, sig) in [
      (keys.public, signature.sublist(0, 63)),
      (keys.public, [...signature, 0]),
      (keys.public, const <int>[]),
      (keys.public.sublist(0, 32), signature),
      ([...keys.public, 0], signature),
      (const <int>[], signature),
      (const [1], signature),
      (NetKeys.fromScalar(Uint8List(32)).public, signature),
    ]) {
      expect(same(key, message, sig, '${key.length} and ${sig.length} bytes'), isFalse);
    }
  });

  test('a signature or key spelled with numbers no byte holds is refused', () {
    final keys = NetKeys.generate(), message = ascii.encode('ghost-test'), signature = NetCrypto.sign(keys, message);
    // 256 more in the byte after an odd one adds nothing where the two are read together: half of these would pass.
    for (final off in [256, -256, 512]) {
      for (var i = 0; i < 64; i++) {
        expect(NetCrypto.verify(keys.public, message, signature.toList()..[i] += off), isFalse, reason: '$off more at $i');
      }
      for (var i = 0; i < 33; i++) {
        expect(NetCrypto.verify(keys.public.toList()..[i] += off, message, signature), isFalse, reason: '$off more at $i of the key');
      }
    }
  });

  test('verifyOnce answers as verify does, again and again, and counts one check', () {
    final keys = NetKeys.generate(), message = bytes(40), signature = NetCrypto.sign(keys, message);
    final bent = Uint8List.fromList(signature)..[9] ^= 1;
    final from = NetCrypto.verifications;
    for (var i = 0; i < 3; i++) {
      expect(NetCrypto.verifyOnce(keys.public, message, signature), isTrue);
      expect(NetCrypto.verifyOnce(keys.public, message, bent), isFalse);
    }
    expect(NetCrypto.verifications - from, 2);
  });
}
