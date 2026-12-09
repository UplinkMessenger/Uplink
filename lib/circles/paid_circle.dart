/// Paid circles (Matt, 2026-12-09: "paid circles where users can deposit crypto into a contract (for now use stardust)
/// in able to get access forever or for time gated (x tokens per days) so that traders and such can share trades with
/// users that pay to view the content"; of paying by the post: "deposit a disposable balance and each post a member
/// makes takes a fraction of stardust (for announcement based channels don't bill people for replies)"). The design is
/// docs/paid_circles.md; the contract is contracts/stardust/src/CirclePass.sol.
///
/// **Who may read is who is handed the circle's key.** A circle's words are sealed under its newest key
/// (lib/circles/circle_keys.dart), and the one gate on who is handed it, when it is made and when a device asks, is
/// Circles.mayHaveKey. In a paid circle that gate also asks [PaidAccess]: the owner, an admin, someone the owner let in
/// free ([CircleManifest.comped]), or someone whose time bought on the chain hasn't run out. Making a circle paid gives
/// it a new key; once a day its owner's or an admin's device gives it another where someone's time ran out under the
/// newest (Circles.lookRenewKeys). Someone whose time ran out keeps what they read before, as anyone put out does.
///
/// **Posts that cost** carry a receipt ([SpendReceipt]): the poster's wallet signing "I have spent `total` here, all
/// told". Every reader checks it against the poster's balance on the chain, and a post without a good one is not shown.
/// The circle's payee collects the newest receipt on the chain.
///
/// Nothing here sends a transaction: the screens do, through the built-in wallet's approval sheet.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../account/account_crypto.dart';
import '../net/crypto.dart';
import '../stardust/stardust_voucher.dart';
import '../wallet/chains.dart';
import '../wallet/rpc.dart';

/// A circle's terms, as its manifest says them (`pay`), signed with the rest of it by the owner or an admin. The
/// chain's own record (`CirclePass.termsOf`) is what money moves by; this is what the screens show, and where to look.
@immutable
class CirclePay {
  const CirclePay({required this.owner, required this.tag, required this.chain, required this.contract, required this.price, required this.periodDays, required this.postPrice});

  /// The circle owner's wallet, which set the terms on the chain (checksummed).
  final String owner;

  /// The circle's tag on the chain: 32 random bytes, "0x" and 64 hex digits, made when it first went paid, so the
  /// chain can't be read for which circle is which.
  final String tag;

  /// The chain (EIP-155) and the CirclePass there.
  final int chain;
  final String contract;

  /// For access, in the token's units; zero where access isn't sold (reading is free).
  final BigInt price;

  /// The days [price] buys; 0: [price] once, for access forever.
  final int periodDays;

  /// For each post a member makes, in the token's units; zero where posts cost nothing.
  final BigInt postPrice;

  bool get sellsAccess => price > BigInt.zero;
  bool get forever => periodDays == 0;
  bool get billsPosts => postPrice > BigInt.zero;

  Uint8List get tagBytes => NetCrypto.unhex(tag.substring(2));

  /// A fresh tag.
  static String newTag() => '0x${NetCrypto.hex(NetCrypto.randomBytes(32))}';

  Map<String, Object> toJson() => {'o': owner, 't': tag, 'c': chain, 'a': contract, 'p': price.toString(), 'd': periodDays, 'pp': postPrice.toString()};

  /// From a manifest's `pay`; null where it isn't terms this build can act on (a chain or contract it doesn't know is
  /// still read, and [PaidAccess] then finds nobody paid).
  static CirclePay? fromJson(Object? j) {
    if (j is! Map) return null;
    final o = j['o'], t = j['t'], c = j['c'], a = j['a'], d = j['d'];
    final p = j['p'] is String ? BigInt.tryParse(j['p'] as String) : null;
    final pp = j['pp'] is String ? BigInt.tryParse(j['pp'] as String) : null;
    if (o is! String || !_address.hasMatch(o) || t is! String || !_word.hasMatch(t) || c is! int || a is! String || !_address.hasMatch(a)) return null;
    if (d is! int || d < 0 || d > 36500 || p == null || p.isNegative || pp == null || pp.isNegative) return null;
    if (p > _most || pp > _most) return null;
    return CirclePay(owner: AccountCrypto.checksummed(o.substring(2)), tag: t.toLowerCase(), chain: c, contract: AccountCrypto.checksummed(a.substring(2)), price: p, periodDays: d, postPrice: pp);
  }

  CirclePay copyWith({BigInt? price, int? periodDays, BigInt? postPrice}) =>
      CirclePay(owner: owner, tag: tag, chain: chain, contract: contract, price: price ?? this.price, periodDays: periodDays ?? this.periodDays, postPrice: postPrice ?? this.postPrice);

  static final _address = RegExp(r'^0x[0-9a-fA-F]{40}$');
  static final _word = RegExp(r'^0x[0-9a-fA-F]{64}$');
  static final _most = BigInt.from(10).pow(30);

  @override
  bool operator ==(Object other) => other is CirclePay && jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// Who someone is on the chain for a circle: the Keccak-256 of the circle's tag and their Uplink id, so the chain shows
/// that a wallet paid for something, never who in Uplink.
Uint8List memberOf(String tag, String id) => keccak256([...NetCrypto.unhex(tag.substring(2)), ...utf8.encode(id)]);

/// The CirclePass's call data (the ABI's: a selector, then 32-byte words).
abstract final class PassCalls {
  static final setTerms = StardustCalls.selector('setTerms(bytes32,address,uint256,uint32,uint256)');
  static final buy = StardustCalls.selector('buy(address,bytes32,bytes32,uint256,uint256)');
  static final accessUntil = StardustCalls.selector('accessUntil(address,bytes32,bytes32)');
  static final deposit = StardustCalls.selector('deposit(address,bytes32,bytes32,uint256)');
  static final accountOf = StardustCalls.selector('accountOf(address,bytes32,bytes32)');
  static final leave = StardustCalls.selector('leave(address,bytes32,bytes32)');
  static final withdraw = StardustCalls.selector('withdraw(address,bytes32,bytes32)');
  static final collect = StardustCalls.selector('collect(address,bytes32,bytes32,uint256,bytes)');
  static final approve = StardustCalls.selector('approve(address,uint256)');
  static final allowance = StardustCalls.selector('allowance(address,address)');

  static List<int> _who(CirclePay p, String id) => [...Eip712.address(p.owner), ...Eip712.bytes32(p.tagBytes), ...Eip712.bytes32(memberOf(p.tag, id))];

  static String setTermsCall(CirclePay p, String payee) =>
      StardustCalls.hexOf([...setTerms, ...Eip712.bytes32(p.tagBytes), ...Eip712.address(payee), ...Eip712.uint(p.price), ...Eip712.uint(BigInt.from(p.periodDays)), ...Eip712.uint(p.postPrice)]);

  /// Buys [id] [periods] periods (or forever), paying at most [maxCost].
  static String buyCall(CirclePay p, String id, int periods, BigInt maxCost) =>
      StardustCalls.hexOf([...buy, ...Eip712.address(p.owner), ...Eip712.bytes32(p.tagBytes), ...Eip712.bytes32(memberOf(p.tag, id)), ...Eip712.uint(BigInt.from(periods)), ...Eip712.uint(maxCost)]);

  static String accessUntilCall(CirclePay p, String id) => StardustCalls.hexOf([...accessUntil, ..._who(p, id)]);
  static String depositCall(CirclePay p, String id, BigInt amount) => StardustCalls.hexOf([...deposit, ..._who(p, id), ...Eip712.uint(amount)]);
  static String accountOfCall(CirclePay p, String id) => StardustCalls.hexOf([...accountOf, ..._who(p, id)]);
  static String leaveCall(CirclePay p, String id) => StardustCalls.hexOf([...leave, ..._who(p, id)]);
  static String withdrawCall(CirclePay p, String id) => StardustCalls.hexOf([...withdraw, ..._who(p, id)]);

  /// Collects [r] for [id]: its `bytes` written after the five head words, at their offset.
  static String collectCall(CirclePay p, String id, SpendReceipt r) => StardustCalls.hexOf([
    ...collect,
    ..._who(p, id),
    ...Eip712.uint(r.total),
    ...Eip712.uint(BigInt.from(5 * 32)),
    ...Eip712.uint(BigInt.from(r.sig.length)),
    ...r.sig,
    ...List<int>.filled((32 - r.sig.length % 32) % 32, 0),
  ]);

  static String approveCall(String spender, BigInt amount) => StardustCalls.hexOf([...approve, ...Eip712.address(spender), ...Eip712.uint(amount)]);
  static String allowanceCall(String owner, String spender) => StardustCalls.hexOf([...allowance, ...Eip712.address(owner), ...Eip712.address(spender)]);
}

/// A member's balance for posts in a circle, as `CirclePass.accountOf` gives it.
@immutable
class PassAccount {
  const PassAccount({required this.wallet, required this.deposited, required this.collected, required this.leavingAt});
  static final none = PassAccount(wallet: _zero, deposited: BigInt.zero, collected: BigInt.zero, leavingAt: 0);
  static const _zero = '0x0000000000000000000000000000000000000000';

  final String wallet;
  final BigInt deposited;
  final BigInt collected;

  /// When the rest may be withdrawn (s); 0: not leaving.
  final int leavingAt;

  bool get open => wallet != _zero && leavingAt == 0;

  /// The four words `accountOf` answers.
  static PassAccount? fromWords(List<int> b) {
    if (b.length < 128) return null;
    BigInt word(int i) => b.sublist(i * 32, i * 32 + 32).fold(BigInt.zero, (v, x) => (v << 8) | BigInt.from(x));
    return PassAccount(wallet: AccountCrypto.checksummed(NetCrypto.hex(b.sublist(12, 32))), deposited: word(1), collected: word(2), leavingAt: word(3).toInt());
  }
}

/// A post's receipt: the poster's wallet signing `Spend(circleOwner, tag, member, total)`, EIP-712 under the domain
/// ("Uplink Circle Pass", "1", chain, contract). Travels in the post as `pr`: `{"n": "<total>", "s": "0x…130 hex"}`.
@immutable
class SpendReceipt {
  const SpendReceipt({required this.total, required this.sig});
  final BigInt total;
  final Uint8List sig;

  static const typeString = 'Spend(address circleOwner,bytes32 tag,bytes32 member,uint256 total)';
  static final typeHash = Eip712.typeHash(typeString);

  static Uint8List digest(CirclePay p, String id, BigInt total) => digestOf(p, memberOf(p.tag, id), total);

  /// As [digest], for a member already hashed: what the contract's tests and this app's share a vector by.
  static Uint8List digestOf(CirclePay p, List<int> member, BigInt total) => Eip712.digest(
    Eip712.domainSeparator(name: 'Uplink Circle Pass', version: '1', chainId: p.chain, verifyingContract: p.contract),
    Eip712.hashStruct(typeHash, [Eip712.address(p.owner), Eip712.bytes32(p.tagBytes), Eip712.bytes32(member), Eip712.uint(total)]),
  );

  /// [id]'s receipt for [total], signed with [signHash] (the built-in wallet's key over a digest).
  static SpendReceipt sign(CirclePay p, String id, BigInt total, Uint8List Function(Uint8List digest) signHash) => SpendReceipt(total: total, sig: signHash(digest(p, id, total)));

  /// The wallet that signed it for [id], or null where it is no signature the contract would take.
  String? signer(CirclePay p, String id) => Eip712.signer(digest(p, id, total), sig);

  Map<String, Object> toJson() => {'n': total.toString(), 's': '0x${NetCrypto.hex(sig)}'};

  static SpendReceipt? fromJson(Object? j) {
    if (j is! Map || j['n'] is! String || j['s'] is! String) return null;
    final n = BigInt.tryParse(j['n'] as String), s = j['s'] as String;
    if (n == null || n <= BigInt.zero || !RegExp(r'^0x[0-9a-fA-F]{130}$').hasMatch(s)) return null;
    return SpendReceipt(total: n, sig: NetCrypto.unhex(s.substring(2)));
  }
}

/// Reads who has paid, from the chain, and keeps it a while: [reads] answers at once from what it holds (null where it
/// holds nothing yet, and asks); [until] and [account] wait for the chain. Asked through the relay's /chain where the
/// app asks every chain through it (ChainRpc).
class PaidAccess extends ChangeNotifier {
  PaidAccess({Future<List<int>> Function(int chain, String to, String data)? call, int Function()? clock}) : _call = call ?? _rpcCall, clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  static PaidAccess instance = PaidAccess();

  final Future<List<int>> Function(int chain, String to, String data) _call;

  /// The time in ms: a test sets its own.
  int Function() clock;

  /// How long an answer is kept before it is asked again.
  static const keepFor = Duration(minutes: 5);

  /// `accessUntil`'s answer meaning forever.
  static final forever = (BigInt.one << 64) - BigInt.one;

  final Map<String, ({int until, int at})> _until = {};
  final Map<String, ({PassAccount account, int at})> _accounts = {};
  final Map<String, Future<Object?>> _asking = {};

  static String _key(CirclePay p, String id) => '${p.chain}:${p.contract}:${p.owner}:${p.tag}:$id';

  /// When [id]'s access to the circle ends, in seconds (`-1` forever, 0 never bought), as the chain said; asked
  /// again past [keepFor]. Throws an [RpcError] where the chain couldn't be asked and nothing was held.
  Future<int> until(CirclePay p, String id, {bool fresh = false}) async {
    final k = _key(p, id), held = _until[k];
    if (!fresh && held != null && clock() - held.at < keepFor.inMilliseconds) return held.until;
    final asked = _asking['u:$k'] ??= _call(p.chain, p.contract, PassCalls.accessUntilCall(p, id))
        .then<Object?>((b) {
          final v = b.length >= 32 ? b.sublist(0, 32).fold(BigInt.zero, (v, x) => (v << 8) | BigInt.from(x)) : BigInt.zero;
          final until = v >= forever ? -1 : v.toInt();
          final was = _until[k]?.until;
          _until[k] = (until: until, at: clock());
          if (was != until) notifyListeners();
          return until;
        })
        .whenComplete(() {
          _asking.remove('u:$k');
        });
    try {
      return (await asked) as int;
    } on Object {
      if (held != null) return held.until;
      rethrow;
    }
  }

  /// [id]'s balance for posts in the circle, as the chain said; asked again past [keepFor].
  Future<PassAccount> account(CirclePay p, String id, {bool fresh = false}) async {
    final k = _key(p, id), held = _accounts[k];
    if (!fresh && held != null && clock() - held.at < keepFor.inMilliseconds) return held.account;
    final asked = _asking['a:$k'] ??= _call(p.chain, p.contract, PassCalls.accountOfCall(p, id))
        .then<Object?>((b) {
          final a = PassAccount.fromWords(b) ?? PassAccount.none;
          _accounts[k] = (account: a, at: clock());
          notifyListeners();
          return a;
        })
        .whenComplete(() {
          _asking.remove('a:$k');
        });
    try {
      return (await asked) as PassAccount;
    } on Object {
      if (held != null) return held.account;
      rethrow;
    }
  }

  /// Whether [id]'s bought time covers now, from what is held; null where nothing is held yet (it is asked, and
  /// listeners told when it comes). True where the circle sells no access.
  bool? reads(CirclePay p, String id) {
    if (!p.sellsAccess) return true;
    final held = _until[_key(p, id)];
    if (held == null || clock() - held.at >= keepFor.inMilliseconds) unawaited(until(p, id).then((_) {}, onError: (_) {}));
    if (held == null) return null;
    return held.until == -1 || held.until * 1000 > clock();
  }

  /// What is held of [id]'s access without asking: for the daily look at whose time ran out.
  int? heldUntil(CirclePay p, String id) => _until[_key(p, id)]?.until;

  /// The account held for [id] without asking, or null.
  PassAccount? heldAccount(CirclePay p, String id) => _accounts[_key(p, id)]?.account;

  /// For a test: an answer as if the chain gave it.
  @visibleForTesting
  void hold(CirclePay p, String id, {int? until, PassAccount? account}) {
    final k = _key(p, id);
    if (until != null) _until[k] = (until: until, at: clock());
    if (account != null) _accounts[k] = (account: account, at: clock());
    notifyListeners();
  }

  void forget() {
    _until.clear();
    _accounts.clear();
  }

  static Future<List<int>> _rpcCall(int chain, String to, String data) async {
    final c = chain == OwnChain.chain.id ? OwnChain.chain : null;
    if (c == null) throw RpcError('No chain $chain here.');
    final r = await ChainRpc.of(c).call('eth_call', [
      {'to': to, 'data': data},
      'latest',
    ]);
    if (r is! String || !r.startsWith('0x')) throw RpcError('${c.name} didn\'t answer.');
    return NetCrypto.unhex(r.substring(2).length.isOdd ? '0${r.substring(2)}' : r.substring(2));
  }
}

/// Posts that cost, in every paid circle: the totals this identity has signed for (so the next is higher, across
/// restarts), and the totals each poster's receipts said (so one receipt pays for one post).
class PaidPosts {
  PaidPosts({PaidAccess? access}) : access = access ?? PaidAccess.instance;

  static PaidPosts instance = PaidPosts();

  final PaidAccess access;

  /// The highest total signed, or seen signed by this identity, by circle tag.
  final Map<String, BigInt> _spent = {};

  /// The totals seen in each circle by poster, each with the post it paid for.
  final Map<String, Map<String, Map<BigInt, String>>> _seen = {};

  /// Told each time [_spent] changes, to keep it.
  void Function(Map<String, String> spent)? onSpent;

  void load(Map<String, String> kept) {
    for (final e in kept.entries) {
      final n = BigInt.tryParse(e.value);
      if (n != null) _spent[e.key] = n;
    }
  }

  BigInt spent(CirclePay p) => _spent[p.tag] ?? BigInt.zero;

  /// What [me] has left to post with, from the account held (null: none held yet; it is asked).
  BigInt? left(CirclePay p, String me) {
    final a = access.heldAccount(p, me);
    if (a == null) {
      unawaited(access.account(p, me).then((_) {}, onError: (_) {}));
      return null;
    }
    if (!a.open) return BigInt.zero;
    final used = spent(p) > a.collected ? spent(p) : a.collected;
    final rest = a.deposited - used;
    return rest.isNegative ? BigInt.zero : rest;
  }

  /// Whether [me] may post once more: their balance holds a post's price.
  bool mayPost(CirclePay p, String me) => (left(p, me) ?? BigInt.zero) >= p.postPrice;

  /// The receipt for [me]'s next post, signed with [signHash], and counted as spent; null where the balance doesn't
  /// hold it.
  SpendReceipt? next(CirclePay p, String me, Uint8List Function(Uint8List digest) signHash) {
    if (!mayPost(p, me)) return null;
    final a = access.heldAccount(p, me)!;
    final from = spent(p) > a.collected ? spent(p) : a.collected;
    final total = from + p.postPrice;
    final r = SpendReceipt.sign(p, me, total, signHash);
    _spent[p.tag] = total;
    onSpent?.call({for (final e in _spent.entries) e.key: e.value.toString()});
    return r;
  }

  /// Whether [r], on the post [postId] by [from], pays for it: a whole number of posts, signed by the wallet that holds
  /// [from]'s balance, within what is deposited, while it isn't leaving, and not a total already paying for another
  /// post. Waits for the chain where nothing is held. [me] (this identity) learns from its own posts how far it got.
  Future<bool> pays(CirclePay p, String from, String postId, SpendReceipt? r, {String? me}) async {
    if (!p.billsPosts) return true;
    if (r == null || r.total <= BigInt.zero || r.total % p.postPrice != BigInt.zero) return false;
    final PassAccount a;
    try {
      a = await access.account(p, from);
    } on Object {
      return false;
    }
    if (!a.open || r.total > a.deposited) return false;
    final by = r.signer(p, from);
    if (by == null || by.toLowerCase() != a.wallet.toLowerCase()) return false;
    final seen = (_seen[p.tag] ??= {})[from] ??= {};
    final had = seen[r.total];
    if (had != null && had != postId) return false;
    seen[r.total] = postId;
    if (from == me && r.total > spent(p)) {
      _spent[p.tag] = r.total;
      onSpent?.call({for (final e in _spent.entries) e.key: e.value.toString()});
    }
    return true;
  }
}
