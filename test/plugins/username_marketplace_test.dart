import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/plugins/username_marketplace.dart';
import 'package:uplink_plugin_sdk/username_marketplace.dart';

void main() {
  final price = UsernamePrice(UsernameCurrency.mon, BigInt.from(10).pow(18) + BigInt.one);
  final deadline = DateTime.utc(2032);
  final offer = UsernameListing(name: 'alice', revision: BigInt.parse('9007199254740993'), price: price, expiresAt: deadline);

  test('prices and listing revisions retain every base unit, including on web', () {
    final order = UsernameIntent.buy(offer);
    expect(order.name, 'alice');
    expect(order.price!.units.toString(), '1000000000000000001');
    expect(order.revision.toString(), '9007199254740993');
    expect(order.expiresAt, deadline);
    expect(UsernameCurrency.usdc.decimals, 6);
    expect(UsernameCurrency.mon.decimals, 18);
    for (final amount in [BigInt.zero, -BigInt.one, BigInt.one << 256]) {
      expect(() => UsernamePrice(UsernameCurrency.usdc, amount), throwsArgumentError);
    }
  });

  late Set<UsernameScope> scopes;
  late List<String> calls;
  late bool approved;
  late Completer<void> reviewed;
  late UsernameMarketplace market;
  setUp(() {
    scopes = UsernameScope.values.toSet();
    calls = [];
    approved = true;
    reviewed = Completer<void>();
    market = UsernameMarketplaceHost(
      allowed: (scope) => scopes.contains(scope),
      lookup: (name) async {
        calls.add('lookup');
        await reviewed.future;
        return UsernameLookup(name, UsernameAvailability.collectible, listing: offer);
      },
      confirmShare: () async {
        calls.add('consent');
        await reviewed.future;
        return approved;
      },
      selectedNames: () async {
        calls.add('names');
        return [(name: 'alice', bound: true, primary: true)];
      },
      confirm: (request) async {
        calls.add('review ${request.action.name}');
        await reviewed.future;
        return approved;
      },
      submit: (request, stillAllowed) async {
        expect(stillAllowed(), isTrue);
        calls.add('submit ${request.action.name}');
        return UsernameOutcome.pending;
      },
    );
  });

  test('a lookup grant cannot read a collection or present a transaction', () async {
    scopes = {UsernameScope.lookup};
    reviewed.complete();
    expect((await market.lookup('alice'))?.listing, offer);
    expect(await market.mine(), isNull);
    expect(await market.request(UsernameIntent.buy(offer)), UsernameOutcome.unavailable);
    expect(calls, ['lookup']);
  });

  test('a disabled integration loses public and private results still in flight', () async {
    final lookup = market.lookup('alice');
    final mine = market.mine();
    scopes.clear();
    reviewed.complete();
    expect(await lookup, isNull);
    expect(await mine, isNull);
    expect(calls, ['lookup', 'consent']);
  });

  test('consent is requested every time, and declined access reads no collection', () async {
    reviewed.complete();
    approved = false;
    expect(await market.mine(), isNull);
    expect(calls, ['consent']);
    approved = true;
    final names = await market.mine();
    expect(names!.single.primary, isTrue);
    expect(names.clear, throwsUnsupportedError);
    expect(calls, ['consent', 'consent', 'names']);
  });

  test('an outstanding confirmation cannot be duplicated or survive revocation', () async {
    final buy = market.request(UsernameIntent.buy(offer));
    expect(await market.mine(), isNull);
    expect(await market.request(UsernameIntent.buy(offer)), UsernameOutcome.unavailable);
    scopes.clear();
    reviewed.complete();
    expect(await buy, UsernameOutcome.unavailable);
    expect(calls, ['review buy']);
  });

  test('every action needs a fresh review, including free gifts and changing the primary alias', () async {
    reviewed.complete();
    for (final intent in [
      const UsernameIntent.reserve('alice'),
      UsernameIntent.mint('alice', price),
      const UsernameIntent.bind('alice'),
      const UsernameIntent.primary('alice'),
      const UsernameIntent.gift('alice'),
      UsernameIntent.list('alice', price, deadline),
      UsernameIntent.cancel(offer),
      UsernameIntent.buy(offer),
    ]) {
      calls.clear();
      approved = false;
      expect(await market.request(intent), UsernameOutcome.declined);
      expect(calls, ['review ${intent.action.name}']);
      approved = true;
      expect(await market.request(intent), UsernameOutcome.pending);
      expect(calls, ['review ${intent.action.name}', 'review ${intent.action.name}', 'submit ${intent.action.name}']);
    }
  });
}
