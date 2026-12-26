import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';

import '../l10n/words.dart';
import '../platform_info.dart';

/// A security key (a YubiKey or any FIDO2 key) as the app lock's optional second step. The key is added once
/// ([SecurityKeyPlatform.make]: a FIDO2 credential made
/// on the key for [rpId]); after that the lock asks it to sign a fresh challenge ([SecurityKeyPlatform.ask]) and the
/// app checks the signature here, in Dart, against the public key kept in the lock's record. The system's own code
/// never decides whether the lock opens.
///
/// The channel, the same name and shape on every system (Android: SecurityKey.kt; Mac and iPhone: DeskChannels.swift;
/// Windows: security_key.cpp, webauthn.dll; Linux: security_key.cc, libfido2):
///
/// `lockKeyCan` → bool: whether this device can talk to a security key at all.
///
/// `lockKeyMake` {rpId, rpName, userId (base64url), userName, challenge (base64url)} →
///   {id: credential id (base64url), pub: the credential's public key as COSE_Key bytes (base64url), or null with
///   authData: the attestation's authenticator data (base64url), from which the key is read}
///   Asks for ES256 (COSE alg -7) only, no resident key, user presence required, user verification discouraged
///   (the PIN or fingerprint was the first step). Null where the person cancelled or it timed out.
///
/// `lockKeyAsk` {rpId, challenge (base64url), ids: [credential id (base64url), …]} →
///   {id (base64url), authData (base64url), sig: the ASN.1 DER ECDSA signature (base64url),
///    clientData: the client data JSON the system made (base64url), or null where the system signed a client data hash
///    the app gave it: then `clientDataHash` (base64url) was passed in as well and that is what was signed}
///   Null where cancelled or timed out.
///
/// Both are also given `words`: the lines a system that draws its own prompt for the key shows (Android does, the
/// others ignore them), in the app's language ([SecurityKey.words]): `titleAdd` and `titleKey` (the prompt's title,
/// adding a key and asking one), `hold` (hold it to the phone or plug it in), `touch`, `keepHolding`, `nfcOff`, `pin`
/// (the key's own PIN, asked for), `pinWrong` (with `{n}`, the tries left, filled in by the system; written to read
/// right for any number), `pinWrongNoCount`, `pinTooMany`, `pinBlocked`, `tapAgain`, `wrongKey`, `tooSlow`, `tooSoon`,
/// `noEs256`, `noFido2`, `failed`, `cancel`, and `ok` (the button that sends the PIN).
///
/// Either may answer `{error: "pin" | "noKey" | "otherKey"}` in place of a result ([SecurityKey.errorOf]): the key
/// wants its own FIDO PIN, which can't be typed in yet ("pin"); no key was found ("noKey"); the key touched holds none
/// of the credentials asked for ("otherKey"). A result may carry more than this says (Windows sends clientData on make
/// too); what is not named here is not read.
///
/// What is signed is authData followed by SHA-256 of the client data JSON (or the hash given): WebAuthn's rule.
class SecurityKey {
  /// The relying party the credential is made for: the site Uplink's apps are tied to (App Links, Apple's associated
  /// domains: Android's and Apple's security-key APIs check the app may speak for it).
  static const rpId = 'satellite.im';
  static const rpName = 'Uplink';

  static String b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
  static Uint8List unb64(String s) => base64Url.decode(s.padRight((s.length + 3) & ~3, '='));

  /// The P-256 public key (x and y, 32 bytes each) in a COSE_Key (kty 2, alg -7, crv 1); null where it is not one.
  static Uint8List? coseToXY(Uint8List cose) {
    final map = _Cbor(cose).read();
    if (map is! Map) return null;
    if (map[1] != 2 || map[3] != -7 || map[-1] != 1) return null;
    final x = map[-2], y = map[-3];
    if (x is! Uint8List || y is! Uint8List || x.length != 32 || y.length != 32) return null;
    return Uint8List.fromList([...x, ...y]);
  }

  /// The credential's COSE_Key from authenticator data with attested credential data (flag AT): rpIdHash (32), flags
  /// (1), counter (4), aaguid (16), id length (2), id, then the key.
  static Uint8List? coseFromAuthData(Uint8List auth) {
    if (auth.length < 55 || auth[32] & 0x40 == 0) return null;
    final n = (auth[53] << 8) | auth[54];
    final start = 55 + n;
    if (auth.length <= start) return null;
    final c = _Cbor(Uint8List.sublistView(auth, start));
    c.read();
    return Uint8List.sublistView(auth, start, start + c.at);
  }

  /// Whether [sig] (DER) is [xy]'s ES256 signature over [authData] ‖ [clientDataHash], with the right relying party and
  /// the key touched (flag UP), and the client data (where the system made it) naming [challenge].
  static bool verify({required Uint8List xy, required Uint8List authData, required Uint8List sig, required Uint8List challenge, Uint8List? clientData, Uint8List? clientDataHash}) {
    try {
      if (authData.length < 37) return false;
      final rp = NetCrypto.sha256(utf8.encode(rpId));
      for (var i = 0; i < 32; i++) {
        if (authData[i] != rp[i]) return false;
      }
      if (authData[32] & 0x01 == 0) return false;
      Uint8List cdh;
      if (clientData != null) {
        final j = jsonDecode(utf8.decode(clientData));
        if (j is! Map || j['type'] != 'webauthn.get' || j['challenge'] != b64(challenge)) return false;
        cdh = NetCrypto.sha256(clientData);
      } else if (clientDataHash != null) {
        cdh = clientDataHash;
      } else {
        return false;
      }
      final signature = _signature(sig);
      return signature != null && core.verify(by: Uint8List.fromList([4, ...xy]), message: Uint8List.fromList([...authData, ...cdh]), signature: signature);
    } catch (_) {
      return false;
    }
  }

  /// r and s, 32 bytes each, from the DER a key writes them in: a sequence of two whole numbers. Null where it is not that.
  static Uint8List? _signature(Uint8List der) {
    if (der.length < 8 || der[0] != 0x30 || der[1] != der.length - 2) return null;
    final out = Uint8List(64);
    var at = 2;
    for (final end in const [32, 64]) {
      if (at + 2 > der.length || der[at] != 2) return null;
      final from = at + 2;
      at = from + der[at + 1];
      if (at > der.length) return null;
      final number = der.sublist(from, at).skipWhile((byte) => byte == 0).toList();
      if (number.length > 32) return null;
      out.setAll(end - number.length, number);
    }
    return at == der.length ? out : null;
  }

  /// The hash of the client data the app makes for [challenge] where the system signs a hash it is given
  /// ([SecurityKeyPlatform.ask] passes it in; the lock works it out again to check what came back against).
  static Uint8List clientDataHashFor(Uint8List challenge) =>
      NetCrypto.sha256(utf8.encode(jsonEncode({'type': 'webauthn.get', 'challenge': b64(challenge), 'origin': 'https://$rpId'})));

  /// The lines for a prompt the system draws itself, translated as the app is drawn now (see the channel above).
  static Map<String, String> get words => {
        'titleAdd': 'Add a security key'.t,
        'titleKey': 'Security key'.t,
        'hold': 'Hold your security key to the back of the phone, or plug it in.'.t,
        'touch': 'Touch your security key.'.t,
        'keepHolding': 'Keep holding it there…'.t,
        'nfcOff': 'NFC is off, so plug your security key in, or turn NFC on in the phone\'s settings.'.t,
        'pin': 'Enter your security key\'s PIN.'.t,
        'pinWrong': 'That PIN isn\'t right ({n} tries left).'.t,
        'pinWrongNoCount': 'That PIN isn\'t right.'.t,
        'pinTooMany': 'Too many wrong PINs. Take the key away or unplug it, then try again.'.t,
        'pinBlocked': 'This key\'s PIN is blocked, so it can\'t be used until it is reset.'.t,
        'tapAgain': 'Then hold the key to the back of the phone again.'.t,
        'wrongKey': 'This isn\'t the security key that was added. Try the one you added.'.t,
        'tooSlow': 'The key wasn\'t touched in time. Try again.'.t,
        'tooSoon': 'The key went away too soon. Hold it still against the phone, or plug it in again, and try again.'.t,
        'noEs256': 'This key can\'t make the kind of key Uplink checks (ES256).'.t,
        'noFido2': 'This key doesn\'t do FIDO2, so it can\'t be used here.'.t,
        'failed': 'That didn\'t work. Try again.'.t,
        'cancel': 'Cancel'.t,
        'ok': 'Continue'.t,
      };

  /// The errors the system side may answer with in place of a result.
  static const errors = {'pin', 'noKey', 'otherKey'};

  /// The error [answer] is, where it is one ([errors]; any other is read as "noKey"); null where it is a result.
  static String? errorOf(Map<String, Object?>? answer) {
    final e = answer?['error'];
    if (e == null) return null;
    return e is String && errors.contains(e) ? e : 'noKey';
  }

  /// The key's signature counter (bytes 33–36); 0 where the key keeps none.
  static int counterOf(Uint8List authData) => authData.length < 37 ? 0 : (authData[33] << 24) | (authData[34] << 16) | (authData[35] << 8) | authData[36];
}

/// The system side ([SecurityKey]'s channel); a test gives its own.
class SecurityKeyPlatform {
  const SecurityKeyPlatform();

  static const _phone = MethodChannel('ghost_messaging/sms');
  static const _system = MethodChannel('ghost_desktop/system');
  MethodChannel? get _channel => kIsWeb ? null : PlatformInfo.isAndroid ? _phone : _system;

  Future<bool> can() async {
    try {
      return await _channel?.invokeMethod<bool>('lockKeyCan') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, Object?>?> make({required Uint8List userId, required String userName, required Uint8List challenge}) async {
    try {
      final r = await _channel?.invokeMethod<Map<Object?, Object?>>('lockKeyMake', {
        'rpId': SecurityKey.rpId,
        'rpName': SecurityKey.rpName,
        'userId': SecurityKey.b64(userId),
        'userName': userName,
        'challenge': SecurityKey.b64(challenge),
        'words': SecurityKey.words,
      });
      return r?.cast<String, Object?>();
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, Object?>?> ask({required Uint8List challenge, required List<String> ids}) async {
    try {
      final r = await _channel?.invokeMethod<Map<Object?, Object?>>('lockKeyAsk', {
        'rpId': SecurityKey.rpId,
        'challenge': SecurityKey.b64(challenge),
        'clientDataHash': SecurityKey.b64(SecurityKey.clientDataHashFor(challenge)),
        'ids': ids,
        'words': SecurityKey.words,
      });
      return r?.cast<String, Object?>();
    } catch (_) {
      return null;
    }
  }
}

/// Just enough CBOR for a COSE_Key: unsigned and negative integers, byte and text strings, maps and arrays.
class _Cbor {
  _Cbor(this.b);
  final Uint8List b;
  int at = 0;

  int _len(int info) {
    if (info < 24) return info;
    var n = 0;
    final bytes = switch (info) { 24 => 1, 25 => 2, 26 => 4, 27 => 8, _ => throw const FormatException('cbor') };
    for (var i = 0; i < bytes; i++) {
      n = (n << 8) | b[at++];
    }
    return n;
  }

  Object? read() {
    final head = b[at++];
    final major = head >> 5, info = head & 31;
    final n = _len(info);
    switch (major) {
      case 0:
        return n;
      case 1:
        return -1 - n;
      case 2:
        final v = Uint8List.sublistView(b, at, at + n);
        at += n;
        return v;
      case 3:
        final v = utf8.decode(b.sublist(at, at + n));
        at += n;
        return v;
      case 4:
        return [for (var i = 0; i < n; i++) read()];
      case 5:
        final m = <Object?, Object?>{};
        for (var i = 0; i < n; i++) {
          final k = read();
          m[k] = read();
        }
        return m;
      default:
        throw const FormatException('cbor');
    }
  }
}
