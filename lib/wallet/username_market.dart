import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;

import '../me/me.dart';
import '../stardust/stardust_chain.dart';
import '../stardust/stardust_here.dart';
import '../stardust/stardust_v2.dart' show StardustSpendError;
import '../store_build.dart';
import 'username_chain.dart';
import 'username_purchase.dart';

typedef StardustMarketReview = Future<bool> Function(String action, core.StardustListing listing, BigInt feeWei);

/// The directory stores seller-signed listings. It can neither pick a wallet
/// nor supply the transaction target, token or data the buyer signs.
class StardustMarket {
  StardustMarket(this.purchase, this.name, {this.pin = UsernameChain.sponsoredPin, int Function()? now}) : _clock = now;
  final UsernamePurchase purchase;
  final String name;
  final SponsoredPin pin;
  String get wallet => purchase.buyer;
  static const _zero = '0x0000000000000000000000000000000000000000';
  final int Function()? _clock;
  int get _now => _clock?.call() ?? DateTime.now().millisecondsSinceEpoch;
  static final _transactions = <String>{};
  String? _digest;
  bool get pending => _digest != null;
  String? _hash;
  String? get hash => _hash;
  core.StardustTrade? _trade;
  core.StardustCancel? _cancel;
  String? _approval;

  bool get _active =>
      UsernameChain.validSponsor(pin) &&
      !purchase.external &&
      purchase.allowed() &&
      !StoreBuild.on &&
      StardustHere.spends &&
      StardustChain.current(Me.instance.chain)?.wallet?.toLowerCase() == wallet;
  static void _require(bool ok) {
    if (!ok) throw const FormatException('The Stardust order changed');
  }

  Future<Map> _request(String action, [Map<String, Object> fields = const {}]) async {
    final linked = StardustChain.current(Me.instance.chain)?.wallet?.toLowerCase();
    if (linked != wallet) throw StardustSpendError.of(linked == null ? 'no_wallet' : 'other_wallet');
    _require(_active && (action == 'names' || core.collectibleName(name)?.name == name));
    final frame = jsonEncode({
      'dir': 'premiumStardust',
      'action': action,
      'expectedHelper': pin.helper,
      if (action != 'names') ...{'buyer': wallet, 'name': name},
      ...fields,
    });
    final response = jsonDecode(await purchase.request(frame, 'premiumStardust'));
    if (response is Map &&
        response['dir'] == 'premiumStardust' &&
        response['action'] == action &&
        response['ok'] == false &&
        const {'stale', 'off', 'rate_limited', 'no_wallet'}.contains(response['err'])) {
      throw _OrderRefused(response['err'] as String);
    }
    if (!_active || response is! Map || response['ok'] != true || response['dir'] != 'premiumStardust' || response['action'] != action) {
      throw const FormatException('Unavailable Stardust order');
    }
    return response;
  }

  /// Discovery only. A name is never proof that an offer can still settle.
  Future<List<String>> names() async {
    final values = (await _request('names'))['names'] as List;
    _require(values.length <= 128);
    return values.cast<String>().where((n) => core.collectibleName(n)?.name == n).toSet().toList();
  }

  Future<StardustMarketState> _read({bool buying = false}) async {
    _require(_active && core.collectibleName(name)?.name == name);
    final state = await purchase.chain.stardustMarketState(pin, name, wallet, buying: buying);
    _require(_active && state.state.context.alias.name == name);
    return state;
  }

  static core.CollectibleView _view(StardustMarketState state) {
    final c = state.state.context;
    return core.collectibleView(network: c.network, alias: c.alias, now: c.now)!;
  }

  static String _hex(List<int> bytes) => '0x${bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join()}';
  static Uint8List _bytes(String sig) {
    _require(RegExp(r'^0x[0-9a-f]{130}$').hasMatch(sig));
    return Uint8List.fromList([for (var i = 2; i < sig.length; i += 2) int.parse(sig.substring(i, i + 2), radix: 16)]);
  }

  void _matches(core.StardustListing listing, StardustMarketState state) {
    final view = _view(state);
    _require(
      _active &&
          listing.name == name &&
          listing.helper == pin.helper &&
          view.owner?.toLowerCase() == listing.seller &&
          view.epoch == listing.epoch &&
          view.revision == listing.revision &&
          listing.nonce == state.listingNonce &&
          quote(listing) != null,
    );
  }

  core.StardustSaleQuote? quote(core.StardustListing listing) => core.stardustSaleQuote(listing, _now);

  Future<core.StardustListing> draft({required int wholePrice, String? target, required int days}) async {
    _require(wholePrice >= UsernameChain.stardustCost && wholePrice <= 1000000000 && days >= 1 && days <= 30);
    final state = await _read(), view = _view(state);
    final targetWallet = target?.trim().toLowerCase() ?? _zero;
    _require(target == null || targetWallet != _zero);
    final core.StardustListing listing = (
      helper: pin.helper,
      name: name,
      seller: wallet,
      buyer: targetWallet,
      price: (BigInt.from(wholePrice) * BigInt.from(10).pow(18)).toString(),
      epoch: view.epoch,
      revision: view.revision,
      nonce: state.listingNonce,
      deadline: _now ~/ 1000 + days * 86400,
    );
    _matches(listing, state);
    return listing;
  }

  Future<({core.StardustListing listing, String signature, StardustMarketState state})?> _offer({bool buying = false}) async {
    final raw = (await _request('offer'))['offer'];
    if (raw == null) return null;
    final core.StardustListing listing = (
      helper: pin.helper,
      name: name,
      seller: raw['seller'],
      buyer: raw['target'],
      price: raw['price'],
      epoch: raw['epoch'],
      revision: raw['revision'],
      nonce: raw['nonce'],
      deadline: raw['deadline'],
    );
    final state = await _read(buying: buying);
    _matches(listing, state);
    _require(listing.seller == wallet || (state.approved == pin.helper && (listing.buyer == _zero || listing.buyer == wallet)));
    final signature = raw['signature'] as String;
    _require(
      quote(listing)!.listing == raw['listing'] &&
          core.stardustListingSigned(listing: listing, approved: true, now: _now, signature: _bytes(signature)) == signature,
    );
    return (listing: listing, signature: signature, state: state);
  }

  Future<core.StardustListing?> offer() async => (await _offer())?.listing;

  Future<bool> _run(Future<bool> Function() action) async {
    _require(_active && !pending && _transactions.add(wallet));
    try {
      return await action();
    } finally {
      _transactions.remove(wallet);
    }
  }

  Future<bool> _allow(core.StardustListing listing, StardustMarketReview review, {required bool sell}) async {
    _require(_approval == null);
    final signed = await purchase.approveStardust(
      pin: pin,
      name: name,
      purpose: sell ? 'sell' : 'buy',
      amount: sell ? '0' : listing.price,
      current: () => _active && quote(listing) != null,
      approve: (_, cost) => review(sell ? 'allowSell' : 'allowBuy', listing, cost),
      fund: (terms) async {
        final reply = await _request(sell ? 'fundSell' : 'fundBuy', {'listing': quote(listing)!.listing, ...terms});
        return reply['tx'] as String?;
      },
      submitted: (hash) => _approval = hash,
    );
    _approval = null;
    return signed != null;
  }

  Future<bool> list(core.StardustListing listing, StardustMarketReview review) => _run(() async {
    final before = await _read();
    _matches(listing, before);
    _require(listing.seller == wallet && (before.approved == null || before.approved == pin.helper));
    if (before.approved != pin.helper && !await _allow(listing, review, sell: true)) return false;
    if (!await review('list', listing, BigInt.zero)) return false;
    final state = await _read();
    _matches(listing, state);
    _require(state.approved == pin.helper);
    final digest = core.stardustListingHash(listing: listing, approved: _active, now: _now)!;
    final signature = core.stardustListingSigned(listing: listing, approved: _active, now: _now, signature: purchase.wallet!.sign(digest))!;
    final result = await _request('list', {'target': listing.buyer, 'price': listing.price, 'deadline': listing.deadline, 'signature': signature});
    _require(result['listing'] == quote(listing)!.listing);
    return await offer() == listing;
  });

  Future<bool> buy(core.StardustListing listing, StardustMarketReview review) => _run(() async {
    final first = await _offer(buying: true);
    _require(first?.listing == listing && wallet != listing.seller);
    final price = BigInt.parse(listing.price);
    if (BigInt.parse(first!.state.balance) < price) throw StardustSpendError.of('not_enough');
    if (first.state.allowance != listing.price) {
      if (first.state.allowance != '0') throw const DifferentStardustAllowance();
      if (!await _allow(listing, review, sell: false)) return false;
    }
    if (!await review('buy', listing, BigInt.zero)) return false;
    final fresh = await _offer(buying: true);
    _require(
      fresh?.listing == listing &&
          fresh?.signature == first.signature &&
          fresh?.state.approved == pin.helper &&
          fresh?.state.allowance == listing.price &&
          BigInt.parse(fresh!.state.balance) >= price,
    );
    final core.StardustTrade trade = (
      listing: listing,
      buyer: wallet,
      nonce: fresh!.state.nonce,
      deadline: math.min(_now ~/ 1000 + 540, listing.deadline),
      sellerSignature: fresh.signature,
    );
    final digest = core.stardustBuyHash(trade: trade, approved: _active, now: _now)!;
    final signature = purchase.wallet!.sign(digest);
    _require(core.stardustBuyData(trade: trade, approved: _active, now: _now, signature: signature) != null);
    _trade = trade;
    _cancel = null;
    return _send('buy', listing, trade.deadline, signature, digest);
  });

  Future<bool> cancel(core.StardustListing listing, StardustMarketReview review) => _run(() async {
    _require(wallet == listing.seller && listing == await offer());
    if (!await review('cancel', listing, BigInt.zero)) return false;
    _require(listing == await offer());
    final core.StardustCancel cancel = (
      helper: pin.helper,
      name: name,
      seller: wallet,
      epoch: listing.epoch,
      nonce: listing.nonce,
      deadline: _now ~/ 1000 + 540,
    );
    final digest = core.stardustCancelHash(cancel: cancel, approved: _active, now: _now)!;
    final signature = purchase.wallet!.sign(digest);
    _require(core.stardustCancelData(cancel: cancel, approved: _active, now: _now, signature: signature) != null);
    _cancel = cancel;
    _trade = null;
    return _send('cancel', listing, cancel.deadline, signature, digest);
  });

  Future<bool> _send(String action, core.StardustListing listing, int deadline, Uint8List signature, Uint8List digest) async {
    final request = {'listing': quote(listing)!.listing, 'deadline': deadline, 'signature': _hex(signature)};
    _hash = null;
    _digest = _hex(digest);
    try {
      final result = await _request(action, request);
      _hash = _tx(result['tx']);
    } on _OrderRefused catch (failure) {
      _digest = null;
      if (failure.code == 'no_wallet' || failure.code == 'off') throw StardustSpendError.of(failure.code);
      rethrow;
    } catch (_) {
      // The relay could have accepted the signed order before we lost
      // connectivity. Ask for its original transaction by signed digest.
    }
    return confirm();
  }

  static String _tx(Object? tx) {
    _require(tx is String && RegExp(r'^0x[0-9a-f]{64}$').hasMatch(tx));
    return tx as String;
  }

  /// Waiting for a block never repeats the signature or the payment.
  Future<bool> confirm() async {
    final digest = _digest;
    _require(_active && digest != null);
    if (_hash == null) {
      final response = await _request('marketStatus', {'digest': digest!});
      if (response['tx'] == null) {
        final trade = _trade;
        final until = trade?.deadline ?? _cancel!.deadline;
        if (_now >= until * 1000) {
          // A lost request cannot settle after a finalized block past the
          // signed deadline. Never free a nonce already used on chain.
          final state = await _read();
          final unspent = trade != null ? state.nonce == trade.nonce : state.listingNonce == _cancel!.nonce;
          if (_active && _digest == digest && unspent && state.finalizedAt >= until) {
            _digest = null;
            throw StardustSpendError.of('expired');
          }
        }
        return false;
      }
      _require(_digest == digest);
      _hash = _tx(response['tx']);
    }
    final tx = _hash!;
    final rows = await purchase.chain.confirmedTransaction(tx, UsernameChain.sponsor, pin.helper);
    if (rows == null) return false;
    if (_active && _digest == digest && rows.length == 2 && rows.every((r) => r['status'] == '0x0')) {
      _digest = null;
      throw StardustSpendError.of('failed');
    }
    final trade = _trade, cancel = _cancel;
    _require(
      _active &&
          rows.length == 2 &&
          rows.every((row) {
            if (row['status'] != '0x1') return false;
            if (trade != null) {
              return core.stardustBuySettled(trade: trade, hash: tx, receipt: jsonEncode(row), sponsor: UsernameChain.sponsor);
            }
            return cancel != null && core.stardustCancelSettled(cancel: cancel, hash: tx, receipt: jsonEncode(row), sponsor: UsernameChain.sponsor);
          }),
    );
    if (trade != null) {
      final owner = (await purchase.ownership(name)).owner;
      _require(_active && owner?.toLowerCase() == wallet);
    }
    _digest = null;
    return true;
  }
}

class _OrderRefused implements Exception {
  const _OrderRefused(this.code);
  final String code;
}
