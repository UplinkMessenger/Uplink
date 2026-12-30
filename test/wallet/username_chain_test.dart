import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/wallet/username_chain.dart';
import 'package:ghost_messaging/stardust/stardust_chain.dart';
import 'package:uplink_core/uplink_core.dart' as core;

const _wallet = '0x7E5F4552091A69125d5DfCb7b8C2659029395Bdf';
const _helper = '0x5555555555555555555555555555555555555555';
String _digest(List<int> input) => '0x${core.keccak256(Uint8List.fromList(input)).map((v) => v.toRadixString(16).padLeft(2, '0')).join()}';
final _pin = (helper: _helper, codeHash: _digest([0x60, 0]));
final _sponsor = (helper: _helper, codeHash: _pin.codeHash, linkGasCredit: '50000000000000000');
final _cost = _word('0x${UsernameChain.stardustUnits.toRadixString(16)}');
final _credit = _word('0x${BigInt.parse(_sponsor.linkGasCredit).toRadixString(16)}');
final _accountWord = _word(_wallet.toLowerCase()).substring(2);
const _time = 1800000000;
const _seconds = 90 * 86400;
const _mon = '1000000000000000000';
final _transaction = '0x${'ab' * 32}';
final _head = '0x${'cd' * 32}';
final _mined = '0x${'ef' * 32}';
final _holder = '0x${'60'.padLeft(64, '0')}${'0' * 192}';
final _key = core.publicKey(Uint8List(32)..last = 1)!;
final _accountNonce = core.collectibleNonceRead(_key)!;
final _lookup = core.collectibleRead('alice', 'lookup')!;
final _mintNonce = core.collectibleRead('alice', 'mintNonce')!;
final _bindingNonce = core.collectibleRead('alice', 'bindingNonce')!;
final _held = core.collectibleRead('alice', 'holder')!;

String _hex(int n) => '0x${n.toRadixString(16)}';
String _word(String n) => '0x${n.substring(2).padLeft(64, '0')}';
final _network = (
  chain: 143,
  contract: '0x914c2cc6966be297b95217a4eac0799e6896afbf',
  registrar: '0xd137a62792c41f2b3eee86d766e38a4944f20d52',
  usdc: '0x754704bc059f8c67012fed69bc8a327a5aafb603',
);
const _directory = '0xc7d1a734ebe3dfffa1327dcfaa1df4558a13d8ea';
const _treasury = '0xbeb2836305ef8a5d8968200e344c8cc709252a45';

core.CollectibleReview _mint({int chain = 143, String? target, String? approval}) => (
  action: 'mint',
  name: 'alice',
  chain: chain,
  contract: target ?? _network.contract,
  wallet: _wallet,
  other: null,
  price: core.collectibleMintQuote(143, 'MON'),
  currency: '0x${'0' * 40}',
  value: _mon,
  data: '0xabcdef01',
  approvalData: approval,
  deadline: _time + 300,
  identity: null,
  clearsBinding: false,
  sale: null,
);

typedef _Request = ({String method, List<Object?> params, bool relay, bool second});

/// Both transports terminate here. A mock submission never goes to an RPC server.
class _Nodes {
  int now = _time;
  final log = <_Request>[];
  final fields = <String, String>{
    '0x02fb0c5e': _word('0x1'),
    '0xc41c2f24': _word(_directory),
    '0x2b20e397': _word(_network.contract),
    '0x238ac933': _word(_network.registrar),
    '0x66ad2ed6': _word(_hex(_time + _seconds)),
    '0xc002d23d': _word('0xde0b6b3a7640000'),
    '0x3e413bee': _word(_network.usdc),
    '0x61d027b3': _word(_treasury),
    _lookup: '0x${'0' * 512}',
    _mintNonce: _word('0x5'),
    _bindingNonce: _word('0x7'),
    _held: _holder,
    _accountNonce: _word('0x9'),
  };
  final registrar = {
    '0xfc0c546a': _word(StardustChain.token.toLowerCase()),
    '0x123119cd': _word(UsernameChain.sponsor),
    '0xbf8fbbd2': _cost,
    '0xe2c38330': _credit,
    '0x61d027b3': _word(_treasury),
    '0x80124120': _word('0x12c'),
    '0x4e0e62cc': _cost,
    '0x7ecebe00$_accountWord': _word('0xb'),
    '0x5c975abb': _word('0x0'),
    '0xfc3c5515': _word('0x4'),
    '0x3fc01890${_lookup.substring(10)}': _word('0xc'),
  };
  final stardust = {
    '0x70a08231$_accountWord': _cost,
    '0xdd62ed3e$_accountWord${_word(_helper).substring(2)}': _word('0x0'),
    '0x5c975abb': _word('0x0'),
  };
  final receipt = <String, String>{
    'transactionHash': _transaction,
    'from': _wallet.toLowerCase(),
    'to': _network.contract,
    'status': '0x1',
    'blockNumber': '0x63',
    'blockHash': _mined,
  };
  Object? Function(_Request, Object?)? alter;
  int Function(_Request)? responseStatus;
  int status = 200;
  bool refuseGas = false;
  Map<String, Object?> envelope = {};
  late final chain = UsernameChain(
    direct: (node, body) => _post(node, body, false),
    via: (node, body) => _post(node, body, true),
    now: () => now * 1000,
  );

  Future<core.WebSaid> _post(Uri node, String body, bool relay) async {
    expect(node, anyOf(Uri.https(relay ? 'rpc.monad.xyz' : 'rpc2.monad.xyz'), Uri.https('rpc3.monad.xyz')));
    final frame = jsonDecode(body) as Map;
    expect(frame['jsonrpc'], '2.0');
    expect(frame['id'], 1);
    final request = (
      method: frame['method'] as String,
      params: frame['params'] as List<Object?>,
      relay: relay,
      second: node.host == 'rpc3.monad.xyz',
    );
    log.add(request);
    final answer = _answer(request);
    final result = alter == null ? answer : alter!(request, answer);
    final data = {
      'jsonrpc': '2.0', 'id': 1,
      if (refuseGas && request.method == 'eth_estimateGas')
        'error': {'code': -32000, 'message': 'insufficient funds for gas * price + value'}
      else
        'result': result,
      ...envelope,
    };
    return (body: utf8.encode(jsonEncode(data)), status: responseStatus?.call(request) ?? status, passed: null);
  }

  Object? _answer(_Request request) {
    final args = request.params;
    switch (request.method) {
      case 'eth_chainId':
        return '0x8f';
      case 'eth_getBlockByNumber':
        final height = args.first == 'finalized' ? (request.second ? '0x65' : '0x64') : args.first;
        return {'number': height, 'timestamp': _hex(_time), 'hash': height == '0x63' ? _mined : _head};
      case 'eth_getCode':
        expect(args, [
          _helper,
          {'blockHash': _head, 'requireCanonical': true},
        ]);
        return '0x6000';
      case 'eth_call':
        final call = args.first as Map;
        if (call['to'] == _helper) {
          if (call['data'] == '0x60e9c5d400') {
            expect(request.relay, isTrue);
            expect(args.last, 'latest');
            return _word('0x1');
          }
          expect(args.last, {'blockHash': _head, 'requireCanonical': true});
          return {'0x7de1e536': _word(_network.contract), '0x8d859f3e': _word('0xde0b6b3a7640000'), ...registrar}[call['data']]!;
        }
        final data = call['data'] as String;
        if (call['to'] == StardustChain.token.toLowerCase()) {
          expect(args.last, {'blockHash': _head, 'requireCanonical': true});
          return stardust[data]!;
        }
        expect(call['to'], {_held, _accountNonce, '0x2b20e397'}.contains(data) ? _directory : _network.contract);
        expect(args.last, {'blockHash': _head, 'requireCanonical': true});
        return fields[data]!;
      case 'eth_getTransactionCount':
        expect(args, [_wallet, 'pending']);
        return '0x3';
      case 'eth_estimateGas':
        return _hex(request.second ? 100001 : 90000);
      case 'eth_gasPrice':
        return _hex(request.second ? 3000000000 : 4000000001);
      case 'eth_getBalance':
        if (args.first == _helper) {
          expect(args.last, {'blockHash': _head, 'requireCanonical': true});
          return '0x200000000000000000';
        }
        expect(args, [_wallet, 'latest']);
        return '0x200000000000000000';
      case 'eth_sendRawTransaction':
        return _transaction;
      case 'eth_getTransactionReceipt':
        expect(args, [_transaction]);
        return receipt;
      default:
        fail('Unexpected RPC ${request.method}');
    }
  }

  Future<NameState> read() => chain.snapshot('alice', _wallet);
  Future<bool> finalized() => chain.finalizedReceipt(_transaction, _wallet);
}

void main() {
  test('sponsorship requires explicit code and credit pins and a fresh spendable balance', () async {
    expect(UsernameChain.validSponsor((helper: _helper, codeHash: '', linkGasCredit: _sponsor.linkGasCredit)), isFalse);
    expect(UsernameChain.validSponsor((helper: _helper, codeHash: _pin.codeHash, linkGasCredit: '50000000000000001')), isFalse);
    final nodes = _Nodes();
    final read = await nodes.chain.sponsoredState(_sponsor, 'alice', _wallet.toLowerCase(), nonceCall: _accountNonce);
    expect(read.spendNonce, '11');
    expect(read.allowance, '0');
    expect(read.state.context.wallet, _helper);
    expect(read.state.accountNonce, 9);
    final private = nodes.log.where((r) => jsonEncode(r.params).contains(_accountWord));
    expect(private.length, 6); // Two providers each for balance, allowance and buyer nonce.
    expect(private.every((r) => r.relay), isTrue);
  });

  test('wrong treasury, price, reserve, spender, pause state or excessive allowance disables Stardust', () async {
    final allowance = _Nodes();
    allowance.stardust['0xdd62ed3e$_accountWord${_word(_helper).substring(2)}'] = '0x${'f' * 64}';
    await expectLater(allowance.chain.sponsoredState(_sponsor, 'alice', _wallet.toLowerCase()), throwsA(isA<DifferentStardustAllowance>()));
    for (final alter in <void Function(_Nodes)>[
      (n) => n.registrar['0x61d027b3'] = _word(_wallet),
      (n) => n.registrar['0xbf8fbbd2'] = _word('0x1'),
      (n) => n.registrar['0xe2c38330'] = _word('0x1'),
      (n) => n.registrar['0x123119cd'] = _word(_wallet),
      (n) => n.registrar['0x5c975abb'] = _word('0x1'),
      (n) => n.registrar['0xfc3c5515'] = _word('0x0'),
      (n) => n.stardust['0x5c975abb'] = _word('0x1'),
      (n) => n.stardust['0x70a08231$_accountWord'] = _word('0x1'),
      (n) => n.alter = (r, v) => r.method == 'eth_getBalance' ? '0x1' : v,
      (n) => n.alter = (r, v) => r.method == 'eth_gasPrice' ? _hex(130000000000) : v,
    ]) {
      final nodes = _Nodes();
      alter(nodes);
      await expectLater(nodes.chain.sponsoredState(_sponsor, 'alice', _wallet.toLowerCase()), throwsA(isA<FormatException>()));
    }
  });

  test('a dropped sponsored signature expires only after its finalized deadline with the original unminted nonce', () async {
    final n = _Nodes();
    expect(await n.chain.sponsoredExpired('alice', _wallet, _time + 1, _word('0x5')), isFalse);
    expect(await n.chain.sponsoredExpired('alice', _wallet, _time, _word('0x5')), isTrue);
    expect(await n.chain.sponsoredExpired('alice', _wallet, _time, _word('0x6')), isFalse);
    final address = _wallet.substring(2).toLowerCase().padLeft(64, '0');
    final rev = '1'.padLeft(64, '0');
    n.fields[_lookup] = '0x$address${'0' * 64}$rev$rev${'0' * 256}';
    expect(await n.chain.sponsoredExpired('alice', _wallet, _time, _word('0x5')), isFalse);
  });

  test('a paused registrar can still verify cancellation but cannot start a purchase', () async {
    final n = _Nodes();
    n.registrar['0x5c975abb'] = _word('0x1');
    n.fields['0x081812fc${_lookup.substring(10)}'] = _word(_helper);
    final state = await n.chain.stardustMarketState(_sponsor, 'alice', _wallet.toLowerCase());
    expect(state.approved, _helper);
    expect((state.listingNonce, state.nonce), ('12', '11'));
    await expectLater(n.chain.stardustMarketState(_sponsor, 'alice', _wallet.toLowerCase(), buying: true), throwsA(isA<FormatException>()));
  });

  test('use the reviewed companion by default and never fill in a partial override', () {
    const address = bool.hasEnvironment('UPLINK_COLLECTIBLE_BATCH');
    const hash = bool.hasEnvironment('UPLINK_COLLECTIBLE_BATCH_CODEHASH');
    if (!address && !hash) {
      expect(UsernameChain.batchPin, UsernameChain.deployedBatch);
      expect(UsernameChain.validPin(UsernameChain.batchPin), isTrue);
    } else if (address != hash) {
      expect(UsernameChain.validPin(UsernameChain.batchPin), isFalse);
    } else {
      expect(UsernameChain.batchPin.helper, const String.fromEnvironment('UPLINK_COLLECTIBLE_BATCH'));
      expect(UsernameChain.batchPin.codeHash, const String.fromEnvironment('UPLINK_COLLECTIBLE_BATCH_CODEHASH'));
    }
  });

  final core.BatchOrder batch = (
    collection: core.walletAddress(_network.contract)!,
    helper: _helper,
    payer: _wallet,
    rows: [(name: 'alice', recipient: _wallet)],
    deadline: _time + 500,
    value: _mon,
    data: '0x60e9c5d400',
  );
  test('batch checks companion bytecode and metadata on the finalized block and rejects divergent nodes', () async {
    final f = _Nodes();
    final states = await f.chain.batchStates(_pin, ['alice']);
    expect(states.single.context.wallet, _helper);
    expect(states.single.nonce, _word('0x5'));
    expect(f.log.where((r) => r.method == 'eth_getCode').length, 2);
    for (final fault in ['code', '0x7de1e536', '0x8d859f3e']) {
      f.alter = (r, a) {
        if (fault == 'code' && r.method == 'eth_getCode') return '0x6001';
        if (r.method == 'eth_call' && (r.params.first as Map)['data'] == fault && r.second) return _word('0x3');
        return a;
      };
      await expectLater(f.chain.batchStates(_pin, ['alice']), throwsA(anything));
    }
    await expectLater(f.chain.batchStates(_pin, ['alice', 'alice']), throwsFormatException);
  });
  test('batch estimate targets the reviewed helper, exact mint value and both nodes', () async {
    final f = _Nodes();
    f.alter = (r, a) => r.method == 'eth_estimateGas' ? _hex(r.second ? 600000 : 610000) : a;
    final fees = await f.chain.batchQuote(_pin, batch);
    expect(fees.gas, 671000);
    final quotes = f.log.where((r) => r.method == 'eth_estimateGas');
    expect(quotes, hasLength(2));
    for (final rpc in quotes) {
      expect(rpc.relay, isTrue);
      expect(rpc.params.single, {'from': _wallet, 'to': _helper, 'data': batch.data, 'value': '0xde0b6b3a7640000'});
    }
    final calls = f.log.where((r) => r.method == 'eth_call');
    expect(calls.map((r) => r.second), unorderedEquals([true, false]));
    for (final rpc in calls) {
      expect(rpc.params.first, {
        'from': _wallet, 'to': _helper, 'data': batch.data, 'value': '0xde0b6b3a7640000',
        'gas': _hex(fees.gas), 'maxFeePerGas': _hex(fees.maxFee), 'maxPriorityFeePerGas': _hex(fees.tip),
      });
    }
    f.alter = null;
    await expectLater(f.chain.batchQuote(_pin, batch), throwsFormatException);
  });
  test('batch gas estimates alone cannot authorize skipped, malformed or disputed simulations', () async {
    final f = _Nodes();
    final core.BatchOrder pair = (
      collection: batch.collection,
      helper: batch.helper,
      payer: batch.payer,
      rows: [...batch.rows, (name: 'bob', recipient: _wallet)],
      deadline: batch.deadline,
      value: '2000000000000000000',
      data: batch.data,
    );
    for (final result in [_word('0x0'), _word('0x1'), '0x2', _word('0x3'), null]) {
      f.alter = (r, a) {
        if (r.method == 'eth_estimateGas') return _hex(1100000);
        if (r.method == 'eth_call') return r.second ? result : _word('0x2');
        return a;
      };
      await expectLater(f.chain.batchQuote(_pin, pair), throwsFormatException);
    }
    expect(f.log.any((r) => r.method == 'eth_sendRawTransaction'), isFalse);
  });
  test('reconcile exact helper events only on two matching canonical receipts', () async {
    final f = _Nodes();
    f.receipt['to'] = _helper;
    final topic = _word(_wallet.toLowerCase());
    final key = '0x${core.collectibleName('alice')!.key.replaceFirst('0x', '')}';
    final transfer = _digest(utf8.encode('Transfer(address,address,uint256)'));
    final logs = [
      {
        'address': _network.contract,
        'topics': [transfer, _word('0x0'), _word(_helper), key],
        'data': '0x',
      },
      {
        'address': _network.contract,
        'topics': [_digest(utf8.encode('Minted(bytes32,address,address,uint256)')), key, _word(_helper)],
        'data': '${_word('0x0')}${_word('0xde0b6b3a7640000').substring(2)}',
      },
      {
        'address': _network.contract,
        'topics': [transfer, _word(_helper), topic, key],
        'data': '0x',
      },
      {
        'address': _helper,
        'topics': [_digest(utf8.encode('Registered(bytes32,address,address,uint256)')), key, topic, topic],
        'data': _word('0x0'),
      },
      {
        'address': _helper,
        'topics': [_digest(utf8.encode('BatchSettled(address,uint256,uint256)')), topic],
        'data': '${_word('0x1')}${'0' * 64}',
      },
    ];
    f.alter = (r, a) => r.method == 'eth_getTransactionReceipt' ? {...f.receipt, 'logs': logs} : a;
    final ok = await f.chain.batchReceipt(_pin, batch, _transaction);
    expect(ok!.reverted, isFalse);
    expect(ok.settlement!.outcomes, ['minted']);
    expect(ok.settlement!.refunded, '0');
    f.alter = (r, a) => r.method == 'eth_getTransactionReceipt' ? {...f.receipt, 'logs': logs.skip(3).toList()} : a;
    await expectLater(f.chain.batchReceipt(_pin, batch, _transaction), throwsA(anything));
    f.alter = (r, a) => r.method == 'eth_getTransactionReceipt' ? {...f.receipt, 'logs': r.second ? [] : logs} : a;
    await expectLater(f.chain.batchReceipt(_pin, batch, _transaction), throwsA(anything));
    f.alter = null;
    f.receipt['status'] = '0x0';
    final reverted = await f.chain.batchReceipt(_pin, batch, _transaction);
    expect(reverted!.reverted, isTrue);
    expect(reverted.settlement, isNull);
  });

  test('mint needs more than the price, linking only needs gas, and a quote gives the exact shortfall', () {
    final price = BigInt.from(10).pow(18);
    expect(InsufficientUsernameFunds.check(price, binding: false), isNotNull);
    expect(InsufficientUsernameFunds.check(price + BigInt.one, binding: false), isNull);
    expect(InsufficientUsernameFunds.check(BigInt.zero, binding: true), isNotNull);
    expect(InsufficientUsernameFunds.check(BigInt.one, binding: true), isNull);
    expect(InsufficientUsernameFunds.check(price, binding: false, total: price + BigInt.one)!.missing, BigInt.one);
    expect(InsufficientUsernameFunds.check(price + BigInt.one, binding: false, total: price + BigInt.one), isNull);
  });

  test('portfolio reads require agreement and the balanceOf address only goes through the relay', () async {
    final nodes = _Nodes();
    final balance = '0x70a08231${_wallet.substring(2).toLowerCase().padLeft(64, '0')}';
    nodes.fields[balance] = _word('0x2');
    expect(await nodes.chain.usernameCount(_wallet), 2);
    final calls = nodes.log.where((r) => r.method == 'eth_call');
    expect(calls, hasLength(2));
    expect(calls.every((r) => r.relay), true);
    final view = (await nodes.chain.portfolio(['alice'])).single;
    expect(view.name, 'alice');
    expect(view.owner, isNull);
    nodes.alter = (r, value) => r.second && r.method == 'eth_call' ? _word('0x3') : value;
    await expectLater(nodes.chain.usernameCount(_wallet), throwsStateError);
    await expectLater(nodes.chain.portfolio(['alice']), throwsStateError);
  });

  test('only a finalized revert unlocks a pending transfer for another review', () async {
    final nodes = _Nodes();
    await expectLater(nodes.chain.revertedGift(_transaction, _wallet), throwsFormatException);
    nodes.receipt['status'] = '0x0';
    expect(await nodes.chain.revertedGift(_transaction, _wallet), true);
    nodes.receipt['blockNumber'] = '0x65';
    expect(await nodes.chain.revertedGift(_transaction, _wallet), false);
  });

  test('mainnet funds use both private relay balance reads and show the lower value', () async {
    final nodes = _Nodes()..alter = (request, result) => request.second ? '0x10' : '0x20';
    expect(await UsernameChain.mainnetBalance(_wallet, chain: nodes.chain), BigInt.from(16));
    expect(nodes.log, hasLength(2));
    expect(nodes.log.every((q) => q.relay && q.method == 'eth_getBalance'), isTrue);
  });
  TestWidgetsFlutterBinding.ensureInitialized();
  final denied = throwsA(anyOf(isA<FormatException>(), isA<StateError>()));

  test('snapshot reads every pin and account nonce at the lower common finalized height', () async {
    final nodes = _Nodes();
    final state = await nodes.chain.snapshot('alice', _wallet, nonceCall: _accountNonce);
    expect(state.context.network, _network);
    expect(state.context.alias, (name: 'alice', reply: nodes.fields[_lookup]!));
    expect(state.context.wallet, _wallet);
    expect(state.context.now, _time * 1000);
    expect(state.nonce, _word('0x5'));
    expect(state.priorityEnd, _time + _seconds);
    expect(state.holder, _holder);
    expect(state.accountNonce, 9);
    expect(nodes.log.every((it) => !it.relay && !jsonEncode(it.params).toLowerCase().contains(_wallet.toLowerCase())), isTrue);
    for (final second in [false, true]) {
      final calls = nodes.log.where((it) => it.second == second);
      expect(calls.where((it) => it.method == 'eth_getBlockByNumber').map((it) => it.params), [
        ['finalized', false],
        ['0x64', false],
      ]);
      expect(
        calls.where((it) => it.method == 'eth_call').map((it) => (it.params.first as Map)['data']),
        unorderedEquals(nodes.fields.keys.where((it) => it != _bindingNonce)),
      );
    }
  });

  test('a throttled read retries only that provider and keeps the same canonical block', () async {
    final nodes = _Nodes();
    final attempts = <_Request>[];
    nodes.responseStatus = (request) {
      if (!request.second || request.method != 'eth_call' || (request.params.first as Map)['data'] != _lookup) return 200;
      attempts.add(request);
      return attempts.length == 1 ? 429 : 200;
    };
    expect((await nodes.read()).nonce, _word('0x5'));
    expect(attempts, hasLength(2));
    expect(attempts.last.params, attempts.first.params);
    expect(nodes.log.where((r) => r.method == 'eth_call' && !r.second && (r.params.first as Map)['data'] == _lookup), hasLength(1));
  });

  test('persistent throttling fails closed and a payment never retries', () async {
    final nodes = _Nodes()..status = 429;
    await expectLater(nodes.read(), denied);
    expect(nodes.log.where((r) => r.method == 'eth_chainId'), hasLength(4));
    expect(nodes.log.any((r) => r.method == 'eth_call'), isFalse);
    await expectLater(nodes.chain.submit((raw: '0x02deadbeef', hash: _transaction)), denied);
    expect(nodes.log.where((r) => r.method == 'eth_sendRawTransaction').single.relay, isTrue);
  });

  test('a real core binding review with checksummed addresses uses the binding nonce and no MON', () async {
    final nodes = _Nodes();
    nodes.fields[_lookup] = [_word(_wallet), '0' * 64, '1'.padLeft(64, '0'), '1'.padLeft(64, '0'), '0' * 256].join();
    final state = await nodes.chain.snapshot('alice', _wallet, bind: true);
    expect(state.nonce, _word('0x7'));
    expect(state.accountNonce, 0);
    const deadline = _time + 300;
    final words = core.collectibleBindingWords(context: state.context, nonce: state.nonce, deadline: deadline)!;
    final review = core.collectibleBind(
      context: state.context,
      nonce: state.nonce,
      deadline: deadline,
      key: _key,
      signature: core.sign(Uint8List(32)..last = 1, words)!,
    )!;
    expect(review.contract.toLowerCase(), _network.contract);
    await nodes.chain.quote(review);
    final gas = nodes.log.firstWhere((it) => it.method == 'eth_estimateGas');
    expect((gas.params.single as Map)['value'], '0x0');
  });

  test('inactive or changed deployment, price, invalid nonce and malformed lookup all fail closed', () async {
    for (final key in [
      '0x02fb0c5e',
      '0xc41c2f24',
      '0x2b20e397',
      '0x238ac933',
      '0x66ad2ed6',
      '0xc002d23d',
      '0x3e413bee',
      '0x61d027b3',
      _lookup,
      _mintNonce,
    ]) {
      final nodes = _Nodes();
      nodes.fields[key] = key == _mintNonce ? '0x${'z' * 64}' : _word('0x0');
      await expectLater(nodes.read(), denied, reason: key);
    }
    final early = _Nodes();
    early.fields['0x66ad2ed6'] = _word(_hex(_time + _seconds + 1));
    await expectLater(early.read(), denied);
  });

  test('one wrong chain, divergent header or contract answer prevents checkout', () async {
    for (final fault in ['eth_chainId', 'eth_getBlockByNumber', 'eth_call']) {
      final nodes = _Nodes()
        ..alter = (r, value) {
          if (!r.second || r.method != fault) return value;
          if (fault == 'eth_chainId') return '0x279f';
          if (fault == 'eth_getBlockByNumber') return {...value as Map, 'hash': _mined};
          return (r.params.first as Map)['data'] == _mintNonce ? _word('0x6') : value;
        };
      await expectLater(nodes.read(), denied, reason: fault);
    }
  });

  test('snapshot expires both before and during the reads', () async {
    for (final age in [-4, 31]) {
      final stale = _Nodes()..now = _time + age;
      await expectLater(stale.read(), denied);
      expect(stale.log.any((it) => it.method == 'eth_call'), isFalse);
    }
    final slow = _Nodes();
    slow.alter = (r, value) {
      if (r.method == 'eth_call') slow.now = _time + 31;
      return value;
    };
    await expectLater(slow.read(), denied);
  });

  test('price and gas use the higher response, rounded up, with no direct funding request', () async {
    final nodes = _Nodes();
    final fees = await nodes.chain.quote(_mint());
    expect(fees, (gas: 115002, tip: 2000000000, maxFee: 4400000002, nonce: 3));
    expect(nodes.log, hasLength(8));
    expect(nodes.log.every((it) => it.relay), isTrue);
    for (final call in nodes.log.where((it) => it.method == 'eth_estimateGas')) {
      expect(call.params.single, {'from': _wallet, 'to': _network.contract, 'data': '0xabcdef01', 'value': '0xde0b6b3a7640000'});
    }
    for (final bad in [_mint(chain: 10143), _mint(target: _directory), _mint(approval: '0x00')]) {
      await expectLater(nodes.chain.quote(bad), denied);
    }
    expect(nodes.log, hasLength(8));
  });

  test('a gas estimate refused for insufficient MON opens funding without a made-up quote', () async {
    final nodes = _Nodes()..refuseGas = true;
    await expectLater(nodes.chain.quote(_mint()), throwsA(isA<InsufficientUsernameFunds>()
        .having((it) => it.total, 'unavailable gas quote', isNull)
        .having((it) => it.missing, 'additional registration price', BigInt.zero)));
    expect(nodes.log.any((it) => it.method == 'eth_sendRawTransaction'), isFalse);
  });

  test('both pending nonces must agree and either node can report insufficient balance', () async {
    final nodes = _Nodes()..alter = (r, value) => r.method == 'eth_getTransactionCount' && r.second ? '0x4' : value;
    await expectLater(nodes.chain.quote(_mint()), denied);
    final need = BigInt.parse(_mon) + BigInt.from(115002) * BigInt.from(4400000002);
    for (final second in [false, true]) {
      nodes.alter = (r, value) => r.method == 'eth_getBalance' && r.second == second ? '0x${(need - BigInt.one).toRadixString(16)}' : value;
      await expectLater(nodes.chain.quote(_mint()), throwsA(isA<InsufficientUsernameFunds>().having((it) => it.missing, 'missing', BigInt.one)));
    }
    nodes.alter = (r, value) => r.method == 'eth_getBalance' ? '0x${need.toRadixString(16)}' : value;
    expect((await nodes.chain.quote(_mint())).nonce, 3);
  });

  test('gas bounds and canonical RPC quantities are enforced before arithmetic', () async {
    final wrap = ((BigInt.one << 64) + BigInt.from(2500000)) ~/ BigInt.from(115);
    for (final (method, value) in [
      ('eth_estimateGas', '0x0'),
      ('eth_estimateGas', _hex(1500000)),
      ('eth_estimateGas', '0x${wrap.toRadixString(16)}'),
      ('eth_gasPrice', _hex(1000000000)),
      ('eth_gasPrice', _hex(250000000000)),
      ('eth_getTransactionCount', '0x03'),
      ('eth_getBalance', '9000000000000000000'),
    ]) {
      final nodes = _Nodes()..alter = (r, answer) => r.method == method ? value : answer;
      await expectLater(nodes.chain.quote(_mint()), denied, reason: '$method $value');
    }
  });

  test('submission goes through one relay call and accepts only the signed transaction hash', () async {
    final nodes = _Nodes();
    final signed = (raw: '0x02deadbeef', hash: _transaction);
    await nodes.chain.submit(signed);
    expect(nodes.log.single.method, 'eth_sendRawTransaction');
    expect(nodes.log.single.params, [signed.raw]);
    expect(nodes.log.single.relay, isTrue);
    expect(nodes.log.single.second, isFalse);
    nodes.alter = (_, _) => _head;
    await expectLater(nodes.chain.submit(signed), denied);
    await expectLater(nodes.chain.submit((raw: signed.raw, hash: '0x1234')), denied);
    expect(nodes.log, hasLength(2));
  });

  test('receipts require two successful reports and an independently finalized canonical block', () async {
    final nodes = _Nodes();
    expect(await nodes.finalized(), isTrue);
    expect(nodes.log.where((r) => r.relay).map((r) => r.method), ['eth_getTransactionReceipt', 'eth_getTransactionReceipt']);
    expect(nodes.log.where((r) => !r.relay && r.method == 'eth_getBlockByNumber' && r.params.first == '0x63'), hasLength(2));
    nodes.alter = (r, value) => r.method == 'eth_getTransactionReceipt' && r.second ? null : value;
    expect(await nodes.finalized(), isFalse);
    nodes.alter = null;
    nodes.receipt['blockNumber'] = '0x65';
    expect(await nodes.finalized(), isFalse);
  });

  test('failed, mismatched and reorganized receipts never count as final', () async {
    for (final (field, replacement) in [
      ('status', '0x0'),
      ('transactionHash', _head),
      ('from', _directory),
      ('to', _treasury),
      ('blockNumber', '0x0'),
      ('blockHash', _head),
      ('blockHash', _word('0x0')),
    ]) {
      final nodes = _Nodes();
      nodes.receipt[field] = replacement;
      await expectLater(nodes.finalized(), denied, reason: field);
    }
    for (final method in ['eth_getTransactionReceipt', 'eth_getBlockByNumber']) {
      final nodes = _Nodes()
        ..alter = (r, value) {
          if (!r.second || r.method != method) return value;
          if (method == 'eth_getTransactionReceipt') return {...value as Map, 'blockHash': _head};
          return r.params.first == '0x63' ? {...value as Map, 'number': '0x62'} : value;
        };
      await expectLater(nodes.finalized(), denied);
    }
  });

  test('overloaded or malformed RPC responses never trigger a direct wallet fallback', () async {
    for (final nodes in [
      _Nodes()..status = 429,
      _Nodes()..status = 503,
      _Nodes()
        ..envelope = {
          'error': {'code': -32005},
        },
      _Nodes()..envelope = {'id': 2},
      _Nodes()..envelope = {'jsonrpc': '1.0'},
      _Nodes()..envelope = {'padding': 'x' * 524288},
    ]) {
      await expectLater(nodes.chain.quote(_mint()), denied);
      expect(nodes.log.every((r) => r.relay), isTrue);
    }
  });
}
