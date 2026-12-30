import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/signer.dart';

import '../account/account.dart';
import '../me/me.dart';
import '../net/net.dart';
import '../store_build.dart';
import '../stardust/stardust_chain.dart';
import '../stardust/stardust_here.dart';
import '../stardust/stardust_v2.dart' show StardustSpendError;
import 'chains.dart';
import 'own_wallet.dart';
import 'ledger_wallet.dart';
import 'username_chain.dart';
import 'wallet.dart';

part 'username_batch.dart';
part 'username_stardust.dart';

typedef RegistrationApproval = Future<bool> Function(core.CollectibleReview review, BigInt maxFee);
typedef ReservationRequest = Future<String> Function(String frame, String reply);

/// One explicit user action, one wallet signature. Minting and binding are
/// independent approvals. Neither a hold nor a QR authorizes either.
class UsernamePurchase {
  UsernamePurchase({required this.chain, required this.identity, required OwnWallet this.wallet, required this.request, required this.allowed})
    : _ledger = null,
      _address = null,
      _send = null;
  UsernamePurchase.connected({
    required this.chain,
    required this.identity,
    required String address,
    required Future<String> Function(core.CollectiblePayment) send,
    required this.request,
    required this.allowed,
  }) : _ledger = null,
       wallet = null,
       _address = address,
       _send = send;

  UsernamePurchase.hardware({required LedgerSession ledger, required this.identity, required this.request, required this.allowed})
    : _ledger = ledger,
      chain = ledger.network,
      wallet = null,
      _address = ledger.address,
      _send = null;

  final LedgerSession? _ledger;
  final UsernameChain chain;
  final NetSigner identity;
  final OwnWallet? wallet;
  final String? _address;
  final Future<String> Function(core.CollectiblePayment)? _send;
  bool get external => _send != null || _ledger != null;
  final ReservationRequest request;
  final bool Function() allowed;
  String get buyer => (_address ?? wallet!.address).toLowerCase();
  static final _paying = <String>{};

  static UsernamePurchase? current(bool Function() allowed, {LedgerSession? ledger}) {
    final selected = Wallet.instance;
    final wallet = selected.own;
    final account = Account.instance.address;
    final identity = Net.instance.hub?.signer;
    if (StoreBuild.on || account == null || identity == null) return null;
    if (ledger != null) {
      if (!ledger.active()) return null;
      return UsernamePurchase.hardware(
        ledger: ledger,
        identity: identity,
        request: Me.instance.moneyDirectory,
        allowed: () =>
            allowed() &&
            ledger.active() &&
            !StoreBuild.on &&
            Account.instance.address == account &&
            identical(Net.instance.hub?.signer, identity) &&
            identical(Wallet.instance, selected),
      );
    }
    if (!selected.usingOwn) {
      final topic = selected.session?.topic;
      final address = selected.addressOn(WalletChain.monad);
      if (topic == null || address == null) return null;
      return UsernamePurchase.connected(
        chain: UsernameChain(),
        identity: identity,
        address: address,
        send: (payment) => selected.payUsername(topic, payment),
        request: Me.instance.moneyDirectory,
        allowed: () =>
            allowed() &&
            !StoreBuild.on &&
            Account.instance.address == account &&
            identical(Net.instance.hub?.signer, identity) &&
            identical(Wallet.instance, selected) &&
            !selected.usingOwn &&
            selected.session?.topic == topic &&
            selected.addressOn(WalletChain.monad) == address,
      );
    }
    if (wallet == null) return null;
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
    _check(!UsernameChain.isBatchHelper(buyer));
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
        final reply = jsonDecode(
          await request(jsonEncode({'dir': 'premiumCheckout', 'name': name, 'buyer': buyer, 'expires': expires}), 'premiumCheckout'),
        );
        if (reply is! Map || reply['mode'] is! String || reply['signature'] is! String || reply['deadline'] is! int) {
          throw const FormatException('Incomplete checkout authorization');
        }
        voucher = reply;
        _check(allowed() && voucher['dir'] == 'premiumCheckout' && voucher['ok'] == true && voucher['buyer'] == buyer && voucher['name'] == name);
        deadline = voucher['deadline'] as int;
        _check(deadline <= expires ~/ 1000 && deadline > DateTime.now().millisecondsSinceEpoch ~/ 1000);
      }
      Future<NameState> fresh() =>
          chain.snapshot(name, buyer, bind: bind, nonceCall: voucher['mode'] == 'upgrade' ? core.collectibleNonceRead(key) : null);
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
        gift: null,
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
      return await _submit(payment, deadline, submitted, (view) => view.owner?.toLowerCase() == buyer && (!bind || view.identity == identity.id));
    } finally {
      _paying.remove(buyer);
    }
  }

  /// One ERC-721 gift. Refetch both the complete ownership record and the
  /// fee quote after the sender reviews the exact recipient. No allowance.
  Future<String?> gift({
    required String name,
    required String recipient,
    required RegistrationApproval approve,
    required void Function(String hash) submitted,
  }) async {
    _check(allowed() && core.collectibleName(name)?.name == name && _paying.add(buyer));
    try {
      _check(!UsernameChain.isBatchHelper(recipient));
      final first = await chain.snapshot(name, buyer, bind: true);
      _check(allowed());
      final review = core.collectibleGift(first.context, recipient);
      if (review == null ||
          review.wallet.toLowerCase() != buyer ||
          review.other == null ||
          review.other!.toLowerCase() != recipient.toLowerCase() ||
          review.value != '0' ||
          !review.clearsBinding ||
          review.contract.toLowerCase() != UsernameChain.collection ||
          review.name != name) {
        throw const FormatException('Invalid gift');
      }
      final until = first.context.now ~/ 1000 + 300;
      final fees = await chain.quote(review);
      _check(allowed());
      if (!await approve(review, BigInt.from(fees.maxFee) * BigInt.from(fees.gas))) return null;
      _check(allowed());
      final next = await chain.snapshot(name, buyer, bind: true);
      _check(allowed() && next.context.alias == first.context.alias);
      final updated = await chain.quote(review);
      _check(
        allowed() &&
            updated.nonce == fees.nonce &&
            updated.tip <= fees.tip &&
            updated.gas <= fees.gas &&
            updated.maxFee <= fees.maxFee &&
            DateTime.now().millisecondsSinceEpoch + 4000 < until * 1000,
      );
      final core.CollectiblePayment payment = (
        gift: (context: next.context, original: first.context.alias, recipient: recipient, until: until),
        binding: null,
        checkout: null,
        key: Uint8List(0),
        signature: Uint8List(0),
        reviewed: review,
        approved: true,
        nonce: fees.nonce.toString(),
        gas: fees.gas.toString(),
        tip: fees.tip.toString(),
        most: fees.maxFee.toString(),
      );
      return await _submit(payment, until, submitted, (view) => view.owner?.toLowerCase() == recipient.toLowerCase());
    } finally {
      _paying.remove(buyer);
    }
  }

  Future<String> _submit(
    core.CollectiblePayment payment,
    int deadline,
    void Function(String hash) submitted,
    bool Function(core.CollectibleView) confirmed,
  ) async {
    final hash = core.collectibleTxHash(payment);
    if (hash == null) throw const FormatException('Checkout no longer valid');
    _check(allowed());
    final String transaction;
    if (_send case final send?) {
      transaction = await send(payment);
      if (!RegExp(r'^0x[0-9a-f]{64}$').hasMatch(transaction)) throw const WalletError('Check your wallet.', unsure: true);
      submitted(transaction);
    } else {
      final signed = _ledger == null ? core.collectibleSignedTx(payment, wallet!.sign(hash)) : await _ledger.signName(payment);
      if (_ledger != null) _check(DateTime.now().millisecondsSinceEpoch + 4000 < deadline * 1000);
      if (signed == null) throw const FormatException('Wallet changed');
      _check(allowed());
      // A timeout after broadcast is ambiguous. Never retry automatically.
      transaction = signed.hash;
      submitted(transaction);
      await chain.submit(signed);
    }
    for (var i = 0; i < 12 && allowed(); i++) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!await chain.finalizedReceipt(transaction, buyer)) continue;
      _check(confirmed(await ownership(payment.reviewed.name)));
      return transaction;
    }
    throw const FormatException('Confirmation pending');
  }
}
