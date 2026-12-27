/// Stardust for running a relay (Matt, 2026-12-03, "community-run relays with rewards", paid in Stardust;
/// services/relay/lib/rewards.dart): the list of claimed relays and the day's rules from Uplink's relay, which keeps Stardust,
/// and a keeper's claim of their own relay, signed with this account's hub key.
library;

import 'dart:convert';
import 'dart:io' show HttpClient;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../platform_info.dart';
import '../web/http.dart' show pageHttp;
import 'package:uplink_core/uplink_core.dart' as rust;
export 'package:uplink_core/uplink_core.dart' show RewardedRelay;
import 'hub_carrier.dart' show NetSigner;
import '../site.dart';

typedef RewardsTransport =
    Future<({int status, Map<String, String> headers, Uint8List body})> Function(String method, Uri url, Map<String, String> headers, List<int> body, {required int most});

/// Where rewards are kept and paid: Uplink's own relay, whichever relay this app uses (Stardust lives there). At
/// [backendHost]; in a browser at [siteHost], the one name the page's policy lets it speak to (tool/release/deploy-site.mjs).
final Uri rewardsBase = Uri.parse('${kIsWeb ? 'https://$webAppHost' : backendUrl}/rewards');

/// The day's rules, as the relay says them.
@immutable
class RewardRules {
  const RewardRules({this.daily = 20, this.perStep = 1, this.step = 10 << 20, this.most = 200, this.up = 0.9, this.every = 10, this.proofs = false, this.quorum});
  final int daily, perStep, step, most, every;
  final double up;

  /// Whether a relay is paid only where several of Uplink's relays saw it up, each day posted on Monad
  /// (services/relay/lib/relay_proofs.dart, docs/payments/relay-proofs.md), and how many must have (null until a day was paid so).
  final bool proofs;
  final int? quorum;

  RewardRules.from(rust.RewardRules r) : this(daily: r.daily, perStep: r.perStep, step: r.step, most: r.most, up: r.up, every: r.every, proofs: r.proofs, quorum: r.quorum);
}

class RewardsError implements Exception {
  const RewardsError(this.message);
  final String message;
  @override
  String toString() => message;
}

class RelayRewards {
  RelayRewards({Uri? base, RewardsTransport? transport, DateTime Function()? now})
    : base = base ?? rewardsBase,
      _transport = transport ?? (PlatformInfo.isWeb ? pageHttp : _http),
      _now = now ?? DateTime.now;

  final Uri base;
  final RewardsTransport _transport;
  final DateTime Function() _now;
  int _last = 0;

  /// The rules and every claimed relay, most carried today first.
  Future<({RewardRules rules, List<rust.RewardedRelay> relays})> list() async {
    final j = await _call('GET', base, const {}, const []);
    return (rules: RewardRules.from(j.rules), relays: j.relays);
  }

  Future<({String relay, String host})> claim({required String hub, required NetSigner signer}) async {
    final url = base.replace(path: '${base.path}/claim');
    final claim = rust.rewardClaim(hub: hub, path: url.path, now: _now().millisecondsSinceEpoch, last: _last);
    _last = claim.time;
    final sig = await signer.sign(claim.words);
    final j = await _call('POST', url, {
      'content-type': 'application/json',
      'x-ghost-key': base64Encode(signer.publicKey),
      'x-ghost-time': '${claim.time}',
      'x-ghost-sig': base64Encode(sig),
    }, claim.body);
    return (relay: j.relay, host: j.host);
  }

  Future<rust.RewardList> _call(String method, Uri url, Map<String, String> headers, List<int> body) async {
    final ({int status, Map<String, String> headers, Uint8List body}) r;
    try {
      r = await _transport(method, url, headers, body, most: 256 * 1024).timeout(const Duration(seconds: 20));
    } catch (_) {
      throw const RewardsError('Uplink\'s relay couldn\'t be reached. Check your connection and try again.');
    }
    final j = rust.rewardList(r.status, r.body);
    return switch (j.failed) {
      null => j,
      rust.RewardFailure.missing => throw const RewardsError("Uplink's relay doesn't pay for relays yet."),
      rust.RewardFailure.refused || rust.RewardFailure.status => throw RewardsError(j.problem ?? "Uplink's relay said ${r.status}."),
    };
  }

  static Future<({int status, Map<String, String> headers, Uint8List body})> _http(String method, Uri url, Map<String, String> headers, List<int> body, {required int most}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.openUrl(method, url);
      headers.forEach(req.headers.set);
      req.contentLength = body.length;
      if (body.isNotEmpty) req.add(body);
      final res = await req.close();
      final read = BytesBuilder(copy: false);
      await for (final piece in res) {
        read.add(piece);
        if (read.length > most) throw const FormatException('too long');
      }
      return (status: res.statusCode, headers: const <String, String>{}, body: read.takeBytes());
    } finally {
      client.close(force: true);
    }
  }
}
