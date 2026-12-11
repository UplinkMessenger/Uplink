// The automod's two signed pieces in a space (the SDK's automod/README.md, "On the wire"; uplink-sdk
// js/src/automod_signed.ts, byte for byte: test/automod_test.dart holds both to vectors/automod.json). Kept beside the
// roster as a space's description is ([SpaceAbout]), never in it: an older build rebuilds a roster's signed bytes from
// the fields it knows, so a new field there would have it refuse every roster.
//
// - [SpaceAutomod]: a space's rules, numbered, signed by its owner or an admin (`{t: automod, a: {r, v, by, k, s}}`).
//   In a circle the circle's own say goes instead (CircleManifest `am`), so this is for spaces of no circle: a
//   website's chat made with the SDK, a space shared by its link.
// - [AutomodApproval]: a moderator letting one held message through, signed, so anyone catching a newcomer up can pass
//   it on (`{t: amok, a: {m, e, by, k, s}}`).
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../net/crypto.dart';
import '../voice/roles.dart';
import 'automod.dart';

bool _signedBy(String byKey, String by, List<int> bytes, String sig) {
  try {
    final k = NetCrypto.unhex(byKey);
    return NetCrypto.idOf(k) == by && NetCrypto.verify(k, bytes, NetCrypto.unhex(sig));
  } catch (_) {
    return false;
  }
}

final _hexKey = RegExp(r'^[0-9a-f]{66}$'), _hexSig = RegExp(r'^[0-9a-f]{128}$');

/// A space's automod rules as its owner or an admin set them.
@immutable
class SpaceAutomod {
  const SpaceAutomod({required this.rules, required this.version, required this.by, required this.byKey, required this.sig});

  final AutomodRules rules;
  final int version;
  final String by;
  final String byKey;
  final String sig;

  /// `ghost-hangout automod|` and `{c, r, v, by, k}`: naming the space's chat room, so rules can't be carried to another.
  static List<int> signedBytes(String room, AutomodRules rules, int version, String by, String byKey) =>
      utf8.encode('ghost-hangout automod|${jsonEncode({'c': room, 'r': rules.toJson(), 'v': version, 'by': by, 'k': byKey})}');

  /// Signed as every reader reads them back ([AutomodRules.fromJson]): words trimmed, cut short, the most kept.
  static Future<SpaceAutomod> sign(String room, AutomodRules given, int version, String by, Uint8List publicKey, Future<Uint8List> Function(List<int>) sign) async {
    final rules = AutomodRules.fromJson(given.toJson());
    final key = NetCrypto.hex(publicKey);
    final s = await sign(signedBytes(room, rules, version, by, key));
    return SpaceAutomod(rules: rules, version: version, by: by, byKey: key, sig: NetCrypto.hex(s));
  }

  Map<String, Object> toJson() => {'r': rules.toJson(), 'v': version, 'by': by, 'k': byKey, 's': sig};

  /// From the wire; null where a field is missing or the version is below 1. Not yet checked: [trustedFor].
  static SpaceAutomod? fromJson(Object? j) {
    if (j is! Map || j['r'] is! Map || j['v'] is! int || (j['v'] as int) < 1 || j['by'] is! String) return null;
    final k = j['k'], s = j['s'];
    if (k is! String || !_hexKey.hasMatch(k) || s is! String || !_hexSig.hasMatch(s)) return null;
    return SpaceAutomod(rules: AutomodRules.fromJson(j['r']), version: j['v'] as int, by: j['by'] as String, byKey: k, sig: s);
  }

  /// Signed by the key it names, that key the owner's or an admin's ([Roster.canManage]).
  bool trustedFor(String room, Roster roster) => roster.hasOwner && _signedBy(byKey, by, signedBytes(room, rules, version, by, byKey), sig) && roster.canManage(by);
}

/// A moderator letting a held message through, as it stood when edited at [edited] (0: never edited).
@immutable
class AutomodApproval {
  const AutomodApproval({required this.id, required this.edited, required this.by, required this.byKey, required this.sig});

  final String id;
  final int edited;
  final String by;
  final String byKey;
  final String sig;

  static List<int> signedBytes(String room, String id, int edited, String by, String byKey) =>
      utf8.encode('ghost-hangout automod ok|${jsonEncode({'c': room, 'm': id, 'e': edited, 'by': by, 'k': byKey})}');

  static Future<AutomodApproval> sign(String room, String id, int edited, String by, Uint8List publicKey, Future<Uint8List> Function(List<int>) sign) async {
    final key = NetCrypto.hex(publicKey);
    final s = await sign(signedBytes(room, id, edited, by, key));
    return AutomodApproval(id: id, edited: edited, by: by, byKey: key, sig: NetCrypto.hex(s));
  }

  Map<String, Object> toJson() => {'m': id, 'e': edited, 'by': by, 'k': byKey, 's': sig};

  static AutomodApproval? fromJson(Object? j) {
    if (j is! Map || j['m'] is! String || j['e'] is! int || (j['e'] as int) < 0 || j['by'] is! String) return null;
    final id = j['m'] as String, k = j['k'], s = j['s'];
    if (id.isEmpty || id.length > 64 || k is! String || !_hexKey.hasMatch(k) || s is! String || !_hexSig.hasMatch(s)) return null;
    return AutomodApproval(id: id, edited: j['e'] as int, by: j['by'] as String, byKey: k, sig: s);
  }

  /// Signed by the key it names, in the space whose chat room is [room]. Whether its signer may let the writer's
  /// messages through is the room's to say (HangoutRoom: the owner, a moderator above them, a circle's moderators).
  bool signedIn(String room) => _signedBy(byKey, by, signedBytes(room, id, edited, by, byKey), sig);
}
