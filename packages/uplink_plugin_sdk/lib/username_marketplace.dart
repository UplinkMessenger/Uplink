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

/// One input row. A null recipient means the selected payer. A gift must
/// specify a Monad address for the host to verify and show before signing.
final class UsernameBatchItem {
  const UsernameBatchItem(this.name, {this.recipient});
  final String name;
  final String? recipient;
}

/// Only available rows enter this transaction. Deferred rows need another
/// quote and approval. A holder upgrade uses Uplink's single-name checkout.
enum UsernameBatchAvailability { available, deferred, reserved, taken, protected, invalid, invalidRecipient, duplicate, upgrade, unavailable }

typedef UsernameBatchRow = ({UsernameBatchItem item, UsernameBatchAvailability availability});

/// Display copy of a single native checkout. The first row matches the first
/// input, even when invalid. No wallet, signatures or calldata are returned.
final class UsernameBatchQuote {
  UsernameBatchQuote({required List<UsernameBatchRow> rows, required this.expiresAt, required this.prepaidWei, this.maximumGasWei})
    : rows = List.unmodifiable(rows);

  final List<UsernameBatchRow> rows;
  final DateTime expiresAt;

  /// Registration price for the available rows, excluding gas.
  final BigInt prepaidWei;

  /// Null for a preview without an executable checkout.
  final BigInt? maximumGasWei;
  BigInt? get maximumTotalWei => maximumGasWei == null ? null : prepaidWei + maximumGasWei!;
  bool get canRegister => maximumGasWei != null && prepaidWei > BigInt.zero && DateTime.now().add(const Duration(seconds: 4)).isBefore(expiresAt);
}

/// Excluded rows never entered the transaction. Skipped rows were submitted
/// and refunded. Failed marks a rejection before broadcast or a verified revert.
enum UsernameBatchResult { excluded, pending, minted, gifted, skipped, failed }

/// One outcome per quote row in the same order. Gas is separate. Both
/// registration amounts remain null while finality is unknown.
final class UsernameBatchReceipt {
  UsernameBatchReceipt({required this.ticket, required List<UsernameBatchResult> results, this.chargedWei, this.refundedWei})
    : results = List.unmodifiable(results);

  final String ticket;
  final List<UsernameBatchResult> results;
  final BigInt? chargedWei;
  final BigInt? refundedWei;
  bool get pending => results.contains(UsernameBatchResult.pending);
}

/// Optional reviewed batch service. Never retry a payment automatically.
/// Missing, expired and revoked grants return null.
abstract interface class UsernameBatches {
  /// Check up to 32 rows. The host limits how many can enter one checkout.
  Future<UsernameBatchQuote?> quote(List<UsernameBatchItem> items);

  /// Pass the exact quote the user saw, once. The host always asks again
  /// in native UI and rechecks the selected account and wallet before signing.
  Future<UsernameBatchReceipt?> register(UsernameBatchQuote quote);

  /// This session's in-memory receipt. A lost ticket proves no outcome.
  Future<UsernameBatchReceipt?> progress(String ticket);
}

enum UsernameMarketEventKind { minted, listed, cancelled, sold }

/// A public finalized event. Use (transactionHash, logIndex) to deduplicate.
/// Listings and sales include a price. Cancellations keep the listing revision.
sealed class UsernameActivity {
  const UsernameActivity({
    required this.kind,
    required this.blockNumber,
    required this.transactionHash,
    required this.logIndex,
    this.price,
    this.revision,
  });

  final UsernameMarketEventKind kind;
  final BigInt blockNumber;
  final String transactionHash;
  final int logIndex;
  final UsernamePrice? price;
  final BigInt? revision;
}

/// A spelling published by a holder or explicitly shared from this device.
final class UsernameMarketEvent extends UsernameActivity {
  const UsernameMarketEvent({
    required this.name,
    required super.kind,
    required super.blockNumber,
    required super.transactionHash,
    required super.logIndex,
    super.price,
    super.revision,
  });

  final String name;
}

/// Activity by the contract's public name key, with no spelling attached.
final class UsernameTokenEvent extends UsernameActivity {
  const UsernameTokenEvent({
    required this.key,
    required super.kind,
    required super.blockNumber,
    required super.transactionHash,
    required super.logIndex,
    super.price,
    super.revision,
  });

  /// The 64 lowercase hex digits of the name key without a 0x prefix.
  final String key;
}

final class UsernamePage<T> {
  UsernamePage(List<T> items, {this.nextCursor}) : items = List.unmodifiable(items);
  final List<T> items;

  /// Pass back unchanged to the same feed for the next page. Null ends it.
  final String? nextCursor;
}

/// All values use the gross price's currency and integer precision.
typedef UsernameSaleQuote = ({UsernamePrice gross, BigInt feeUnits, BigInt proceedsUnits});

/// Public reads, separately granted from private inventory and transactions.
abstract interface class UsernameMarketFeed {
  Future<UsernamePage<UsernameListing>?> listings({String? cursor, int limit = 20});
  Future<UsernamePage<UsernameMarketEvent>?> events({String? cursor, int limit = 20});
  Future<UsernameSaleQuote?> saleQuote(UsernamePrice gross);
}

/// Optional additional grant. This feed contains all public events, including
/// tokens whose holders have never published their spelling. Never infer one.
abstract interface class UsernameTokenFeed implements UsernameMarketFeed {
  Future<UsernamePage<UsernameTokenEvent>?> tokenEvents({String? cursor, int limit = 20});
}

/// Local build policy only. Deployment configuration says nothing about the
/// user's account, wallet balance, a listing or current sponsor availability.
/// Both amounts are integer SDUST base units on Monad mainnet.
final class UsernameStardustCapabilities {
  const UsernameStardustCapabilities({
    required this.deploymentConfigured,
    required this.chainId,
    required this.registrationUnits,
    required this.minimumSaleUnits,
    required this.saleFeeBps,
  });
  final bool deploymentConfigured;
  final int chainId;
  final BigInt registrationUnits;
  final BigInt minimumSaleUnits;
  final int saleFeeBps;
  String get currency => 'SDUST';
  int get decimals => 18;
  bool get requiresLiveCheck => true;
  bool get sponsoredGas => true;
}

/// Optional, separately granted handoff for a reviewed Flutter integration.
/// Portable packages retain their existing username lookup permission.
abstract interface class UsernameStardustMarket {
  /// Null when unsupported or the discovery grant has been revoked.
  Future<UsernameStardustCapabilities?> capabilities();

  /// Show the offer or its seller controls in Uplink. True means the host
  /// accepted the request. No signature, transaction or outcome is returned.
  /// A malformed or protected name raises [ArgumentError].
  Future<bool> open(String name, {required bool selling});
}
