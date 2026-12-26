/// The plugin kit handles pinned P-256 approvals (v1). Wallet approvals
/// (v2) require the caller's independently read Team Uplink roster.
library;

import 'dart:convert';

import 'package:ghost_relay/market_team_protocol.dart';
import 'package:uplink_plugin_kit/review.dart';
import 'package:uplink_crypto/account_crypto.dart';
import 'package:uplink_crypto/crypto.dart';
import 'format.dart' show packTextOk;

export 'package:uplink_plugin_kit/review.dart';

bool walletSigned(String key, String words, String signature) {
  if (!RegExp(r'^0x[0-9a-f]{40}$').hasMatch(key) || !RegExp(r'^0x[0-9a-f]{130}$').hasMatch(signature)) return false;
  try {
    final bytes = NetCrypto.unhex(signature.substring(2));
    return AccountCrypto.signer(utf8.encode(words), bytes)?.toLowerCase() == key;
  } catch (_) {
    return false;
  }
}

bool verifyMarketApproval(
  PackApproval a, {
  required String plugin,
  required String version,
  required String sha256,
  required List<String> keys,
  Set<String> retired = const {},
}) {
  if (a.v != 2) return verifyApproval(a, plugin: plugin, version: version, sha256: sha256, keys: keys, retired: retired);
  return a.plugin == plugin &&
      a.version == version &&
      a.sha256 == sha256 &&
      keys.contains(a.key) &&
      walletSigned(a.key, TeamProtocol.approve(plugin, version, sha256), a.sig);
}

bool verifyMarketRevocation(PackRevocation r, {required List<String> keys}) {
  if (r.v != 2) return verifyRevocation(r, keys: keys);
  return keys.contains(r.key) &&
      r.why.isNotEmpty &&
      r.why.length <= 200 &&
      packTextOk(r.why) &&
      walletSigned(r.key, TeamProtocol.revoke(r.plugin, r.sha256, r.at, r.why), r.sig);
}
