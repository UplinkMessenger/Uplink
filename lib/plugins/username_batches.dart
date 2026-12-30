/// Companion registration for reviewed Flutter integrations. The plugin
/// receives only display data. The host retains every authorization.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_plugin_sdk/username_marketplace.dart';

import '../wallet/username_chain.dart' show UsernameChain;

enum UsernameBatchScope { quote, register }

/// A fresh generation on every grant, account or wallet-session change, even
/// when the user subsequently returns to the same address. The registrar is
/// the pinned companion contract. The revision covers its deployment policy.
typedef UsernameBatchSession = ({Object generation, String payer, int chain, String registrar, int revision});

/// Preserve candidate order. Only a verified Rust approval and its native
/// preparation can enable checkout. T stays inside the reviewed host.
final class UsernameBatchCheck<T extends Object> {
  UsernameBatchCheck({required List<UsernameBatchRow> rows, required this.expiresAt})
    : rows = List.unmodifiable(rows),
      _approval = null,
      _authorization = null;

  UsernameBatchCheck.fromApproval({required List<UsernameBatchRow> rows, required T authorization, required core.BatchApproval approval})
    : rows = List.unmodifiable(rows),
      expiresAt = DateTime.fromMillisecondsSinceEpoch(approval.order.deadline * 1000, isUtc: true),
      _approval = approval,
      _authorization = authorization;

  final List<UsernameBatchRow> rows;
  final DateTime expiresAt;
  final core.BatchApproval? _approval;
  final T? _authorization;

  /// A native response for a different recipient, order, wallet or gas cap
  /// is never turned into a display quote.
  BigInt? _gas(UsernameBatchSession bound, BigInt prepaid) {
    final approval = _approval;
    if (approval == null) return null;
    final order = approval.order;
    final selected = rows.where((row) => row.availability == UsernameBatchAvailability.available).toList();
    if (order.collection.toLowerCase() != UsernameChain.collection ||
        selected.isEmpty ||
        selected.length > UsernameChain.batchLimit ||
        selected.length != order.rows.length ||
        order.value != prepaid.toString() ||
        order.payer.toLowerCase() != bound.payer.toLowerCase() ||
        order.helper.toLowerCase() != bound.registrar.toLowerCase()) {
      return null;
    }
    for (var i = 0; i < selected.length; i++) {
      final item = selected[i].item;
      final destination = (item.recipient ?? bound.payer).toLowerCase();
      if (order.rows[i].name != item.name || order.rows[i].recipient.toLowerCase() != destination) return null;
    }
    final fee = BigInt.tryParse(approval.maximumFee);
    final units = BigInt.tryParse(approval.fees.gas);
    final price = BigInt.tryParse(approval.fees.most);
    if (units == null ||
        units <= BigInt.zero ||
        price == null ||
        price <= BigInt.zero ||
        fee == null ||
        fee <= BigInt.zero ||
        units * price != fee ||
        (prepaid + fee).bitLength > 256 ||
        approval.maximumTotal != (prepaid + fee).toString()) {
      return null;
    }
    return fee;
  }
}

typedef UsernameBatchOrder<T extends Object> = ({UsernameBatchSession session, UsernameBatchQuote quote, DateTime checkedAt, T authorization});

/// Private to the native host. A pending transaction outlives its quote.
/// Recheck [allowed] immediately before signing or handing off to a wallet.
final class UsernameBatchReview<T extends Object> {
  UsernameBatchReview._(this.order, this._current)
    : _receipt = UsernameBatchReceipt(
        ticket: core.apiToken(''),
        results: [
          for (final row in order.quote.rows)
            row.availability == UsernameBatchAvailability.available ? UsernameBatchResult.pending : UsernameBatchResult.excluded,
        ],
      );

  final UsernameBatchOrder<T> order;
  final bool Function() _current;
  final _age = Stopwatch()..start();
  UsernameBatchReceipt _receipt;
  bool _revoked = false;
  bool _closed = false;

  bool get _valid {
    if (_age.elapsed >= const Duration(hours: 1) || !_current()) _revoked = true;
    return !_revoked;
  }

  bool allowed() => !_closed && _valid && _receipt.pending && DateTime.now().add(const Duration(seconds: 4)).isBefore(order.quote.expiresAt);

  /// Mark a verified revert or a known rejection before broadcast. A lost
  /// connection, RPC timeout or expired hold alone cannot prove a failure.
  void failed() {
    if (!_valid || !_receipt.pending) return;
    _receipt = UsernameBatchReceipt(
      ticket: _receipt.ticket,
      results: [for (final state in _receipt.results) state == UsernameBatchResult.pending ? UsernameBatchResult.failed : state],
      chargedWei: BigInt.zero,
    );
  }

  /// Accept only the Rust verifier's finalized settlement for this order.
  /// Reinsert the excluded input rows, preserving their original positions.
  bool settleVerified(core.BatchSettlement settlement) {
    if (!_valid || !_receipt.pending) return false;
    final results = [..._receipt.results];
    final payer = order.session.payer.toLowerCase();
    var submitted = 0;
    var skipped = 0;
    for (var i = 0; i < results.length; i++) {
      if (results[i] == UsernameBatchResult.excluded) continue;
      if (submitted >= settlement.outcomes.length) return false;
      final recipient = (order.quote.rows[i].item.recipient ?? payer).toLowerCase();
      switch (settlement.outcomes[submitted++]) {
        case 'minted' when recipient == payer:
          results[i] = UsernameBatchResult.minted;
        case 'gifted' when recipient != payer:
          results[i] = UsernameBatchResult.gifted;
        case 'skipped':
          results[i] = UsernameBatchResult.skipped;
          skipped++;
        default:
          return false;
      }
    }
    if (submitted == 0 || submitted != settlement.outcomes.length) return false;
    final paid = order.quote.prepaidWei;
    final refund = (paid ~/ BigInt.from(submitted)) * BigInt.from(skipped);
    if (settlement.refunded != refund.toString()) return false;
    _receipt = UsernameBatchReceipt(ticket: _receipt.ticket, results: results, chargedWei: paid - refund, refundedWei: refund);
    return true;
  }
}

typedef UsernameBatchRead<T extends Object> =
    Future<UsernameBatchCheck<T>?> Function(List<UsernameBatchItem> items, UsernameBatchSession session, bool Function() current);

/// Bind one instance to a reviewed integration. The host checks only distinct,
/// well-formed input. Each authorization is usable once, by this session only.
final class UsernameBatchHost<T extends Object> implements UsernameBatches {
  UsernameBatchHost({
    required UsernameBatchSession? Function(UsernameBatchScope scope) session,
    required UsernameBatchRead<T> check,
    UsernameBatchRead<T>? preview,
    required Future<bool> Function(UsernameBatchOrder<T> order, bool Function() current) confirm,
    required Future<void> Function(UsernameBatchReview<T> review) submit,
    Future<void> Function(UsernameBatchReview<T> review)? refresh,
  }) : _session = session,
       _check = check,
       _preview = preview,
       _confirm = confirm,
       _submit = submit,
       _refresh = refresh;

  final UsernameBatchSession? Function(UsernameBatchScope scope) _session;
  final UsernameBatchRead<T> _check;
  final UsernameBatchRead<T>? _preview;
  final Future<bool> Function(UsernameBatchOrder<T> order, bool Function() current) _confirm;
  final Future<void> Function(UsernameBatchReview<T> review) _submit;
  final Future<void> Function(UsernameBatchReview<T> review)? _refresh;
  UsernameBatchOrder<T>? _order;
  UsernameBatchReview<T>? _latest;
  bool _busy = false;
  bool _polling = false;

  @override
  Future<UsernameBatchQuote?> quote(List<UsernameBatchItem> items) async {
    if (_busy || (_latest?._valid == true && _latest!._receipt.pending)) return null;
    final bound = _session(UsernameBatchScope.quote);
    if (bound == null ||
        bound.chain != 143 ||
        core.walletAddress(bound.payer) == null ||
        core.walletAddress(bound.registrar) == null ||
        bound.payer.toLowerCase() == bound.registrar.toLowerCase()) {
      return null;
    }
    _order = null;
    if (items.isEmpty || items.length > 32 || items.any((i) => i.name.length > 128 || (i.recipient?.length ?? 0) > 128)) {
      throw ArgumentError('Expected 1–32 username rows with optional Monad addresses.');
    }
    final rows = [for (final item in items) _parse(item, bound)];
    final seen = <String>{};
    final duplicates = <String>{};
    for (final row in rows) {
      if (!seen.add(row.item.name)) duplicates.add(row.item.name);
    }
    // Never pick a winner between two recipients of the same spelling.
    final slots = <int>[];
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      if (row.availability != UsernameBatchAvailability.unavailable) continue;
      if (duplicates.contains(row.item.name)) {
        rows[i] = (item: row.item, availability: UsernameBatchAvailability.duplicate);
      } else {
        slots.add(i);
      }
    }

    if (slots.isEmpty) return UsernameBatchQuote(rows: rows, expiresAt: DateTime.now().toUtc(), prepaidWei: BigInt.zero);
    final checkout = _session(UsernameBatchScope.register) == bound;
    final read = checkout ? _check : _preview;
    if (read == null) return null;
    bool current() => _session(UsernameBatchScope.quote) == bound && (!checkout || _session(UsernameBatchScope.register) == bound);
    _busy = true;
    try {
      UsernameBatchCheck<T>? checked;
      try {
        checked = await read(List.unmodifiable([for (final i in slots) rows[i].item]), bound, current);
      } catch (_) {
        // Keep errors from the private issuer and wallet inside the host.
        return null;
      }
      if (checked == null || !current() || checked.rows.length != slots.length) return null;
      for (var j = 0; j < slots.length; j++) {
        final row = checked.rows[j];
        final original = rows[slots[j]].item;
        if (row.item.name != original.name || row.item.recipient != original.recipient) return null;
        rows[slots[j]] = row;
      }
      final names = [
        for (final row in rows)
          if (row.availability == UsernameBatchAvailability.available) row.item.name,
      ];
      final plan = names.isEmpty ? null : core.collectibleRegistration(names);
      if (names.isNotEmpty && (plan == null || plan.duplicates != 0 || plan.rejected.isNotEmpty || plan.total.symbol != 'MON')) return null;
      final amount = plan == null ? BigInt.zero : BigInt.parse(plan.total.units);
      final authorization = checked._authorization;
      final gas = checked._gas(bound, amount);
      if ((authorization == null) != (gas == null)) return null;
      final now = DateTime.now().toUtc();
      if (!checked.expiresAt.isAfter(now) || checked.expiresAt.isAfter(now.add(const Duration(minutes: 10)))) return null;
      final enabled = authorization != null && checkout;
      final result = UsernameBatchQuote(rows: rows, expiresAt: checked.expiresAt, prepaidWei: amount, maximumGasWei: enabled ? gas : null);
      if (enabled) _order = (session: bound, quote: result, checkedAt: now, authorization: authorization);
      return result;
    } finally {
      _busy = false;
    }
  }

  UsernameBatchRow _parse(UsernameBatchItem item, UsernameBatchSession bound) {
    final name = core.collectibleName(item.name);
    if (name == null) return (item: item, availability: UsernameBatchAvailability.invalid);
    final recipient = item.recipient == null ? null : core.walletAddress(item.recipient!);
    final blocked = [bound.registrar, UsernameChain.collection, UsernameChain.directory, UsernameChain.issuer, UsernameChain.token];
    final status = name.protected
        ? UsernameBatchAvailability.protected
        : item.recipient != null && (recipient == null || blocked.any((address) => address.toLowerCase() == recipient.toLowerCase()))
        ? UsernameBatchAvailability.invalidRecipient
        : UsernameBatchAvailability.unavailable;
    return (item: UsernameBatchItem(name.name, recipient: recipient ?? item.recipient), availability: status);
  }

  @override
  Future<UsernameBatchReceipt?> register(UsernameBatchQuote quote) async {
    final order = _order;
    if (_busy || order == null || !identical(order.quote, quote)) return null;
    _order = null;
    bool current() => _session(UsernameBatchScope.quote) == order.session && _session(UsernameBatchScope.register) == order.session;
    final review = UsernameBatchReview<T>._(order, current);
    if (!review.allowed()) return null;
    _busy = true;
    try {
      try {
        if (!await _confirm(order, review.allowed) || !review.allowed()) return null;
      } catch (_) {
        return null;
      }
      _latest = review;
      try {
        await _submit(review);
      } catch (_) {
        // The provider may already have broadcast. Leave the receipt pending.
      } finally {
        review._closed = true;
      }
      return review._valid ? review._receipt : null;
    } finally {
      _busy = false;
    }
  }

  @override
  Future<UsernameBatchReceipt?> progress(String ticket) async {
    final review = _latest;
    if (review == null || ticket != review._receipt.ticket || !review._valid) return null;
    if (!_polling && !_busy && review._receipt.pending && _refresh != null) {
      _polling = true;
      try {
        await _refresh(review);
      } catch (_) {
        // Finality remains unknown. Polling never submits an order.
      } finally {
        _polling = false;
      }
    }
    return review._valid && identical(_latest, review) ? review._receipt : null;
  }
}
