/// Native integration for a reviewed Flutter marketplace. Portable plugins
/// cannot create this host, pick an RPC URL or see signed authorizations.
library;

import 'dart:convert';

import 'package:uplink_plugin_sdk/username_marketplace.dart';

import '../wallet/username_chain.dart';
import '../wallet/username_purchase.dart';
import 'username_batches.dart';

typedef BatchHoldReview = Future<bool> Function(List<UsernameBatchRow> rows, String payer, bool Function() current);
typedef BatchPaymentReview = Future<bool> Function(UsernameBatchQuote quote, String payer, bool Function() current);

/// The wallet's availability check has no checkout grant or signing callbacks.
Future<UsernameBatchQuote?> previewUsernameBatch({
  required UsernamePurchase purchase,
  required List<UsernameBatchItem> items,
  required bool Function() current,
  required void Function(int limit) onLimit,
}) {
  final generation = Object();
  return _batchHost(
    purchase: purchase,
    generation: (scope) => scope == UsernameBatchScope.quote && current() ? generation : null,
    pin: UsernameChain.batchPin,
    onLimit: onLimit,
  ).quote(items);
}

/// The host owns both review screens. The first explicitly approves sharing
/// the payer and recipients with the issuer for a short hold. The second
/// approves the verified cost of this exact transaction, including gas.
UsernameBatches usernameBatchCheckout({
  required UsernamePurchase purchase,
  required Object? Function(UsernameBatchScope) generation,
  required BatchHoldReview hold,
  required BatchPaymentReview pay,
  required void Function(String hash) submitted,
  void Function(int limit)? onLimit,
  UsernameBatchPin pin = UsernameChain.batchPin,
}) => _batchHost(
  purchase: purchase,
  generation: generation,
  pin: pin,
  onLimit: onLimit,
  reviews: (hold: hold, pay: pay, submitted: submitted),
);

UsernameBatches _batchHost({
  required UsernamePurchase purchase,
  required Object? Function(UsernameBatchScope) generation,
  required UsernameBatchPin pin,
  void Function(int limit)? onLimit,
  ({BatchHoldReview hold, BatchPaymentReview pay, void Function(String) submitted})? reviews,
}) {
  UsernameBatchSession? session(UsernameBatchScope scope) {
    if (scope == UsernameBatchScope.register && reviews == null) return null;
    final grant = generation(scope);
    if (grant == null || !purchase.allowed() || purchase.external || !UsernameChain.validPin(pin)) return null;
    return (generation: grant, payer: purchase.buyer, chain: 143, registrar: pin.helper, revision: 1);
  }

  Future<UsernameBatchCheck<PreparedUsernameBatch>?> check(
    List<UsernameBatchItem> items,
    UsernameBatchSession bound,
    bool Function() current, {
    required bool readOnly,
  }) async {
    if (!current()) return null;
    try {
      final lookup =
          jsonDecode(
                await purchase.request(
                  jsonEncode({
                    'dir': 'premiumBatchLookup',
                    'names': [for (final item in items) item.name],
                  }),
                  'premiumBatchLookup',
                ),
              )
              as Map;
      if (!current() || lookup['dir'] != 'premiumBatchLookup' || lookup['ok'] != true) return null;
      final answers = (lookup['rows'] as List).cast<Map>();
      final limit = lookup['limit'] as int;
      if (answers.length != items.length || limit < 0 || limit > UsernameChain.batchLimit) return null;
      onLimit?.call(limit);
      final rows = <UsernameBatchRow>[];
      var available = 0;
      for (var i = 0; i < items.length; i++) {
        final answer = answers[i], item = items[i];
        if (answer['name'] != item.name) return null;
        final status = switch (answer['status']) {
          'available' || 'retry' => limit == 0 || available++ < limit ? UsernameBatchAvailability.available : UsernameBatchAvailability.deferred,
          'taken' => UsernameBatchAvailability.taken,
          'owned' => UsernameBatchAvailability.upgrade,
          'priority' || 'busy' || 'held' => UsernameBatchAvailability.reserved,
          'protected' => UsernameBatchAvailability.protected,
          'invalid' => UsernameBatchAvailability.invalid,
          _ => UsernameBatchAvailability.unavailable,
        };
        rows.add((item: item, availability: status));
      }
      final preview = UsernameBatchCheck<PreparedUsernameBatch>(rows: rows, expiresAt: DateTime.now().toUtc().add(const Duration(seconds: 30)));
      if (readOnly || reviews == null || limit == 0 || available == 0 || !current() || !await reviews.hold(preview.rows, bound.payer, current) || !current()) return preview;
      final order = await purchase.prepareBatch(
        [
          for (final row in rows)
            if (row.availability == UsernameBatchAvailability.available) (name: row.item.name, recipient: (row.item.recipient ?? bound.payer).toLowerCase()),
        ],
        pin,
        current,
      );
      if (!current()) return null;
      return UsernameBatchCheck.fromApproval(rows: rows, authorization: order, approval: order.approval);
    } catch (_) {
      // An absent or inconsistent directory response never authorizes payment.
      return null;
    }
  }

  Future<void> refresh(UsernameBatchReview<PreparedUsernameBatch> review) async {
    final outcome = await review.order.authorization.refresh();
    if (outcome == null) return;
    if (outcome.reverted) {
      review.failed();
    } else {
      review.settleVerified(outcome.settlement!);
    }
  }

  return UsernameBatchHost<PreparedUsernameBatch>(
    session: session,
    preview: (items, bound, current) => check(items, bound, current, readOnly: true),
    check: (items, bound, current) => check(items, bound, current, readOnly: false),
    confirm: (order, current) => reviews!.pay(order.quote, order.session.payer, current),
    submit: (review) async {
      final checkout = review.order.authorization;
      try {
        await checkout.submit(approved: review.allowed, submitted: reviews!.submitted);
        await refresh(review);
      } catch (_) {
        if (checkout.transaction == null) review.failed();
      }
    },
    refresh: refresh,
  );
}
