import 'dart:convert';
import 'dart:typed_data';
import 'dart:math' as math;
import 'package:uplink_core/uplink_core.dart' as core;
import '../stardust/stardust_chain.dart';
import 'chains.dart' show WalletAsset;
import 'rpc.dart';

part 'stardust_sale_chain.dart';

/// Both values come from a reviewed host build. There is no network fallback.
typedef UsernameBatchPin = ({String helper, String codeHash});
typedef SponsoredPin = ({String helper, String codeHash, String linkGasCredit});
typedef SponsoredState = ({NameState state, String spendNonce, String allowance});
typedef StardustMarketState = ({NameState state, int finalizedAt, String nonce, String listingNonce, String? approved, String allowance, String balance});
typedef BatchConfirmation = ({bool reverted, core.BatchSettlement? settlement});
typedef NameBlock = ({String hash, int height, int time});
typedef NameState = ({core.CollectibleContext context, String nonce, int priorityEnd, String holder, int accountNonce});
typedef NameFees = ({int gas, int tip, int maxFee, int nonce});

/// A nonzero allowance must never be replaced with a different amount.
class DifferentStardustAllowance implements Exception {
  const DifferentStardustAllowance();
}

/// Targets come from this build, never from the directory, a plugin or a deep link.
class UsernameChain {
  UsernameChain({RpcPost? direct, RpcPost? via, int Function()? now})
    : _direct = direct ?? ChainRpc.straight,
      _via = via ?? ChainRpc.post,
      _now = now ?? _clock;
  final RpcPost _direct, _via;
  final int Function() _now;
  static int _clock() => DateTime.now().millisecondsSinceEpoch;
  // A partial override must disable batching. Never pair a custom address
  // with the production hash, or a custom hash with the production address.
  static const UsernameBatchPin deployedBatch = (
    helper: '0x3706ba2996fb2e59e2c2c86136d9a6d2d3a525e1',
    codeHash: '0x4ca104fa289d69a7f6d0000f8a049f644daf2a6bb6093e57c01cb69eee915d79',
  );
  static const UsernameBatchPin batchPin =
      bool.hasEnvironment('UPLINK_COLLECTIBLE_BATCH') || bool.hasEnvironment('UPLINK_COLLECTIBLE_BATCH_CODEHASH')
      ? (helper: String.fromEnvironment('UPLINK_COLLECTIBLE_BATCH'), codeHash: String.fromEnvironment('UPLINK_COLLECTIBLE_BATCH_CODEHASH'))
      : deployedBatch;

  static bool isBatchHelper(String address) {
    final lower = address.toLowerCase();
    return lower == deployedBatch.helper || lower == batchPin.helper;
  }

  // No generic token checkout or network-supplied fallback. These three
  // values ship together only after the router and spender have been verified.
  static const SponsoredPin sponsoredPin = (
    helper: String.fromEnvironment('UPLINK_STARDUST_REGISTRAR'),
    codeHash: String.fromEnvironment('UPLINK_STARDUST_REGISTRAR_CODEHASH'),
    linkGasCredit: String.fromEnvironment('UPLINK_STARDUST_LINK_CREDIT'),
  );
  static const sponsor = '0xe960525a3073300df4918dc6883efff60ae99b0d';
  static const stardustCost = 5000;
  static final stardustUnits = BigInt.from(stardustCost) * BigInt.from(10).pow(18);

  static bool validSponsor(SponsoredPin pin) =>
      validPin((helper: pin.helper, codeHash: pin.codeHash)) &&
      !isBatchHelper(pin.helper) &&
      ![sponsor, StardustChain.token.toLowerCase(), StardustChain.bridge.toLowerCase()].contains(pin.helper) &&
      RegExp(r'^[1-9][0-9]{0,16}$').hasMatch(pin.linkGasCredit) &&
      BigInt.parse(pin.linkGasCredit) <= BigInt.parse('50000000000000000');

  static const batchLimit = 3;
  static bool validPin(UsernameBatchPin pin) =>
      RegExp(r'^0x[0-9a-f]{40}$').hasMatch(pin.helper) &&
      ![directory, collection, issuer, treasury, token, '0x${'0' * 40}'].contains(pin.helper) &&
      _hash.hasMatch(pin.codeHash) &&
      pin.codeHash != _word('0x0');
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

  Future<NameBlock> _finalized({int? marketHeight}) async {
    final checks = await Future.wait([
      _both('eth_chainId', []),
      _both('eth_getBlockByNumber', ['finalized', false]),
    ]);
    _require(checks.first.every((id) => id == '0x8f'));
    final agreed = checks.last.cast<Map>().map((b) => _int(b['number'])).reduce(math.min);
    final height = marketHeight ?? agreed;
    _require(height <= agreed);
    final blocks = await _both('eth_getBlockByNumber', [_hex(height), false]);
    final heads = {for (final b in blocks.cast<Map>()) (height: _int(b['number']), hash: b['hash'] as String, time: _int(b['timestamp']))};
    final head = heads.single;
    _require(head.height == height && _hash.hasMatch(head.hash) && head.hash != _word('0x0'));
    _fresh(head, maximumAge: marketHeight == null ? 30 : 300);
    return head;
  }

  void _fresh(NameBlock head, {int maximumAge = 30}) {
    final age = _now() ~/ 1000 - head.time;
    _require(age >= -3 && age <= maximumAge);
  }

  Future<String> _read(NameBlock head, String data, {String target = collection, bool relay = false}) async {
    final rows = await _both('eth_call', [
      {'to': target, 'data': data},
      {'blockHash': head.hash, 'requireCanonical': true},
    ], relay: relay);
    final answer = rows.cast<String>().toSet().single;
    _require(answer.startsWith('0x') && answer.length >= 66 && answer.length <= 1026);
    return answer;
  }

  Future<NameState> snapshot(String name, String wallet, {bool bind = false, String? nonceCall}) async =>
      _snapshot(await _finalized(), name, wallet, bind: bind, nonceCall: nonceCall);

  /// Pin the entire chunk to one finalized block, including both runtime
  /// code reads and the immutable collection. The helper buys each NFT.
  Future<List<NameState>> batchStates(UsernameBatchPin pin, List<String> names) async {
    _require(validPin(pin) && names.isNotEmpty && names.length <= batchLimit && names.toSet().length == names.length);
    final head = await _finalized();
    await _checkHelper(head, pin.helper, pin.codeHash);
    final reads = <String, Future<String>>{};
    final states = await Future.wait([for (final name in names) _snapshot(head, name, pin.helper, reads: reads)]);
    _fresh(head);
    return states;
  }

  Future<String> _runtimeHash(NameBlock head, String helper) async {
    final bytes = (await _both('eth_getCode', [
      helper,
      {'blockHash': head.hash, 'requireCanonical': true},
    ])).cast<String>().toSet().single;
    _require(bytes.length > 2 && bytes.length <= 49154 && bytes.length.isEven && RegExp(r'^0x[0-9a-f]+$').hasMatch(bytes));
    final code = Uint8List.fromList([for (var i = 2; i < bytes.length; i += 2) int.parse(bytes.substring(i, i + 2), radix: 16)]);
    final hash = core.keccak256(code).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '0x$hash';
  }

  Future<void> _checkHelper(NameBlock head, String helper, String codeHash) async {
    _require(await _runtimeHash(head, helper) == codeHash);
    final meta = await Future.wait([_read(head, '0x7de1e536', target: helper), _read(head, '0x8d859f3e', target: helper)]);
    _require(meta.first == _word(collection) && meta.last == _word('0xde0b6b3a7640000'));
  }

  /// Both providers read the deployment at one finalized block. Keep the
  /// wallet address and all funding questions behind the privacy proxy.
  Future<({NameBlock head, String allowance, String balance, String nonce})> _stardustState(
    SponsoredPin pin, String name, String wallet, {required bool mint, bool buying = false}
  ) async {
    _require(validSponsor(pin) && RegExp(r'^0x[0-9a-f]{40}$').hasMatch(wallet) && core.collectibleName(name)?.name == name);
    final head = await _finalized();
    await _checkHelper(head, pin.helper, pin.codeHash);
    final token = StardustChain.token.toLowerCase();
    final ownerWord = _word(wallet).substring(2);
    Future<String> router(String selector) => _read(head, selector, target: pin.helper);
    final r = await Future.wait([
      router('0xfc0c546a'), // token
      router('0x123119cd'), // payer
      router('0xbf8fbbd2'), // COST
      router('0xe2c38330'), // linkGasCredit
      router('0x61d027b3'), // treasury
      router('0x80124120'), // SALE_FEE_BPS
      router('0x4e0e62cc'), // MIN_SALE_PRICE
      _read(head, '0x70a08231$ownerWord', target: token, relay: true), // balanceOf
      _read(head, '0xdd62ed3e$ownerWord${_word(pin.helper).substring(2)}', target: token, relay: true), // allowance
      _read(head, '0x7ecebe00$ownerWord', target: pin.helper, relay: true), // nonces
      if (mint || buying) ...[
        router('0x5c975abb'), // paused
        router('0xfc3c5515'), // remainingToday
        _read(head, '0x5c975abb', target: token), // paused
      ],
    ]);
    final credit = BigInt.parse(pin.linkGasCredit);
    _require(
      r.every(_hash.hasMatch) &&
          r[0] == _word(token) &&
          r[1] == _word(sponsor) &&
          BigInt.parse(r[2]) == stardustUnits &&
          BigInt.parse(r[3]) == credit &&
          r[4] == _word(treasury) &&
          r[5] == _word(_hex(300)) &&
          BigInt.parse(r[6]) == stardustUnits,
    );
    final balance = BigInt.parse(r[7]), allowance = BigInt.parse(r[8]);
    if (mint || buying) {
      _require(r[10] == _word('0x0') && BigInt.parse(r[11]) > BigInt.zero && r[12] == _word('0x0') && balance >= stardustUnits);
      if (mint && allowance != BigInt.zero && allowance != stardustUnits) throw const DifferentStardustAllowance();
      final reserve = (await _both('eth_getBalance', [
        pin.helper,
        {'blockHash': head.hash, 'requireCanonical': true},
      ])).cast<String>().toSet().single;
      _require(RegExp(r'^0x[1-9a-f][0-9a-f]{0,63}$').hasMatch(reserve) && BigInt.parse(reserve) >= credit + (mint ? BigInt.from(10).pow(18) : BigInt.zero));
      final price = await _sponsoredPrice();
      _require(BigInt.from(price) * BigInt.from(410000) <= credit);
    }
    return (head: head, allowance: allowance.toString(), balance: balance.toString(), nonce: BigInt.parse(r[9]).toString());
  }

  Future<int> _sponsoredPrice() async {
    final prices = (await _both('eth_gasPrice', [], relay: true)).map(_int);
    final price = (prices.reduce(math.max) * 11 + 9) ~/ 10;
    _require(prices.every((p) => p > 0) && price >= 2000000000 && price <= 250000000000);
    return price;
  }

  Future<SponsoredState> sponsoredState(SponsoredPin pin, String name, String wallet, {String? nonceCall}) async {
    final r = await _stardustState(pin, name, wallet, mint: true);
    final state = await _snapshot(r.head, name, pin.helper, nonceCall: nonceCall);
    _fresh(r.head);
    return (state: state, spendNonce: r.nonce, allowance: r.allowance);
  }

  /// Cancellation must remain possible when sponsorship is exhausted.
  Future<StardustMarketState> stardustMarketState(SponsoredPin pin, String name, String wallet, {bool buying = false}) async {
    final r = await _stardustState(pin, name, wallet, mint: false, buying: buying);
    final tokenId = core.collectibleRead(name, 'lookup')!.substring(10);
    final item = await Future.wait([
      _read(r.head, '0x3fc01890$tokenId', target: pin.helper), // listingNonces
      _read(r.head, '0x081812fc$tokenId'), // getApproved
    ]);
    _require(_hash.hasMatch(item.first) && RegExp(r'^0x0{24}[0-9a-f]{40}$').hasMatch(item.last));
    final state = await _snapshot(r.head, name, wallet);
    _fresh(r.head);
    return (
      state: state,
      nonce: r.nonce,
      finalizedAt: r.head.time,
      listingNonce: BigInt.parse(item.first).toString(),
      approved: item.last == _word('0x0') ? null : '0x${item.last.substring(26)}',
      allowance: r.allowance,
      balance: r.balance,
    );
  }

  Future<BigInt> approvalBalance(String owner) => mainnetBalance(owner, chain: this);

  /// Only a fixed-size approval, since a wallet at zero MON cannot estimate
  /// gas before Uplink deposits the shortfall. No arbitrary transaction.
  Future<core.BatchFees> stardustApprovalFees(String owner) async {
    final nonce = (await _both('eth_getTransactionCount', [owner, 'pending'], relay: true)).map(_int).toSet().single;
    final price = await _sponsoredPrice();
    _require(price <= 200000000000);
    return (gas: '90000', nonce: '$nonce', most: '$price', tip: '2000000000');
  }

  /// The caller must validate status and the operation-specific events.
  Future<List<Map>?> confirmedTransaction(String hash, String sender, String to) => _confirmed(hash, sender, to, null);

  /// A dropped submission without a transaction hash is safe to abandon
  /// when both providers agree on a finalized block past the deadline
  /// and the name and its mint nonce remain untouched.
  Future<bool> sponsoredExpired(String name, String buyer, int deadline, String nonce) async {
    _require(core.collectibleName(name)?.name == name && deadline > 0 && _hash.hasMatch(nonce));
    final head = await _finalized();
    if (head.time < deadline) return false;
    final state = await _snapshot(head, name, buyer);
    final c = state.context;
    final view = core.collectibleView(network: c.network, alias: c.alias, now: c.now);
    return state.nonce == nonce && view != null && view.owner == null;
  }

  /// Null is unconfirmed, false is a finalized revert. A bare success
  /// status without matching payment, mint and delivery logs is not proof.
  Future<bool?> sponsoredReceipt(SponsoredPin pin, core.SponsoredReview review, String hash) async {
    _require(validSponsor(pin) && review.helper.toLowerCase() == pin.helper);
    final receipts = await _confirmed(hash, sponsor, pin.helper, null);
    if (receipts == null) return null;
    final status = receipts.map((r) => r['status']).toSet().single;
    if (status == '0x0') return false;
    _require(status == '0x1' && receipts.every((r) => core.collectibleSponsoredSettled(
      review: review, hash: hash, receipt: jsonEncode(r), sponsor: sponsor,
    )));
    return true;
  }

  Future<NameState> _snapshot(NameBlock head, String name, String wallet, {bool bind = false, String? nonceCall, Map<String, Future<String>>? reads}) async {
    Future<String> read(String data, {String target = collection}) =>
        reads?.putIfAbsent('$target/$data', () => _read(head, data, target: target)) ?? _read(head, data, target: target);
    final r = await Future.wait([
      read('0x02fb0c5e'), // active
      read('0xc41c2f24'), // directory
      read('0x2b20e397', target: directory), // registrar
      read('0x238ac933'), // signer
      read('0x66ad2ed6'), // priorityEndsAt
      read('0xc002d23d'), // MINT_PRICE
      read('0x3e413bee'), // usdc
      read('0x61d027b3'), // treasury
      read(core.collectibleRead(name, 'lookup')!),
      read(core.collectibleRead(name, bind ? 'bindingNonce' : 'mintNonce')!),
      read(core.collectibleRead(name, 'holder')!, target: directory),
      if (nonceCall != null) read(nonceCall, target: directory),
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
    return _fees(review.wallet, collection, review.data, review.value);
  }

  Future<NameFees> batchQuote(UsernameBatchPin pin, core.BatchOrder order) async {
    final count = order.rows.length;
    _require(
      validPin(pin) &&
          order.helper.toLowerCase() == pin.helper &&
          order.collection.toLowerCase() == collection &&
          count >= 1 &&
          count <= batchLimit &&
          order.data.startsWith('0x60e9c5d4') &&
          order.value == (BigInt.from(count) * BigInt.from(10).pow(18)).toString(),
    );
    return _fees(order.payer, order.helper, order.data, order.value, rows: count);
  }

  Future<NameFees> _fees(String wallet, String target, String data, String value, {int rows = 0}) async {
    final maxGas = rows == 0 ? 1500000 : 300000 + 580000 * rows;
    final minGas = rows == 0 ? 21000 : 100000 + 465000 * rows;
    final request = {'from': wallet, 'to': target, 'data': data, 'value': '0x${BigInt.parse(value).toRadixString(16)}'};
    final answers = await Future.wait([
      _both('eth_getTransactionCount', [wallet, 'pending'], relay: true),
      _both('eth_estimateGas', [request], relay: true),
      _both('eth_gasPrice', [], relay: true),
      _both('eth_getBalance', [wallet, 'latest'], relay: true),
    ]);
    final nonce = answers[0].map(_int).toSet().single;
    _require(answers[3].cast<String>().every((b) => RegExp(r'^0x(0|[1-9a-f][0-9a-f]{0,63})$').hasMatch(b)));
    final balance = answers[3].cast<String>().map(BigInt.parse).reduce((a, b) => a < b ? a : b);
    if (answers[1].contains(_noGas)) throw InsufficientUsernameFunds(balance);
    final estimates = answers[1].map(_int).toList();
    _require(estimates.every((v) => v >= minGas && v <= maxGas));
    final limit = (estimates.reduce(math.max) * (rows == 0 ? 115 : 110) + 99) ~/ 100;
    final prices = answers[2].map(_int).toList();
    _require(prices.every((v) => v > 0 && v <= 250000000000));
    final price = (prices.reduce(math.max) * 11 + 9) ~/ 10;
    _require(limit >= minGas && limit <= maxGas && price >= 2000000000 && price <= 250000000000);
    final total = BigInt.parse(value) + BigInt.from(price) * BigInt.from(limit);
    if (balance < total) throw InsufficientUsernameFunds(balance, total: total);
    if (rows > 0) {
      // register() can succeed and refund every row. Check its return value
      // before both review and signing so a known failure never costs gas.
      final simulated = await _both('eth_call', [
        {...request, 'gas': _hex(limit), 'maxFeePerGas': _hex(price), 'maxPriorityFeePerGas': _hex(2000000000)},
        'latest',
      ], relay: true);
      _require(simulated.every((result) => result == _word(_hex(rows))));
    }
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

  Future<bool> _receipt(String hash, String wallet, String expected) async => await _confirmed(hash, wallet, collection, expected) != null;

  Future<BatchConfirmation?> batchReceipt(UsernameBatchPin pin, core.BatchOrder order, String hash) async {
    _require(validPin(pin) && order.helper.toLowerCase() == pin.helper && order.collection.toLowerCase() == collection);
    final receipts = await _confirmed(hash, order.payer, pin.helper, null);
    if (receipts == null) return null;
    final status = receipts.map((r) => r['status']).toSet().single;
    if (status == '0x0') return (reverted: true, settlement: null);
    _require(status == '0x1');
    final checks = [for (final receipt in receipts) core.collectibleBatchSettlement(order: order, hash: hash, receipt: jsonEncode(receipt))!];
    _require(checks.first.outcomes.join(',') == checks.last.outcomes.join(',') && checks.first.refunded == checks.last.refunded);
    return (reverted: false, settlement: checks.first);
  }

  Future<List<Map>?> _confirmed(String hash, String wallet, String target, String? expected) async {
    _require(_hash.hasMatch(hash));
    final rows = await _both('eth_getTransactionReceipt', [hash], relay: true);
    if (rows.contains(null)) return null;
    final blocks = rows
        .cast<Map>()
        .map((r) {
          _require(
            r['transactionHash'] == hash &&
                (r['from'] as String).toLowerCase() == wallet.toLowerCase() &&
                (r['to'] as String).toLowerCase() == target &&
                (expected == null || r['status'] == expected),
          );
          return (number: _int(r['blockNumber']), hash: r['blockHash'] as String);
        })
        .toSet()
        .single;
    _require(blocks.number > 0 && _hash.hasMatch(blocks.hash) && blocks.hash != _word('0x0'));
    final head = await _finalized();
    if (head.height < blocks.number) return null;
    final confirmed = await _both('eth_getBlockByNumber', [_hex(blocks.number), false]);
    _require(confirmed.cast<Map>().every((b) => b['hash'] == blocks.hash && _int(b['number']) == blocks.number));
    return rows.cast<Map>();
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

extension UsernameMarketCheckpoint on UsernameChain {
  /// Both providers must recognize the relay's exact finalized checkpoint.
  /// Only its public block number goes to RPC. The index can lag by five
  /// minutes. Transactions and wallet approvals retain their tighter limit.
  Future<void> verifyMarketHead(int height, String hash) async {
    UsernameChain._require(height > 0 && UsernameChain._hash.hasMatch(hash) && hash != UsernameChain._word('0x0'));
    final block = await _finalized(marketHeight: height);
    UsernameChain._require(block.hash == hash);
  }
}
