import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;

import '../app_state.dart';

/// Safety numbers for friends by username (docs/security/compromise-recovery.md). Sixty digits made from both identity
/// keys: two people who see the same sixty digits, each on their own phone, hold each other's real keys. Compared in
/// person, on a call they trust, or by scanning the other's code. How they are made is the core's
/// (native/core/src/signed/safety.rs). Friends by number have their own thirty digits, over the phones' SMS keys
/// (android/.../E2e.kt, lib/ui/account/encryption.dart).
class SafetyNumber {
  SafetyNumber._();

  static final Map<String, String?> _made = {};

  /// The sixty digits two people share. Null where either key isn't one. A key is in base64 or in hex. They take some
  /// milliseconds to make, so they are held.
  static String? of({required String myId, required String myKey, required String theirId, required String theirKey}) =>
      _made['$myId $myKey $theirId $theirKey'] ??= core.safetyNumber(myId: myId, myKey: myKey, theirId: theirId, theirKey: theirKey);

  /// [key]'s 33 bytes; null where it is no identity key.
  static Uint8List? keyBytes(String key) => core.accountKey(key);

  /// [digits] in twelve groups of five, as they are read aloud.
  static List<String> groups(String digits) => [for (var i = 0; i + 5 <= digits.length; i += 5) digits.substring(i, i + 5)];

  /// What the QR code carries. Scanning the other phone's code compares it.
  static String code(String digits) => core.safetyCode(digits);

  static SafetyScan compare(String scanned, String digits) => core.safetyCompare(scanned, digits);

  /// Where friends marked as compared are kept on this device: their id and the key that was compared. A friend whose
  /// key is no longer that key is no longer marked.
  static const keptName = 'safety_verified';

  static String _kept(AppState app) => app.choice(keptName, '{}');

  /// Whether the friend with [id] was marked as compared under [key], the key held for them now.
  static bool verified(AppState app, {required String id, required String key}) =>
      core.safetyWasCompared(kept: _kept(app), id: id, key: key);

  /// Marks the friend with [id] as compared under [key], or not.
  static void setVerified(AppState app, {required String id, required String key, required bool on}) =>
      app.set(keptName, core.safetyMark(kept: _kept(app), id: id, key: on ? key : null));
}

/// What scanning the other phone's code found.
typedef SafetyScan = core.Scanned;
