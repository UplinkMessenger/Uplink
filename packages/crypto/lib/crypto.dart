import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;

/// A key pair on P-256: who an install is to the others it talks to (lib/net). On a phone the app's own pair is the one
/// its encryption already has (android/.../E2e.kt), kept by Android; this is the same thing for a computer, for the
/// tests, and for checking the two agree.
class NetKeys {
  NetKeys._(this.scalar);

  /// The private half's 32 bytes, to keep somewhere safe.
  final Uint8List scalar;

  /// The public half as 33 bytes: 02 or 03 for y's parity, then x. What E2eCrypto.publicBytes makes.
  late final Uint8List public = core.publicKey(scalar)!;

  /// The name the others know this install by (NetCrypto.idOf).
  String get id => NetCrypto.idOf(public);

  static NetKeys generate() => NetKeys._(core.newKey());

  /// The pair whose private half is [scalar] (32 bytes); throws where it can be nobody's ([ofScalar] says null).
  static NetKeys fromScalar(List<int> scalar) => ofScalar(scalar) ?? (throw ArgumentError('no private key'));

  static NetKeys? ofScalar(List<int> scalar) {
    final own = Uint8List.fromList(scalar);
    return core.keyFits(own) ? NetKeys._(own) : null;
  }
}

/// The cryptography of the app's routes (lib/net): names from keys, the key two installs share, sealing a packet with
/// it, and signing to a hub. It agrees with android/.../E2eCrypto.kt, so a phone's Kotlin and a computer's core make the
/// same key from the same two key pairs (test/net/net_test.dart holds a made pair to the same bytes).
class NetCrypto {
  static final Uint8List _bound = utf8.encode('ghost-net-v1');

  static Uint8List randomBytes(int n) => core.randomBytes(n);

  /// [bytes] as lower-case hex.
  static String hex(List<int> bytes) {
    final out = Uint8List(bytes.length * 2);
    for (var i = 0; i < bytes.length; i++) {
      out[2 * i] = _digits.codeUnitAt(bytes[i] >> 4 & 15);
      out[2 * i + 1] = _digits.codeUnitAt(bytes[i] & 15);
    }
    return String.fromCharCodes(out);
  }

  static const _digits = '0123456789abcdef';

  /// The bytes [text] is in hex, capitals or not, without an odd last letter; throws on anything not hex.
  static Uint8List unhex(String text) {
    // Hex digits and nothing else: int.parse alone would take a sign or a space for one ("-f" as 241), so two
    // different strings would name the same bytes (audit 2026-12-11, L4).
    if (!_hexOnly.hasMatch(text)) throw const FormatException('not hex');
    return Uint8List.fromList([for (var i = 0; i + 1 < text.length; i += 2) int.parse(text.substring(i, i + 2), radix: 16)]);
  }

  static final _hexOnly = RegExp(r'^[0-9a-fA-F]*$');

  static Uint8List _bytes(List<int> list) => list is Uint8List ? list : Uint8List.fromList(list);

  static Uint8List? _exact(List<int> list) => list is Uint8List || list.every((n) => n >= 0 && n < 256) ? _bytes(list) : null;

  /// Whether [key] (33 bytes) is a point on the curve: half of all 33-byte strings that start 02 or 03 are not.
  static bool isPoint(List<int> key) => core.publicPoint(_bytes(key)) != null;

  static Uint8List sha256(List<int> data) => core.sha256(_bytes(data));

  /// HMAC-SHA256 of [data] under [key].
  static Uint8List hmac(List<int> key, List<int> data) => core.hmac(_bytes(key), _bytes(data));

  /// The name an install is known by: the first 16 bytes of the SHA-256 of its public key, in hex. Nothing of the
  /// key can be worked back from it, and a hub or a stranger learns no number or name from it.
  static String idOf(List<int> publicKey) => hex(Uint8List.sublistView(sha256(publicKey), 0, 16));

  /// The key the holder of [mine] and the holder of [theirs] (33 bytes) both arrive at, as E2eCrypto.conversationKey
  /// makes it. Null when [theirs] is no key.
  static Uint8List? conversationKey(NetKeys mine, List<int> theirs) => core.conversationKey(mine.scalar, _bytes(theirs));

  /// Plain ECDH on P-256: the 32-byte x of [mine]'s private half times [theirs] (33 bytes, compressed). Null when
  /// [theirs] is no point on the curve. Never a key on its own, always through [hkdf] first.
  static Uint8List? agree(NetKeys mine, List<int> theirs) => core.agree(mine.scalar, _bytes(theirs));

  /// HKDF-SHA256 (RFC 5869) for one key.
  static Uint8List hkdf({required List<int> salt, required List<int> ikm, required List<int> info, int length = 32}) => core.hkdf(secret: _bytes(ikm), salt: _bytes(salt), info: _bytes(info), length: length);

  /// A key for one purpose made from another: a pair's key for the routes from its conversation key ('pair'), a
  /// room's name and token from its key ('room name', 'room token'). The same words on both ends give the same key.
  static Uint8List derive(List<int> key, String label) => hmac(key, [...utf8.encode('ghost-net $label'), 1]);

  /// What two installs seal the routes' packets with: made from their conversation key and never used for texts.
  static Uint8List netKey(List<int> conversationKey) => derive(conversationKey, 'pair');

  /// [clear] sealed with [key]: twelve random bytes, then AES-256-GCM's output and its tag.
  static Uint8List seal(List<int> key, List<int> clear) => sealBound(key, _bound, clear);

  /// What was sealed, or null when [sealed] was changed, cut short, or made under another key.
  static Uint8List? open(List<int> key, List<int> sealed) {
    assert(++openings > 0);
    return openBound(key, _bound, sealed);
  }

  /// [seal] and [open] for something that isn't a packet, and is [bound] to words of its own.
  static Uint8List sealBound(List<int> key, Uint8List bound, List<int> clear) => core.seal(key: _bytes(key), bound: bound, clear: _bytes(clear));
  static Uint8List? openBound(List<int> key, Uint8List bound, List<int> sealed) => core.unseal(key: _bytes(key), bound: bound, sealed: _bytes(sealed));

  /// How often [open] has been asked, for a test that counts it; only where asserts run.
  static int openings = 0;

  /// [sealed] with what opens it, for core.unsealAll to do as [open] does.
  static core.Sealed boxOf(Uint8List key, Uint8List sealed) => (key: key, bound: _bound, sealed: sealed);

  // What a packet sealed for one direction is bound to, and what its key is made with.
  static final Uint8List _bound2 = utf8.encode('ghost-net-v2');
  static final Uint8List _dir2 = utf8.encode('ghost-net dir v2');

  /// The key [from] seals for [to] with (ids, 32 hex digits each), made from the pair's [key]: one for each direction.
  /// [seal]'s key is the same at both ends and nothing in what it seals says which end sealed it, so a relay could
  /// hand a sender their own packet back as the other's (audit 2026-12-11, M1). Under this key what one end seals
  /// only the other opens.
  static Uint8List directedKey(List<int> key, {required String from, required String to}) => hmac(key, [..._dir2, ...unhex(from), ...unhex(to), 1]);

  static Uint8List _directedWords(String from, String to) => Uint8List.fromList([..._bound2, ...unhex(from), ...unhex(to)]);

  /// [clear] sealed by [from] for [to] under the pair's [key]: [seal]'s layout, under [directedKey] and bound to both
  /// names. Travels as a [Packet] flagged directed.
  static Uint8List sealFrom(List<int> key, List<int> clear, {required String from, required String to}) {
    if (from == to) throw ArgumentError('a direction has two ends');
    return sealBound(directedKey(key, from: from, to: to), _directedWords(from, to), clear);
  }

  /// What [from] sealed for [to] with [sealFrom], or null: changed, cut short, under another key, or sealed the other
  /// way (this end's own, come back).
  static Uint8List? openFrom(List<int> key, List<int> sealed, {required String from, required String to}) =>
      from == to ? null : openBound(directedKey(key, from: from, to: to), _directedWords(from, to), sealed);

  /// [mine]'s signature over [message] (hashed with SHA-256): r then s, 64 bytes.
  static Uint8List sign(NetKeys mine, List<int> message) => core.sign(mine.scalar, _bytes(message))!;

  /// [verify], with the answer remembered for the same key, message and signature (it can be no other): for what is
  /// asked again and again of the same grant while a screen is drawn, a role's or an admin's. The newest [_mostChecks]
  /// answers are kept.
  static bool verifyOnce(List<int> publicKey, List<int> message, List<int> signature) {
    // Only a key and a signature of the right lengths are remembered or looked up: the three are joined to make the
    // name an answer is kept under, and with any other length a different key, signature and message could spell the
    // same name and be answered with another's yes (audit 2026-12-11, L1).
    if (signature.length != 64 || publicKey.length != 33) return false;
    final key = '${String.fromCharCodes(publicKey)}\u0000${String.fromCharCodes(signature)}\u0000${String.fromCharCodes(message)}';
    final had = _checks[key];
    if (had != null) return had;
    if (_checks.length >= _mostChecks) _checks.remove(_checks.keys.first);
    return _checks[key] = verify(publicKey, message, signature);
  }

  static const _mostChecks = 2048;
  static final Map<String, bool> _checks = {};

  /// How many signatures have been checked in full, for a test that counts them.
  static int verifications = 0;

  /// Whether [signature] is the holder of [publicKey]'s over [message].
  static bool verify(List<int> publicKey, List<int> message, List<int> signature) {
    verifications++;
    // A number no byte holds is refused: cut down to a byte it would pass for another, and one signature be spelled many ways.
    final by = _exact(publicKey), signed = _exact(signature);
    return by != null && signed != null && core.verify(by: by, message: _bytes(message), signature: signed);
  }
}
