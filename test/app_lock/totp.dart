import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;

/// An independent authenticator for the test device. The app checks these codes in Rust.
class Totp {
  /// Seconds in a step, and digits in a code: what every authenticator app assumes where the link says nothing.
  static const period = 30, digits = 6;

  /// The step [at] is in.
  static int stepAt(DateTime at) => at.millisecondsSinceEpoch ~/ 1000 ~/ period;

  /// The code for [step] under [secret]; [length] digits ([digits] in the app, eight for RFC 6238's own test vectors).
  static String code(Uint8List secret, int step, {int length = digits}) {
    final counter = ByteData(8)..setUint64(0, step);
    final mac = hash.Hmac(hash.sha1, secret).convert(counter.buffer.asUint8List()).bytes;
    final o = mac[mac.length - 1] & 0x0f;
    final bin = ((mac[o] & 0x7f) << 24) | (mac[o + 1] << 16) | (mac[o + 2] << 8) | mac[o + 3];
    return (bin % pow(10, length).toInt()).toString().padLeft(length, '0');
  }

  static const _alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

  /// RFC 4648's base 32 without padding, as authenticator apps take a secret typed or pasted.
  static String base32(List<int> bytes) {
    final out = StringBuffer();
    var buffer = 0, bits = 0;
    for (final b in bytes) {
      buffer = (buffer << 8) | b;
      bits += 8;
      while (bits >= 5) {
        out.write(_alphabet[(buffer >> (bits - 5)) & 31]);
        bits -= 5;
      }
    }
    if (bits > 0) out.write(_alphabet[(buffer << (5 - bits)) & 31]);
    return out.toString();
  }

  /// [text] read back from base 32 (spaces, padding and case ignored); null where it is not base 32.
  static Uint8List? unbase32(String text) {
    final s = text.toUpperCase().replaceAll(RegExp(r'[\s=]'), '');
    if (s.isEmpty) return null;
    final out = <int>[];
    var buffer = 0, bits = 0;
    for (final c in s.split('')) {
      final v = _alphabet.indexOf(c);
      if (v < 0) return null;
      buffer = ((buffer << 5) | v) & 0xffff;
      bits += 5;
      if (bits >= 8) {
        out.add((buffer >> (bits - 8)) & 0xff);
        bits -= 8;
      }
    }
    return Uint8List.fromList(out);
  }
}
