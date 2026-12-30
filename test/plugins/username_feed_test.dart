import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/plugins/username_feed.dart';
import 'package:uplink_plugin_sdk/username_marketplace.dart';

void main() {
  final revision = BigInt.parse('9007199254740993');
  final gross = UsernamePrice(UsernameCurrency.usdc, BigInt.from(100000000));
  final now = DateTime.now().toUtc();
  UsernameListing offer({String name = 'alice', BigInt? version, DateTime? expiry, UsernamePrice? price}) =>
      UsernameListing(name: name, price: price ?? gross, revision: version ?? revision, expiresAt: expiry ?? now.add(const Duration(hours: 1)));
  UsernameMarketEvent event(UsernameMarketEventKind kind, {UsernamePrice? price, BigInt? version, int index = 1, int block = 50, String? hash}) =>
      UsernameMarketEvent(
        name: 'alice',
        kind: kind,
        blockNumber: BigInt.from(block),
        transactionHash: hash ?? '0x${'a' * 64}',
        logIndex: index,
        revision: version,
        price: price,
      );

  late UsernameMarketFeed feed;
  late Map<UsernameFeedScope, Object> permissions;
  late List<String?> cursors;
  late UsernamePage<UsernameListing> listings;
  late UsernamePage<UsernameMarketEvent> events;
  Completer<void>? loading;
  setUp(() {
    permissions = {for (final scope in UsernameFeedScope.values) scope: Object()};
    cursors = [];
    loading = null;
    listings = UsernamePage([offer()], nextCursor: 'next-listings');
    events = UsernamePage([event(UsernameMarketEventKind.minted)], nextCursor: 'next-events');
    feed = UsernameMarketFeedHost(
      generation: (scope) => permissions[scope],
      listings: (cursor, limit) async {
        cursors.add(cursor);
        await loading?.future;
        return listings;
      },
      events: (cursor, limit) async {
        cursors.add(cursor);
        return (finalizedBlock: BigInt.from(50), page: events);
      },
    );
  });

  test('one grant per feed and cursors tied to that generation and page', () async {
    final first = (await feed.listings(limit: 1))!;
    expect(first.items.single.revision, revision);
    expect(first.items.clear, throwsUnsupportedError);
    expect(await feed.events(cursor: first.nextCursor), isNull);
    expect(await feed.listings(cursor: 'guessed'), isNull);
    expect(cursors, [null]);
    permissions[UsernameFeedScope.listings] = Object();
    expect(await feed.listings(cursor: first.nextCursor), isNull);
    permissions.remove(UsernameFeedScope.listings);
    expect(await feed.listings(), isNull);
    expect(await feed.saleQuote(gross), isNull);
    final page = (await feed.events())!;
    events = UsernamePage([]);
    expect((await feed.events(cursor: page.nextCursor))!.items, isEmpty);
    expect(await feed.events(cursor: page.nextCursor), isNull);
    expect(cursors, [null, null, 'next-events']);
  });

  test('bound requests, responses and cursor length, reject endless pagination', () async {
    for (final limit in [0, 51]) {
      await expectLater(feed.events(limit: limit), throwsRangeError);
    }
    expect(cursors, isEmpty);
    listings = UsernamePage([offer(), offer(name: 'maya')]);
    expect(await feed.listings(limit: 1), isNull);
    for (final invalid in ['', 'x' * 257, 'https://invalid.test']) {
      listings = UsernamePage([offer()], nextCursor: invalid);
      expect(await feed.listings(), isNull);
    }
    final page = (await feed.events())!;
    expect(await feed.events(cursor: page.nextCursor), isNull);
  });

  test('a revoked grant cannot finish a read or retrieve a second page', () async {
    loading = Completer<void>();
    final pending = feed.listings();
    expect(await feed.listings(), isNull);
    permissions.remove(UsernameFeedScope.listings);
    loading!.complete();
    expect(await pending, isNull);
    expect(cursors, [null]);
  });

  test('reject duplicate names, expired offers, tags, zero revisions and prices below the floor', () async {
    for (final list in [
      [offer(), offer()],
      [offer(expiry: now)],
      [offer(name: 'alice#0123')],
      [offer(name: '@Alice')],
      [offer(version: BigInt.zero)],
      [offer(version: BigInt.one << 256)],
      [offer(price: UsernamePrice(UsernameCurrency.mon, BigInt.from(33)))],
    ]) {
      listings = UsernamePage(list);
      expect(await feed.listings(), isNull);
    }
  });

  test('include only finalized and uniquely identified events with terms for their kind', () async {
    final minted = event(UsernameMarketEventKind.minted);
    final listed = event(UsernameMarketEventKind.listed, version: revision, price: gross, index: 2);
    final sold = event(UsernameMarketEventKind.sold, version: revision, price: gross, index: 3);
    final cancelled = event(UsernameMarketEventKind.cancelled, version: revision, index: 4);
    events = UsernamePage([minted, listed, sold, cancelled]);
    expect((await feed.events())!.items, [minted, listed, sold, cancelled]);
    for (final list in [
      [minted, minted],
      [event(UsernameMarketEventKind.minted, block: 51)],
      [event(UsernameMarketEventKind.minted, index: -1)],
      [event(UsernameMarketEventKind.minted, version: revision)],
      [event(UsernameMarketEventKind.minted, hash: '0x1234')],
      [event(UsernameMarketEventKind.listed, price: gross)],
      [event(UsernameMarketEventKind.sold, version: revision)],
      [event(UsernameMarketEventKind.cancelled, version: revision, price: gross)],
    ]) {
      events = UsernamePage(list);
      expect(await feed.events(), isNull);
    }
  });

  test('sale quotes use the Rust settlement split and avoid floating point', () async {
    final split = (await feed.saleQuote(gross))!;
    expect(split.feeUnits, BigInt.from(3000000));
    expect(split.proceedsUnits, BigInt.from(97000000));
    expect(await feed.saleQuote(UsernamePrice(UsernameCurrency.mon, BigInt.from(33))), isNull);
    for (final units in [BigInt.from(34), BigInt.parse('1000000000000000099')]) {
      final price = UsernamePrice(UsernameCurrency.mon, units);
      final sale = (await feed.saleQuote(price))!;
      expect(sale.gross, same(price));
      expect(sale.feeUnits, units * BigInt.from(3) ~/ BigInt.from(100));
      expect(sale.proceedsUnits + sale.feeUnits, units);
    }
  });
}
