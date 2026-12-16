import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;

/// An authenticator app's code as the app lock's optional second step (Matt, 2026-12-16: "the yubikey is an optional
/// 2FA just like authy"): TOTP, RFC 6238, as Authy, Google Authenticator, 1Password and the rest make it. HMAC-SHA-1
/// of the 30-second step since 1970 under a secret both sides keep, cut down to six digits (RFC 4226's dynamic
/// truncation).
///
/// What it is and is not:
/// - The secret is kept in the lock's record ([LockRecord.code]), with the PIN's hash: where this device keeps its
///   secrets. It is not hashed and can't be: the app has to make the same code the authenticator makes. So someone who
///   can read the record can make codes too, as someone who holds the PIN's hash can guess the PIN. A code asks for
///   the phone (or whatever holds the authenticator) on the lock screen, and nowhere else.
/// - A code is taken for the step it was made in and the one either side (a clock a little off, a code typed as it
///   turned over), and a step once used is never taken again ([LockRecord.codeStep]): a code seen over a shoulder is
///   spent.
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

  /// The step, of [now]'s and the one either side, whose code [typed] is, past [after] (the last step taken); null
  /// where it is none of them. Each is compared in the same time whichever digit differs.
  static int? match(Uint8List secret, String typed, DateTime now, {int after = 0}) {
    if (!RegExp('^[0-9]{$digits}\$').hasMatch(typed)) return null;
    final at = stepAt(now);
    int? found;
    for (final step in [at - 1, at, at + 1]) {
      if (step <= after) continue;
      final want = code(secret, step);
      var diff = 0;
      for (var i = 0; i < digits; i++) {
        diff |= want.codeUnitAt(i) ^ typed.codeUnitAt(i);
      }
      if (diff == 0) found ??= step;
    }
    return found;
  }

  /// A new secret: 20 random bytes (160 bits, RFC 4226's recommended length).
  static Uint8List newSecret() {
    final rnd = Random.secure();
    return Uint8List.fromList([for (var i = 0; i < 20; i++) rnd.nextInt(256)]);
  }

  /// The link an authenticator app reads from the QR code: `otpauth://totp/Uplink:<who>?secret=…&issuer=Uplink`.
  static String link(Uint8List secret, String who) =>
      'otpauth://totp/${Uri.encodeComponent('Uplink:$who')}?secret=${base32(secret)}&issuer=Uplink&algorithm=SHA1&digits=$digits&period=$period';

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
