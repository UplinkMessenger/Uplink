// ignore_for_file: avoid_print
/// Check the app's Monad mainnet pins, Stardust, premium usernames, CirclePass,
/// the built-in wallet and the VPN against the deployed services.
///
///     UPLINK_LIVE=1 flutter test test/live/chain_live_test.dart
///
/// These tests never broadcast a transaction. Simulations use eth_call from the
/// public payer address and disposable local wallets. No real signing key is read.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/paid_circle.dart';
import 'package:ghost_messaging/wallet/username_chain.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/net/official_relays.dart';
import 'package:ghost_messaging/net/tunnel/tunnel.dart';
import 'package:ghost_messaging/stardust/stardust_bridge_api.dart';
import 'package:ghost_messaging/stardust/stardust_chain.dart';
import 'package:ghost_messaging/stardust/stardust_v2.dart';
import 'package:ghost_messaging/vpn/vpn.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/own_wallet.dart';
import 'package:ghost_messaging/wallet/rpc.dart';
import 'package:ghost_messaging/wallet/wallet.dart' show Wallet;
import 'package:ghost_relay/eip712.dart';
import 'package:ghost_relay/keccak.dart';
import 'package:ghost_relay/stardust_v2.dart' show Abi, StardustV2Typed;
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/account_crypto.dart';
import 'package:uplink_crypto/crypto.dart';

import '../support/circle_records.dart';
import '../support/pass_chain.dart' show PassChain, receiptOf;
import '../support/vpn_harness.dart';
import '../support/wallet_harness.dart' show MemoryVault, addressWord, signedText, testConfig;
import 'live_kit.dart';

// Check independent deployment records against the client and on-chain state.
final _d = Mainnet.deployments;
final _services = jsonDecode(File('test/fixtures/contracts/services-mainnet.json').readAsStringSync()) as Map;
String _role(String role) => readAddress(_d[role]! as String)!;
String get v2Token => readAddress((_d['token']! as Map)['address']! as String)!;
String get v2Bridge => readAddress((_d['bridge']! as Map)['address']! as String)!;
String get payer => _role('payer');
String get circlePass => readAddress((_services['circlePass']! as Map)['address']! as String)!;
String get names => UsernameChain.directory;
String get owner => _role('owner');
String get guardian => _role('guardian');
String get bridgeSigner => _role('voucherSigner');
String get deploymentTx => (_services['circlePass']! as Map)['transaction']! as String;

// --- ABI, as little as these reads need -------------------------------------------------------------------------------

String sel(String signature) => Eip712.hex0x(Abi.selector(signature));
String word(BigInt v) => v.toRadixString(16).padLeft(64, '0');
String wordN(int v) => word(BigInt.from(v));
String wordA(String address) => address.substring(2).toLowerCase().padLeft(64, '0');
String wordB(List<int> b32) {
  expect(b32.length, 32);
  return NetCrypto.hex(b32);
}

Uint8List bytesOf(String hex) {
  final h = hex.startsWith('0x') ? hex.substring(2) : hex;
  return NetCrypto.unhex(h.length.isOdd ? '0$h' : h);
}

BigInt wordAt(List<int> b, int i) => b.sublist(i * 32, i * 32 + 32).fold(BigInt.zero, (v, x) => (v << 8) | BigInt.from(x));
String addressAt(List<int> b, int i) => readAddress('0x${NetCrypto.hex(b.sublist(i * 32 + 12, i * 32 + 32))}')!;

/// A `bytes` or `string` returned alone: its offset, its length, its bytes.
Uint8List dynamicAt(List<int> b, int i) {
  final at = wordAt(b, i).toInt();
  final n = wordAt(b.sublist(at), 0).toInt();
  return Uint8List.fromList(b.sublist(at + 32, at + 32 + n));
}

/// A `bytes` argument in the tail: its length and its bytes padded to words.
String tailBytes(List<int> b) => '${wordN(b.length)}${NetCrypto.hex(b)}${'00' * ((32 - b.length % 32) % 32)}';

/// Reads [signature] (no arguments) of [to], straight from Monad's server.
Future<Uint8List> read(String to, String signature, [String args = '']) async => bytesOf(await Mainnet.ethCall(to, '${sel(signature)}$args'));
Future<BigInt> readN(String to, String signature, [String args = '']) async => wordAt(await read(to, signature, args), 0);
Future<String> readA(String to, String signature, [String args = '']) async => addressAt(await read(to, signature, args), 0);
Future<String> readW(String to, String signature, [String args = '']) async => '0x${NetCrypto.hex((await read(to, signature, args)).sublist(0, 32))}';

/// One JSON-RPC call to Monad's own server, its result or its error as it came (a revert's data with it).
Future<({Object? result, Map<String, Object?>? error})> rawRpc(String method, List<Object?> params) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final req = await client.postUrl(Uri.parse(Mainnet.rpcUrl));
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode({'jsonrpc': '2.0', 'id': 1, 'method': method, 'params': params}));
    final res = await req.close().timeout(const Duration(seconds: 20));
    final m = jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, Object?>;
    final e = m['error'];
    return (result: m['result'], error: e is Map ? e.cast<String, Object?>() : null);
  } finally {
    client.close(force: true);
  }
}

/// Runs [data] on [to] as [from] would send it, keeping nothing: null where it would go through, else the revert's
/// data ("0x…", the custom error's selector and arguments).
Future<String?> simulate(String to, String data, {required String from}) async {
  final r = await rawRpc('eth_call', [
    {'from': from, 'to': to, 'data': data},
    'latest',
  ]);
  final e = r.error;
  if (e == null) return null;
  final d = e['data'];
  if (d is! String) fail('eth_call failed without a revert: $e');
  return d.toLowerCase();
}

/// The address Monad's ecrecover (precompile 0x01) gets from [digest] and a 65-byte r‖s‖v [sig].
Future<String> ecrecoverOnChain(List<int> digest, List<int> sig) async {
  final v = sig[64] < 27 ? sig[64] + 27 : sig[64];
  final r = await Mainnet.ethCall('0x0000000000000000000000000000000000000001', '0x${NetCrypto.hex(digest)}${wordN(v)}${NetCrypto.hex(sig.sublist(0, 32))}${NetCrypto.hex(sig.sublist(32, 64))}');
  expect(r.length, 66, reason: 'ecrecover gave no address: $r');
  return readAddress('0x${r.substring(r.length - 40)}')!;
}

/// A fresh built-in wallet, made as the app makes it: new recovery words, BIP-39's seed, m/44'/60'/0'/0/1; with its key
/// worked out the same way, for a transaction signed as the app's are.
({OwnWallet wallet, Uint8List key, List<String> words}) freshWallet() {
  final words = AccountCrypto.newWords();
  final w = OwnWallet.fromWords(words)!;
  final key = AccountCrypto.derive(AccountCrypto.seedOf(words), OwnWallet.path);
  expect(AccountCrypto.addressOf(AccountCrypto.publicOf(key)), w.address, reason: 'the key worked out again makes the same wallet');
  return (wallet: w, key: key, words: words);
}

/// What the chain says through [post]: the app's way through the relay in use ([ChainRpc.relayHub], the box here), or
/// straight. The relay's own refusal is an [HttpException].
Future<Map<String, Object?>> answerOf(RpcPost post, String method, List<Object?> params) async {
  final said = await post(Uri.parse(Mainnet.rpcUrl), jsonEncode({'jsonrpc': '2.0', 'id': 1, 'method': method, 'params': params}));
  if (said.status != HttpStatus.ok) throw HttpException('${said.status} by ${said.passed}');
  return (jsonDecode(utf8.decode(said.body)) as Map).cast<String, Object?>();
}

Future<Object?> asked(RpcPost post, String method, List<Object?> params) async {
  final it = await answerOf(post, method, params);
  expect(it['error'], isNull, reason: method);
  return it['result'];
}

Future<int> headOf(RpcPost post) async => hexNumber((await asked(post, 'eth_blockNumber', const []))! as String).toInt();

/// So many whole Stardust, in the token's units.
BigInt units(int whole) => BigInt.from(whole) * BigInt.from(10).pow(18);
BigInt unitsSaid(String group, String key) => BigInt.parse((_d[group]! as Map)[key]! as String) * units(1);

/// The account of [keys] with the built-in wallet of [words], as the app has them.
StardustV2 accountOf(NetKeys keys, List<String> words) =>
    StardustV2(wallet: Wallet(seat: AppCore(), config: testConfig, vault: MemoryVault(), words: () async => words), api: StardustBridgeApi(hubUrl: box.hub, signer: KeysSigner(keys)));

String hexBlock(int n) => '0x${n.toRadixString(16)}';

/// Custom errors' selectors.
final errInsufficient = sel('ERC20InsufficientBalance(address,uint256,uint256)');
final errWrongSigner2 = sel('WrongSigner(address,address)');
final errWrongSigner1 = sel('WrongSigner(address)');
final errNotSpender = sel('NotSpender(address)');
void main() {
  setUpAll(() async {
    openNetwork();
    ChainRpc.relayHub = () => box.hub;
    // As the app does at start (the way off): the tunnel has read its settings, so a connection isn't held 10 s for them
    // (Tunnel.connect, which the VPN's own asks go through).
    await Tunnel.instance.useForApp(AppState(), install: false);
  });


  // --- 1. the app's chain reader ---------------------------------------------------------------------------------------

  group('ChainRpc', () {
    test('Monad mainnet is chain 143 everywhere the app names it, and its server says so', () async {
      final id = hexNumber((await Mainnet.call('eth_chainId', []))! as String).toInt();
      expect(id, Mainnet.chainId);
      expect(OwnChain.chain.id, id);
      expect(_d['chain'], id);
      final app = core.moneyContracts();
      expect(_services['chain'], id);
      expect((readAddress(StardustChain.token), readAddress(app.bridge), readAddress(app.passes)), (v2Token, v2Bridge, circlePass));
      expect(UsernameChain.network.chain, id);
      expect(readAddress(app.names), readAddress(names));
    }, skip: unlessLive);

    test('through the relay and straight, the app reads the same chain (fixed block)', () async {
      final heads = await timed('head through the relay and straight', () => Future.wait([headOf(ChainRpc.post), headOf(ChainRpc.straight)]));
      print('head: relay ${heads[0]}, straight ${heads[1]}');
      expect((heads[0] - heads[1]).abs(), lessThan(200), reason: 'the relay passes on the same chain, not one far behind');
      final at = hexBlock(heads[1] - 5);
      for (final (method, params) in <(String, List<Object?>)>[
        ('eth_getBalance', [payer, at]),
        ('eth_getTransactionCount', [payer, at]),
        ('eth_call', [{'to': v2Token, 'data': sel('totalSupply()')}, at]),
        ('eth_getCode', [names, at]),
        ('eth_getBlockByNumber', [at, false]),
        ('eth_getTransactionByHash', [deploymentTx]),
        ('eth_getTransactionReceipt', [deploymentTx]),
      ]) {
        expect(jsonEncode(await asked(ChainRpc.post, method, params)), jsonEncode(await asked(ChainRpc.straight, method, params)), reason: '$method through the relay and straight');
      }
      // What else the app asks through the relay: the fee, and, for a smart account's payment, the calls inside it.
      expect(await asked(ChainRpc.post, 'eth_maxPriorityFeePerGas', const []), isA<String>());
      expect(await asked(ChainRpc.post, 'eth_estimateGas', [{'from': payer, 'to': '0x000000000000000000000000000000000000dEaD', 'value': '0x1', 'data': '0x'}]), '0x5208');
      expect(await asked(ChainRpc.post, 'debug_traceTransaction', [deploymentTx, {'tracer': 'callTracer'}]), isA<Map<String, Object?>>());
    }, skip: unlessLive, timeout: const Timeout(Duration(minutes: 2)));

    test('the relay refuses eth_getLogs, and says that it was the relay', () async {
      final head = await headOf(ChainRpc.straight);
      final logs = [
        {'fromBlock': hexBlock(head - 10), 'toBlock': hexBlock(head), 'address': names},
      ];
      // Monad's own server answers it: the relay is what refuses, as it does anything it doesn't list.
      expect((await rawRpc('eth_getLogs', logs)).error, isNull);
      for (final (method, params) in [('eth_getLogs', logs), ('eth_chainId', const <Object?>[])]) {
        final said = await ChainRpc.post(Uri.parse(Mainnet.rpcUrl), jsonEncode({'jsonrpc': '2.0', 'id': 1, 'method': method, 'params': params}));
        expect((said.status, said.passed), (HttpStatus.badRequest, 'chain'), reason: method);
      }
    }, skip: unlessLive);

    test('every official relay passes the app\'s chain reads on (a device asks its nearest)', () async {
      final head = await headOf(ChainRpc.straight);
      final problems = <String>[];
      final was = ChainRpc.relayHub;
      try {
        for (final r in liveRelays) {
          ChainRpc.relayHub = () => r.hub;
          final t0 = DateTime.now();
          try {
            final h = await headOf(ChainRpc.post);
            final ms = DateTime.now().difference(t0).inMilliseconds;
            print('${r.code} /chain: head $h in $ms ms');
            if ((h - head).abs() > 400) problems.add('${r.code}: head $h, straight $head');
          } catch (e) {
            problems.add('${r.code}: $e');
          }
        }
      } finally {
        ChainRpc.relayHub = was;
      }
      expect(problems, isEmpty);
    }, skip: unlessLive, timeout: const Timeout(Duration(minutes: 3)));
  });

  // --- 2. Stardust v2 --------------------------------------------------------------------------------------------------

  group('Stardust v2', () {
    test('the token reads as the app expects: name, symbol, 18 places, cap, roles, type hashes', () async {
      final name = utf8.decode(dynamicAt(await read(v2Token, 'name()'), 0));
      final symbol = utf8.decode(dynamicAt(await read(v2Token, 'symbol()'), 0));
      final decimals = await readN(v2Token, 'decimals()');
      final supply = await readN(v2Token, 'totalSupply()');
      final cap = await readN(v2Token, 'cap()');
      print('Stardust v2: $name ($symbol), $decimals places, supply ${coinsWords(supply)} of ${coinsWords(cap)}');
      expect(name, 'Stardust');
      expect(symbol, (_d['token']! as Map)['symbol']);
      expect(decimals.toInt(), WalletAsset.stardust.places);
      expect(cap, unitsSaid('token', 'cap'));
      expect(supply <= cap, isTrue);
      expect(supply.remainder(units(1)), BigInt.zero, reason: 'only whole Stardust is ever minted');
      expect(await readN(v2Token, 'WHOLE()'), units(1));
      expect(await readW(v2Token, 'SPEND_TYPEHASH()'), Eip712.hex0x(Eip712.typeHash(StardustV2Typed.spendType)));
      expect(await readW(v2Token, 'TRANSFER_TYPEHASH()'), Eip712.hex0x(Eip712.typeHash(StardustV2Typed.transferType)));
      expect(await readA(v2Token, 'minter()'), v2Bridge);
      expect(await readA(v2Token, 'spender()'), payer);
      expect(await readA(v2Token, 'owner()'), owner);
      expect(await readA(v2Token, 'guardian()'), guardian);
      expect(await readN(v2Token, 'paused()'), BigInt.zero, reason: 'Stardust v2 is not paused');
    }, skip: unlessLive);

    test('the domain that spends and sends are signed under is the token\'s DOMAIN_SEPARATOR', () async {
      final chain = await readW(v2Token, 'domainSeparator()');
      expect(Eip712.hex0x(StardustV2Typed.domain(Mainnet.chainId, v2Token)), chain);
      // EIP-5267's eip712Domain(), where the token has it (OpenZeppelin's EIP712 does): name, version, chain, contract.
      final d = await read(v2Token, 'eip712Domain()');
      expect(utf8.decode(dynamicAt(d, 1)), StardustV2Typed.domainName);
      expect(utf8.decode(dynamicAt(d, 2)), StardustV2Typed.domainVersion);
      expect(wordAt(d, 3).toInt(), Mainnet.chainId);
      expect(addressAt(d, 4), v2Token);
    }, skip: unlessLive);

    test('a Spend and a Transfer the built-in wallet signs are taken by the token (run as the payer would send them)', () async {
      final me = freshWallet(), friend = freshWallet();
      final from = me.wallet.address;
      final nonce = await readN(v2Token, 'nonces(address)', wordA(from));
      expect(nonce, BigInt.zero, reason: 'a fresh wallet has used no nonce');
      final deadline = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 600;
      final n = units(3), what = keccak256(utf8.encode('shop:e2e-live'));

      final spend = StardustV2Typed.spendDigest(Mainnet.chainId, v2Token, from: from, amount: n, what: what, nonce: 0, deadline: deadline);
      final spendArgs = '${wordA(from)}${word(n)}${wordB(what)}${word(nonce)}${wordN(deadline)}';
      expect(await readW(v2Token, 'spendDigest((address,uint256,bytes32,uint256,uint64))', spendArgs), Eip712.hex0x(spend), reason: 'the relay\'s Spend digest is the token\'s');
      final spendSig = me.wallet.sign(Uint8List.fromList(spend));
      expect(await ecrecoverOnChain(spend, spendSig), from, reason: 'Monad\'s ecrecover gets the wallet from the app\'s signature');
      String spendCall(List<int> sig) => '${sel('spendWithSig((address,uint256,bytes32,uint256,uint64),bytes)')}$spendArgs${wordN(6 * 32)}${tailBytes(sig)}';
      // As the payer: past the signature, and stopped only by the fresh wallet's empty balance.
      final asPayer = await simulate(v2Token, spendCall(spendSig), from: payer);
      expect(asPayer, startsWith(errInsufficient), reason: 'the signature is taken; the burn finds no balance');
      expect(addressAt(bytesOf(asPayer!.substring(10)), 0), from);
      // A signature over anything else is refused as WrongSigner, from anyone but the payer as NotSpender.
      final other = friend.wallet.sign(Uint8List.fromList(spend));
      expect(await simulate(v2Token, spendCall(other), from: payer), startsWith(errWrongSigner2));
      expect(await simulate(v2Token, spendCall(spendSig), from: from), startsWith(errNotSpender));

      // A Transfer to a friend's wallet.
      final to = friend.wallet.address;
      final transfer = StardustV2Typed.transferDigest(Mainnet.chainId, v2Token, from: from, to: to, amount: n, nonce: 0, deadline: deadline);
      final transferArgs = '${wordA(from)}${wordA(to)}${word(n)}${word(nonce)}${wordN(deadline)}';
      expect(await readW(v2Token, 'transferDigest((address,address,uint256,uint256,uint64))', transferArgs), Eip712.hex0x(transfer));
      final transferSig = me.wallet.sign(Uint8List.fromList(transfer));
      final asPayer2 = await simulate(v2Token, '${sel('transferWithSig((address,address,uint256,uint256,uint64),bytes)')}$transferArgs${wordN(6 * 32)}${tailBytes(transferSig)}', from: payer);
      expect(asPayer2, startsWith(errInsufficient), reason: 'the send\'s signature is taken; the move finds no balance');
    }, skip: unlessLive, timeout: const Timeout(Duration(minutes: 2)));

    test('the bridge (v2) reads as the record and the relay say: token, signer, limits, not paused', () async {
      expect(await readA(v2Bridge, 'token()'), v2Token);
      expect(await readA(v2Bridge, 'signer()'), bridgeSigner);
      expect(await readA(v2Bridge, 'guardian()'), guardian);
      expect(await readA(v2Bridge, 'owner()'), owner);
      expect(await readN(v2Bridge, 'paused()'), BigInt.zero);
      final most = await readN(v2Bridge, 'maxPerClaim()'), day = await readN(v2Bridge, 'dailyMintCap()'), hard = await readN(v2Bridge, 'hardDailyCap()');
      expect(most, unitsSaid('bridge', 'maxPerClaim'));
      expect(day, unitsSaid('bridge', 'dailyMintCap'));
      expect(hard, unitsSaid('bridge', 'hardDailyCap'));
      final left = await readN(v2Bridge, 'mintable()');
      print('bridge v2: ${coinsWords(left)} mintable now of ${coinsWords(day)} a day');
      expect(left <= day, isTrue);
      expect(await readW(v2Bridge, 'domainSeparator()'), Eip712.hex0x(Eip712.domainSeparator(
        name: 'Stardust Bridge', version: '2', chainId: Mainnet.chainId, verifyingContract: v2Bridge,
      )));
    }, skip: unlessLive);

    test('GET /stardust agrees with the chain and the app', () async {
      final r = await relayGet(box, '/stardust');
      expect(r.status, 200);
      final j = (r.body! as Map).cast<String, Object?>();
      print('GET /stardust: ${r.text}');
      expect(j['on'], isTrue);
      final v2 = (j['v2']! as Map).cast<String, Object?>();
      expect(v2['chain'], Mainnet.chainId);
      // The chain's own word for each.
      expect(readAddress(v2['token']! as String), await readA(v2Bridge, 'token()'));
      expect(readAddress(v2['bridge']! as String), await readA(v2Token, 'minter()'));
      expect(readAddress(v2['spender']! as String), await readA(v2Token, 'spender()'));
      expect(readAddress(j['signer']! as String), await readA(v2Bridge, 'signer()'));
      expect(readAddress(j['token']! as String), v2Token);
      expect(readAddress(j['bridge']! as String), v2Bridge);
      expect(j['chain'], Mainnet.chainId);
      final rules = (j['rules']! as Map).cast<String, Object?>();
      expect(units(rules['most']! as int), await readN(v2Bridge, 'maxPerClaim()'), reason: 'the most one withdrawal may be is the bridge\'s maxPerClaim');
      expect(rules['walletWaitFreeLeft'], isA<int>());
      print('places left without the wallet wait: ${rules['walletWaitFreeLeft']}');
    }, skip: unlessLive);

    test('a fresh identity asks the relay as the app does: its Stardust on chain, and a spend refused (no wallet)', () async {
      final stardust = accountOf(NetKeys.generate(), freshWallet().words);
      final souls = await timed('POST /stardust/souls', stardust.account);
      print('souls for a fresh identity: $souls');
      final chain = core.stardustOnChain(jsonEncode(souls['chain']));
      expect(chain, isNotNull, reason: 'v2 is on, so the souls message says the chain');
      expect((chain!.chain, readAddress(chain.token), chain.wallet, chain.balance), (Mainnet.chainId, v2Token, null, 0));
      // A spend with no wallet linked: refused before anything is signed or sent.
      Matcher refused(String code) => throwsA(isA<StardustSpendError>().having((e) => e.code, 'code', code));
      await expectLater(stardust.buy('frame:galaxy', 1), refused('no_wallet'));
      // Withdrawing (v1's way) is closed under v2.
      await expectLater(stardust.withdraw(1000, (_) async => fail('nothing is claimed')), refused('chain_only'));
    }, skip: unlessLive);
  });

  group('premium usernames', () {
    const collection = UsernameChain.collection;
    test('the live directory delegates registration to the active collection', () async {
      expect(await readA(collection, 'directory()'), readAddress(names));
      expect(await readA(names, 'registrar()'), readAddress(collection));
      expect(await readA(names, 'owner()'), owner);
      expect(await readN(names, 'paused()'), BigInt.zero);
      expect(await readN(collection, 'active()'), BigInt.one);
    }, skip: unlessLive);
    test('the approval signer, sale token and treasury match checkout', () async {
      expect(await readA(collection, 'signer()'), readAddress(UsernameChain.issuer));
      expect(await readA(collection, 'usdc()'), readAddress(UsernameChain.token));
      expect(await readA(collection, 'treasury()'), readAddress(UsernameChain.treasury));
    }, skip: unlessLive);
    test('registration costs one MON and a checkout can last ten minutes', () async {
      expect(await readN(collection, 'MINT_PRICE()'), units(1));
      expect(await readN(collection, 'MAX_CHECKOUT()'), BigInt.from(600));
      expect(await readN(collection, 'PRIORITY()'), BigInt.from(90 * 86400));
    }, skip: unlessLive);
    test('settled sales charge three percent', () async {
      expect(await readN(collection, 'SALE_FEE_BPS()'), BigInt.from(300));
      expect(await readN(collection, 'saleFee(uint256)', wordN(10000)), BigInt.from(300));
    }, skip: unlessLive);
  });

  // --- 4. CirclePass ---------------------------------------------------------------------------------------------------

  group('CirclePass', () {
    test('its parameters: v2\'s token, a 5% fee to the treasury, the owner, its constants and domain', () async {
      expect(await readA(circlePass, 'token()'), v2Token, reason: 'paid in Stardust v2');
      expect((await readN(circlePass, 'feeBps()')).toInt(), 500);
      // The Safe owns CirclePass. The permanent fee recipient is the same Uplink treasury as premium usernames.
      final treasury = readAddress(_services['deployer']! as String);
      expect(treasury, readAddress(UsernameChain.treasury));
      expect(await readA(circlePass, 'treasury()'), treasury);
      expect(await readA(circlePass, 'owner()'), owner);
      expect(await readN(circlePass, 'NOTICE()'), BigInt.from(7 * 86400));
      expect((await readN(circlePass, 'MAX_FEE_BPS()')).toInt(), 1000);
      expect((await readN(circlePass, 'MAX_PERIODS()')).toInt(), 3650);
      expect(await readN(circlePass, 'FOREVER()'), (BigInt.one << 64) - BigInt.one);
      final domain = await readW(circlePass, 'domainSeparator()');
      expect(Eip712.hex0x(Eip712.domainSeparator(name: 'Uplink Circle Pass', version: '2', chainId: Mainnet.chainId, verifyingContract: circlePass)), domain);
    }, skip: unlessLive);

    test('a circle that is not on the chain reads as nothing, and a receipt for a post is signed as the contract has it', () async {
      final owner = freshWallet(), member = freshWallet(), id = NetKeys.generate().id;
      final p = CirclePay.make(owner: owner.wallet.address, price: units(10), days: 30, postPrice: units(1)).signedBy(NetKeys.generate());
      final seat = AppCore(), access = PaidAccess(() => seat)..begin(seat, null);
      addTearDown(seat.running.end);
      await access.refresh(p, id, member.wallet.address);
      expect(access.until(p, id), 0, reason: 'never bought');
      final a = access.account(p, id, member.wallet.address)!;
      expect((a.deposited, a.collected, a.leavingAt, a.epoch), ('0', '0', 0, 0));
      // What a member signs for two Stardust of posts (test/support/pass_chain.dart, to which the app's receipts are held).
      final circle = '${addressWord(p.owner).substring(2)}${p.tag.substring(2)}', total = units(2);
      final receipt = receiptOf(p, id, member.wallet, total, post: 'demo', epoch: 0), signature = bytesOf(receipt['s']! as String);
      final digest = await readW(circlePass, 'spendDigest(address,bytes32,bytes32,uint32,uint256,bytes32)',
          '$circle${word(PassChain.member(p, id))}${wordN(0)}${word(total)}${wordB(keccak256(utf8.encode('uplink-post v1\ndemo')))}');
      expect(await ecrecoverOnChain(bytesOf(digest), signature), member.wallet.address);
    }, skip: unlessLive);
  });

  // --- 5. the built-in wallet ------------------------------------------------------------------------------------------

  group('built-in wallet', () {
    test('a fresh wallet: its address from the recovery words, a personal-sign and an EIP-712 digest recovered by Monad', () async {
      final w = freshWallet();
      expect(readAddress(w.wallet.address), w.wallet.address);
      // personal_sign (the wallet link, the VPN): Monad's ecrecover over the EIP-191 hash gets the wallet.
      const text = 'Uplink e2e: a fresh wallet signs';
      final personal = bytesOf(signedText(w.wallet, text));
      expect(personal.length, 65);
      expect(personal[64], anyOf(27, 28));
      expect(await ecrecoverOnChain(AccountCrypto.personalHash(utf8.encode(text)), personal), w.wallet.address);
      // An EIP-712 digest under the token's domain.
      final digest = Eip712.digest(StardustV2Typed.domain(Mainnet.chainId, v2Token), keccak256(utf8.encode('e2e')));
      expect(await ecrecoverOnChain(digest, w.wallet.sign(Uint8List.fromList(digest))), w.wallet.address);
    }, skip: unlessLive);

    test('retired assets cannot start a signed transfer', () {
      expect(WalletAsset.ofId('10143'), isNull);
      expect(WalletAsset.ofId('10143:sdust'), isNull);
      expect(WalletChain.of(10143), isNull);
    });
  });

  // --- 6. the VPN's authority ------------------------------------------------------------------------------------------

  group('VPN', () {
    Future<Map<String, Object?>> askSigned(NetKeys keys, String what, Map<String, Object?> body) async {
      final url = Uri.parse('$_vpn/$what');
      final bytes = utf8.encode(jsonEncode(body));
      final time = DateTime.now().millisecondsSinceEpoch;
      final sig = NetCrypto.sign(keys, utf8.encode(vpnAppWords(url.path, time, NetCrypto.hex(NetCrypto.sha256(bytes)))));
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
      try {
        final req = await client.postUrl(url);
        req.headers
          ..set('content-type', 'application/json; charset=utf-8')
          ..set('x-ghost-key', base64Encode(keys.public))
          ..set('x-ghost-time', '$time')
          ..set('x-ghost-sig', base64Encode(sig));
        req.add(bytes);
        final res = await req.close().timeout(const Duration(seconds: 20));
        return (jsonDecode(await res.transform(utf8.decoder).join()) as Map).cast<String, Object?>()..['_status'] = res.statusCode;
      } finally {
        client.close(force: true);
      }
    }

    test('the authority lists its nodes as the app reads them, and its usage for a fresh identity', () async {
      final keys = NetKeys.generate();
      final vpn = Vpn(signer: () => KeysSigner(keys), vault: MemoryVpnVault(), offered: false, onStardust: (_) {}, askStardust: () {});
      expect(vpn.authority.toString(), 'https://${box.host}/vpn');
      await timed('Vpn.loadNodes', vpn.loadNodes);
      expect(vpn.problem, isNull);
      final raw = await relayGet(box, '/vpn/nodes');
      final listed = ((raw.body! as Map)['nodes']! as List);
      print('VPN: ${vpn.nodes.length} nodes (${vpn.nodes.map((n) => n.code).join(' ')}), ${vpn.stardustPerGb} Stardust a GB, packs ${vpn.packs}, free ${vpn.usage?.free}');
      expect(vpn.nodes.length, listed.length, reason: 'every node the authority lists is one the app reads');
      expect(vpn.nodes, isNotEmpty);
      final codes = {for (final r in officialRelays) r.code};
      for (final n in vpn.nodes) {
        expect(codes, contains(n.code), reason: '${n.code} is an official relay');
        expect(isWireGuardKey(n.server), isTrue);
        expect(Uri.parse(n.api).scheme, 'https');
      }
      expect(vpn.node, isNotNull, reason: 'one not full to connect to');
      expect(vpn.usage?.free, greaterThan(0));
      await vpn.refreshUsage();
      final u = vpn.usage!;
      print('usage of a fresh identity: used ${u.used} of ${u.limit}, wallet ${u.wallet}');
      expect(u.used, 0);
      expect(u.wallet, isNull);
      expect((await relayGet(box, '/vpn/health')).body, containsPair('nodes', listed.length));
    }, skip: unlessLive);

    test('a lease asked with the built-in wallet\'s signature: the signature checks, and a fresh account is refused', () async {
      final keys = NetKeys.generate();
      final w = freshWallet();
      final address = w.wallet.address.toLowerCase();
      final vpn = Vpn(signer: () => KeysSigner(keys), vault: MemoryVpnVault(), offered: false, onStardust: (_) {}, askStardust: () {});
      await vpn.loadNodes();
      final node = vpn.node!;
      final device = base64Encode(NetCrypto.randomBytes(32));
      // Without the wallet's signature: it has to sign (nothing bound yet).
      final c0 = await askSigned(keys, 'challenge', {});
      expect(c0['ok'], isTrue);
      expect(c0['id'], keys.id);
      final unsigned = await askSigned(keys, 'lease', {'nonce': c0['nonce'], 'node': node.code, 'device': device, 'wallet': address});
      expect(unsigned['error'], 'wallet_sign');
      // With it, as Vpn._newLease asks: past the signature, refused for the account.
      final c1 = await askSigned(keys, 'challenge', {});
      final words = vpnWalletWords(wallet: address, node: node.code, device: device, hubId: c1['id']! as String, nonce: c1['nonce']! as String);
      final signed = await askSigned(keys, 'lease', {'nonce': c1['nonce'], 'node': node.code, 'device': device, 'wallet': address, 'walletSig': signedText(w.wallet, words)});
      print('lease for a fresh identity: ${signed['_status']} ${signed['error']}');
      expect(signed['error'], anyOf('no_account', 'too_new'), reason: 'the wallet\'s signature is taken; only the account stops it');
      expect(vpnProblemWords(VpnError(signed['error']! as String)), isNot(contains('Try again.')));
      // A signature over other words is the wallet's signature refused.
      final c2 = await askSigned(keys, 'challenge', {});
      final bad = await askSigned(keys, 'lease', {'nonce': c2['nonce'], 'node': node.code, 'device': device, 'wallet': address, 'walletSig': signedText(w.wallet, '$words.')});
      expect(bad['error'], 'bad_wallet_signature');
      // Buying data isn't the authority's under v2 (`chain`: bought by a Spend on the token); nothing is bought.
      final buy = await askSigned(keys, 'buy', {'gb': vpn.packs.isEmpty ? 5 : vpn.packs.first, 'id': NetCrypto.hex(NetCrypto.randomBytes(16))});
      print('buy: ${buy['_status']} ${buy['error']}');
      expect(buy['ok'], isFalse);
      expect(buy['error'], anyOf('chain', 'no_wallet', 'billing_off'));
    }, skip: unlessLive);

    test('every node the authority lists answers where the app hands it a lease (its /join), and refuses a forged one', () async {
      final vpn = Vpn(signer: () => KeysSigner(NetKeys.generate()), vault: MemoryVpnVault(), offered: false, onStardust: (_) {}, askStardust: () {});
      await vpn.loadNodes();
      final problems = <String>[];
      for (final n in vpn.nodes) {
        final api = Uri.parse(n.api);
        final health = api.replace(pathSegments: [...api.pathSegments.where((s) => s.isNotEmpty), 'health']);
        final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
        try {
          final res = await (await client.getUrl(health)).close().timeout(const Duration(seconds: 15));
          final j = jsonDecode(await res.transform(utf8.decoder).join());
          if (res.statusCode != 200 || j is! Map || j['ok'] != true || j['node'] != n.code) problems.add('${n.code}: ${res.statusCode} $j');
        } catch (e) {
          problems.add('${n.code}: $e');
        } finally {
          client.close(force: true);
        }
      }
      print('VPN nodes answering at their api: ${vpn.nodes.length - problems.length} of ${vpn.nodes.length}');
      expect(problems, isEmpty);
      // A lease the authority never signed, handed to a node as Vpn._join hands one: refused in the app's shape.
      final node = vpn.node!;
      final api = Uri.parse(node.api);
      final join = api.replace(pathSegments: [...api.pathSegments.where((s) => s.isNotEmpty), 'join']);
      final client = HttpClient();
      try {
        final req = await client.postUrl(join);
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode({
          'lease': {'id': NetCrypto.hex(NetCrypto.randomBytes(16)), 'node': node.code, 'wallet': '0x${'00' * 20}', 'until': DateTime.now().millisecondsSinceEpoch + 60000},
          'sig': base64Encode(NetCrypto.randomBytes(64)),
        }));
        final res = await req.close();
        final j = jsonDecode(await res.transform(utf8.decoder).join()) as Map;
        print('a forged lease at ${node.code}: ${res.statusCode} $j');
        expect(j['ok'], isFalse);
        expect(j['error'], 'bad_lease');
      } finally {
        client.close(force: true);
      }
    }, skip: unlessLive, timeout: const Timeout(Duration(minutes: 2)));
  });
}

/// The VPN's authority, where the app asks it (Vpn.authority).
final String _vpn = '$backendUrlForTest/vpn';
String get backendUrlForTest => 'https://${box.host}';
