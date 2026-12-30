/// Read-only public data supplied by an allowlisted native indexer. The app
/// controls the data source, chain, finality and deployment. No wallet grant.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_plugin_sdk/username_marketplace.dart';

enum UsernameFeedScope { listings, events, tokenEvents }

typedef UsernameActivityPage<T extends UsernameActivity> = ({BigInt finalizedBlock, UsernamePage<T> page});
typedef UsernameEventPage = UsernameActivityPage<UsernameMarketEvent>;
typedef UsernameFeedRead<T> = Future<T?> Function(String? cursor, int limit);

/// Return null when denied and a fresh generation on a grant or index change.
/// A cursor is valid only for that generation and that kind of page.
final class UsernameMarketFeedHost implements UsernameTokenFeed {
  UsernameMarketFeedHost({
    required Object? Function(UsernameFeedScope) generation,
    required UsernameFeedRead<UsernamePage<UsernameListing>> listings,
    required UsernameFeedRead<UsernameEventPage> events,
    UsernameFeedRead<UsernameActivityPage<UsernameTokenEvent>>? tokenEvents,
  }) : _generation = generation,
       _listings = listings,
       _events = events,
       _tokenEvents = tokenEvents;

  final Object? Function(UsernameFeedScope) _generation;
  final UsernameFeedRead<UsernamePage<UsernameListing>> _listings;
  final UsernameFeedRead<UsernameEventPage> _events;
  final UsernameFeedRead<UsernameActivityPage<UsernameTokenEvent>>? _tokenEvents;
  final _next = <UsernameFeedScope, ({Object generation, String cursor})>{};
  final _reading = <UsernameFeedScope>{};

  Future<UsernamePage<T>?> _read<T>(UsernameFeedScope scope, String? cursor, int limit, Future<UsernamePage<T>?> Function() read) async {
    final generation = _generation(scope);
    if (generation == null) {
      _next.remove(scope);
      return null;
    }
    if (limit < 1 || limit > 50) throw RangeError.range(limit, 1, 50, 'limit');
    if (cursor != null && _next[scope] != (generation: generation, cursor: cursor)) return null;
    if (!_reading.add(scope)) return null;
    // A failed or invalidated page must be restarted from the first page.
    _next.remove(scope);
    try {
      final page = await read();
      if (generation != _generation(scope) || page == null || page.items.length > limit) return null;
      final next = page.nextCursor;
      if (next != null) {
        if (next == cursor || next.length > 256 || !RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(next)) return null;
        _next[scope] = (generation: generation, cursor: next);
      }
      return page;
    } finally {
      _reading.remove(scope);
    }
  }

  @override
  Future<UsernamePage<UsernameListing>?> listings({String? cursor, int limit = 20}) => _read(UsernameFeedScope.listings, cursor, limit, () async {
    final page = await _listings(cursor, limit);
    if (page == null || page.items.length > limit) return null;
    final seen = <String>{};
    final now = DateTime.now().toUtc();
    for (final offer in page.items) {
      if (!seen.add(offer.name) ||
          core.collectibleName(offer.name)?.name != offer.name ||
          !_revision(offer.revision) ||
          !offer.expiresAt.isAfter(now) ||
          _sale(offer.price) == null) {
        return null;
      }
    }
    return page;
  });

  @override
  Future<UsernamePage<UsernameMarketEvent>?> events({String? cursor, int limit = 20}) => _activity(UsernameFeedScope.events, cursor, limit, _events);

  @override
  Future<UsernamePage<UsernameTokenEvent>?> tokenEvents({String? cursor, int limit = 20}) =>
      _activity(UsernameFeedScope.tokenEvents, cursor, limit, _tokenEvents);

  Future<UsernamePage<T>?> _activity<T extends UsernameActivity>(
    UsernameFeedScope scope,
    String? cursor,
    int limit,
    UsernameFeedRead<UsernameActivityPage<T>>? source,
  ) => _read(scope, cursor, limit, () async {
    final result = await source?.call(cursor, limit);
    if (result == null || result.finalizedBlock < BigInt.zero || result.page.items.length > limit) return null;
    final seen = <(String, int)>{};
    for (final event in result.page.items) {
      if (event.blockNumber < BigInt.zero ||
          event.blockNumber > result.finalizedBlock ||
          event.logIndex < 0 ||
          !RegExp(r'^0x[0-9a-f]{64}$').hasMatch(event.transactionHash) ||
          event.transactionHash == '0x${'0' * 64}' ||
          !seen.add((event.transactionHash, event.logIndex)) ||
          event is UsernameMarketEvent && core.collectibleName(event.name)?.name != event.name ||
          event is UsernameTokenEvent && !RegExp(r'^[0-9a-f]{64}$').hasMatch(event.key)) {
        return null;
      }
      final valid = switch (event.kind) {
        UsernameMarketEventKind.minted => event.revision == null && event.price == null,
        UsernameMarketEventKind.cancelled => _revision(event.revision) && event.price == null,
        UsernameMarketEventKind.listed ||
        UsernameMarketEventKind.sold => _revision(event.revision) && event.price != null && _sale(event.price!) != null,
      };
      if (!valid) return null;
    }
    return result.page;
  });

  static bool _revision(BigInt? revision) => revision != null && revision > BigInt.zero && revision.bitLength <= 256;

  static UsernameSaleQuote? _sale(UsernamePrice gross) {
    final sale = core.collectibleSaleQuote(chain: 143, symbol: gross.currency.name.toUpperCase(), units: gross.units.toString());
    if (sale == null) return null;
    return (gross: gross, feeUnits: BigInt.parse(sale.fee.units), proceedsUnits: BigInt.parse(sale.proceeds.units));
  }

  @override
  Future<UsernameSaleQuote?> saleQuote(UsernamePrice gross) async => _generation(UsernameFeedScope.listings) == null ? null : _sale(gross);
}
