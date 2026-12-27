/// The pages that show Stardust on the chain's explorer to anyone.
library;

import 'package:uplink_core/uplink_core.dart' show moneyContracts;

import '../wallet/chains.dart';

abstract final class StardustChain {
  static final WalletChain chain = OwnChain.chain;

  /// The token's contract, and that of the bridge, which mints Stardust that leaves the app.
  static final token = WalletAsset.stardust.contract!, bridge = moneyContracts().bridge;

  /// The token's supply, holders and transfers; and only the transfers to and from [address].
  static final tokenPage = '${chain.explorer}/token/$token';
  static String holdingsPage(String address) => '$tokenPage?a=$address';
}
