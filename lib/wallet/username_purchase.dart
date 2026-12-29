import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/signer.dart';

import '../account/account.dart';
import '../me/me.dart';
import '../net/net.dart';
import '../store_build.dart';
import 'own_wallet.dart';
import 'username_chain.dart';
import 'wallet.dart';

typedef RegistrationApproval = Future<bool> Function(core.CollectibleReview review, BigInt maxFee);
typedef ReservationRequest = Future<String> Function(String frame, String reply);

/// One explicit user action, one wallet signature. Minting and binding are
/// independent approvals. Neither a hold nor a QR authorizes either.
class UsernamePurchase {
  UsernamePurchase({required this.chain, required this.identity, required this.wallet, required this.request, required this.allowed});
  final UsernameChain chain;
  final NetSigner identity;
  final OwnWallet wallet;
  final ReservationRequest request;
  final bool Function() allowed;
  String get buyer => wallet.address.toLowerCase();
  static final _paying = <String>{};

  static UsernamePurchase? current(bool Function() allowed) {
    final selected = Wallet.instance;
    final wallet = selected.own;
    final account = Account.instance.address;
    final identity = Net.instance.hub?.signer;
    if (StoreBuild.on || account == null || identity == null || wallet == null || !selected.usingOwn) return null;
    return UsernamePurchase(
      chain: UsernameChain(),
      identity: identity,
      wallet: wallet,
      request: Me.instance.moneyDirectory,
      allowed: () =>
          allowed() &&
          Account.instance.address == account &&
          identical(Net.instance.hub?.signer, identity) &&
          identical(Wallet.instance.own, wallet) &&
          Wallet.instance.usingOwn &&
          !StoreBuild.on,
    );
  }

  static void _check(bool ok) {
    if (!ok) throw const FormatException('Registration changed');
  }

  Future<core.CollectibleView> ownership(String name) async {
    final state = await chain.snapshot(name, buyer, bind: true);
    _check(allowed());
    return core.collectibleView(network: state.context.network, alias: state.context.alias, now: state.context.now)!;
  }

  Future<String?> transact({
    required String name,
    required int? expires,
    required RegistrationApproval approve,
    required void Function(String hash) submitted,
  }) async {
    final bind = expires == null;
    _check(allowed() && core.collectibleName(name)?.name == name && _paying.add(buyer));
    try {
      final key = identity.publicKey;
      final Map voucher;
      final int deadline;
      if (bind) {
        voucher = const {};
        deadline = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 480;
      } else {
        _check(expires > DateTime.now().millisecondsSinceEpoch);
        final reply = jsonDecode(await request(jsonEncode({'dir': 'premiumCheckout', 'name': name, 'buyer': buyer, 'expires': expires}), 'premiumCheckout'));
        if (reply is! Map || reply['mode'] is! String || reply['signature'] is! String || reply['deadline'] is! int) {
          throw const FormatException('Incomplete checkout authorization');
        }
        voucher = reply;
        _check(allowed() && voucher['dir'] == 'premiumCheckout' && voucher['ok'] == true && voucher['buyer'] == buyer && voucher['name'] == name);
        deadline = voucher['deadline'] as int;
        _check(deadline <= expires ~/ 1000 && deadline > DateTime.now().millisecondsSinceEpoch ~/ 1000);
      }
      Future<NameState> fresh() => chain.snapshot(name, buyer, bind: bind, nonceCall: voucher['mode'] == 'upgrade' ? core.collectibleNonceRead(key) : null);
      core.CollectibleCheckout checkout(NameState s) {
        _check(voucher['nonce'] == s.nonce);
        return (
          context: s.context,
          directory: UsernameChain.directory,
          priorityEndsAt: s.priorityEnd,
          nonce: s.nonce,
          deadline: deadline,
          signature: voucher['signature'] as String,
          mode: voucher['mode'] as String,
          legacy: (holder: s.holder, nonce: s.accountNonce),
        );
      }

      final first = await fresh();
      _check(allowed());
      final words = bind
          ? core.collectibleBindingWords(context: first.context, nonce: first.nonce, deadline: deadline)
          : voucher['mode'] == 'upgrade'
          ? core.collectibleUpgradeWords(checkout(first), key)
          : null;
      if (bind || voucher['mode'] == 'upgrade') _check(words != null);
      final signature = words == null ? Uint8List(0) : await identity.sign(words);
      _check(allowed());
      final review = bind
          ? core.collectibleBind(context: first.context, nonce: first.nonce, deadline: deadline, key: key, signature: signature)
          : core.collectibleCheckout(checkout: checkout(first), key: key, signature: signature);
      if (review == null ||
          review.name != name ||
          review.deadline != deadline ||
          review.wallet.toLowerCase() != buyer ||
          review.value != (bind ? '0' : '1000000000000000000')) {
        throw const FormatException('Invalid registration review');
      }
      final fees = await chain.quote(review);
      _check(allowed());
      if (!await approve(review, BigInt.from(fees.maxFee) * BigInt.from(fees.gas))) return null;
      _check(allowed());
      final next = await fresh();
      final updated = await chain.quote(review);
      _check(
        allowed() &&
            updated.nonce == fees.nonce &&
            updated.gas <= fees.gas &&
            updated.maxFee <= fees.maxFee &&
            DateTime.now().millisecondsSinceEpoch + 4000 < deadline * 1000,
      );
      final core.CollectiblePayment payment = (
        binding: bind ? (context: next.context, nonce: next.nonce, deadline: deadline) : null,
        checkout: bind ? null : checkout(next),
        key: key,
        signature: signature,
        reviewed: review,
        approved: true,
        nonce: fees.nonce.toString(),
        gas: fees.gas.toString(),
        tip: fees.tip.toString(),
        most: fees.maxFee.toString(),
      );
      final hash = core.collectibleTxHash(payment);
      if (hash == null) throw const FormatException('Checkout no longer valid');
      final signed = core.collectibleSignedTx(payment, wallet.sign(hash));
      if (signed == null) throw const FormatException('Wallet changed');
      _check(allowed());
      // Once broadcast has been attempted, a network timeout is ambiguous.
      // Keep the hash and never retry the payment automatically.
      submitted(signed.hash);
      await chain.submit(signed);
      for (var i = 0; i < 12 && allowed(); i++) {
        await Future<void>.delayed(const Duration(seconds: 2));
        if (!await chain.finalizedReceipt(signed.hash, buyer)) continue;
        final view = await ownership(name);
        _check(view.owner?.toLowerCase() == buyer && (!bind || view.identity == identity.id));
        return signed.hash;
      }
      throw const FormatException('Confirmation pending');
    } finally {
      _paying.remove(buyer);
    }
  }
}
