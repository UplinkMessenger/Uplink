/// Run offline from the Uplink repository root with:
/// dart --packages=.dart_tool/package_config.json packages/uplink_plugin_sdk/example/username_marketplace_demo.dart
///
/// These fakes exercise the developer-facing API without RPC, a signer or a
/// real account. The fixture pretends one name is taken during checkout.
library;

import 'dart:io' show stdout;

import 'package:uplink_plugin_sdk/username_marketplace.dart';

import 'username_marketplace.dart';

final _mon = BigInt.from(10).pow(18);
const _recipient = '0x3535353535353535353535353535353535353535';

final class _DemoBatches implements UsernameBatches {
  UsernameBatchQuote? _shown;
  var reviews = 0;

  @override
  Future<UsernameBatchQuote> quote(List<UsernameBatchItem> items) async {
    final rows = <UsernameBatchRow>[];
    for (final item in items) {
      rows.add((item: item, availability: rows.length < 3 ? UsernameBatchAvailability.available : UsernameBatchAvailability.deferred));
    }
    final eligible = rows.where((row) => row.availability == UsernameBatchAvailability.available);
    return _shown = UsernameBatchQuote(
      rows: rows,
      expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 5)),
      prepaidWei: _mon * BigInt.from(eligible.length),
      maximumGasWei: BigInt.from(12345),
    );
  }

  @override
  Future<UsernameBatchReceipt?> register(UsernameBatchQuote quote) async {
    if (!identical(quote, _shown) || !quote.canRegister) return null;
    _shown = null;
    reviews++;
    return UsernameBatchReceipt(
      ticket: 'demo',
      results: [
        for (final row in quote.rows)
          row.availability == UsernameBatchAvailability.available ? UsernameBatchResult.pending : UsernameBatchResult.excluded,
      ],
    );
  }

  @override
  Future<UsernameBatchReceipt?> progress(String ticket) async {
    if (ticket != 'demo' || reviews != 1) return null;
    return UsernameBatchReceipt(
      ticket: ticket,
      results: const [UsernameBatchResult.minted, UsernameBatchResult.gifted, UsernameBatchResult.skipped, UsernameBatchResult.excluded],
      chargedWei: _mon * BigInt.two,
      refundedWei: _mon,
    );
  }
}

final class _DemoFeed implements UsernameTokenFeed {
  final price = UsernamePrice(UsernameCurrency.usdc, BigInt.from(100000000));
  final revision = BigInt.parse('9007199254740993');

  @override
  Future<UsernamePage<UsernameListing>> listings({String? cursor, int limit = 20}) async =>
      UsernamePage([UsernameListing(name: 'sunrise', revision: revision, price: price, expiresAt: DateTime.now().add(const Duration(hours: 2)))]);

  @override
  Future<UsernameSaleQuote?> saleQuote(UsernamePrice gross) async =>
      identical(gross, price) ? (gross: gross, feeUnits: BigInt.from(3000000), proceedsUnits: BigInt.from(97000000)) : null;

  @override
  Future<UsernamePage<UsernameTokenEvent>> tokenEvents({String? cursor, int limit = 20}) async => UsernamePage([
    UsernameTokenEvent(
      kind: UsernameMarketEventKind.minted,
      key: 'a' * 64,
      transactionHash: '0x${'c' * 64}',
      blockNumber: BigInt.from(99),
      logIndex: 4,
    ),
  ]);

  @override
  Future<UsernamePage<UsernameMarketEvent>> events({String? cursor, int limit = 20}) async => UsernamePage([
    UsernameMarketEvent(
      name: 'sunrise',
      kind: cursor == null ? UsernameMarketEventKind.listed : UsernameMarketEventKind.sold,
      price: price,
      revision: revision,
      transactionHash: '0x${(cursor == null ? 'a' : 'b') * 64}',
      blockNumber: BigInt.from(cursor == null ? 100 : 101),
      logIndex: 1,
    ),
  ], nextCursor: cursor == null ? 'after-listing' : null);
}

void _check(bool condition) {
  if (!condition) throw StateError('Unexpected marketplace result.');
}

Future<void> main() async {
  final host = _DemoBatches();
  final ui = BatchExample(host);
  final shown = (await ui.preview('username,recipient\r\nsunrise,\r\n"moonrise",$_recipient\r\nrainbow\r\ncloudy'))!;
  _check(shown.rows[1].item.recipient == _recipient && shown.rows.first.item.recipient == null);
  _check(shown.maximumTotalWei == _mon * BigInt.from(3) + BigInt.from(12345));
  final pending = (await ui.review(shown))!;
  _check(pending.pending && pending.chargedWei == null);
  _check(await ui.next(shown, pending) == null && await ui.review(shown) == null);
  final settled = (await ui.refresh(pending))!;
  _check(!settled.pending && settled.results[1] == UsernameBatchResult.gifted);
  _check(settled.chargedWei! + settled.refundedWei! == shown.prepaidWei);
  final next = (await ui.next(shown, settled))!;
  _check(next.rows.single.item.name == 'cloudy' && host.reviews == 1);

  final UsernameMarketFeed feed = _DemoFeed();
  final offer = (await feed.listings())!.items.single;
  final split = (await feed.saleQuote(offer.price))!;
  _check(split.gross.units == split.feeUnits + split.proceedsUnits);
  final first = (await feed.events(limit: 1))!;
  final second = (await feed.events(cursor: first.nextCursor, limit: 1))!;
  _check(first.items.single.kind == UsernameMarketEventKind.listed && second.items.single.kind == UsernameMarketEventKind.sold);
  _check(second.items.single.revision == offer.revision && second.nextCursor == null);
  // A host can separately grant a key-only feed, even when a spelling is private.
  if (feed is UsernameTokenFeed) {
    final tokens = await feed.tokenEvents(limit: 1);
    _check(tokens!.items.single.key.length == 64 && tokens.items.single.kind == UsernameMarketEventKind.minted);
  }
  stdout.writeln('Offline checkout approved once. No wallet or network used.');
  for (var i = 0; i < shown.rows.length; i++) {
    final status = shown.rows[i].availability == UsernameBatchAvailability.deferred ? 'deferred' : settled.results[i].name;
    stdout.writeln('@${shown.rows[i].item.name}  $status');
  }
  stdout.writeln('Mint fees  ${settled.chargedWei! ~/ _mon} MON    Refund  ${settled.refundedWei! ~/ _mon} MON    Gas separate');
  stdout.writeln(
    '100 USDC sale    Uplink  ${split.feeUnits ~/ BigInt.from(1000000)} USDC    Seller  ${split.proceedsUnits ~/ BigInt.from(1000000)} USDC',
  );
}
