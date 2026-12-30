import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';

import '../account/account.dart';
import '../app_state.dart';
import '../l10n/words.dart';
import '../me/me.dart';
import '../net/net.dart';
import '../platform_info.dart';
import '../sms.dart';
import '../stardust/stardust_chain.dart';
import '../stardust/stardust_here.dart';
import '../store_build.dart';
import 'chains.dart';
import 'own_wallet.dart';
import 'username_chain.dart';
import 'wallet.dart';

class StardustPurchaseError implements Exception {
  const StardustPurchaseError(this.message);
  final String message;
}

/// Display-only. A reconstructed or modified quote cannot initiate payment.
class StardustQuote {
  const StardustQuote({
    required this.usdc,
    required this.sdust,
    required this.maximumFee,
    required this.contract,
    required this.treasury,
    required this.rate,
    required this.expires,
    required this.approval,
    this.reset = false,
  });
  final String usdc, sdust, maximumFee, contract, treasury;
  final int rate;
  final DateTime expires;
  final bool approval, reset;
}

class StardustReceipt {
  const StardustReceipt({
    required this.hash,
    required this.usdc,
    required this.sdust,
    required this.approval,
    this.reset = false,
    required this.pending,
    required this.reverted,
  });
  final String hash, usdc, sdust;
  final bool approval, reset, pending, reverted;
}

abstract interface class StardustPurchase {
  String get buyer;
  bool get active;
  StardustReceipt? get pending;
  Future<int> rate();
  Future<StardustQuote> quote(String usdc);
  Future<StardustReceipt> submit(StardustQuote quote, bool Function() current);
  Future<StardustReceipt> refresh(StardustReceipt pending);

  /// No purchase surface until both the contract and this distribution are
  /// approved. Browser profiles do not have a local signing wallet or direct RPC.
  static StardustPurchase? current() {
    if (!_enabled || core.stardustSale() == null) return null;
    final wallet = Wallet.instance;
    final account = Account.instance.address;
    final app = Net.instance.app;
    final identity = Net.instance.hub?.signer;
    final own = wallet.usingOwn ? wallet.own : null;
    final topic = wallet.usingOwn ? null : wallet.session?.topic;
    final buyer = (own?.address ?? wallet.addressOn(WalletChain.monad))?.toLowerCase();
    if (account == null || app == null || identity == null || buyer == null || (own == null && topic == null)) return null;
    bool active() =>
        _enabled &&
        identical(Net.instance.app, app) &&
        identical(Net.instance.hub?.signer, identity) &&
        Account.instance.address == account &&
        identical(Wallet.instance, wallet) &&
        StardustChain.current(Me.instance.chain)?.wallet?.toLowerCase() == buyer &&
        (own != null
            ? wallet.usingOwn && identical(wallet.own, own)
            : !wallet.usingOwn && wallet.session?.topic == topic && wallet.addressOn(WalletChain.monad)?.toLowerCase() == buyer);
    if (!active()) return null;
    return _Checkout(
      buyer: buyer,
      identity: identity.id,
      app: app,
      chain: UsernameChain(),
      allowed: active,
      own: own,
      connected: topic == null ? null : (snapshot, review) => wallet.payStardustSale(topic, snapshot, review),
      confirmed: () {
        if (!active()) return;
        Me.instance.askSouls();
        wallet.balance(WalletChain.monad, asset: WalletAsset.stardust).ignore();
      },
    );
  }

  static bool get _enabled =>
      !PlatformInfo.isWeb &&
      !StoreBuild.on &&
      StardustHere.spends &&
      const String.fromEnvironment('GHOST_STORE').isEmpty &&
      (!PlatformInfo.isAndroid || const bool.fromEnvironment('UPLINK_DIRECT_ANDROID'));

  @visibleForTesting
  static StardustPurchase forTests({
    required AppState app,
    required UsernameChain chain,
    required String buyer,
    required String identity,
    required bool Function() active,
    OwnWallet? own,
    StardustConnectedPayment? connected,
    void Function()? confirmed,
  }) => _Checkout(
    buyer: buyer.toLowerCase(),
    app: app,
    identity: identity,
    chain: chain,
    allowed: active,
    own: own,
    connected: connected,
    confirmed: confirmed ?? () {},
  );
}

typedef StardustConnectedPayment = Future<String> Function(core.StardustSaleSnapshot snapshot, core.StardustSaleReview review);
typedef _Sent = ({core.StardustSaleOrder order, String hash});

class _Checkout implements StardustPurchase {
  _Checkout({
    required this.buyer,
    required String identity,
    required this.app,
    required this.chain,
    required this.allowed,
    required this.own,
    required this.connected,
    required this.confirmed,
  }) : _key = 'stardust_purchase_${NetCrypto.hex(NetCrypto.sha256(utf8.encode('v1/$identity/$buyer')))}';
  @override
  final String buyer;
  final String _key;
  final AppState app;
  final UsernameChain chain;
  final bool Function() allowed;
  final OwnWallet? own;
  final StardustConnectedPayment? connected;
  final void Function() confirmed;
  static final _inFlight = <String>{};
  static final _hash = RegExp(r'^0x[0-9a-f]{64}$');
  ({StardustQuote quote, core.StardustSaleReview review})? _shown;
  int _generation = 0;

  @override
  bool get active => allowed() && core.stardustSale() != null;

  static void _require(bool valid) {
    if (!valid) throw StardustPurchaseError('Check the price and network fee before signing.'.t);
  }

  static String _amount(core.StardustSaleOrder order) => core.moneyGrouped(value: order.price.stardust.toString(), places: 0, most: 0);

  String get _saved => app.choice(_key, '');

  // Persist public receipt details only. Never restore a signing approval.
  _Sent? _read() {
    if (!active || _saved.isEmpty) return null;
    try {
      final data = jsonDecode(_saved) as Map;
      final hash = data['hash'] as String;
      if (!_hash.hasMatch(hash) || data['sale'] != core.stardustSale()!.sale) return null;
      final order = core.stardustSaleReplay(
        buyer: buyer,
        typed: data['usdc'] as String,
        rate: data['rate'] as int,
        deadline: data['deadline'] as int,
        action: data['action'] as String,
      );
      return order == null ? null : (order: order, hash: hash);
    } on Object {
      return null;
    }
  }

  StardustReceipt _receipt(_Sent sent, [bool? success]) => StardustReceipt(
    usdc: sent.order.price.usdc,
    sdust: _amount(sent.order),
    hash: sent.hash,
    approval: sent.order.action != 'buy',
    reset: sent.order.action == 'reset',
    pending: success == null,
    reverted: success == false,
  );

  @override
  StardustReceipt? get pending {
    final sent = _read();
    return sent == null ? null : _receipt(sent);
  }

  @override
  Future<int> rate() async {
    _require(active);
    try {
      final result = await chain.saleRate(buyer);
      _require(active);
      return result;
    } on SaleProblem {
      throw StardustPurchaseError('Unavailable'.t);
    }
  }

  @override
  Future<StardustQuote> quote(String usdc) async {
    _require(active);
    if (_saved.isNotEmpty || _inFlight.contains(buyer)) throw StardustPurchaseError('Still waiting for confirmation. Check your wallet before paying again.'.t);
    final generation = ++_generation;
    _shown = null;
    try {
      final snapshot = await chain.saleSnapshot(buyer, usdc);
      final order = core.stardustSaleOrder(snapshot);
      _require(order != null && generation == _generation && active);
      final fees = await chain.saleFees(order!);
      final review = core.stardustSaleReview(snapshot, fees);
      _require(review != null && generation == _generation && active && _saved.isEmpty);
      final quote = StardustQuote(
        usdc: order.price.usdc,
        sdust: _amount(order),
        rate: order.price.rate,
        maximumFee: coinsWords(BigInt.parse(review!.maximumFee)),
        contract: core.stardustSale()!.sale,
        treasury: core.stardustSale()!.treasury,
        expires: DateTime.fromMillisecondsSinceEpoch((order.deadline - 4) * 1000, isUtc: true),
        approval: order.action != 'buy',
        reset: order.action == 'reset',
      );
      _require(quote.expires.isAfter(DateTime.now()));
      _shown = (quote: quote, review: review);
      return quote;
    } on InsufficientUsernameFunds {
      throw StardustPurchaseError('This wallet needs MON for the network fee.'.t);
    } on SaleProblem catch (error) {
      throw StardustPurchaseError(switch (error) {
        SaleProblem.inactive => 'Unavailable'.t,
        SaleProblem.invalid => 'Enter a USDC amount that buys whole Stardust.'.t,
        SaleProblem.stock => 'There isn’t enough Stardust available. Try a smaller amount later.'.t,
        SaleProblem.funds => 'Not enough USDC on Monad Mainnet.'.t,
      });
    }
  }

  Future<void> _record(_Sent sent) async {
    _require(_hash.hasMatch(sent.hash) && _saved.isEmpty);
    app.keep(
      _key,
      jsonEncode({
        'hash': sent.hash,
        'sale': core.stardustSale()!.sale,
        'usdc': sent.order.price.usdc,
        'rate': sent.order.price.rate,
        'deadline': sent.order.deadline,
        'action': sent.order.action,
      }),
    );
    await Sms.instance.prefsWritten();
  }

  @override
  Future<StardustReceipt> submit(StardustQuote quote, bool Function() current) async {
    final shown = _shown;
    bool valid() => current() && active && quote.expires.isAfter(DateTime.now());
    _require(shown != null && identical(quote, shown.quote) && valid() && _saved.isEmpty && _inFlight.add(buyer));
    _shown = null;
    ++_generation;
    try {
      final review = shown!.review;
      final order = review.order;
      final fresh = await chain.saleSnapshot(buyer, order.price.usdc, deadline: order.deadline);
      _require(valid() && _saved.isEmpty && core.stardustSaleOrder(fresh) == order);
      final fees = await chain.saleFees(order);
      final prior = review.fees;
      _require(
        valid() &&
            _saved.isEmpty &&
            fees.nonce == prior.nonce &&
            int.parse(fees.gas) <= int.parse(prior.gas) &&
            int.parse(fees.most) <= int.parse(prior.most) &&
            int.parse(fees.tip) <= int.parse(prior.tip),
      );
      final digest = core.stardustSaleHash(snapshot: fresh, review: review, approved: valid());
      _require(digest != null && valid());
      final _Sent sent;
      if (own case final local?) {
        final signature = local.sign(digest!);
        final signed = core.stardustSaleSigned(snapshot: fresh, review: review, approved: valid(), signature: signature);
        _require(signed != null && valid());
        sent = (order: order, hash: signed!.hash);
        // A timeout may happen after a successful send. Check only this
        // hash from then on, including after an app or network restart.
        await _record(sent);
        // prefsWritten waits for completion but also returns on write failure.
        // Require the platform store to return the exact recovery record before
        // handing the signed transaction to the network.
        final record = _saved;
        String? persisted;
        try {
          persisted = (await Sms.instance.prefs())[_key];
        } catch (_) {
          // An unavailable store must not leave an untrackable payment.
        }
        if (persisted != record || !valid() || _read()?.hash != sent.hash) {
          if (_saved == record) app.keep(_key, '');
          throw StardustPurchaseError('Nothing was sent.'.t);
        }
        try {
          await chain.submit(signed);
        } catch (_) {
          return _receipt(sent);
        }
      } else {
        _require(connected != null);
        try {
          final hash = await connected!(fresh, review);
          sent = (order: order, hash: hash.toLowerCase());
          await _record(sent);
        } catch (_) {
          throw StardustPurchaseError('Check your wallet before trying again. The payment may have been sent.'.t);
        }
      }
      final waiting = _receipt(sent);
      if (!active || !current()) return waiting;
      return await refresh(waiting);
    } finally {
      _inFlight.remove(buyer);
    }
  }

  @override
  Future<StardustReceipt> refresh(StardustReceipt pending) async {
    final sent = _read();
    _require(sent != null && pending.pending && pending.hash == sent.hash);
    bool? success;
    try {
      success = await chain.saleConfirmed(sent!.order, sent.hash);
    } catch (_) {
      // Never unlock another payment on a timeout, reorg or inconsistent receipt.
    }
    if (success == null || !active || _read()?.hash != sent!.hash) return _receipt(sent!);
    app.keep(_key, '');
    if (success && sent.order.action == 'buy') confirmed();
    return _receipt(sent, success);
  }
}
