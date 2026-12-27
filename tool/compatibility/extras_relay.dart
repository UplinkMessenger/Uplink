// Use the relay's own public price and signed first-message endpoints without
// attaching a wallet, a chain client, a voter or a transaction handler.
import 'package:ghost_relay/stardust_bridge.dart' show StardustBridge, StardustConfig;
import 'package:ghost_relay/stardust_hold.dart' show StardustHold, StardustHoldConfig;
import 'package:ghost_relay/stardust_v2.dart' show HoldSend, StardustV2Chain;

class _Offline implements StardustV2Chain, HoldSend {
  @override
  String get address => '0x${'4' * 40}';
  @override
  Future<int?> head() async => null;
  @override
  Never noSuchMethod(Invocation invocation) => throw UnsupportedError('No chain in the compatibility relay');
}

StardustBridge localPrices() {
  final offline = _Offline();
  final token = '0x${'1' * 40}';
  final hold = StardustHold(
    config: StardustHoldConfig(holdKey: List.filled(32, 2), treasury: '0x${'3' * 40}'),
    chain: offline,
    sender: offline,
    token: token,
    walletOf: (_) => null,
    holdsAName: (_) => true,
  )..load();
  // The two installs identify themselves with their signed price requests.
  // Once both are known, seed one held receipt in this in-memory store, as if
  // the transfer had already completed. No outside wallet or RPC is involved.
  final owners = <int, String>{};
  (int, Map<String, Object?>) route(String who, String what, Map<String, dynamic> body) {
    final answer = hold.route(who, what, body);
    if (what == 'dm-price' && answer.$1 == 200 && owners.length < 2) {
      final n = hold.priceOf(who);
      if (n == 25 || n == 50) owners[n] = who;
      if (owners.length == 2) {
        hold.done(owners[25]!, 'dm', 50, {'to': owners[50]!, 'id': '8' * 32}, toWallet: hold.address);
      }
    }
    return answer;
  }

  return StardustBridge(
      config: StardustConfig(chainId: 10143, rpc: const [], token: token, bridge: '0x${'2' * 40}', signerKey: List.filled(32, 1)),
      chain: offline,
      soulsOf: (_) => 0,
      freeOf: (_) => 0,
      takeFree: (_, _, _, _) => false,
      creditFree: (_, _, _, _) => 0,
      phoneKeyOf: (_) => null,
      whoOf: (_) => null,
      sinceOf: (_) => null,
    )
    ..holdRead = hold.read
    ..holdRoute = route;
}
