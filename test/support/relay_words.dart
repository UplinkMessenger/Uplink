import 'dart:convert';
import 'dart:typed_data';

import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/invite_word.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show NetSigner;
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';

import 'circle_records.dart';

/// What is said of a circle's relays, and what a relay keeps of a circle's word, made and read by hand as the site, the
/// relays and other versions of the app do.

/// [body] as [who] signs it: the canonical JSON of all its fields but the signature.
Future<Map<String, Object?>> signedWord(Map<String, Object?> body, NetSigner who) async {
  final all = {...body, 'by': who.id, 'key': NetCrypto.hex(who.publicKey)};
  final canonical = jsonEncode({for (final key in all.keys.toList()..sort()) key: all[key]});
  return {...all, 'sig': base64.encode(await who.sign(utf8.encode(canonical)))};
}

/// The list of a circle's admins as its owner signed it, as a grant carries it.
String rosterOf(CircleManifest m) {
  final grants = {for (final id in m.adminGrants.keys.toList()..sort()) id: m.adminGrants[id]};
  return base64.encode(utf8.encode(jsonEncode({'g': grants, 'gs': m.grantsSig ?? '', 'gv': m.grantsVersion, 'o': m.owner})));
}

extension WordsByHand on InviteWords {
  /// Asks the relay to keep [link] under a word, and to let go of it.
  Future<void> claim(String word, String link) async => ask({'dir': 'word-set', 'h': inviteWordHash(word), 'b': await sealInviteWord(word, link)});
  Future<void> drop(String word) => ask({'dir': 'word-drop', 'h': inviteWordHash(word)});
}

extension RelaysByHand on CircleRelays {
  /// Offers [circle] a relay that is reached by [addr].
  Future<bool> offerRelay(Circle circle, CircleRelayLimits limits, {required String relay, required String addr, String? direct}) =>
      host(circle, limits, relay: relay, hub: Uri.parse(addr).queryParameters['via'] ?? '', direct: direct, chosen: true);
}

const _label = 'ghost-invite-word/v1';

/// What a relay keeps a word by, the key its link is sealed with, and the link sealed and opened.
String inviteWordHash(String word) => NetCrypto.hex(NetCrypto.sha256(utf8.encode('$_label:$word')));
Future<Uint8List> inviteWordKey(String word) => core.pbkdf2(words: utf8.encode(word), salt: utf8.encode(_label), rounds: 60000);
Future<String> sealInviteWord(String word, String link) async => base64Encode(NetCrypto.sealBound(await inviteWordKey(word), utf8.encode(_label), utf8.encode(link)));
Future<String?> openInviteWord(String word, String blob) async {
  final clear = NetCrypto.openBound(await inviteWordKey(word), utf8.encode(_label), base64Decode(blob));
  return clear == null ? null : utf8.decode(clear);
}
