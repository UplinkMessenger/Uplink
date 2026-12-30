/// Typed requests for a reviewed Flutter marketplace. A portable file can only
/// open the built-in username page through its separate usernames.open grant.
library;

/// Prices are always integer base units. The host pins network and contracts.
enum UsernameCurrency {
  mon(18),
  usdc(6);

  const UsernameCurrency(this.decimals);
  final int decimals;
}

final class UsernamePrice {
  UsernamePrice(this.currency, this.units) {
    if (units <= BigInt.zero || units.bitLength > 256) {
      throw ArgumentError.value(units, 'units', 'Expected a positive uint256 amount.');
    }
  }

  final UsernameCurrency currency;
  final BigInt units;
}

/// A snapshot for display and stale-offer detection. The host always checks
/// the live owner, buyer restriction, revision, expiry and terms again.
final class UsernameListing {
  const UsernameListing({required this.name, required this.revision, required this.price, required this.expiresAt});

  final String name;
  final BigInt revision;
  final UsernamePrice price;
  final DateTime expiresAt;
}

enum UsernameAvailability { invalid, protected, available, held, claimed, collectible }

/// Public directory results never identify the requesting account or wallet.
final class UsernameLookup {
  const UsernameLookup(this.name, this.availability, {this.listing});
  final String name;
  final UsernameAvailability availability;
  final UsernameListing? listing;
}

/// Only names the user chose to share. Multiple aliases can be bound, with
/// one primary username. A sale transfers no identity credentials.
typedef OwnedUsername = ({String name, bool bound, bool primary});

enum UsernameAction { reserve, mint, bind, primary, gift, list, cancel, buy }

/// A suggestion for Uplink's confirmation screen. Recipients, signing account,
/// network, contract and transaction data are always selected in the host.
final class UsernameIntent {
  const UsernameIntent._(this.action, this.name, {this.price, this.expiresAt, this.revision});

  const UsernameIntent.reserve(String name) : this._(UsernameAction.reserve, name);
  const UsernameIntent.mint(String name, UsernamePrice price) : this._(UsernameAction.mint, name, price: price);
  const UsernameIntent.bind(String name) : this._(UsernameAction.bind, name);
  const UsernameIntent.primary(String name) : this._(UsernameAction.primary, name);
  const UsernameIntent.gift(String name) : this._(UsernameAction.gift, name);
  const UsernameIntent.list(String name, UsernamePrice price, DateTime expiresAt)
    : this._(UsernameAction.list, name, price: price, expiresAt: expiresAt);
  UsernameIntent.cancel(UsernameListing listing) : this._(UsernameAction.cancel, listing.name, revision: listing.revision);
  UsernameIntent.buy(UsernameListing listing)
    : this._(UsernameAction.buy, listing.name, price: listing.price, expiresAt: listing.expiresAt, revision: listing.revision);

  final UsernameAction action;
  final String name;
  final UsernamePrice? price;
  final DateTime? expiresAt;
  final BigInt? revision;
}

/// A submission is pending and may still fail. If a call becomes unavailable
/// after confirmation, refresh before retrying. Never infer finality locally.
enum UsernameOutcome { unavailable, declined, stale, pending, confirmed }

/// An optional host service for trusted Flutter code. No credential, raw
/// signature, RPC operation or arbitrary transaction entry point is exposed.
abstract interface class UsernameMarketplace {
  /// Null means unavailable or denied. Only [UsernameAvailability.available]
  /// is a positive availability result.
  Future<UsernameLookup?> lookup(String name);

  /// A new native permission prompt each time. Null means nothing was shared.
  Future<List<OwnedUsername>?> mine();

  /// Always goes through a fresh host review before any state change.
  Future<UsernameOutcome> request(UsernameIntent intent);
}

/// A local quote. No directory request, hold or wallet prompt has run yet.
final class UsernameRegistrationPlan {
  UsernameRegistrationPlan({required List<String> names, required this.duplicates, required this.totalWei}) : names = List.unmodifiable(names);

  final List<String> names;
  final int duplicates;

  /// Total mint price in MON base units. Each transaction also requires gas.
  final BigInt totalWei;
}

/// Only a confirmed mint in this review counts as registered. Pending can
/// outlive the screen, and must never be retried automatically.
enum UsernameRegistrationState { queued, ready, unavailable, paused, skipped, pending, registered }

final class UsernameRegistrationProgress {
  UsernameRegistrationProgress({required this.ticket, required this.closed, required Map<String, UsernameRegistrationState> states})
    : states = Map.unmodifiable(states);
  final String ticket;
  final bool closed;
  final Map<String, UsernameRegistrationState> states;
}

/// Optional, separately granted companion to [UsernameMarketplace]. The
/// caller submits names only. Uplink selects the wallet and reviews each fee.
/// Null means denied, busy, expired or otherwise unavailable.
abstract interface class UsernameRegistrations {
  /// Throws [ArgumentError] for an invalid list. No partial orders.
  Future<UsernameRegistrationPlan?> prepare(List<String> names);

  /// Opens one review, returning a temporary request ticket.
  Future<UsernameRegistrationProgress?> register(List<String> names);

  /// Returns only the names this client submitted in the current session.
  Future<UsernameRegistrationProgress?> progress(String ticket);
}
