/// The pages that show Stardust on the chain's explorer to anyone.
library;

import 'package:uplink_core/uplink_core.dart' show OnChain, stardustNetwork;

import '../wallet/chains.dart';

abstract final class StardustChain {
  static final _pins = stardustNetwork();
  static final WalletChain chain = WalletChain.of(_pins.chain)!;
  static bool get mainnet => chain == WalletChain.monad;

  /// The token's contract, and that of the bridge, which mints Stardust that leaves the app.
  static final token = _pins.token, bridge = _pins.bridge;

  /// A cached testnet balance cannot be presented as mainnet funds.
  static OnChain? current(OnChain? value) => value != null && value.chain == chain.id && value.token.toLowerCase() == token.toLowerCase() ? value : null;

  /// The token's supply, holders and transfers; and only the transfers to and from [address].
  static final tokenPage = '${chain.explorer}/token/$token';
  static String holdingsPage(String address) => '$tokenPage?a=$address';
}
