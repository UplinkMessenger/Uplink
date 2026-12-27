/// Souls sent to a friend from a chat with them (GMFB-39, "Payments between friends": "Send or request money in a
/// chat"). Souls are the app's points (lib/ui/people/souls.dart) and nothing else:
/// some of yours become a friend's, and a card in the conversation says so.
///
/// Three parts, none of them drawn here (the page and the card are lib/ui/people/souls_send.dart):
///
/// - [SoulsApi]: the relay's two routes (services/relay/lib/souls_send.dart), signed with this account's hub key as feedback
///   is. `send` moves the souls and answers a receipt; `receipt` reads one back. A relay from before the routes
///   answers something that is not theirs, which is [SoulsSendError.notHere]: said plainly, nothing sent.
/// - [SoulsCard]: what the card is carried as. A message between friends is words and nothing else, kept and copied
///   to one's other devices as words, so the card is words too: a build from before this shows them as a message that
///   reads well enough ("I sent you 20 souls."), and this one draws them as a card.
/// - [SoulsReceipts]: whether a card is true. Anyone can write those words, so a card is drawn as souls sent only once
///   the relay's receipt of that name agrees with it: the same number, from the one who wrote the message, to the
///   other. The device that sent them has the receipt from the sending itself; every other asks the relay once and
///   keeps the answer.
library;

import 'dart:async';
import 'package:uplink_core/uplink_core.dart' as core;
import '../app_core.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../app_state.dart';
import '../net/hub_carrier.dart';
import '../net/net.dart';
import '../net/official_relays.dart' show sharedHubHere;
import '../platform_info.dart';
import '../web/http.dart' show pageHttp;

/// The most souls one sending moves, as the relay has it (Handles.sendAtOnce), and the longest note that goes with it.
const soulsAtOnce = 100;
const soulsNoteMost = 80;

/// "1 stardust", "20 stardust" (souls until 2026-11-30).
String soulsWords(int n) => '$n stardust';

/// A sending as its card is carried in a conversation: how many, the note that went with them ('' for none), and the
/// name of the relay's receipt for it.
class SoulsCard {
  const SoulsCard({required this.souls, required this.id, this.note = ''});
  final int souls;
  final String note;
  final String id;

  static String tidyNote(String note) => core.giftNote(note);
  String get words => core.giftWords((count: souls, id: id, note: note)) ?? '';
  static SoulsCard? of(String body) => switch (core.giftRead(body)) {
    final card? => SoulsCard(souls: card.count, id: card.id, note: card.note),
    _ => null,
  };
  static String preview(String text) => core.giftPreview(text);
  static String newId() => core.tipId();
}

/// The relay's receipt for a sending: its name, when, from whom, to whom (Uplink ids), and how many.
class SoulsReceipt {
  const SoulsReceipt({required this.id, required this.at, required this.from, required this.to, required this.souls});
  final String id;
  final int at;
  final String from;
  final String to;
  final int souls;

  core.GiftReceipt get _wire => (id: id, at: at, from: from, to: to, souls: souls);
  static SoulsReceipt _read(core.GiftReceipt r) => SoulsReceipt(id: r.id, at: r.at, from: r.from, to: r.to, souls: r.souls);
  static SoulsReceipt? of(Object? j) {
    try {
      final r = core.giftReceipt(jsonEncode(j));
      return r == null ? null : _read(r);
    } on JsonUnsupportedObjectError {
      return null;
    }
  }

  bool agrees(SoulsCard card, {required String from, required String to}) =>
      core.giftAgrees((id: card.id, count: card.souls, from: from, to: to), _wire);
}

/// Why souls weren't sent, or a receipt not read: the relay's own code with its words, or one of this app's
/// ([notHere], 'unreachable', 'no_identity').
class SoulsSendError implements Exception {
  const SoulsSendError(this.code, this.message);
  final String code;
  final String message;

  /// The relay has no such route: one from before souls could be sent.
  static const notHere = SoulsSendError('not_here', 'Sending stardust isn\'t available yet. Try again later.');
  static const unreachable = SoulsSendError('unreachable', 'Couldn\'t reach the relay. Check your connection and try again.');
  static const noIdentity = SoulsSendError('no_identity', 'Sign in first, then send stardust.');

  @override
  String toString() => message;
}

/// One request to the relay: dart:io's HttpClient, the page's own fetch in a browser, or a test's.
typedef SoulsTransport = Future<({int status, Map<String, String> headers, Uint8List body})> Function(String method, Uri url, Map<String, String> headers, List<int> body, {required int most});

/// Where the relay at [hubUrl] takes `/souls/<what>`: its hub's address over http(s), without the `/hub`.
Uri soulsUrlFor(String hubUrl, String what) {
  final u = Uri.parse(hubUrl.trim());
  final route = core.giftRoute(scheme: u.scheme, parts: u.pathSegments, action: what);
  return u.replace(scheme: route.scheme, pathSegments: route.parts, query: null, fragment: null);
}

/// The relay's routes for sending souls (services/relay/lib/souls_send.dart), signed by [signer].
class SoulsApi {
  SoulsApi({required this.hubUrl, required this.signer, SoulsTransport? transport, DateTime Function()? now})
      : _transport = transport ?? (PlatformInfo.isWeb ? pageHttp : _http),
        _now = now ?? DateTime.now;

  /// The relay where this account's souls are kept (the box, on any of Uplink's relays; a page's own: [sharedHubHere]), signed with its hub key.
  factory SoulsApi.live() {
    final hub = Net.instance.hub;
    return SoulsApi(hubUrl: sharedHubHere(hub?.url ?? Net.instance.hubUrl), signer: hub?.signer);
  }

  final String hubUrl;
  final NetSigner? signer;
  final SoulsTransport _transport;
  final DateTime Function() _now;

  /// This account's Uplink id, which the relay keeps its souls under; '' signed out.
  String get me => signer?.id ?? '';

  /// The last signed time sent: two requests in one millisecond would replay each other.
  int _last = 0;

  /// Sends [souls] to the Uplink id [to] under the name [id] ([SoulsCard.newId]): the relay's receipt, and this
  /// account's souls after. Safe to ask again with the same [id]: the relay answers the first receipt and moves
  /// nothing more. Throws a [SoulsSendError] where nothing was sent, or (unreachable) where it can't be known.
  Future<({SoulsReceipt receipt, int n})> send({required String to, required int souls, required String id}) async {
    final answer = await _ask('send', id, to: to, count: souls);
    return (receipt: SoulsReceipt._read(answer.receipt!), n: answer.balance!);
  }

  Future<SoulsReceipt?> receipt(String id) async {
    final proof = (await _ask('receipt', id)).receipt;
    return proof == null ? null : SoulsReceipt._read(proof);
  }

  Future<core.GiftAnswer> _ask(String what, String id, {String? to, int count = 0}) async {
    final by = signer;
    if (by == null) throw SoulsSendError.noIdentity;
    final url = soulsUrlFor(hubUrl, what);
    final request = core.giftRequest(path: url.path, id: id, to: to, count: count, now: _now().millisecondsSinceEpoch, previous: _last);
    _last = request.time;
    final limits = core.stardustRead(url.path);
    final ({int status, Map<String, String> headers, Uint8List body}) r;
    try {
      final sig = await by.sign(request.words);
      final headers = core.feedbackHeaders(key: by.publicKey, time: request.time, signature: Uint8List.fromList(sig));
      r = await _transport('POST', url, (jsonDecode(headers) as Map).cast<String, String>(), request.body, most: limits.most)
          .timeout(Duration(milliseconds: limits.ms));
    } catch (_) {
      throw SoulsSendError.unreachable;
    }
    final answer = core.giftAnswer(status: r.status, body: r.body, expected: to == null ? null : (id: id, count: count, from: me, to: to));
    if (answer.error case final error?) {
      if (answer.local) throw error == 'unreachable' ? SoulsSendError.unreachable : SoulsSendError.notHere;
      throw SoulsSendError(error, answer.message ?? "The relay didn't send them.");
    }
    return answer;
  }

  /// [_http], for the relay's other signed routes (lib/stardust/stardust_bridge_api.dart).
  static const SoulsTransport http = _http;

  /// The app's own way to the relay: 15 s to connect, the answer read no further than [most].
  static Future<({int status, Map<String, String> headers, Uint8List body})> _http(String method, Uri url, Map<String, String> headers, List<int> body, {required int most}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.openUrl(method, url);
      headers.forEach(req.headers.set);
      req.contentLength = body.length;
      req.add(body);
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

/// Where a card stands: [confirmed] (the relay's receipt agrees with it), [refused] (the relay has no such receipt
/// for these two people, or it says something else), or [unknown] (not asked yet, or the relay couldn't be asked).
typedef SoulsCardState = core.GiftState;

/// Which cards are true ([SoulsReceipt.agrees]). Receipts that agreed are kept with the app's choices, so a card is
/// asked about once on each device; a refusal is kept until the app closes; a relay that couldn't be asked is asked
/// again after the retry interval.
class SoulsReceipts extends ChangeNotifier {
  SoulsReceipts({AppState? app, DateTime Function()? now})
      : _app = app,
        _now = now ?? DateTime.now;

  static SoulsReceipts instance = SoulsReceipts();

  AppState? _app;
  final DateTime Function() _now;

  /// Where what is confirmed is kept ('souls_receipts'): given by the first card drawn.
  void attach(AppState app) {
    if (identical(_app, app)) return;
    _app = app;
    _kept = null;
    _checked.clear();
    _failed.clear();
    _refused.clear();
    _asking.clear();
    _running = AppCore.of(app);
  }

  AppCore? _running;
  final _checked = <(String, int, String, String), core.GiftState>{};

  String? _kept;
  String get _record => _kept ??= _app?.choice('souls_receipts', '{}') ?? '{}';
  final _refused = <core.GiftClaim>{};
  final _failed = <core.GiftClaim, int>{};
  final _asking = <core.GiftClaim>{};

  core.GiftLookup _lookup(core.GiftClaim claim) => core.giftLookup(
    kept: _record, claim: claim, refused: _refused.contains(claim), asking: _asking.contains(claim),
    failed: _failed[claim], now: _now().microsecondsSinceEpoch,
  );

  void keep(SoulsReceipt r) {
    final next = core.giftKeep(_record, r._wire);
    if (next == null) return;
    _kept = next;
    _app?.set('souls_receipts', next);
    _refused.remove((id: r.id, count: r.souls, from: r.from, to: r.to));
    notifyListeners();
  }

  SoulsCardState stateOf(SoulsCard card, {required String from, required String to}) {
    if (_running != null) {
      return _checked[(card.id, card.souls, from, to)] ?? core.giftSaved(kept: _app?.choice('souls_receipts', '') ?? '', id: card.id, count: card.souls, from: from, to: to);
    }
    return _lookup((id: card.id, count: card.souls, from: from, to: to)).state;
  }

  /// Asks the relay about [card] where that isn't known yet: true once it is confirmed. One asking at a time for a
  /// card, and not again within the retry interval of one that couldn't be asked.
  Future<bool> check(SoulsCard card, {required String from, required String to, SoulsApi? api}) async {
    final seat = _running;
    if (seat != null && api == null) {
      final it = seat.core;
      await it.giftCheck(id: card.id, count: card.souls, from: from, to: to);
      final result = await it.giftStatus(id: card.id, count: card.souls, from: from, to: to).firstWhere((value) => !value.asking);
      if (_running != seat) return false;
      if (result.state != core.GiftState.unknown) {
        _checked[(card.id, card.souls, from, to)] = result.state;
        notifyListeners();
      }
      return result.state == core.GiftState.confirmed;
    }
    final claim = (id: card.id, count: card.souls, from: from, to: to);
    if (seat != null) {
      final saved = stateOf(card, from: from, to: to);
      if (saved != SoulsCardState.unknown) return saved == SoulsCardState.confirmed;
    }
    final work = _lookup(claim);
    if (!work.ask) return work.state == SoulsCardState.confirmed;
    _asking.add(claim);
    try {
      final r = await (api ?? SoulsApi.live()).receipt(card.id);
      if (seat != _running) return false;
      if (r != null && r.agrees(card, from: from, to: to)) {
        keep(r);
        return true;
      }
      // The relay answered, and not with this: the card is somebody's words and no more.
      _refused.add(claim);
      notifyListeners();
      return false;
    } on SoulsSendError {
      // Not asked: it stays unknown, and is asked again later.
      if (seat == _running) _failed[claim] = _now().microsecondsSinceEpoch;
      return false;
    } finally {
      if (seat == _running) _asking.remove(claim);
    }
  }
}
