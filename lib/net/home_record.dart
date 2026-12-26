import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart';

/// Where an account lives, as it signed it (native/core/src/signed/home.rs; docs/network/open-network.md, section 1).
extension type const HomeRecord(HomeIs it) implements Object {
  /// The record [json] is, where it is signed and still good; null otherwise. [forId] and [forKey] (base64) hold it to one
  /// account: a friend's record must be that friend's.
  static HomeRecord? check(Object? json, {DateTime? now, String? forId, String? forKey}) {
    final it = homeCheck(json: jsonEncode(json), now: (now ?? DateTime.now()).millisecondsSinceEpoch, whose: forId, key: forKey);
    return it == null ? null : HomeRecord(it);
  }

  /// The account's name and its public key.
  String get a => it.name;
  Uint8List get k => it.key;

  /// Where it lives: a hub's address (`wss://host/hub`), or that of a relay in someone's app
  /// (`ghost-relay://<relay name>?via=<the public relay it stays linked to>`).
  List<String> get h => it.homes;

  /// The count, which only goes up, and when it was made, in milliseconds.
  int get n => it.count;
  int get t => it.at;

  /// Whether this is believed over [other], a record of the same account.
  bool newerThan(HomeRecord other) => homeIsNewer(it.json, other.it.json);

  /// The relay it names first, as a person reads it; empty where it names nothing readable.
  String get relayHost => it.host;

  Map<String, Object?> toJson() => jsonDecode(it.json) as Map<String, Object?>;
}
