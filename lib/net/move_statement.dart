import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/signer.dart';

/// That an account goes on under new keys: the old key signed it, and the new one what the old one signed
/// (native/core/src/signed/moves.rs; docs/security/compromise-recovery.md, section 2).
extension type const MoveStatement(MoveIs it) implements Object {
  /// The statement that [old] moved to [next], made on account device [device] ('' where it isn't on the list).
  static Future<MoveStatement> make(NetSigner old, NetSigner next, {String device = '', DateTime? now}) async {
    final from = old.publicKey, to = next.publicKey, at = (now ?? DateTime.now()).millisecondsSinceEpoch;
    Uint8List words([Uint8List? signed]) =>
        moveToSign(old: from, to: to, device: device, at: at, signed: signed) ?? (throw ArgumentError('not a move an account can make'));
    final byOld = await old.sign(words()), byTo = await next.sign(words(byOld));
    return MoveStatement(moveSigned(old: from, to: to, device: device, at: at, byOld: byOld, byTo: byTo)!);
  }

  /// The statement [json] is, where both keys signed it; null otherwise. [forOld] holds it to one old identity: a move said
  /// for a friend must be that friend's.
  static MoveStatement? check(Object? json, {DateTime? now, String? forOld}) {
    final it = moveCheck(json: jsonEncode(json), now: (now ?? DateTime.now()).millisecondsSinceEpoch, old: forOld);
    return it == null ? null : MoveStatement(it);
  }

  /// The names of the old and the new identity, and their public keys.
  String get o => it.old;
  Uint8List get ok => it.oldKey;
  String get n => it.to;
  Uint8List get nk => it.toKey;

  /// When it was made, in milliseconds.
  int get t => it.at;

  /// The keys in hex, as friends' keys are kept (Buddy.key).
  String get newKeyHex => NetCrypto.hex(nk);
  String get oldKeyHex => NetCrypto.hex(ok);

  Map<String, Object?> toJson() => jsonDecode(it.json) as Map<String, Object?>;
}
