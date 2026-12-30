/// Stardust, as the core has it (native/core/src/money/stardust): linking the built-in wallet to the account, spending
/// from it with the relay paying the network's fee, and, where the relay itself still counts Stardust, moving it to the
/// wallet and back. Said here are the words for what went wrong.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_core/uplink_core.dart' show StardustOn;

import '../app_core.dart';
import '../l10n/words.dart';
import '../me/chain_stardust.dart';
import '../me/me.dart';
import '../wallet/money_host.dart';
import '../wallet/own_wallet.dart';
import '../wallet/wallet.dart';
import 'stardust_bridge_api.dart';

/// Why something with Stardust didn't go, in words for the person; [code] is the relay's name for it, or the app's own.
class StardustSpendError implements Exception {
  const StardustSpendError(this.code, this.message);
  final String code;
  final String message;

  static StardustSpendError of(String code) => StardustSpendError(code, stardustSpendWords(code));

  @override
  String toString() => message;
}

/// The words for each refusal of a spend or a send: the relay's codes and the app's own.
String stardustSpendWords(String code) => switch (code) {
  'no_wallet' => 'Link your Uplink wallet first. It links itself on a device that has your recovery words.'.t,
  'friend_wallet' => 'The relay named a different wallet from the one your friend\'s app says is theirs. Nothing was sent.'.t,
  'other_wallet' => 'Another wallet is linked to your account, so Stardust can\'t be spent from here. Link this one instead.'.t,
  'no_own_wallet' => 'This device has no Uplink wallet to sign with. Spend from a device that has your recovery words.'.t,
  'not_enough' => 'You don\'t have enough Stardust for that yet.'.t,
  'item' => 'That isn\'t sold in the shop.'.t,
  'needs' => 'Level it up one level at a time.'.t,
  'pack' => 'Pick one of the sizes on offer.'.t,
  'buy_cap' => 'That\'s more VPN data than a wallet can buy in 30 days.'.t,
  'amount' => 'Send a whole number of Stardust, within the limits.'.t,
  'yourself' => 'You can\'t send Stardust to yourself.'.t,
  'no_receiver' => 'They can\'t be sent Stardust yet.'.t,
  'daily_limit' => 'That\'s all the Stardust you can send today.'.t,
  'id_used' => 'That was asked for already. Nothing more was spent.'.t,
  'paused' => 'Stardust is paused while something is checked. Your Stardust is safe; try again later.'.t,
  'off' || 'chain_only' => 'Stardust can\'t be spent this way on this relay yet.'.t,
  'stale' => 'Another spend went first. Try again.'.t,
  'expired' => 'That took too long. Try again.'.t,
  'failed' => 'It didn\'t go through on the chain. Nothing was spent.'.t,
  'moving' => 'Stardust is moving to the chain. Try again in a moment.'.t,
  'bad_ask' => 'The relay asked for a signature that wasn\'t for what you chose. Nothing was signed.'.t,
  'no_price' => 'They don\'t take paid first messages.'.t,
  'dm_open' => 'Your first message to them is still waiting for an answer.'.t,
  'settled' => 'That was answered already.'.t,
  _ => stardustMoveWords(code),
};

/// The words where Stardust is to go to the wallet or come back from it.
String stardustMoveWords(String code) => switch (code) {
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

/// A spend or a send as it ended here: final on the chain ([done]), or handed to it and not heard of as final yet, which
/// shows once it is. [owned]: the piece was theirs already, and nothing was spent.
class StardustSpent {
  const StardustSpent({required this.done, this.tx = '', this.owned = false});
  final bool done, owned;
  final String tx;
}

class StardustV2 extends ChangeNotifier {
  StardustV2({Me? me, Wallet? wallet, StardustBridgeApi? api}) : _me = me, _wallet = wallet, _api = api;

  static StardustV2 instance = StardustV2();

  final Me? _me;
  final Wallet? _wallet;
  final StardustBridgeApi? _api;
  Me get me => _me ?? Me.instance;
  Wallet get wallet => _wallet ?? Wallet.instance;
  StardustBridgeApi get api => _api ?? StardustBridgeApi.live();

  /// The core that it runs in.
  late final AppCore seat = wallet.seat..stardust = this;
  String _signedIn = '';

  /// What the core says of it, from the first time that is asked for on.
  core.StardustNow? get now {
    _hears ??= seat.running.stardust().listen((it) {
      _now = it;
      notifyListeners();
    });
    return _now;
  }

  core.StardustNow? _now;
  StreamSubscription<Object?>? _hears, _hearsSpent;

  /// Follows the account from here on: the built-in wallet links itself to one that has none, and Stardust can be spent.
  void watch() {
    if (_hearsSpent != null) return;
    _hearsSpent = me.stardustSpent.stream.listen((it) => unawaited(seat.running.stardustSpent(jsonEncode(it))));
    _hears ?? now;
    seat.running.add(core.CorePart(begin: (_) => _say(again: true)));
    me.addListener(_say);
  }

  String? _said;

  /// Tells the core what the relay says of the account's Stardust.
  void _say({bool again = false}) {
    final next = core.stardustAnnouncement(chain: chain, previous: _said, again: again);
    if (next == null) return;
    _said = next.said;
    _signIn();
    unawaited(seat.running.stardustSaid(next.said));
    if (next.loadWallet) unawaited(wallet.load());
    notifyListeners();
  }

  void _signIn() {
    final id = api.me;
    if (core.stardustAccountChanged(id, _signedIn)) {
      unawaited(seat.running.signedIn(_signedIn = id));
      unawaited(seat.running.shopAccount(id));
    }
  }

  @override
  void dispose() {
    unawaited(_hears?.cancel());
    unawaited(_hearsSpent?.cancel());
    me.removeListener(_say);
    super.dispose();
  }

  /// What the relay says of Stardust on chain; null where it counts Stardust itself.
  ChainStardust? get chain => me.chain;

  /// Whether the chain alone says who has what.
  bool get on => chain != null;

  OwnWallet? get own => wallet.own;

  /// Whether this device's wallet is the account's, so that Stardust can be spent here; or the account has another.
  bool get linkedHere => now?.linkedHere ?? false;
  bool get otherLinked => now?.linkedElsewhere ?? false;
  bool get linking => now?.linking ?? false;

  /// Has the core ask the relay for something.
  Future<T> ask<T>(Future<void> Function(core.Core it, int number) what) async {
    _signIn();
    try {
      return await seat.money(what);
    } on MoneyFault catch (it) {
      throw StardustSpendError.of(core.walletRelayFault(it.no) ? it.said : 'unreachable');
    }
  }

  /// Links this device's wallet to the account, in place of another where one is linked: when it may be withdrawn to,
  /// and how much moved to it.
  Future<({int ready, int moved})> link() async {
    await wallet.load();
    return ask((it, number) => it.stardustLink(number));
  }

  /// Buys [item] (`<kind>:<id>`, the shop's) for [price], the price shown.
  Future<StardustSpent> buy(String item, int price) => _spend(StardustOn.piece, item, price);

  /// Buys [gb] more VPN data for [price], under [id] (32 hex), the name the relay buys it once by.
  Future<StardustSpent> buyVpn(int gb, int price, String id) => _spend(StardustOn.data, id, price, gigabytes: gb);

  /// Sends [n] to [to] (an Uplink id), under [id]; [wallet] the one they signed as theirs, where they did: a relay that
  /// names another is refused.
  Future<StardustSpent> send(String to, int n, String id, {String? wallet}) => _spend(StardustOn.gift, id, n, to: to, wallet: wallet);

  /// Tips [n] for the message whose hash is [m] (tips.dart), written by [to]: to the relay's hold wallet, which pays it
  /// on less Uplink's share.
  Future<StardustSpent> tip(String to, int n, String id, String m) => _spend(StardustOn.tip, id, n, to: to, of: m);

  /// Pays [n] for a first message to reach [to], a stranger who asks it: held by the relay until they answer (back to
  /// this wallet) or block it (theirs).
  Future<StardustSpent> payToReach(String to, int n, String id) => _spend(StardustOn.firstMessage, id, n, to: to);

  /// Keep the receipt with the request until the host has saved both.
  Future<T> payForRequest<T>(core.PaidRequest request, Future<T> Function(String receipt) save) async {
    _signIn();
    final owner = api.me;
    final engine = seat.running;
    final order = await engine.firstMessageOrder(to: request.id, price: request.amount, proposed: request.receipt);
    if (owner != api.me) throw StardustSpendError('changed', 'The wallet or transfer changed. Review it again.'.t);
    try {
      await payToReach(request.id, request.amount, order.id);
    } on StardustSpendError catch (e) {
      final paid = await engine.firstMessageResult(order, e.code).catchError((Object _) => false);
      if (!paid) rethrow;
    }
    if (owner != api.me) throw StardustSpendError('changed', 'The wallet or transfer changed. Review it again.'.t);
    final result = await save(order.id);
    await engine.firstMessageResult(order, null).catchError((Object _) => false);
    return result;
  }

  Future<StardustSpent> _spend(StardustOn on, String id, int count, {String to = '', String? wallet, String of = '', int gigabytes = 0}) async {
    watch();
    await this.wallet.load();
    _signIn();
    final what = (on: on, id: id, to: to, wallet: wallet, of: of, gigabytes: gigabytes);
    return _receipt(() => seat.money((it, number) => it.stardustSpend(number: number, what: what, count: count)), shop: false);
  }

  /// On what terms the relay takes tips and paid first messages; null where it takes none, and until it is asked.
  core.Hold? get hold => now?.hold;
  Future<core.Hold?> holdInfo() async {
    try {
      await ask<String>((it, number) => it.stardustHold(number));
    } on StardustSpendError {
      return null;
    }
    return hold;
  }

  /// Only an explicit tap can reserve a bonus. The relay reads the authenticated identity.
  Future<Map<String, dynamic>> launchBonus(bool claim) async =>
      jsonDecode(await ask<String>((it, number) => it.stardustLaunch(number, claim))) as Map<String, dynamic>;

  /// All that the relay says of the account's Stardust, its badges and what it owns, as the souls message says it.
  Future<Map<String, dynamic>> account() async => jsonDecode(await ask((it, number) => it.stardustAccount(number))) as Map<String, dynamic>;

  // Where the relay counts Stardust: out of the app to the wallet, and back.

  /// How the account stands there; null until [readStanding].
  core.StandingSeen? get standing => now?.standing;
  Future<void> readStanding() => ask<String>((it, number) => it.stardustStanding(number));

  /// Each gives the hash of the wallet's transaction, once [approve] says yes to it.
  Future<String> withdraw(int count, Approve approve) => _move((it, number) => it.stardustWithdraw(number, count), approve);
  Future<String> claim(core.VoucherSeen voucher, Approve approve) => _move((it, number) => it.stardustClaim(number, voucher.id), approve);
  Future<String> deposit(int count, Approve approve) => _move((it, number) => it.stardustDeposit(number, count), approve);

  Future<String> _move(Future<void> Function(core.Core it, int number) what, Approve approve) async {
    await wallet.load();
    _signIn();
    try {
      return await Wallet.paying(() => seat.money(what, approve: approve));
    } on MoneyFault catch (it) {
      throw StardustSpendError(it.said, stardustMoveWords(it.said));
    }
  }
}

/// The account and wallet shown with the price. The core checks all three again when buying.
typedef ShopReview = ({String owner, String? wallet, bool chain});
ShopReview shopReview(StardustV2 s) => (owner: s.api.me, wallet: s.wallet.own?.address, chain: s.on);

Future<StardustSpent> buyWithStardust(String item, int price, {StardustV2? v2, ShopReview? shown}) async {
  final s = v2 ?? StardustV2.instance;
  final review = shown ?? shopReview(s);
  s.watch();
  await s.wallet.load();
  s._signIn();
  return _receipt(
    () => s.seat.money((it, n) => it.shopBuy(number: n, item: item, price: price, owner: review.owner, own: review.wallet, chain: review.chain)),
    shop: true,
  );
}

Future<StardustSpent> _receipt(Future<String> Function() send, {required bool shop}) async {
  core.MoneyNo? fault;
  String said;
  try {
    said = await send();
  } on MoneyFault catch (e) {
    fault = e.no;
    said = e.said;
  }
  final result = core.stardustReceipt(shop: shop, fault: fault, said: said);
  if (result.changed) throw StardustSpendError('changed', 'The wallet or transfer changed. Review it again.'.t);
  if (result.error case final code?) throw StardustSpendError.of(code);
  return StardustSpent(done: result.done, owned: result.owned, tx: result.tx);
}
