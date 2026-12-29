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
  Future<UsernameOutcome> buy(UsernameListing shown) => market.request(UsernameIntent.buy(shown));

  /// Example testnet terms only. Fetch the active quote from Uplink in production.
  Future<UsernameOutcome> mintExample(String name, UsernameCurrency currency) {
    final one = UsernamePrice(currency, BigInt.from(10).pow(currency.decimals));
    return market.request(UsernameIntent.mint(name, one));
  }
}
