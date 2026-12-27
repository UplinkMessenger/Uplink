import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../l10n/words.dart';
import '../platform_info.dart';

/// A security key (a YubiKey or any FIDO2 key) as the app lock's optional second step. The key is added once
/// ([SecurityKeyPlatform.make]: a FIDO2 credential made
/// on the key for [rpId]); after that the lock asks it to sign a fresh challenge ([SecurityKeyPlatform.ask]) and the
/// app checks the signature in the core, against the public key kept in the lock's record. The system's own code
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
/// Either may answer `{error: "pin" | "noKey" | "otherKey"}` in place of a result: the key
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
  static Uint8List clientDataHashFor(Uint8List challenge) => core.lockClientHash(challenge);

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
}

/// The system side ([SecurityKey]'s channel); a test gives its own.
class SecurityKeyPlatform {
  const SecurityKeyPlatform();

  static const _phone = MethodChannel('ghost_messaging/sms');
  static const _system = MethodChannel('ghost_desktop/system');
  MethodChannel? get _channel => kIsWeb
      ? null
      : PlatformInfo.isAndroid
      ? _phone
      : _system;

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
