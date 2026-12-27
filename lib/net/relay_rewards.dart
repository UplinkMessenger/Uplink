/// Stardust for running a relay (Matt, 2026-12-03, "community-run relays with rewards", paid in Stardust;
/// services/relay/lib/rewards.dart): the list of claimed relays and the day's rules from Uplink's relay, which keeps Stardust,
/// and a keeper's claim of their own relay, signed with this account's hub key.
library;

import 'dart:io' show HttpClient;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../platform_info.dart';
import '../web/http.dart' show pageHttp;
import 'package:uplink_core/uplink_core.dart' as rust;
export 'package:uplink_core/uplink_core.dart' show RewardRules, RewardedRelay, rewardDefaults;
import 'hub_carrier.dart' show NetSigner;
import '../site.dart';

typedef RewardsTransport =
    Future<({int status, Map<String, String> headers, Uint8List body})> Function(String method, Uri url, Map<String, String> headers, List<int> body, {required int most});

/// The native service uses the backend. Browsers use the address allowed by the page's connect-src.
rust.RewardService rewardsServiceFor({required bool browser}) => rust.rewardService(browser: browser, site: webAppHost, backend: backendUrl);

final _service = rewardsServiceFor(browser: kIsWeb);
final Uri rewardsBase = Uri.parse(_service.base);
Uri rewardClaimUrlFor(Uri base) => base.replace(path: rust.rewardClaimPath(base.path));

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
  Future<({rust.RewardRules rules, List<rust.RewardedRelay> relays})> list() async {
    final j = await _call(_service.listMethod, base, const {}, const []);
    return (rules: j.rules, relays: j.relays);
  }

  Future<({String relay, String host})> claim({required String hub, required NetSigner signer}) async {
    final url = rewardClaimUrlFor(base);
    final claim = rust.rewardClaim(hub: hub, path: url.path, now: _now().millisecondsSinceEpoch, last: _last);
    _last = claim.time;
    final sig = await signer.sign(claim.words);
    final headers = rust.rewardHeaders(key: signer.publicKey, time: claim.time, signature: sig);
    final j = await _call(_service.claimMethod, url, {for (final pair in headers) pair.name: pair.value}, claim.body);
    return (relay: j.relay, host: j.host);
  }

  Future<rust.RewardList> _call(String method, Uri url, Map<String, String> headers, List<int> body) async {
    final ({int status, Map<String, String> headers, Uint8List body}) r;
    try {
      r = await _transport(method, url, headers, body, most: _service.most).timeout(Duration(milliseconds: _service.timeout));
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
    final client = HttpClient()..connectionTimeout = Duration(milliseconds: _service.connect);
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
