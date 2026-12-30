import 'dart:convert';
import 'dart:math' as math;
import 'package:uplink_core/uplink_core.dart' as core;
import 'chains.dart' show WalletAsset;
import 'rpc.dart';

typedef NameBlock = ({String hash, int height, int time});
typedef NameState = ({core.CollectibleContext context, String nonce, int priorityEnd, String holder, int accountNonce});
typedef NameFees = ({int gas, int tip, int maxFee, int nonce});

/// Targets come from this build, never from the directory, a plugin or a deep link.
class UsernameChain {
  UsernameChain({RpcPost? direct, RpcPost? via, int Function()? now})
    : _direct = direct ?? ChainRpc.straight,
      _via = via ?? ChainRpc.post,
      _now = now ?? _clock;
  final RpcPost _direct, _via;
  final int Function() _now;
  static int _clock() => DateTime.now().millisecondsSinceEpoch;
  static const directory = '0xc7d1a734ebe3dfffa1327dcfaa1df4558a13d8ea';
  static const collection = '0x914c2cc6966be297b95217a4eac0799e6896afbf';
  static const issuer = '0xd137a62792c41f2b3eee86d766e38a4944f20d52';
  static const treasury = '0xbeb2836305ef8a5d8968200e344c8cc709252a45';
  static const token = '0x754704bc059f8c67012fed69bc8a327a5aafb603';
  static const core.CollectibleNetwork network = (chain: 143, contract: collection, registrar: issuer, usdc: token);
  // Use independent providers for the burst of reads pinned to one block.
  // The account relay has its own, narrower list of permitted destinations.
  static final _directNodes = [Uri.https('rpc2.monad.xyz'), Uri.https('rpc3.monad.xyz')];
  static final _relayNodes = [Uri.https('rpc.monad.xyz'), Uri.https('rpc3.monad.xyz')];
  static final _noGas = Object();
  static final _hash = RegExp(r'^0x[0-9a-f]{64}$');
  static final _quantity = RegExp(r'^0x(0|[1-9a-f][0-9a-f]{0,14})$');
  static String _word(String hex) => '0x${hex.substring(2).padLeft(64, '0')}';
  static String _hex(int n) => '0x${n.toRadixString(16)}';
  static int _int(Object? value) {
    _require(value is String && _quantity.hasMatch(value));
    return int.parse(value as String);
  }

  static void _require(bool ok) {
    if (!ok) throw const FormatException('Username network checks failed');
  }

  Future<Object?> _ask(Uri uri, String method, List<Object?> params, {bool relay = false}) async {
    final post = relay ? _via : _direct;
    final body = jsonEncode({'jsonrpc': '2.0', 'method': method, 'params': params, 'id': 1});
    var result = await post(uri, body);
    // Retry a throttled public read once. Never repeat a submission, switch
    // transports or accept a single provider's view of the registry.
    if (!relay && result.status == 429 && const {'eth_call', 'eth_chainId', 'eth_getBlockByNumber'}.contains(method)) {
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      result = await post(uri, body);
    }
    _require(result.status == 200 && result.body.length <= 524288);
    final data = jsonDecode(utf8.decode(result.body)) as Map;
    _require(data['jsonrpc'] == '2.0' && data['id'] == 1);
    // A node can refuse to estimate gas when the payer has the price
    // but too little for gas. Never invent an estimate or quote in that case.
    if (method == 'eth_estimateGas' && !data.containsKey('result')) {
      final error = data['error'];
      final message = error is Map ? error['message'] : null;
      if (message is String && message.toLowerCase().contains('insufficient funds')) return _noGas;
    }
    _require(!data.containsKey('error') && data.containsKey('result'));
    return data['result'];
  }

  Future<List<Object?>> _both(String method, List<Object?> params, {bool relay = false}) =>
      Future.wait([for (final url in relay ? _relayNodes : _directNodes) _ask(url, method, params, relay: relay)]);

  Future<NameBlock> _finalized() async {
    final checks = await Future.wait([
      _both('eth_chainId', []),
      _both('eth_getBlockByNumber', ['finalized', false]),
    ]);
    _require(checks.first.every((id) => id == '0x8f'));
    final height = checks.last.cast<Map>().map((b) => _int(b['number'])).reduce(math.min);
    final blocks = await _both('eth_getBlockByNumber', [_hex(height), false]);
    final heads = {for (final b in blocks.cast<Map>()) (height: _int(b['number']), hash: b['hash'] as String, time: _int(b['timestamp']))};
    final head = heads.single;
    _require(head.height == height && _hash.hasMatch(head.hash) && head.hash != _word('0x0'));
    _fresh(head);
    return head;
  }

  void _fresh(NameBlock head) {
    final age = _now() ~/ 1000 - head.time;
    _require(age >= -3 && age <= 30);
  }

  Future<String> _read(NameBlock head, String data, {String target = collection}) async {
    final rows = await _both('eth_call', [
      {'to': target, 'data': data},
      {'blockHash': head.hash, 'requireCanonical': true},
    ]);
    final answer = rows.cast<String>().toSet().single;
    _require(answer.startsWith('0x') && answer.length >= 66 && answer.length <= 1026);
    return answer;
  }

  Future<NameState> snapshot(String name, String wallet, {bool bind = false, String? nonceCall}) async {
    final head = await _finalized();
    final r = await Future.wait([
      _read(head, '0x02fb0c5e'), // active
      _read(head, '0xc41c2f24'), // directory
      _read(head, '0x2b20e397', target: directory), // registrar
      _read(head, '0x238ac933'), // signer
      _read(head, '0x66ad2ed6'), // priorityEndsAt
      _read(head, '0xc002d23d'), // MINT_PRICE
      _read(head, '0x3e413bee'), // usdc
      _read(head, '0x61d027b3'), // treasury
      _read(head, core.collectibleRead(name, 'lookup')!),
      _read(head, core.collectibleRead(name, bind ? 'bindingNonce' : 'mintNonce')!),
      _read(head, core.collectibleRead(name, 'holder')!, target: directory),
      if (nonceCall != null) _read(head, nonceCall, target: directory),
    ]);
    _fresh(head);
    _require(
      r[0] == _word('0x1') &&
          r[1] == _word(directory) &&
          r[2] == _word(collection) &&
          r[3] == _word(issuer) &&
          _hash.hasMatch(r[4]) &&
          r[5] == _word('0xde0b6b3a7640000') &&
          r[6] == _word(token) &&
          r[7] == _word(treasury) &&
          _hash.hasMatch(r[9]) &&
          (nonceCall == null || _hash.hasMatch(r[11])),
    );
    final end = int.parse(r[4]);
    _require(end > 7776000 && head.time >= end - 7776000);
    final context = (network: network, alias: (name: name, reply: r[8]), wallet: wallet, now: _now());
    _require(core.collectibleView(network: network, alias: context.alias, now: context.now) != null);
    return (context: context, nonce: r[9], priorityEnd: end, holder: r[10], accountNonce: nonceCall == null ? 0 : int.parse(r[11]));
  }

  /// Do not associate the buyer's IP with their funding address. A proxy can
  /// prevent a quote, but cannot change transaction data or authorize it.
  static Future<BigInt> mainnetBalance(String wallet, {UsernameChain? chain}) async {
    _require(RegExp(r'^0x[0-9a-fA-F]{40}$').hasMatch(wallet));
    final amounts = await (chain ?? UsernameChain())._both('eth_getBalance', [wallet, 'latest'], relay: true);
    _require(amounts.every((v) => v is String && RegExp(r'^0x(0|[1-9a-f][0-9a-f]{0,63})$').hasMatch(v)));
    return amounts.cast<String>().map(BigInt.parse).reduce((a, b) => a < b ? a : b);
  }

  /// Read a verified Ledger address without falling back to the in-app account.
  static Future<BigInt> stablecoinBalance(String address, WalletAsset asset, {UsernameChain? chain}) async {
    _require(RegExp(r'^0x[0-9a-fA-F]{40}$').hasMatch(address));
    _require(asset == WalletAsset.usdcMonad || asset == WalletAsset.usdmMonad);
    final values = await (chain ?? UsernameChain())._both('eth_call', [
      {'to': asset.contract!, 'data': '0x70a08231${address.substring(2).toLowerCase().padLeft(64, '0')}'},
      'latest',
    ], relay: true);
    final word = values.cast<String>().toSet().single;
    _require(_hash.hasMatch(word));
    return BigInt.parse(word);
  }

  /// The token IDs are hashes of names. Only the count can be recovered
  /// from a wallet alone. Ask via the relay so direct nodes never get its address.
  Future<int> usernameCount(String address) async {
    _require(RegExp(r'^0x[0-9a-fA-F]{40}$').hasMatch(address));
    final head = await _finalized();
    final result = await _both('eth_call', [
      {'to': collection, 'data': '0x70a08231${address.substring(2).toLowerCase().padLeft(64, '0')}'},
      {'blockHash': head.hash, 'requireCanonical': true},
    ], relay: true);
    final raw = result.cast<String>().toSet().single;
    _require(_hash.hasMatch(raw));
    _fresh(head);
    final count = BigInt.parse(raw);
    _require(count <= BigInt.from(0x7fffffff));
    return count.toInt();
  }

  /// One lookup per known spelling, pinned to a common block on both nodes.
  /// These answers only drive display. Every transaction uses new snapshots.
  Future<List<core.CollectibleView>> portfolio(List<String> names) async {
    final result = <core.CollectibleView>[];
    for (var start = 0; start < names.length; start += 6) {
      final head = await _finalized();
      final views = await Future.wait(
        names.skip(start).take(6).map((name) async {
          final reply = await _read(head, core.collectibleRead(name, 'lookup')!);
          final view = core.collectibleView(network: network, alias: (name: name, reply: reply), now: _now());
          if (view == null || view.name != name) throw const FormatException('Invalid username');
          return view;
        }),
      );
      _fresh(head);
      result.addAll(views);
    }
    return result;
  }

  /// One fixed multicall per height, including the timestamp and historical
  /// USD oracles. The wallet address always goes through the existing relay.
  Future<List<core.PortfolioSample>> portfolioHistory(String address, int seconds) async {
    final data = core.portfolioQuery(address);
    _require(data != null && const {3600, 86400, 604800, 691200, 2592000}.contains(seconds));
    final node = _relayNodes.first;
    final latest = _int(await _ask(node, 'eth_blockNumber', [], relay: true));
    final call = {'to': core.portfolioReader(), 'data': data};
    Future<core.PortfolioSample> sample(int height) async {
      final raw = await _ask(node, 'eth_call', [call, _hex(height)], relay: true);
      final point = raw is String ? core.portfolioSample(raw) : null;
      if (point == null) throw const FormatException('Invalid portfolio response');
      return point;
    }
    _require(latest > 9000);
    final pair = await Future.wait([sample(latest),sample(latest-9000)]);
    final head=pair.first;
    final previous=pair.last;
    final elapsed = head.at - previous.at;
    _require(elapsed > 0 && (_now() ~/ 1000 - head.at).abs() < 300);
    final blocks = seconds * 9000 ~/ elapsed;
    _require(blocks >= 8 && latest > blocks);
    final points = <core.PortfolioSample>[];
    for (var first = 0; first < 8; first += 3) {
      points.addAll(await Future.wait([
        for (int i = first; i < math.min(first + 3, 8); i++)
          sample(latest - (8 - i) * blocks ~/ 8),
      ]));
    }
    points.add(head);
    _require((head.at-points.first.at-seconds).abs()<=seconds~/4);
    for (int i = 1; i < points.length; i++) {
      _require(points[i].at > points[i-1].at);
    }
    return points;
  }

  /// Only display data. A single provider's chart cannot authorize spending.
  Future<List<BigInt>> history(String address, int seconds) async {
    _require(RegExp(r'^0x[0-9a-fA-F]{40}$').hasMatch(address) && const {3600, 86400, 604800}.contains(seconds));
    final node = _relayNodes.first;
    final latest = _int(await _ask(node, 'eth_blockNumber', [], relay: true));
    _require(latest > 9000);
    // Calibrate the approximate range against actual block timestamps.
    Future<int> at(int height) async {
      final block = await _ask(node, 'eth_getBlockByNumber', [_hex(height), false], relay: true);
      _require(block is Map && _int(block['number']) == height);
      return _int((block as Map)['timestamp']);
    }

    final times = await Future.wait([at(latest), at(latest - 9000)]);
    final elapsed = times.first - times.last;
    _require(elapsed > 0);
    final blocks = seconds * 9000 ~/ elapsed;
    _require(blocks >= 8 && latest > blocks);
    Future<BigInt> sample(int i) async {
      final value = await _ask(node, 'eth_getBalance', [address, _hex(latest - (8 - i) * blocks ~/ 8)], relay: true);
      _require(value is String && RegExp(r'^0x(0|[1-9a-f][0-9a-f]{0,63})$').hasMatch(value));
      return BigInt.parse(value as String);
    }

    final points = <BigInt>[];
    for (var i = 0; i < 9; i += 3) {
      points.addAll(await Future.wait([sample(i), sample(i + 1), sample(i + 2)]));
    }
    return points;
  }

  /// A direct Ledger send is native MON to a plain address. Both relay
  /// providers must agree on the nonce and report no contract code.
  Future<core.LedgerTransfer> ledgerOrder(String from, String to, BigInt amount) async {
    final values = await Future.wait([
      _both('eth_getTransactionCount', [from, 'pending'], relay: true),
      _both('eth_gasPrice', [], relay: true),
      _both('eth_getBalance', [from, 'latest'], relay: true),
      _both('eth_getCode', [to, 'latest'], relay: true),
    ]);
    _require(values[3].every((v) => v == '0x'));
    _require(values[2].every((v) => v is String && RegExp(r'^0x(0|[1-9a-f][0-9a-f]{0,63})$').hasMatch(v)));
    final nonces = values[0].map(_int).toSet();
    _require(nonces.length == 1);
    final prices = values[1].map(_int);
    _require(prices.every((n) => n >= 2000000000 && n <= 250000000000));
    return (
      from: from,
      to: to,
      amount: amount.toString(),
      price: prices.reduce(math.max),
      nonce: nonces.single,
      held: values[2].cast<String>().map(BigInt.parse).reduce((a, b) => a < b ? a : b).toString(),
    );
  }

  Future<NameFees> quote(core.CollectibleReview review) async {
    _require(review.chain == 143 && review.contract.toLowerCase() == collection && review.approvalData == null);
    final request = {'from': review.wallet, 'to': collection, 'data': review.data, 'value': '0x${BigInt.parse(review.value).toRadixString(16)}'};
    final answers = await Future.wait([
      _both('eth_getTransactionCount', [review.wallet, 'pending'], relay: true),
      _both('eth_estimateGas', [request], relay: true),
      _both('eth_gasPrice', [], relay: true),
      _both('eth_getBalance', [review.wallet, 'latest'], relay: true),
    ]);
    final nonce = answers[0].map(_int).toSet().single;
    _require(answers[3].cast<String>().every((b) => RegExp(r'^0x(0|[1-9a-f][0-9a-f]{0,63})$').hasMatch(b)));
    final balance = answers[3].cast<String>().map(BigInt.parse).reduce((a, b) => a < b ? a : b);
    if (answers[1].contains(_noGas)) throw InsufficientUsernameFunds(balance);
    final estimates = answers[1].map(_int).toList();
    _require(estimates.every((v) => v >= 21000 && v <= 1500000));
    final limit = (estimates.reduce(math.max) * 115 + 99) ~/ 100;
    final prices = answers[2].map(_int).toList();
    _require(prices.every((v) => v > 0 && v <= 250000000000));
    final price = (prices.reduce(math.max) * 11 + 9) ~/ 10;
    _require(limit >= 21000 && limit <= 1500000 && price >= 2000000000 && price <= 250000000000);
    final total = BigInt.parse(review.value) + BigInt.from(price) * BigInt.from(limit);
    if (balance < total) throw InsufficientUsernameFunds(balance, total: total);
    return (gas: limit, tip: 2000000000, maxFee: price, nonce: nonce);
  }

  Future<void> submit(core.CollectibleSent signed) async {
    _require(_hash.hasMatch(signed.hash));
    final hash = await _ask(_relayNodes.first, 'eth_sendRawTransaction', [signed.raw], relay: true);
    _require(hash == signed.hash);
  }

  Future<bool> finalizedReceipt(String hash, String wallet) => _receipt(hash, wallet, '0x1');

  /// Only a canonical, finalized revert can unlock a gift for a new review.
  Future<bool> revertedGift(String hash, String wallet) => _receipt(hash, wallet, '0x0');

  Future<bool> _receipt(String hash, String wallet, String expected) async {
    _require(_hash.hasMatch(hash));
    final rows = await _both('eth_getTransactionReceipt', [hash], relay: true);
    if (rows.contains(null)) return false;
    final blocks = rows
        .cast<Map>()
        .map((r) {
          _require(
            r['transactionHash'] == hash &&
                (r['from'] as String).toLowerCase() == wallet.toLowerCase() &&
                (r['to'] as String).toLowerCase() == collection &&
                r['status'] == expected,
          );
          return (number: _int(r['blockNumber']), hash: r['blockHash'] as String);
        })
        .toSet()
        .single;
    _require(blocks.number > 0 && _hash.hasMatch(blocks.hash) && blocks.hash != _word('0x0'));
    final head = await _finalized();
    if (head.height < blocks.number) return false;
    final confirmed = await _both('eth_getBlockByNumber', [_hex(blocks.number), false]);
    _require(confirmed.cast<Map>().every((b) => b['hash'] == blocks.hash && _int(b['number']) == blocks.number));
    return true;
  }
}

class InsufficientUsernameFunds implements Exception {
  const InsufficientUsernameFunds(this.balance, {this.total});

  final BigInt balance;

  /// Null until a signed checkout makes a real gas estimate possible.
  final BigInt? total;
  BigInt get missing {
    final price = total ?? BigInt.parse('1000000000000000000');
    return price > balance ? price - balance : BigInt.zero;
  }

  static InsufficientUsernameFunds? check(BigInt balance, {required bool binding, BigInt? total}) {
    final amount = binding ? BigInt.zero : BigInt.parse('1000000000000000000');
    if (total != null) return balance < total ? InsufficientUsernameFunds(balance, total: total) : null;
    return balance <= amount ? InsufficientUsernameFunds(balance) : null;
  }
}
