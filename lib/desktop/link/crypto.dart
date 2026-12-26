import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';

/// The sealing between the Mac and the phone it is paired with (docs/app/desktop.md): the Dart half of the phone's
/// `DeskCrypto.kt`, held to the same examples (test/desk_vectors.json, made by tool/vectors/desk_vectors.mjs).
///
/// P-256 ECDH into HKDF-SHA256 into AES-256-GCM, as the phone-to-phone encryption is (`E2eCrypto.kt`), with the QR
/// code's secret in the pairing's key, a key for each connection in each direction, and a counter on every frame.
class DeskCrypto {
  DeskCrypto._();

  /// What a pairing code starts with when it is plain words, to paste on the phone.
  static const offerTag = 'GHOSTPAIR1:';

  /// The same code as a link, which is what the QR code holds: a phone's own camera opens a link in the app that
  /// takes it, where plain words it can only show.
  static const offerLink = 'ghostmsg://pair/';

  /// A frame's first byte: a hello, in the clear, or anything after it, sealed.
  static const int hello = 1;
  static const int sealed = 2;

  /// The largest frame either side sends or takes.
  static const int maxFrame = 1 << 20;

  /// Bound into every sealed frame, so nothing sealed for another purpose opens as one.
  static final Uint8List _bound = utf8.encode('ghost-desk-v1');

  static Uint8List _concat(List<List<int>> parts) => Uint8List.fromList([for (final p in parts) ...p]);

  /// HKDF-SHA256.
  static Uint8List hkdf(List<int> salt, List<int> ikm, String info) => NetCrypto.hkdf(salt: salt, ikm: ikm, info: utf8.encode(info));

  /// A value made from the pairing's key: its id, its relay channel, its code.
  static Uint8List derive(List<int> key, String label) => NetCrypto.hmac(key, [...utf8.encode('ghost-desk $label'), 1]);

  /// The two joined with the smaller first, byte by byte, so both sides make the same bytes whichever is "mine".
  static Uint8List _ordered(Uint8List a, Uint8List b) {
    for (var i = 0; i < a.length && i < b.length; i++) {
      if (a[i] != b[i]) return a[i] < b[i] ? _concat([a, b]) : _concat([b, a]);
    }
    return _concat([a, b]);
  }

  // --- what the QR code's secret alone makes --------------------------------------------------------------------------

  /// Before there is a pairing key, the two know each other by these: the id a hello names, and the channel and
  /// token of the relay's temporary channel for the pairing.
  static Uint8List fromSecret(List<int> secret, String label) => hkdf(utf8.encode('ghost-desk pairing'), secret, label);
  static String pairingId(List<int> secret) => NetCrypto.hex(fromSecret(secret, 'id').sublist(0, 8));
  static String pairingChannel(List<int> secret) => NetCrypto.hex(fromSecret(secret, 'relay channel').sublist(0, 16));
  static String pairingToken(List<int> secret) => NetCrypto.hex(fromSecret(secret, 'relay token'));

  // --- the pairing's key -----------------------------------------------------------------------------------------------

  /// The key the Mac and the phone keep: the same on both, and nobody's who lacks the QR code's [secret].
  static Uint8List? pairKey(NetKeys mine, List<int> theirs, List<int> secret) {
    final shared = NetCrypto.agree(mine, theirs);
    if (shared == null) return null;
    return hkdf(_ordered(mine.public, Uint8List.fromList(theirs)), _concat([shared, secret]), 'ghost-messaging desktop v1');
  }

  /// The same three for a pairing once made, from its key: its id, and its own channel and token at the relay.
  static String id(List<int> pairKey) => NetCrypto.hex(derive(pairKey, 'id').sublist(0, 8));
  static String relayChannel(List<int> pairKey) => NetCrypto.hex(derive(pairKey, 'relay channel').sublist(0, 16));
  static String relayToken(List<int> pairKey) => NetCrypto.hex(derive(pairKey, 'relay token'));

  /// Six digits, the same on both when they hold the same key: what is compared by eye as they pair.
  static String code(List<int> pairKey) {
    final d = derive(pairKey, 'code');
    final n = (d[0] << 24) | (d[1] << 16) | (d[2] << 8) | d[3];
    return (n % 1000000).toString().padLeft(6, '0');
  }

  // --- one connection --------------------------------------------------------------------------------------------------

  /// The two keys of one connection, the Mac's (what it seals with) and the phone's, and the key the next connection
  /// is made under ([next]; D7): from this one's key, both one-time keys' agreement and both nonces, so the two hold a
  /// new key after every connection and one copied before stops working (docs/app/desktop.md, "A new key each connection").
  static ({Uint8List desk, Uint8List phone, Uint8List next})? sessionKeys(List<int> pairKey, List<int> deskNonce, List<int> phoneNonce, NetKeys mine, List<int> theirs) {
    final shared = NetCrypto.agree(mine, theirs);
    if (shared == null) return null;
    final ikm = _concat([pairKey, shared]), salt = _concat([deskNonce, phoneNonce]);
    Uint8List expand(String label) => hkdf(salt, ikm, label);
    return (desk: expand('d2p'), phone: expand('p2d'), next: hkdf(pairKey, expand('next'), 'ghost-desk link v2'));
  }

  /// A short name for a link key, which the Mac's hello says (`g`) so the phone knows which of the keys it holds the
  /// connection is under: eight hex digits, which tell nothing of the key.
  static String gen(List<int> linkKey) => NetCrypto.hex(derive(linkKey, 'gen').sublist(0, 4));

  /// A frame's twelve-byte nonce: four zero bytes, then its counter, most significant byte first.
  static Uint8List _nonce(int counter) {
    final n = Uint8List(12);
    ByteData.sublistView(n).setUint64(4, counter);
    return n;
  }

  /// [clear] sealed to be kept on this computer's disk (lib/desktop/cache.dart): twelve random bytes, then
  /// AES-256-GCM under [key] with them, "ghost-desk-rest-v1" bound in. Each sealing is under bytes of its own, so
  /// the same words kept twice do not look alike.
  static Uint8List sealAtRest(List<int> key, List<int> clear) => NetCrypto.sealBound(key, utf8.encode('ghost-desk-rest-v1'), clear);

  /// What [sealAtRest] sealed, or null where it is not that: another key's, cut short, or changed.
  static Uint8List? openAtRest(List<int> key, List<int> sealed) => NetCrypto.openBound(key, utf8.encode('ghost-desk-rest-v1'), sealed);
}

/// One side of a connection: what it seals goes out under [sendKey], what arrives is opened under [receiveKey].
/// A frame's counter is its nonce and is never sent, so a frame repeated, dropped, reordered or changed does not open.
class DeskChannel {
  DeskChannel({required this.sendKey, required this.receiveKey});
  final Uint8List sendKey;
  final Uint8List receiveKey;

  /// How many frames have gone out, and how many have been opened: the next frame's counter each way.
  int _sent = 0;
  int _received = 0;

  Uint8List seal(String text) => core.sealAt(key: sendKey, nonce: DeskCrypto._nonce(_sent++), bound: DeskCrypto._bound, clear: utf8.encode(text));

  /// The words of the next frame, or null where [sealed] is not it. The counter moves on only when a frame opens.
  String? open(List<int> sealed) {
    final clear = core.unsealAt(key: receiveKey, nonce: DeskCrypto._nonce(_received), bound: DeskCrypto._bound, sealed: Uint8List.fromList(sealed));
    if (clear == null) return null;
    try {
      final text = utf8.decode(clear);
      _received++;
      return text;
    } catch (_) {
      return null;
    }
  }
}

/// What the Mac's QR code says: its public key for this pairing, sixteen random bytes that cross no network, its
/// name, how it would connect (both, local, relay) and the relay's address.
class DeskOffer {
  const DeskOffer({required this.key, required this.secret, required this.name, required this.mode, required this.relay});
  final Uint8List key;
  final Uint8List secret;
  final String name;
  final String mode;
  final String relay;

  static const modes = {'both', 'local', 'relay'};

  /// The offer as JSON under one-letter names, in base64 for a web address with its padding taken off.
  String get _payload => base64Url.encode(utf8.encode(jsonEncode({'k': base64.encode(key), 's': base64.encode(secret), 'n': name, 'm': mode, 'r': relay}))).replaceAll('=', '');

  /// The code as words, to paste on the phone.
  String get text => DeskCrypto.offerTag + _payload;

  /// The code as a link, for the QR code.
  String get link => DeskCrypto.offerLink + _payload;

  /// Reads a code in either form, words or link; null where it is not one of ours or what it holds is not sound.
  static DeskOffer? parse(String text) {
    final body = text.trim();
    final String payload;
    if (body.startsWith(DeskCrypto.offerTag)) {
      payload = body.substring(DeskCrypto.offerTag.length);
    } else if (body.toLowerCase().startsWith(DeskCrypto.offerLink)) {
      payload = body.substring(DeskCrypto.offerLink.length);
    } else {
      return null;
    }
    try {
      final o = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(payload.trim())))) as Map;
      final key = base64.decode(o['k'] as String);
      final secret = base64.decode(o['s'] as String);
      final mode = (o['m'] as String?) ?? 'both';
      if (!NetCrypto.isPoint(key) || secret.length != 16 || !modes.contains(mode)) return null;
      return DeskOffer(key: key, secret: secret, name: (o['n'] as String?) ?? 'A computer', mode: mode, relay: ((o['r'] as String?) ?? '').trim());
    } catch (_) {
      return null;
    }
  }
}
