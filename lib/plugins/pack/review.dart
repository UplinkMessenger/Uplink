/// The core checks pinned approvals and wallet approvals. Wallet approvals
/// (v2) require the caller's independently read Team Uplink roster.
library;

import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_plugin_sdk/plugin_reviews.dart';

export 'package:uplink_plugin_sdk/plugin_reviews.dart';

bool walletSigned(String key, String words, String signature) => core.packSigned(key: key, words: words, signature: signature);

bool verifyMarketApproval(
  PackApproval a, {
  required String plugin,
  required String version,
  required String sha256,
  required List<String> keys,
  Set<String> retired = const {},
}) => core.packApproved(approval: jsonEncode(a.toJson()), id: plugin, version: version, sha256: sha256, keys: keys, retired: retired.toList());

bool verifyMarketRevocation(PackRevocation r, {required List<String> keys}) => core.packWithdrawn(jsonEncode(r.toJson()), keys);
