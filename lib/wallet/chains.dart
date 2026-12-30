/// The chains and coins that the wallets have (native/core/src/money/chain.rs): MON and USDC on Monad in a connected
/// wallet, MON and Stardust in the built-in one. An amount is its count of the smallest unit, as a [BigInt] and never a
/// double, and is read and written by the core.
library;

import 'package:uplink_core/uplink_core.dart' as core;

/// The shared wallet catalog, loaded once with the chain and asset wrappers.
final walletCatalog = core.walletCatalog();

/// A chain that coins are sent on.
class WalletChain {
  WalletChain._(this._it);
  final core.ChainSeen _it;

  /// Its number (EIP-155), and "Monad".
  int get id => _it.id;
  String get name => _it.name;

  /// The coin that every fee on it is paid in.
  String get symbol => _it.symbol;

  /// The site where a person can look a transfer up.
  String get explorer => _it.explorer;
  String get explorerName => _it.explorerName;
  String txPage(String hash) => core.walletTxPage(id, hash)!;
  String addressPage(String address) => core.walletAddressPage(id, address)!;

  /// Every chain that a card may name, and those that a connected wallet has.
  static final List<WalletChain> known = [for (final it in core.moneyChains()) WalletChain._(it)];
  static final monad = of(walletCatalog.monad)!;
  static final all = [for (final id in walletCatalog.chains) of(id)!];
  static final _byId = {for (final chain in known) chain.id: chain};
  static WalletChain? of(int id) => _byId[id];

  @override
  String toString() => name;
}

/// Match the whole units reported by the account for a direct token read.
int wholeStardust(BigInt units) => (units ~/ BigInt.from(10).pow(WalletAsset.stardust.places)).toInt();

/// Something that can be sent: a chain's own coin, or a token on it.
class WalletAsset {
  WalletAsset._(this._it) : chain = WalletChain.of(_it.chain)!;
  final core.CoinSeen _it;
  final WalletChain chain;

  /// Its name where something is kept: "143", "143:usdc".
  String get id => _it.id;

  /// "USDC", "USD Coin".
  String get symbol => _it.symbol;
  String get name => _it.name;

  /// How many decimal places its smallest unit has.
  int get places => _it.places;

  /// The token's contract; null for the chain's own coin.
  String? get contract => _it.token;
  bool get native => contract == null;

  /// "USDC on Monad": a coin is never named without its chain, for on another it never arrives.
  String get label => '$symbol on ${chain.name}';

  /// "25 USDC on Monad".
  String amount(BigInt units) => '${coinsWords(units, places: places)} $label';

  static final List<WalletAsset> known = [for (final it in core.moneyCoins()) WalletAsset._(it)];

  /// What a connected wallet sends, and what the built-in one does.
  static final all = [for (final id in walletCatalog.connected) ofId(id)!], builtIn = [for (final id in walletCatalog.builtIn) ofId(id)!];
  static final mon = nativeOf(WalletChain.monad), usdcMonad = ofId(walletCatalog.usdc)!;
  static final stardust = ofId(walletCatalog.stardust)!;
  static final usdmMonad = known.singleWhere((asset) => asset.chain == WalletChain.monad && asset.symbol == 'USDm');
  static final portfolio = List<WalletAsset>.unmodifiable([mon, usdcMonad, usdmMonad]);

  static List<WalletAsset> on(WalletChain chain) => [for (final id in core.walletAssets(false, chain.id)) ofId(id)!];
  static WalletAsset nativeOf(WalletChain chain) => ofId(chain._it.nativeCoin)!;
  static final _byId = {for (final asset in known) asset.id: asset};
  static WalletAsset? ofId(String id) => _byId[id];

  @override
  String toString() => label;
}

/// Where the built-in wallet is: on the one chain that has Stardust.
abstract final class OwnChain {
  static final chain = WalletAsset.stardust.chain;
}

/// What [typed] is in the smallest unit, or null where it is no amount. "." and "," both stand before the decimals, so
/// "1,000" is one and no thousand: what is about to be sent is always shown back.
BigInt? parseCoins(String typed, {int places = 18}) => switch (core.coinsTyped(typed, places)) {
  final units? => BigInt.parse(units),
  _ => null,
};

/// [units] written out in full: "0.05", "1234.000000000000000001".
String coinsWords(BigInt units, {int places = 18}) => core.coinsSaid('$units', places);

/// [units] with at most [most] decimals, for a line that says roughly how much is held: cut, never rounded up.
String coinsAbout(BigInt units, {int places = 18, int most = 4}) => core.coinsSaidAbout(units: '$units', places: places, most: most);

/// [text] as an address that coins can go to, with its checksum in its capitals; null where it is none.
String? readAddress(String text) => core.walletAddress(text);

/// Whether the two are one address, however each is capitalised.
bool sameAddress(String a, String b) => core.walletSameAddress(a, b);

/// "0x5290…C8d2": enough of both ends to tell one from another at a glance. One that is about to be paid is shown whole.
String shortAddress(String address) => address.length < 12 ? address : '${address.substring(0, 6)}…${address.substring(address.length - 4)}';
