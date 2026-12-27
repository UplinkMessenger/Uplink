/// The other side of WalletConnect, for a test's wallet: the key two sides share (X25519, RFC 7748, and HKDF) and the
/// envelopes that messages travel in. It is written apart from the core's, which it is there to check.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';

// Powers, not shifts: the app's source keeps no shift of 32 bits or more anywhere (test/source_guards_test.dart), since
// in a browser such a shift of an ordinary integer is silently wrong, and these read as one at a glance.
final BigInt _p = BigInt.two.pow(255) - BigInt.from(19);
final BigInt _two = BigInt.two;

BigInt _le(List<int> bytes) {
  var v = BigInt.zero;
  for (var i = bytes.length - 1; i >= 0; i--) {
    v = (v << 8) | BigInt.from(bytes[i]);
  }
  return v;
}

Uint8List _bytes(BigInt v, int length) {
  final out = Uint8List(length);
  var x = v;
  final mask = BigInt.from(0xff);
  for (var i = 0; i < length; i++) {
    out[i] = (x & mask).toInt();
    x = x >> 8;
  }
  return out;
}

BigInt _inv(BigInt x) => x.modPow(_p - _two, _p);

/// X25519 (RFC 7748, section 5): keys are 32 bytes.
abstract final class X25519 {
  static final BigInt _a24 = BigInt.from(121665);
  static final Uint8List _base = Uint8List(32)..[0] = 9;

  /// The public key of the private key [scalar].
  static Uint8List publicKey(List<int> scalar) => multiply(scalar, _base);

  /// What two sides both arrive at: [scalar], one's own private key, on [point], the other's public key.
  static Uint8List multiply(List<int> scalar, List<int> point) {
    if (scalar.length != 32 || point.length != 32) throw ArgumentError('X25519 keys are 32 bytes');
    final k = Uint8List.fromList(scalar);
    k[0] &= 248;
    k[31] &= 127;
    k[31] |= 64;
    final u = Uint8List.fromList(point);
    u[31] &= 127;
    final scalarN = _le(k);
    final x1 = _le(u) % _p;
    var x2 = BigInt.one, z2 = BigInt.zero, x3 = x1, z3 = BigInt.one;
    var swap = false;
    for (var t = 254; t >= 0; t--) {
      final bit = (scalarN >> t).isOdd;
      if (swap != bit) {
        (x2, x3) = (x3, x2);
        (z2, z3) = (z3, z2);
      }
      swap = bit;
      final a = (x2 + z2) % _p, aa = (a * a) % _p;
      final b = (x2 - z2) % _p, bb = (b * b) % _p;
      final e = (aa - bb) % _p;
      final c = (x3 + z3) % _p, d = (x3 - z3) % _p;
      final da = (d * a) % _p, cb = (c * b) % _p;
      final sum = (da + cb) % _p, diff = (da - cb) % _p;
      x3 = (sum * sum) % _p;
      z3 = (x1 * ((diff * diff) % _p)) % _p;
      x2 = (aa * bb) % _p;
      z2 = (e * ((aa + _a24 * e) % _p)) % _p;
    }
    if (swap) {
      (x2, x3) = (x3, x2);
      (z2, z3) = (z3, z2);
    }
    return _bytes((x2 * _inv(z2)) % _p, 32);
  }
}

abstract final class WcCrypto {
  static Uint8List randomBytes(int n) {
    final random = Random.secure();
    return Uint8List.fromList([for (var i = 0; i < n; i++) random.nextInt(256)]);
  }

  /// The topic of a 32-byte key: its SHA-256, in hex.
  static String topicOf(List<int> symKey) => NetCrypto.hex(NetCrypto.sha256(symKey));

  static Uint8List deriveSymKey(List<int> privateKey, List<int> peerPublicKey) => NetCrypto.hkdf(salt: const [], ikm: X25519.multiply(privateKey, peerPublicKey), info: const []);

  /// [words] sealed as an envelope of kind 0.
  static String seal(List<int> symKey, String words) {
    final nonce = randomBytes(12);
    return base64Encode([0, ...nonce, ...core.chachaSeal(key: Uint8List.fromList(symKey), nonce: nonce, bound: Uint8List(0), clear: utf8.encode(words))]);
  }

  /// The words in an envelope of kind 0.
  static String open(String envelope, List<int> symKey) {
    final all = base64Decode(envelope);
    if (all[0] != 0) throw FormatException('an envelope of kind ${all[0]}');
    return utf8.decode(core.chachaUnseal(key: Uint8List.fromList(symKey), nonce: all.sublist(1, 13), bound: Uint8List(0), sealed: all.sublist(13))!);
  }
}

/// How a chain's server writes a number, and an address as 32 bytes.
String hexQuantity(BigInt it) => '0x${it.toRadixString(16)}';
String addressWord(String address) => '0x${address.substring(2).toLowerCase().padLeft(64, '0')}';

/// The first topic of a token's Transfer event.
const erc20TransferTopic = '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef';
