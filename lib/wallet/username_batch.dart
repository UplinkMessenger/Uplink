part of 'username_purchase.dart';

/// Host-only. Neither the relay's authorizations nor the signed transaction
/// are returned to a plugin. A rejected or stale review requires a new one.
final class PreparedUsernameBatch {
  PreparedUsernameBatch._(this._purchase, this._pin, this._proofs, this.approval);
  final UsernamePurchase _purchase;
  final UsernameBatchPin _pin;
  final List<core.BatchAuthorization> _proofs;
  final core.BatchApproval approval;
  bool _used = false;
  String? _transaction;
  String? get transaction => _transaction;

  Future<BatchConfirmation?> refresh() async {
    final hash = transaction;
    if (hash == null || !_purchase.allowed()) return null;
    return _purchase.chain.batchReceipt(_pin, approval.order, hash);
  }

  /// Call only after a native review of every recipient, total and maximum
  /// gas. Rebuild the order and compare the exact bytes before signing.
  Future<void> submit({required bool Function() approved, required void Function(String hash) submitted}) async {
    final p = _purchase;
    final payer = p.buyer;
    bool current() => approved() && p.allowed() && !p.external && payer == p.buyer;
    UsernamePurchase._check(!_used && current() && UsernamePurchase._paying.add(payer));
    _used = true;
    try {
      final order = approval.order;
      final states = await p.chain.batchStates(_pin, [for (final row in order.rows) row.name]);
      UsernamePurchase._check(current());
      final request = p._registration(_pin, states, _proofs);
      final fresh = core.collectibleBatchOrder(request);
      UsernamePurchase._check(fresh != null && fresh.data == order.data && fresh.payer.toLowerCase() == payer && fresh.helper.toLowerCase() == _pin.helper);
      final latest = await p.chain.batchQuote(_pin, order);
      final prior = approval.fees;
      UsernamePurchase._check(
        current() &&
            latest.nonce.toString() == prior.nonce &&
            latest.gas <= int.parse(prior.gas) &&
            latest.maxFee <= int.parse(prior.most) &&
            latest.tip <= int.parse(prior.tip),
      );
      final hash = core.collectibleBatchHash(request: request, review: approval, approved: current(), now: DateTime.now().millisecondsSinceEpoch);
      if (hash == null || !current()) throw const FormatException('Batch no longer authorized');
      final signature = p.wallet!.sign(hash);
      final signed = core.collectibleBatchSigned(
        request: request,
        review: approval,
        approved: current(),
        now: DateTime.now().millisecondsSinceEpoch,
        signature: signature,
      );
      if (signed == null || !current()) throw const FormatException('Batch signature rejected');
      submitted(signed.hash);
      UsernamePurchase._check(current());
      _transaction = signed.hash;
      // A transport error after this point is ambiguous. Only poll the same hash.
      await p.chain.submit(signed);
    } finally {
      UsernamePurchase._paying.remove(payer);
    }
  }
}

extension UsernameBatchPurchase on UsernamePurchase {
  /// The host has approved a short hold on exactly [rows]. This operation
  /// does not sign or broadcast anything from the wallet.
  Future<PreparedUsernameBatch> prepareBatch(List<core.BatchRecipient> rows, UsernameBatchPin pin, bool Function() current) async {
    final selected = List<core.BatchRecipient>.unmodifiable(rows);
    bool active() => !external && allowed() && current();
    UsernamePurchase._check(
      active() &&
          UsernameChain.validPin(pin) &&
          selected.isNotEmpty &&
          selected.length <= UsernameChain.batchLimit &&
          selected.map((r) => r.name).toSet().length == selected.length &&
          selected.every(
            (row) =>
                core.collectibleName(row.name)?.name == row.name &&
                core.walletAddress(row.recipient)?.toLowerCase() == row.recipient &&
                ![pin.helper, UsernameChain.directory, UsernameChain.collection, UsernameChain.token, UsernameChain.issuer].contains(row.recipient),
          ),
    );
    final result =
        jsonDecode(
              await request(
                jsonEncode({
                  'dir': 'premiumBatch',
                  'payer': buyer,
                  'expectedHelper': pin.helper,
                  'items': [
                    for (final row in selected) {'name': row.name, 'recipient': row.recipient},
                  ],
                }),
                'premiumBatch',
              ),
            )
            as Map;
    UsernamePurchase._check(active() && result['dir'] == 'premiumBatch' && result['ok'] == true && result['helper'] == pin.helper && result['payer'] == buyer);
    final answers = (result['items'] as List).cast<Map>();
    UsernamePurchase._check(answers.length == selected.length);
    final states = await chain.batchStates(pin, [for (final row in selected) row.name]);
    UsernamePurchase._check(active() && states.length == selected.length);
    final proofs = <core.BatchAuthorization>[];
    for (var i = 0; i < selected.length; i++) {
      final row = selected[i], v = answers[i], state = states[i];
      UsernamePurchase._check(
        v['name'] == row.name &&
            v['recipient'] == row.recipient &&
            state.context.alias.name == row.name &&
            v['nonce'] == state.nonce &&
            (v['mode'] == 'mint' || v['mode'] == 'holderMint'),
      );
      proofs.add((
        recipient: row.recipient,
        delivery: v['delivery'] as String,
        checkout: (
          context: state.context,
          directory: UsernameChain.directory,
          priorityEndsAt: state.priorityEnd,
          nonce: state.nonce,
          deadline: v['deadline'] as int,
          signature: v['signature'] as String,
          mode: v['mode'] as String,
          legacy: (holder: state.holder, nonce: 0),
        ),
      ));
    }
    final registration = _registration(pin, states, proofs);
    final order = core.collectibleBatchOrder(registration);
    if (order == null || order.collection.toLowerCase() != UsernameChain.collection) throw const FormatException('Batch failed verification');
    final fees = await chain.batchQuote(pin, order);
    UsernamePurchase._check(active());
    final approval = core.collectibleBatchApproval(registration, (
      gas: fees.gas.toString(),
      tip: fees.tip.toString(),
      most: fees.maxFee.toString(),
      nonce: fees.nonce.toString(),
    ));
    if (approval == null) throw const FormatException('Batch fees rejected');
    return PreparedUsernameBatch._(this, pin, List.unmodifiable(proofs), approval);
  }

  core.BatchRegistration _registration(UsernameBatchPin pin, List<NameState> states, List<core.BatchAuthorization> proofs) {
    UsernamePurchase._check(states.length == proofs.length);
    final items = <core.BatchAuthorization>[];
    for (var i = 0; i < states.length; i++) {
      final old = proofs[i], v = old.checkout, s = states[i];
      UsernamePurchase._check(
        s.nonce == v.nonce &&
            s.priorityEnd == v.priorityEndsAt &&
            s.holder == v.legacy.holder &&
            s.context.alias == v.context.alias &&
            s.context.network == v.context.network &&
            s.context.wallet == pin.helper,
      );
      items.add((
        recipient: old.recipient,
        delivery: old.delivery,
        checkout: (
          context: s.context,
          directory: v.directory,
          priorityEndsAt: v.priorityEndsAt,
          nonce: v.nonce,
          deadline: v.deadline,
          signature: v.signature,
          mode: v.mode,
          legacy: v.legacy,
        ),
      ));
    }
    return (helper: pin.helper, payer: buyer, key: identity.publicKey, items: items);
  }
}
