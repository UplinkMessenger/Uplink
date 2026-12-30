// A standalone debug entry point, never imported by the released app.
// Both the directory and chain are disposable. No credentials are loaded.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:ghost_messaging/desktop/main.dart';
import 'package:ghost_messaging/ui/people/collectible_names.dart';
import 'package:ghost_relay/eip712.dart';
import 'package:ghost_messaging/ui/people/username_payment.dart';
import 'package:ghost_relay/handles.dart';
import 'package:ghost_relay/username_holds.dart';
import 'package:uplink_core/uplink_core.dart' as core;

Future<void> main() async {
  final env = Platform.environment;
  if (!kDebugMode || env['GHOST_DESK_UPDATES'] != 'off') {
    throw StateError('Run as an isolated debug build with updates off.');
  }
  final profile = Directory(env['GHOST_DESK_DIR']!).absolute;
  if (!profile.path.startsWith('/private/tmp/uplink-names-')) throw StateError('Missing disposable profile.');
  final chain = await LocalChain.open(env['UPLINK_LOCAL_NAMES']!);
  await desktopMain(
    updates: false, bonjour: false, peers: const [], folder: profile.path,
    home: CollectibleNamesPage(initialName: chain.examples.first, local: chain),
    startServices: (launch) async {
      if (launch.desktop.updates != null) throw StateError('Updates must remain off.');
      debugPrint('Uplink username preview ready. Local Anvil only. Auto-updates off.');
      return () {};
    },
  );
}

const _zero = '0x0000000000000000000000000000000000000000';

class LocalChain implements LocalNameCheckout {
  LocalChain._(this._url, this._network, this._buyer, this._admin);
  @override
  List<String> get examples => ['mattmattmattmatt', if (_admin) 'Matt'];
  final Uri _url;
  final core.CollectibleNetwork _network;
  final String _buyer;
  final bool _admin;
  final _directory = Handles(config: const HandlesConfig(collectibles: true))..load();
  // A special fixture separate from all ordinary holds and live directory data.
  final _adminHold = UsernameHolds(null);
  final _client = HttpClient()..findProxy = (_) => 'DIRECT';
  int _id = 0;

  static Future<LocalChain> open(String file) async {
    final config = jsonDecode(await File(file).readAsString()) as Map;
    final url = Uri.parse(config['rpc'] as String);
    if (!kDebugMode || config['localOnly'] != true || config['chainId'] != 10143 ||
        url.scheme != 'http' || url.host != '127.0.0.1' || !url.hasPort || url.userInfo.isNotEmpty ||
        url.hasQuery || url.hasFragment || url.path.isNotEmpty) {
      throw StateError('The checkout requires a local disposable Anvil process.');
    }
    final chain = LocalChain._(url, (chain: 10143, contract: config['contract'] as String,
      registrar: config['registrar'] as String, usdc: config['usdc'] as String), config['buyer'] as String, config['localAdmin'] == true);
    final version = await chain._rpc('web3_clientVersion', const []) as String;
    final accounts = await chain._rpc('eth_accounts', const []) as List;
    if (!version.toLowerCase().contains('anvil') || await chain._rpc('eth_chainId', const []) != '0x279f' ||
        accounts[0] != chain._buyer || accounts[1] != chain._network.registrar) {
      throw StateError('Unexpected local chain.');
    }
    return chain;
  }

  Future<dynamic> _rpc(String method, List<Object> params) async {
    final request = await _client.postUrl(_url).timeout(const Duration(seconds: 4));
    final id = ++_id;
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode({'jsonrpc': '2.0', 'id': id, 'method': method, 'params': params}));
    final response = await request.close().timeout(const Duration(seconds: 6));
    final data = jsonDecode(await response.transform(utf8.decoder).join().timeout(const Duration(seconds: 5))) as Map;
    if (response.statusCode != 200 || data['id'] != id || data.containsKey('error')) {
      throw StateError('Anvil rejected $method');
    }
    return data['result'];
  }

  /// The fixture for the protected team name is deliberately outside the
  /// normal Rust path. This test instance has a different, local-only ABI policy.
  String _call(String method, String words) =>
    Eip712.hex0x(Eip712.typeHash(method).take(4).toList()) + words;

  Future<String> _read(core.CollectibleName name, String field) async {
    final data = name.name == 'matt' && _admin
      ? _call('$field(bytes32)', name.key) : core.collectibleRead(name.name, field)!;
    return await _rpc('eth_call', [{'to': _network.contract, 'data': data}, 'latest']) as String;
  }

  @override
  Future<core.CollectibleStatus> ask(String typed, String op) async {
    final name = core.collectibleName(typed);
    final now = DateTime.now().millisecondsSinceEpoch;
    core.CollectibleStatus result(String status, {int? expires}) =>
      (name: name?.name ?? '', status: status, expires: expires, canReserve: status == 'available');
    if (name == null) return result('invalid');
    final fixture = _admin && name.name == 'matt';
    if (name.protected && !fixture) return result('protected');
    final response = await _read(name, 'lookup');
    if (response.length != 514) throw StateError('Bad collection reply.');
    final owner = '0x${response.substring(26, 66)}';
    if (owner != _zero) {
      if (owner != _buyer.toLowerCase()) return result('taken');
      if (fixture) {
        _adminHold.cancel(name.key, _buyer);
      } else {
        _directory.collectible('preview', 'loopback', name.name, 'cancel');
      }
      return result('minted');
    }
    if (fixture) {
      if (op == 'reserve') {
        final refusal = _adminHold.reserve(name.key, _buyer, '', now);
        if (refusal != null) return result(refusal);
      }
      if (op == 'cancel') _adminHold.cancel(name.key, _buyer);
      final held = _adminHold.at(name.key, now);
      return held == null ? result('available') : result('held', expires: held.expires);
    }
    final reply = _directory.collectible('preview', 'loopback', name.name, op);
    return core.collectibleStatus(typed: typed, op: op, reply: jsonEncode(reply), now: now);
  }

  Future<String?> _send(String to, String data, BigInt value, String name, core.CollectiblePrice price,
      int expires, ApproveUsernamePayment approve, {bool allowance = false, Future<bool> Function()? reconfirm}) async {
    final tx = {'from': _buyer, 'to': to, 'data': data, 'value': '0x${value.toRadixString(16)}'};
    final estimate = int.parse(await _rpc('eth_estimateGas', [tx]) as String);
    final gasPrice = BigInt.parse(await _rpc('eth_gasPrice', const []) as String);
    final limit = (estimate * 11 + 9) ~/ 10;
    if (limit <= 0 || limit > 1000000 || gasPrice <= BigInt.zero) throw StateError('Unexpected network fee.');
    final gas = gasPrice * BigInt.from(limit);
    final count = await _rpc('eth_getTransactionCount', [_buyer, 'pending']) as String;
    tx.addAll({'gas': '0x${limit.toRadixString(16)}', 'gasPrice': '0x${gasPrice.toRadixString(16)}', 'nonce': count});
    final yes = await approve((name: name, wallet: _buyer, contract: _network.contract, token: price.symbol,
      amount: price.display, units: BigInt.parse(price.units), gas: gas, allowance: allowance,
      network: 'Local Monad simulation · test funds', expires: expires));
    if (!yes) return null;
    if (DateTime.now().millisecondsSinceEpoch >= expires ||
        (await ask(name, 'lookup')).status != 'held' ||
        await _rpc('eth_getTransactionCount', [_buyer, 'pending']) != count) {
      throw StateError('Checkout changed while reviewing.');
    }
    if (reconfirm != null && !await reconfirm()) throw StateError('Checkout changed while reviewing.');
    // A fresh loopback-only wallet signs precisely the reviewed call. No
    // account words or real wallet are used in this developer entry point.
    final signed = await _rpc('eth_signTransaction', [tx]) as String;
    final hash = await _rpc('eth_sendRawTransaction', [signed]) as String;
    // Anvil can acknowledge a transaction before auto-mining has finished.
    for (var retry = 0; retry < 100; retry++) {
      final receipt = await _rpc('eth_getTransactionReceipt', [hash]) as Map?;
      if (receipt != null) {
        if (receipt['status'] != '0x1' || receipt['transactionHash'] != hash) throw StateError('Local transaction reverted.');
        return hash;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw StateError('Receipt pending. Refresh ownership before retrying.');
  }

  @override
  Future<String?> receiptFor(String typed) async {
    final name = core.collectibleName(typed);
    if (name == null) return null;
    final logs = await _rpc('eth_getLogs', [{
      'fromBlock': '0x0', 'toBlock': 'latest', 'address': _network.contract,
      'topics': [
        Eip712.hex0x(Eip712.typeHash('Transfer(address,address,uint256)')),
        '0x${'0' * 64}', '0x${_buyer.substring(2).padLeft(64, '0')}', '0x${name.key}',
      ],
    }]) as List;
    return logs.isEmpty ? null : (logs.last as Map)['transactionHash'] as String?;
  }

  @override
  Future<String?> mint(String typed, String symbol, ApproveUsernamePayment approve) async {
    final status = await ask(typed, 'lookup');
    if (status.status != 'held') throw StateError('Reservation required.');
    final name = core.collectibleName(typed)!;
    final price = core.collectibleMintQuote(_network.chain, symbol);
    if (price == null) throw StateError('This local checkout requires a test build of the core.');
    final token = symbol == 'MON' ? _zero : _network.usdc!;
    final nonce = await _read(name, 'mintNonce');
    final lookup = await _read(name, 'lookup');
    final block = await _rpc('eth_getBlockByNumber', ['latest', false]) as Map;
    final latest = int.parse(block['timestamp'] as String);
    final now = DateTime.now().millisecondsSinceEpoch;
    final time = latest > now ~/ 1000 ? latest : now ~/ 1000;
    final remaining = (status.expires! - now) ~/ 1000;
    if (remaining < 2) throw StateError('Checkout expired.');
    final deadline = time + remaining.clamp(1, 300);
    final message = {
      'types': {
        'EIP712Domain': [
          for (final f in ['name:string','version:string','chainId:uint256','verifyingContract:address'])
            {'name': f.split(':').first, 'type': f.split(':').last},
        ],
        'Mint': [
          for (final f in ['nameKey:bytes32','buyer:address','currency:address','price:uint256','nonce:uint256','deadline:uint64'])
            {'name': f.split(':').first, 'type': f.split(':').last},
        ],
      },
      'primaryType': 'Mint',
      'domain': {'name': 'Uplink Collectibles', 'version': '1', 'chainId': 10143, 'verifyingContract': _network.contract},
      'message': {'nameKey': '0x${name.key}', 'buyer': _buyer, 'currency': token, 'price': price.units,
        'nonce': BigInt.parse(nonce).toString(), 'deadline': deadline},
    };
    final signature = await _rpc('eth_signTypedData_v4', [_network.registrar, message]) as String;
    String data;
    String? approval;
    Future<bool> Function()? reconfirm;
    if (name.name == 'matt' && _admin) {
      String word(String hex) => hex.replaceFirst('0x', '').padLeft(64, '0');
      final amount = word(BigInt.parse(price.units).toRadixString(16));
      if (symbol == 'USDC') approval = _call('approve(address,uint256)', word(_network.contract) + amount);
      data = _call('mint(bytes32,address,uint256,uint64,bytes)',
        name.key + word(token) + amount + word(deadline.toRadixString(16)) + word('a0') + word('41') + signature.substring(2).padRight(192, '0'));
    } else {
      final review = core.collectibleMint(context: (network: _network, alias: (name: name.name, reply: lookup),
        wallet: _buyer, now: time * 1000), symbol: symbol, nonce: nonce, deadline: deadline, signature: signature);
      if (review == null) throw StateError('Rust rejected the checkout.');
      data = review.data;
      approval = review.approvalData;
      reconfirm = () async {
        final fresh = await _read(name, 'lookup');
        final freshNonce = await _read(name, 'mintNonce');
        final chain = await _rpc('eth_chainId', const []);
        final wallets = await _rpc('eth_accounts', const []) as List;
        if (chain != '0x279f' || wallets.isEmpty || wallets.first != _buyer) return false;
        return core.collectibleConfirmMint(
          context: (network: _network, alias: (name: name.name, reply: fresh),
            wallet: _buyer, now: DateTime.now().millisecondsSinceEpoch),
          symbol: symbol, nonce: freshNonce, deadline: deadline, signature: signature, reviewed: review, approved: true,
        ) != null;
      };
    }
    final expires = now + remaining.clamp(1, 300) * 1000;
    if (approval != null &&
        await _send(token, approval, BigInt.zero, name.name, price, expires, approve, allowance: true, reconfirm: reconfirm) == null) { return null; }
    if (DateTime.now().millisecondsSinceEpoch >= status.expires!) throw StateError('Checkout expired.');
    final hash = await _send(_network.contract, data, symbol == 'MON' ? BigInt.parse(price.units) : BigInt.zero,
      name.name, price, expires, approve, reconfirm: reconfirm);
    if (hash == null) return null;
    if ((await ask(typed, 'lookup')).status != 'minted') throw StateError('Owner not confirmed.');
    return hash;
  }

  void close() => _client.close(force: true);
}
