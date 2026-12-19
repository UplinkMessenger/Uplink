/// The relay's side of moving Stardust to the chain and back (relay/lib/stardust_bridge.dart; Matt, 2026-12-08: "merge
/// the deposit withdraw flow work as well"): linking the built-in wallet, asking for a voucher to withdraw with, and a
/// code to deposit with. The chain's side, claiming the voucher and sending tokens with the code, is the built-in
/// wallet's (lib/wallet/own_wallet.dart, [OwnWallet.quoteCall]); lib/ui/wallet/stardust_move.dart joins the two.
///
/// Each route is a POST of a small JSON body, signed by the account's hub key under `ghost-stardust v1`, as the souls
/// routes are (lib/souls/souls_send.dart), at the relay where the account's Stardust is kept: the box from any of
/// Uplink's relays, or in a browser the page's own relay ([sharedHubHere], lib/net/official_relays.dart).
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../l10n/words.dart';
import '../net/crypto.dart';
import '../net/hub_carrier.dart' show NetSigner;
import '../net/net.dart';
import '../platform_info.dart';
import '../net/official_relays.dart' show sharedHubHere;
import '../souls/souls_send.dart' show SoulsTransport, SoulsApi;
import '../web/http.dart' show pageHttp;
import '../wallet/chains.dart' show EthAddress;
import 'stardust_chain.dart';
import 'stardust_typed.dart';
import 'stardust_voucher.dart';

/// Why the relay didn't do what was asked, in words for the person; [code] is the relay's own name for it.
class StardustMoveError implements Exception {
  const StardustMoveError(this.code, this.message);
  final String code;
  final String message;

  static StardustMoveError of(String code) => StardustMoveError(code, wordsFor(code));

  /// The words for each refusal, as the relay names them (relay/lib/stardust_bridge.dart, `words`).
  static String wordsFor(String code) => switch (code) {
    'off' => 'Stardust can\'t be moved to a wallet on this relay yet.'.t,
    'chain_only' => 'Your Stardust is in your wallet already.'.t,
    'amount' => 'Withdraw a whole number of Stardust, within the limits.'.t,
    'no_wallet' => 'Link your Uplink wallet first.'.t,
    'wallet_new' => 'Your wallet was linked recently. Stardust can be withdrawn to it a week after it was linked.'.t,
    'young' => 'Your account is too new to withdraw Stardust yet.'.t,
    'no_phone' => 'Verify your phone number to withdraw Stardust.'.t,
    'phone_new' => 'Your phone number was verified recently. Withdrawing opens a month after.'.t,
    'moved' => 'Your account moved to new keys recently. Withdrawing opens again three days after.'.t,
    'blocked' => 'Stardust can\'t be sent to that wallet.'.t,
    'day_limit' => 'That\'s all you can withdraw today.'.t,
    'month_limit' => 'That\'s all you can withdraw this month.'.t,
    'all_today' => 'Withdrawals are full for today. Try again tomorrow.'.t,
    'not_free' => 'Not enough of your Stardust can be withdrawn. Gifts stay in the app, and earnings wait 30 days.'.t,
    'paused' => 'Withdrawals are paused while something is checked. Your Stardust is safe; try again later.'.t,
    'no_name' => 'Claim a username first.'.t,
    'too_many_codes' => 'You have several deposits waiting already. Try again in an hour.'.t,
    'bad_wallet' => 'Your wallet\'s signature didn\'t check out.'.t,
    'rate_limited' => 'Too many at once. Try again in a while.'.t,
    'bad_signature' => 'The app\'s signature didn\'t check out. Make sure your clock is right, then try again.'.t,
    'no_identity' => 'Sign in to move Stardust.'.t,
    'unreachable' => 'The relay can\'t be reached right now.'.t,
    'bad_voucher' => 'The relay\'s answer wasn\'t a voucher for your wallet. Nothing was withdrawn.'.t,
    _ => 'The relay didn\'t do it.'.t,
  };

  @override
  String toString() => message;
}

/// What the relay says of this account: the wallet linked, the Stardust that may leave, and the vouchers made.
class StardustStanding {
  const StardustStanding({required this.wallet, required this.free, required this.vouchers});

  /// The linked wallet's address, lower case; null where none is.
  final String? wallet;

  /// Whole Stardust that may be withdrawn now: not gifts, not earnings younger than 30 days.
  final int free;

  /// Newest first.
  final List<({StardustVoucher voucher, int n, String state})> vouchers;

  /// The vouchers still to be claimed, before their deadline at [now].
  List<({StardustVoucher voucher, int n, String state})> open(DateTime now) => [
    for (final v in vouchers)
      if (v.state == 'open' && !v.voucher.expiredAt(now)) v,
  ];
}

/// Where the relay at [hubUrl] takes `/stardust/<what>`: its hub's address over http(s), without the `/hub`.
Uri stardustUrlFor(String hubUrl, [String? what]) {
  final u = Uri.parse(hubUrl.trim());
  final segments = [...u.pathSegments.where((s) => s.isNotEmpty)];
  if (segments.isNotEmpty && segments.last == 'hub') segments.removeLast();
  return u.replace(scheme: u.scheme == 'ws' ? 'http' : (u.scheme == 'wss' ? 'https' : u.scheme), pathSegments: [...segments, 'stardust', ?what], query: null, fragment: null);
}

/// The words a wallet signs to be linked to the Uplink id [id] at [at] (ms): the relay's `linkWords`.
String stardustLinkWords(String address, String id, int at) => 'Uplink Stardust: link ${address.toLowerCase()} to $id at $at';

class StardustBridgeApi {
  StardustBridgeApi({required this.hubUrl, required this.signer, SoulsTransport? transport, DateTime Function()? now, math.Random? random})
    : _transport = transport ?? (PlatformInfo.isWeb ? pageHttp : SoulsApi.http),
      _now = now ?? DateTime.now,
      _random = random ?? math.Random.secure();

  /// The relay where this account's Stardust is kept, signed with its hub key.
  factory StardustBridgeApi.live() {
    final hub = Net.instance.hub;
    return StardustBridgeApi(hubUrl: sharedHubHere(hub?.url ?? Net.instance.hubUrl), signer: hub?.signer);
  }

  final String hubUrl;
  final NetSigner? signer;
  final SoulsTransport _transport;
  final DateTime Function() _now;
  final math.Random _random;
  int _last = 0;

  /// This account's Uplink id; '' signed out.
  String get me => signer?.id ?? '';

  /// The wallet linked, the Stardust free to leave, and the vouchers.
  Future<StardustStanding> standing() async {
    final j = await _ask('list', {});
    final wallet = j['wallet'], free = j['free'], list = j['vouchers'];
    return StardustStanding(
      wallet: wallet is String ? wallet.toLowerCase() : null,
      free: free is int ? free : 0,
      vouchers: [
        if (list is List)
          for (final v in list)
            if (v is Map && StardustVoucher.fromJson(v) != null && v['n'] is int)
              (voucher: StardustVoucher.fromJson(v)!, n: v['n'] as int, state: v['state'] is String ? v['state'] as String : 'open'),
      ],
    );
  }

  /// Links [address] to this account with [signText], the wallet's personal_sign: when it may be withdrawn to (ms).
  Future<int> link(String address, String Function(String text) signText) async => (await linkWith(address, signText)).ready;

  /// [link], with what the relay moved to the wallet as it linked (Stardust v2: the account's kept Stardust, minted
  /// to it at once).
  Future<({int ready, int moved})> linkWith(String address, String Function(String text) signText) async {
    final at = _now().millisecondsSinceEpoch;
    final sig = signText(stardustLinkWords(address, me, at));
    final j = await _ask('wallet', {'address': address, 'at': at, 'sig': sig});
    final ready = j['ready'], moved = j['moved'];
    return (ready: ready is int ? ready : at, moved: moved is int && moved > 0 ? moved : 0);
  }

  /// A voucher for [n] whole Stardust to the linked wallet [to], checked to be that: taken from this account's free
  /// Stardust there and then, and given back by the relay if it is never claimed.
  Future<StardustVoucher> withdraw(int n, {required String to}) async {
    final ask = NetCrypto.hex(Uint8List.fromList([for (var i = 0; i < 16; i++) _random.nextInt(256)]));
    final j = await _ask('withdraw', {'n': n, 'ask': ask});
    final v = StardustVoucher.fromJson(j['voucher']);
    if (v == null || v.whole != BigInt.from(n)) throw StardustMoveError.of('bad_voucher');
    await checked(v, to: to);
    return v;
  }

  /// [v], once it holds for claiming from [to]: for the bridge the app knows, signed by the bridge's signer (as the
  /// relay's `GET /stardust` says it is; the bridge itself refuses any other), paying [to], whole, and not past its
  /// time. Throws `bad_voucher` where it doesn't.
  Future<StardustVoucher> checked(StardustVoucher v, {required String to}) async {
    final signer = await bridgeSigner();
    final problem = v.problemFor(chain: StardustChain.monadTestnet, signer: signer, wallet: to, now: _now());
    if (problem != null) throw StardustMoveError.of('bad_voucher');
    return v;
  }

  String? _signer;

  /// The bridge's signer, from the relay's `GET /stardust`; asked once.
  Future<String> bridgeSigner() async {
    final had = _signer;
    if (had != null) return had;
    final j = await _read();
    if (j == null || j['on'] != true) throw StardustMoveError.of(j != null && j['paused'] == true ? 'paused' : 'off');
    final s = j['signer'];
    if (s is! String || !RegExp(r'^0x[0-9a-fA-F]{40}$').hasMatch(s)) throw StardustMoveError.of('off');
    return _signer = s;
  }

  StardustV2Info? _v2;
  bool _v2Read = false;

  /// Stardust v2's contracts, as the relay's `GET /stardust` names them under `v2`: null where it says no `v2`, so the
  /// chain is not yet the only ledger there. Asked once; throws `unreachable` where the relay couldn't be asked.
  Future<StardustV2Info?> v2() async {
    if (_v2Read) return _v2;
    final j = await _read();
    _v2Read = true;
    return _v2 = j == null ? null : StardustV2Info.fromJson(j['v2']);
  }

  /// The relay's `GET /stardust`, read; null where it answered something that isn't it.
  Future<Map?> _read() async {
    final ({int status, Map<String, String> headers, Uint8List body}) r;
    try {
      r = await _transport('GET', stardustUrlFor(hubUrl), const {}, const [], most: 16 * 1024).timeout(const Duration(seconds: 20));
    } catch (_) {
      throw StardustMoveError.of('unreachable');
    }
    try {
      final j = jsonDecode(utf8.decode(r.body));
      return j is Map ? j : null;
    } catch (_) {
      return null;
    }
  }

  // --- Stardust v2: spending and sending by signature (the relay pays the network's fee) ------------------------------

  /// Asks the relay for a spend or a send: [what] is `{"kind":"shop","item":…}`, `{"kind":"vpn","gb":…,"id":…}` or
  /// `{"kind":"send","to":…,"n":…,"id":…}`. Its answer: what to sign, unchecked ([StardustAsk.typed] is checked by
  /// whoever signs it). Throws a [StardustMoveError] with the relay's code where it refused.
  Future<StardustAsk> spend(Map<String, Object?> what) async {
    final j = await _ask('spend', what);
    final ask = StardustAsk.fromJson(j);
    if (ask == null) throw StardustMoveError.of('bad_ask');
    return ask;
  }

  /// Hands the relay [sig], the wallet's signature over [ask]'s typed data: its state ("sent") and the transaction.
  Future<({String state, String? tx})> sign(String ask, String sig) async {
    final j = await _ask('sign', {'ask': ask, 'sig': sig});
    return (state: j['state'] is String ? j['state'] as String : 'sent', tx: j['tx'] is String ? j['tx'] as String : null);
  }

  /// Where [ask] has got to: "asked", "sent", "done" or "failed", with its transaction once there is one.
  Future<({String state, String? tx})> spent(String ask) async {
    final j = await _ask('spent', {'ask': ask});
    return (state: j['state'] is String ? j['state'] as String : 'sent', tx: j['tx'] is String ? j['tx'] as String : null);
  }

  /// A one-time code to deposit with: what `sendToApp` is called with, so the relay knows whose it is.
  /// What the souls message would say to this account on the relay where its Stardust is kept (`POST /stardust/souls`):
  /// `n`, `special`, `owned`, `show`, `locked` and `chain`, as handles.dart says them. Throws a [StardustMoveError]
  /// where it can't be asked.
  Future<Map<String, dynamic>> souls() async => (await _ask('souls', {})).cast<String, dynamic>();

  Future<({List<int> code, int until})> code() async {
    final j = await _ask('code', {});
    final code = j['code'], until = j['until'];
    if (code is! String || !RegExp(r'^0x[0-9a-fA-F]{64}$').hasMatch(code)) throw StardustMoveError.of('unreachable');
    return (code: NetCrypto.unhex(code.substring(2)), until: until is int ? until : 0);
  }

  // --- tips and paid first messages (relay/lib/stardust_hold.dart) -----------------------------------------------------

  /// The tips asked by their ids that were paid (`GET /stardust/tips?id=`, at most 50 at a time); a tip missing from
  /// the answer was never paid.
  Future<Map<String, StardustTipPaid>> tipsPaid(List<String> ids) async {
    final out = <String, StardustTipPaid>{};
    for (var i = 0; i < ids.length; i += 50) {
      final part = ids.sublist(i, math.min(ids.length, i + 50));
      final j = await _get(['tips'], {'id': part.join(',')});
      final by = j?['byId'];
      if (by is! Map) continue;
      by.forEach((id, t) {
        if (id is String && t is Map && t['from'] is String && t['to'] is String && t['n'] is int) out[id] = StardustTipPaid(id: id, from: t['from'] as String, to: t['to'] as String, n: t['n'] as int, m: t['m'] is String ? t['m'] as String : null);
      });
    }
    return out;
  }

  /// What [id] asks of a stranger for a first message to reach them: 0 where nothing.
  Future<int> dmPriceOf(String id) async {
    final n = (await _get(['dm-price', id], const {}))?['n'];
    return n is int ? n : 0;
  }

  /// An introduction grants messaging access. A missing price or a failed
  /// lookup cannot count as permission to start a free conversation.
  Future<bool> allowsUnpaidDm(String id) async {
    final n = (await _get(['dm-price', id], const {}))?['n'];
    if (n is! int) throw StardustMoveError.of('unreachable');
    return n == 0;
  }

  /// Sets this account's price for a stranger's first message (0: off): the price now.
  Future<int> setDmPrice(int n) async {
    final j = await _ask('dm-price', {'n': n});
    return j['n'] is int ? j['n'] as int : n;
  }

  /// A paid first message this account sent or was sent ([op] `look`), or the receiver's word on it: `answer` (back to
  /// its payer) or `keep` (blocked or spam: theirs).
  Future<StardustDm> dm(String op, String id) async {
    final d = StardustDm.fromJson(await _ask('dm', {'op': op, 'id': id}));
    if (d == null) throw StardustMoveError.of('refused');
    return d;
  }

  /// `GET /stardust/<path>?<query>`, read; null where it answered something that isn't it.
  Future<Map?> _get(List<String> path, Map<String, String> query) async {
    final base = stardustUrlFor(hubUrl);
    final url = base.replace(pathSegments: [...base.pathSegments, ...path], queryParameters: query.isEmpty ? null : query);
    final ({int status, Map<String, String> headers, Uint8List body}) r;
    try {
      r = await _transport('GET', url, const {}, const [], most: 64 * 1024).timeout(const Duration(seconds: 20));
    } catch (_) {
      throw StardustMoveError.of('unreachable');
    }
    try {
      final j = jsonDecode(utf8.decode(r.body));
      return j is Map && j['ok'] == true ? j : null;
    } catch (_) {
      return null;
    }
  }

  Future<Map> _ask(String what, Map<String, Object?> body) async {
    final by = signer;
    if (by == null) throw StardustMoveError.of('no_identity');
    final url = stardustUrlFor(hubUrl, what);
    final bytes = utf8.encode(jsonEncode(body));
    final time = _last = math.max(_now().millisecondsSinceEpoch, _last + 1);
    final ({int status, Map<String, String> headers, Uint8List body}) r;
    try {
      final sig = await by.sign(utf8.encode('ghost-stardust v1\nPOST\n${url.path}\n$time\n${NetCrypto.hex(NetCrypto.sha256(bytes))}'));
      r = await _transport(
        'POST',
        url,
        {'content-type': 'application/json; charset=utf-8', 'x-ghost-key': base64Encode(by.publicKey), 'x-ghost-time': '$time', 'x-ghost-sig': base64Encode(sig)},
        bytes,
        most: 64 * 1024,
      ).timeout(const Duration(seconds: 20));
    } catch (_) {
      throw StardustMoveError.of('unreachable');
    }
    Object? j;
    try {
      j = jsonDecode(utf8.decode(r.body));
    } catch (_) {
      j = null;
    }
    // A relay without the bridge, or one in front of it that doesn't pass it on.
    if (j is! Map || j['ok'] is! bool) throw StardustMoveError.of(r.status >= 500 ? 'unreachable' : 'off');
    if (j['ok'] == true && r.status == 200) return j;
    final code = j['error'] ?? j['err'];
    throw StardustMoveError.of(code is String ? code : 'refused');
  }
}

/// Stardust v2's contracts, as `GET /stardust` names them (`"v2": {chain, token, bridge, spender, deep}`).
class StardustV2Info {
  const StardustV2Info({required this.chain, required this.token, this.bridge, this.spender, this.deep, this.hold});
  final int chain;

  /// Tips and paid first messages, where the relay takes them (`hold`; relay/lib/stardust_hold.dart).
  final StardustHoldInfo? hold;

  /// Checksummed.
  final String token;
  final String? bridge, spender;

  /// How many blocks behind the chain's head the relay reads, taking a block that deep as final (its confirmation
  /// depth, GHOST_STARDUST_DEEP, 3 by default), where the relay says.
  final int? deep;

  static StardustV2Info? fromJson(Object? j) {
    if (j is! Map) return null;
    final chain = j['chain'], token = j['token'] is String ? EthAddress.tidy(j['token'] as String) : null;
    if (chain is! int || token == null) return null;
    String? address(Object? s) => s is String ? EthAddress.tidy(s) : null;
    return StardustV2Info(chain: chain, token: token, bridge: address(j['bridge']), spender: address(j['spender']), deep: j['deep'] is int ? j['deep'] as int : null, hold: StardustHoldInfo.fromJson(j['hold']));
  }

  /// The chain with these contracts, for its explorer's pages.
  StardustChain get onChain => stardustChainWith(token: token, bridge: bridge);
}

/// The relay's hold wallet for tips and paid first messages (GMFB-161; docs/tips_and_pay_to_dm.md), as `GET /stardust`
/// says it under `v2.hold`: where a tip or a stranger's payment is signed to, what Uplink takes of it, and the limits.
class StardustHoldInfo {
  const StardustHoldInfo({required this.wallet, required this.feeBps, required this.refundDays, required this.tipMin, required this.tipMax, required this.dmMin, required this.dmMax});

  /// Checksummed.
  final String wallet;

  /// Uplink's share, in hundredths of a percent (500: 5%), and the days a paid first message waits for its answer.
  final int feeBps, refundDays;
  final int tipMin, tipMax, dmMin, dmMax;

  /// What of [n] reaches the one it is for, after Uplink's share.
  int afterFee(int n) => n - n * feeBps ~/ 10000;

  static StardustHoldInfo? fromJson(Object? j) {
    if (j is! Map || j['off'] == true) return null;
    final wallet = j['wallet'] is String ? EthAddress.tidy(j['wallet'] as String) : null;
    final fee = j['feeBps'], days = j['refundDays'], tip = j['tip'], dm = j['dm'];
    bool pair(Object? p) => p is List && p.length == 2 && p[0] is int && p[1] is int && (p[0] as int) > 0 && (p[0] as int) <= (p[1] as int);
    if (wallet == null || fee is! int || fee < 0 || fee > 1000 || days is! int || !pair(tip) || !pair(dm)) return null;
    return StardustHoldInfo(wallet: wallet, feeBps: fee, refundDays: days, tipMin: (tip as List)[0] as int, tipMax: tip[1] as int, dmMin: (dm as List)[0] as int, dmMax: dm[1] as int);
  }
}

/// A paid first message as the relay holds it: from and to (Uplink ids), how much, and where it stands ("held",
/// "refunded" or "kept"); [until], ms, when it goes back unanswered.
class StardustDm {
  const StardustDm({required this.id, required this.from, required this.to, required this.n, required this.state, required this.until});
  final String id, from, to, state;
  final int n, until;

  bool get held => state == 'held';

  static StardustDm? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], from = j['from'], to = j['to'], n = j['n'], state = j['state'], until = j['until'];
    if (id is! String || from is! String || to is! String || n is! int || state is! String || until is! int) return null;
    return StardustDm(id: id, from: from, to: to, n: n, state: state, until: until);
  }
}

/// A tip the relay says was paid: who, to whom, how much, and the hash of what it was for ([m]: the message in a
/// space, the chat in a chat by username; lib/stardust/tips.dart).
class StardustTipPaid {
  const StardustTipPaid({required this.id, required this.from, required this.to, required this.n, this.m});
  final String id, from, to;
  final int n;
  final String? m;
}

/// The relay's answer to `POST /stardust/spend`: its name for the asking, the price in whole Stardust, what it is in a
/// few words, and the typed data to sign.
class StardustAsk {
  const StardustAsk({required this.ask, required this.n, required this.says, required this.typed});
  final String ask;
  final int n;
  final String says;
  final StardustTyped typed;

  static StardustAsk? fromJson(Map j) {
    final ask = j['ask'], n = j['n'], says = j['says'];
    final typed = StardustTyped.fromJson(j['typed']);
    if (ask is! String || !RegExp(r'^[0-9a-f]{32}$').hasMatch(ask) || n is! int || typed == null) return null;
    return StardustAsk(ask: ask, n: n, says: says is String ? says : '', typed: typed);
  }
}
