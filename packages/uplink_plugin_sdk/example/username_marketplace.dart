import 'dart:convert';

import 'package:uplink_plugin_sdk/username_marketplace.dart';

/// Inject the scoped service from the Uplink host. A UI can show the price and
/// deadline returned by [find] and call [buy] only after a deliberate press.
class MarketplaceExample {
  MarketplaceExample(this.market);
  final UsernameMarketplace market;

  Future<UsernameLookup?> find(String name) => market.lookup(name);
  Future<List<OwnedUsername>?> shareNames() => market.mine();
  Future<UsernameOutcome> reserve(String name) => market.request(UsernameIntent.reserve(name));
  Future<UsernameOutcome> makePrimary(String name) => market.request(UsernameIntent.primary(name));
  Future<UsernameOutcome> link(String name) => market.request(UsernameIntent.bind(name));
  Future<UsernameOutcome> gift(String name) => market.request(UsernameIntent.gift(name));
  Future<UsernameOutcome> list(String name, UsernamePrice price, DateTime deadline) => market.request(UsernameIntent.list(name, price, deadline));
  Future<UsernameOutcome> delist(UsernameListing shown) => market.request(UsernameIntent.cancel(shown));
  Future<UsernameOutcome> buy(UsernameListing shown) => market.request(UsernameIntent.buy(shown));

  /// The host verifies mainnet eligibility, the fixed 1 MON price and gas.
  Future<UsernameOutcome> mint(String name) {
    final one = UsernamePrice(UsernameCurrency.mon, BigInt.from(10).pow(18));
    return market.request(UsernameIntent.mint(name, one));
  }
}

/// A reviewed host can inject this service separately from public lookups.
/// Show the returned plan to the person before the review button is pressed.
class RegistrationExample {
  RegistrationExample(this.registrations);
  final UsernameRegistrations registrations;

  Future<UsernameRegistrationPlan?> preview(List<String> names) => registrations.prepare(names);
  Future<UsernameRegistrationProgress?> review(UsernameRegistrationPlan plan) => registrations.register(plan.names);
  Future<UsernameRegistrationProgress?> refresh(UsernameRegistrationProgress job) => registrations.progress(job.ticket);
}

/// One click to check the pasted list, then a separate click to request
/// native review. Never loop through register() or retry after a timeout.
class BatchExample {
  BatchExample(this.batches);
  final UsernameBatches batches;

  /// Plain lines or a simple two-column CSV. A blank recipient means self.
  /// Commas, quotes and newlines cannot occur inside a valid name or address.
  static List<UsernameBatchItem> parse(String text) {
    if (text.length > 8192) throw const FormatException('Paste up to 32 rows.');
    final items = <UsernameBatchItem>[];
    String field(String value) {
      value = value.trim();
      if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
        value = value.substring(1, value.length - 1).trim();
      }
      if (value.contains('"')) throw const FormatException('Unexpected quote in a field.');
      return value;
    }

    var first = true;
    for (final line in const LineSplitter().convert(text.replaceFirst(RegExp(r'^\uFEFF'), ''))) {
      if (line.trim().isEmpty) continue;
      final fields = line.split(',').map(field).toList();
      final header = first && fields.join(',').toLowerCase() == 'username,recipient';
      first = false;
      if (header) continue;
      if (fields.length > 2 || fields.first.isEmpty) throw const FormatException('Use one name and an optional wallet per row.');
      final recipient = fields.length == 2 && fields.last.isNotEmpty ? fields.last : null;
      items.add(UsernameBatchItem(fields.first, recipient: recipient));
      if (items.length > 32) throw const FormatException('Paste up to 32 rows.');
    }
    if (items.isEmpty) throw const FormatException('Add at least one name.');
    return List.unmodifiable(items);
  }

  Future<UsernameBatchQuote?> preview(String text) => batches.quote(parse(text));

  /// Call only after showing each row, its destination, price, gas and expiry.
  Future<UsernameBatchReceipt?> review(UsernameBatchQuote shown) async => shown.canRegister ? batches.register(shown) : null;

  Future<UsernameBatchReceipt?> refresh(UsernameBatchReceipt receipt) => batches.progress(receipt.ticket);

  /// Offer these on a separate button once the first transaction settles.
  /// Deliberately leave skipped, failed and pending names for manual review.
  Future<UsernameBatchQuote?> next(UsernameBatchQuote previous, UsernameBatchReceipt receipt) async {
    if (receipt.pending || receipt.results.length != previous.rows.length || receipt.chargedWei == null || receipt.refundedWei == null) {
      return null;
    }
    final remaining = [
      for (final row in previous.rows)
        if (row.availability == UsernameBatchAvailability.deferred) row.item,
    ];
    return remaining.isEmpty ? null : batches.quote(remaining);
  }
}
