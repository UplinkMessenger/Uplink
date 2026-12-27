/// The app's side of the Marketplace on the relay (services/relay/lib/market.dart): the catalog and the withdrawals anyone may
/// read, the packages and screenshots they name, a report, and a developer's own submissions, each signed with this
/// install's hub key.
///
/// What it reads is bounded before it is decoded, and nothing it reads is trusted for what it says a plugin is: a
/// listing is drawn from its package once the package's SHA-256 and approval check out (market_state.dart).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_core/uplink_core.dart' show MarketOp;

import '../analytics/analytics.dart';
import '../net/hub_carrier.dart' show NetSigner;
import '../net/net.dart';
import '../platform_info.dart';
import '../plugins/pack/pack.dart' show PackIssue, PackRevocation, packHere;
import '../wallet/wallet.dart' show WalletError;
import '../web/http.dart' show pageHttp;
import 'market_models.dart';
import 'team_uplink.dart';

/// Whether [hubUrl] is Uplink's own relay: its host is satellite.im, or gogho.st or ghost-sms.com from before.
bool marketIsOwn(String hubUrl) => core.marketHome(hubUrl);

Uri marketUrlFor(String hubUrl, [List<String> segments = const []]) {
  final place = core.marketPath(hubUrl, segments);
  if (place == null) throw const MarketError('not_https', 'The Marketplace is reached over https only.');
  return Uri.parse(place);
}

/// Why a call to the Marketplace didn't go: the relay's own error (C.3) with its words, or 'unreachable', 'no_identity',
/// 'too_large' or 'not_https'.
class MarketError implements Exception {
  const MarketError(this.code, this.message, {this.status = 0, this.issues = const []});
  final String code;
  final String message;
  final int status;
  final List<PackIssue> issues;

  @override
  String toString() => message;
}

/// How a call reaches the relay: a method, an address, headers and a body, read back no further than [most] bytes.
/// The app's own goes through dart:io, and in a browser through the page's own fetch (lib/web/http.dart: a report is
/// the one call made there); a test passes one of its own.
typedef MarketTransport =
    Future<({int status, Map<String, String> headers, Uint8List body})> Function(
      String method,
      Uri url,
      Map<String, String> headers,
      List<int> body, {
      required int most,
    });

const String _unreachable = 'Couldn\'t reach the Marketplace. Try again in a moment.';

/// The Marketplace's routes on one relay, a method each, numbered as the relay numbers them. Reading the catalog, the
/// withdrawals, packages and screenshots needs no identity; reporting, submitting and reviewing are signed by [signer].
/// Every failure is a [MarketError].
class MarketApi {
  MarketApi({required this.hubUrl, this.signer, this.reviewer, MarketTransport? transport, DateTime Function()? now})
    : _transport = transport ?? (PlatformInfo.isWeb ? pageHttp : _http),
      _now = now ?? DateTime.now;

  /// Uplink's own relay whatever net_hub says (Net.instance.hubUrl where marketIsOwn, else Net.defaultHub):
  /// plugins are reviewed there, and withdrawals are read from there; signer: Net.instance.hub?.signer.
  factory MarketApi.live() {
    final hub = Net.instance.hubUrl;
    return MarketApi(hubUrl: core.marketLive(hub), signer: Net.instance.hub?.signer);
  }

  final String hubUrl;
  final NetSigner? signer;
  final TeamReviewer? reviewer;
  MarketApi forReview(TeamReviewer reviewer) => MarketApi(hubUrl: hubUrl, signer: signer, reviewer: reviewer, transport: _transport, now: _now);

  Future<String> webCode() async {
    final j = await _json(MarketOp.code, body: marketPayload(MarketOp.code));
    final code = j['code'] as String;
    if (!core.marketCode(code)) throw const MarketError('bad_request', 'No submission code was issued.');
    return code;
  }

  final MarketTransport _transport;
  final DateTime Function() _now;

  /// The same, at another relay: Uplink's own, for its withdrawals, where this one is another of ours.
  MarketApi at(String hub) => MarketApi(hubUrl: hub, signer: signer, transport: _transport, now: _now);

  /// The last signed time sent: two requests in one millisecond would replay each other.
  int _last = 0;

  // --- the routes ------------------------------------------------------------------------------------------------------

  Future<MarketInfo> info() async => MarketInfo.fromCore(await _json(MarketOp.info)); // route 1

  /// Route 2: null where the catalog is still [etag]'s (304).
  Future<Catalog?> catalog({String? etag}) async {
    final r = await _ask(MarketOp.catalog, mark: etag);
    if (r.same) return null;
    final j = r.said!;
    return Catalog.fromCore(j, etag: r.headers['etag']);
  }

  /// Route 3: null where the list is still [etag]'s (304).
  Future<RevokedList?> revoked({String? etag}) async {
    final r = await _ask(MarketOp.revoked, mark: etag);
    if (r.same) return null;
    final j = r.said!;
    return RevokedList(j.cast<String, Object?>(), etag: r.headers['etag']);
  }

  Future<Uint8List> package(String sha256) => _bytes(MarketOp.package, id: sha256); // route 4
  Future<Uint8List> shot(String sha256) => _bytes(MarketOp.shot, id: sha256); // route 6

  /// Route 7: the report's id. Signed with [signer] where given (the person's hub key, or their spaces' where they have
  /// no hub), else this api's.
  Future<String> report(PluginReport r, {NetSigner? signer}) async {
    Analytics.instance.capture(UsageEvent.reportSent, {'what': 'plugin'});
    final j = await _json(MarketOp.report, body: r.toJson(), signer: signer);
    return j['id'] as String;
  }

  /// Route 8: the submission as the relay keeps it.
  Future<SubmissionView> submit(SubmissionRequest r) async {
    final j = await _json(MarketOp.submit, body: r.toJson());
    return SubmissionView.fromCore(j);
  }

  /// Route 8 with `check: true`: throws the relay's refusal, if any (id_taken, not_owner, name_used, ...).
  Future<void> check(String packageBase64) async {
    await _json(MarketOp.check, body: {'package': packageBase64, 'check': true});
  }

  Future<MyMarket> mine() async => MyMarket.fromCore(await _json(MarketOp.mine)); // route 9
  Future<SubmissionView> submission(String sid) async => SubmissionView.fromCore(await _json(MarketOp.submission, id: sid)); // route 10
  Future<Uint8List> submissionPackage(String sid) => _bytes(MarketOp.submissionPackage, id: sid); // route 11
  Future<Uint8List> submissionShot(String sid, int n) => _bytes(MarketOp.submissionShot, id: sid, number: n); // route 12
  Future<SubmissionView> withdraw(String sid) async => SubmissionView.fromCore(await _json(MarketOp.withdraw, id: sid)); // route 13

  // Routes 14 to 21 use this device's hub key with a Team Uplink wallet delegation.

  Future<ReviewQueue> reviewQueue() async => ReviewQueue.fromCore(await _json(MarketOp.queue)); // route 14
  Future<ReviewItem> reviewItem(String sid) async => ReviewItem.fromCore(await _json(MarketOp.review, id: sid)); // route 15

  /// Route 16. Approvals must be signed by the wallet that delegated this request.
  Future<ReviewRow> decide(String sid, ReviewDecision d) async {
    final j = await _json(MarketOp.decide, id: sid, body: d.toJson());
    return ReviewRow.fromCore(j);
  }

  /// Route 17: a plugin taken off the Marketplace, or listed again, by its owner (My submissions) or the reviewer. Its
  /// words with no identity are the review's, as the routes from 14 on are; My submissions never gets that far without
  /// one, since it says so before anything.
  Future<PluginState> setListed(String plugin, bool listed, {String? note}) async {
    final j = await _json(MarketOp.list, id: plugin, body: marketPayload(MarketOp.list, {'listed': listed, 'note': note}));
    return PluginState.fromCore(j);
  }

  /// Route 18: one approved version of [plugin] withdrawn, its reason signed in [r].
  Future<PluginState> revoke(String plugin, PackRevocation r) async {
    final j = await _json(MarketOp.revoke, id: plugin, body: r.toJson());
    return PluginState.fromCore(j);
  }

  /// Route 19: the reports, newest first.
  Future<List<ReportView>> reports() async {
    final j = await _json(MarketOp.reports);
    return [for (final row in (j['reports'] as List).cast<Map>()) ReportView.fromCore(row)];
  }

  /// Route 20: a report dealt with.
  Future<void> resolveReport(String rid) async {
    await _json(MarketOp.settle, id: rid, body: marketPayload(MarketOp.settle));
  }

  /// Route 21: a developer blocked from submitting (their plugins unlisted too, with [unlist]), or let back.
  Future<DeveloperView> block(String developerId, {required bool blocked, String? note, bool unlist = false}) async {
    final j = await _json(MarketOp.block, id: developerId, body: marketPayload(MarketOp.block, {'blocked': blocked, 'note': note, 'unlist': unlist}));
    return DeveloperView.fromCore(j);
  }

  // --- reports of people and messages (routes 23 to 25; GMFB-40) ------------------------------------------------------

  /// Route 23: a report of a person or a message, already sealed to the review keys (lib/safety/abuse_report.dart);
  /// its id on the relay. Signed with [signer] where given, else this api's.
  Future<String> reportPerson(String sealed, {NetSigner? signer}) async {
    final j = await _json(MarketOp.reportPerson, body: marketPayload(MarketOp.reportPerson, {'sealed': sealed}), signer: signer);
    return j['id'] as String;
  }

  /// Route 24: the reports of people, newest first, sealed: the reviewer opens them with this device's own key.
  Future<List<SealedReportRow>> sealedReports() async {
    final j = await _json(MarketOp.peopleReports);
    return [for (final row in (j['reports'] as List).cast<Map>()) SealedReportRow.fromCore(row)];
  }

  /// Route 25: a report of a person dealt with.
  Future<void> resolveSealedReport(String rid) async {
    await _json(MarketOp.settlePerson, id: rid, body: marketPayload(MarketOp.settlePerson));
  }

  // --- how a call is made --------------------------------------------------------------------------------------------

  static String get _submitting =>
      'Submitting needs your Uplink identity on this ${packHere()}. Become the same you as your phone in Settings › Me, or submit from your phone.';
  static String get _reporting => 'Reporting needs your Uplink identity on this ${packHere()}. Become the same you as your phone in Settings › Me.';
  static String get _reviewing => 'Reviewing needs your Uplink identity on this ${packHere()}. Become the same you as your phone in Settings › Me.';

  static const _tooLarge = MarketError('too_large', 'The Marketplace sent more than the app reads.');

  /// The core decodes each route’s response and reports any refusal as a [MarketError].
  Future<Map> _json(MarketOp op, {String id = '', Object? body, NetSigner? signer}) async =>
      (await _ask(op, id: id, body: body, signer: signer)).said!;

  Future<Uint8List> _bytes(MarketOp op, {required String id, int number = 0}) async => (await _ask(op, id: id, number: number)).body;

  Future<({bool same, Map? said, Map<String, String> headers, Uint8List body})> _ask(
    MarketOp op, {
    String id = '',
    int number = 0,
    Object? body,
    NetSigner? signer,
    String? mark,
  }) async {
    final start = core.marketStart(op: op, hub: hubUrl, id: id, number: number, reviewer: reviewer != null);
    switch (start.bad) {
      case core.MarketBadRoute.package:
        throw const MarketError('bad_request', "That isn't a package's or a picture's name.");
      case core.MarketBadRoute.submission:
        throw const MarketError('bad_request', "That isn't a submission's name.");
      case core.MarketBadRoute.report:
        throw const MarketError('bad_request', "That isn't a report's name.");
      case core.MarketBadRoute.developer:
        throw const MarketError('bad_request', "That isn't a developer's name.");
      case core.MarketBadRoute.plugin:
        throw const MarketError('bad_request', "That isn't a plugin's id.");
      case core.MarketBadRoute.host:
        throw const MarketError('not_https', 'The Marketplace is reached over https only.');
      case core.MarketBadRoute.number:
        throw const MarketError('bad_request', 'That is not a screenshot number.');
      case null:
        break;
    }
    final bytes = body == null ? null : utf8.encode(jsonEncode(body));
    final who = switch (start.role) {
      core.MarketRole.open => null,
      core.MarketRole.submitting => _submitting,
      core.MarketRole.reporting => _reporting,
      core.MarketRole.reviewing => _reviewing,
    };
    final by = signer ?? this.signer;
    String? proof;
    if (who != null) {
      if (by == null) throw MarketError('no_identity', who);
      if (start.proof) {
        try {
          proof = await reviewer!.proof(by, _now());
        } on WalletError catch (e) {
          throw MarketError('review_denied', e.message);
        }
      }
    }
    final at = who == null ? 0 : (_last = core.marketTime(_now().millisecondsSinceEpoch, _last));
    final ask = await core.marketRequest(
      op: op,
      hub: hubUrl,
      id: id,
      number: number,
      body: bytes,
      mark: mark,
      signer: (key: by?.publicKey ?? Uint8List(0), time: at, proof: proof),
    );
    if (ask == null) throw const MarketError('bad_request', 'That name cannot be sent to the Marketplace.');
    final headers = {for (final one in ask.headers) one.key: one.value};
    if (ask.sign case final words?) {
      if (by == null) throw MarketError('no_identity', who ?? _submitting);
      headers[start.signature] = base64Encode(await by.sign(utf8.encode(words)));
    }
    final ({int status, Map<String, String> headers, Uint8List body}) r;
    try {
      r = await _transport(ask.method, Uri.parse(ask.url), headers, bytes ?? const [], most: ask.most).timeout(Duration(seconds: ask.wait));
    } on MarketError {
      rethrow;
    } catch (_) {
      throw const MarketError('unreachable', _unreachable);
    }
    final response = await core.marketResponse(op: op, status: r.status, body: r.body, review: reviewer != null);
    final no = response.failure;
    if (no == null) {
      final said = response.said;
      return (same: response.same, said: said == null ? null : jsonDecode(said) as Map, headers: r.headers, body: r.body);
    }
    if (!no.relay) {
      switch (no.code) {
        case 'too_large':
          throw _tooLarge;
        case 'review_denied':
          throw MarketError(no.code, 'Reopen Admin with a Team Uplink wallet.', status: no.status);
        default:
          throw MarketError(no.code, _unreachable, status: no.status);
      }
    }
    final issues = [for (final issue in jsonDecode(no.issues) as List) PackIssue.fromJson(issue as Map)];
    throw MarketError(no.code, no.words.isEmpty ? 'The Marketplace said no.' : no.words, status: no.status, issues: issues);
  }

  static Future<({int status, Map<String, String> headers, Uint8List body})> _http(
    String method,
    Uri url,
    Map<String, String> headers,
    List<int> body, {
    required int most,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.openUrl(method, url);
      headers.forEach(req.headers.set);
      if (body.isNotEmpty) {
        req.contentLength = body.length;
        req.add(body);
      }
      final res = await req.close();
      if (res.contentLength > most) throw _tooLarge;
      final read = BytesBuilder(copy: false);
      await for (final piece in res) {
        read.add(piece);
        if (read.length > most) throw _tooLarge;
      }
      final got = <String, String>{};
      res.headers.forEach((name, values) => got[name.toLowerCase()] = values.join(','));
      return (status: res.statusCode, headers: got, body: read.takeBytes());
    } finally {
      client.close(force: true);
    }
  }
}
