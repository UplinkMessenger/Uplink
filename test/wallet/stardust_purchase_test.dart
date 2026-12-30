import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/wallet/own_wallet.dart';
import 'package:ghost_messaging/wallet/stardust_purchase.dart';
import 'package:ghost_messaging/wallet/username_chain.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';

import '../support/list_harness.dart';

String _word(Object n) => '0x${(n is String ? n.substring(2).toLowerCase() : BigInt.parse('$n').toRadixString(16)).padLeft(64, '0')}';
String _topic(String name) => '0x${NetCrypto.hex(core.keccak256(Uint8List.fromList(utf8.encode(name))))}';
final _unit = BigInt.from(10).pow(18);

class _Buyer implements OwnWallet {
  final wallet = OwnWallet.fromWords('test test test test test test test test test test test junk'.split(' '))!;
  int signed = 0;
  @override
  String get address => wallet.address;
  @override
  Uint8List sign(Uint8List hash) {
    signed++;
    return wallet.sign(hash);
  }

  @override
  void forget() => wallet.forget();
}

/// Test-only Rust deployment, synthetic receipts and two fake RPC endpoints.
/// No request uses a public server or submits real funds.
class _Sale {
  static final runtime = File('test/wallet/fixtures/stardust_sale_runtime.hex').readAsStringSync().trim();
  static final nextRuntime = File('test/wallet/fixtures/stardust_reserve_sale_runtime.hex').readAsStringSync().trim();
  final next = core.stardustReserveSale()!;
  bool activated = false;
  core.StardustSale get pin => activated ? next : core.stardustSale()!;
  String pilot = '0x39fe23cbfab7df7df07940749596dc210bae6d06';
  final owner = _Buyer();
  final app = AppState();
  final phone = ListPhone([])..install();
  String get buyer => owner.address.toLowerCase();
  int rate = 2000, allowance = 0, usdc = 5000000, stock = 50000, sends = 0, updates = 0, nonce = 0;
  int fee = 100000000000;
  bool valid = true, timeout = false, missing = false, revert = false, mismatch = false, changedCode = false;
  String? hash;
  late final chain = UsernameChain(direct: (url, body) => reply(url, body, false), via: (url, body) => reply(url, body, true));

  StardustPurchase open({String identity = 'alice', StardustConnectedPayment? peer}) => StardustPurchase.forTests(
    app: app,
    chain: chain,
    buyer: buyer,
    identity: identity,
    active: () => valid,
    own: peer == null ? owner : null,
    connected: peer,
    confirmed: () => updates++,
  );

  Map<String, Object?> _receipt(bool other) {
    final buying = allowance == usdc;
    final delivered = BigInt.from(rate * 5) * _unit;
    Map transfer(String token, String from, String to, Object units) => {
      'address': token,
      'topics': [_topic('Transfer(address,address,uint256)'), _word(from), _word(to)],
      'data': _word(units),
    };
    return {
      'transactionHash': hash,
      'status': revert ? '0x0' : '0x1',
      'blockNumber': '0x64',
      'blockHash': _word(3),
      'from': buyer,
      'to': buying ? pin.sale : pin.usdc,
      'logs': [
        if (buying) ...[
          transfer(pin.usdc, buyer, pin.treasury, usdc),
          transfer(pin.sdust, pin.sale, buyer, mismatch && other ? BigInt.one : delivered),
          {
            'address': pin.sale,
            'topics': [_topic('Purchased(address,uint256,uint256)'), _word(buyer)],
            'data': _word(usdc) + _word(delivered).substring(2),
          },
        ] else
          {
            'address': pin.usdc,
            'topics': [_topic('Approval(address,address,uint256)'), _word(buyer), _word(pin.sale)],
            'data': _word(allowance == 0 ? usdc : 0),
          },
      ],
    };
  }

  Future<core.WebSaid> reply(Uri url, String body, bool relay) async {
    final request = jsonDecode(body) as Map;
    final params = request['params'] as List;
    final other = url.host == 'rpc3.monad.xyz';
    if (!relay) expectSync(body.toLowerCase(), isNot(contains(buyer.substring(2))));
    String hex(int n) => '0x${n.toRadixString(16)}';
    final Object? result;
    switch (request['method']) {
      case 'eth_chainId':
        result = '0x8f';
      case 'eth_getBlockByNumber':
        result = {'hash': _word(3), 'number': '0x64', 'timestamp': hex(DateTime.now().millisecondsSinceEpoch ~/ 1000)};
      case 'eth_getCode':
        expectSync(params.first, anyOf(pin.sale, next.sale));
        result = changedCode
            ? '0x6000'
            : params.first == next.sale
            ? nextRuntime
            : runtime;
      case 'eth_call':
        final call = params.first as Map;
        final reads = core.stardustSaleReads(sale: pin.sale, buyer: buyer, typed: '5')!;
        expectSync(params.last, {'blockHash': _word(3), 'requireCanonical': true});
        final data = call['data'] as String;
        if (data == core.stardustSaleActivation()) {
          expectSync(call['to'], next.sale);
          result = _word(activated ? 1 : 0);
          break;
        }
        final user = data == reads.allowance || data == reads.balance;
        expectSync(call['to'], user ? pin.usdc : pin.sale);
        if (user) expectSync(relay, isTrue);
        result = {
          reads.rate: _word(rate),
          reads.recipient: _word(activated ? pin.treasury : pilot),
          reads.available: _word(BigInt.from(stock) * _unit),
          reads.balance: _word(usdc),
          reads.allowance: _word(allowance),
          reads.quote: _word(BigInt.from(rate * 5) * _unit),
        }[data]!;
      case 'eth_getTransactionCount':
        result = hex(nonce);
      case 'eth_estimateGas':
        expectSync(relay, isTrue);
        expectSync(params.first['value'], '0x0');
        result = hex(allowance == usdc ? 180000 : 60000);
      case 'eth_getBalance':
        result = '0xde0b6b3a7640000';
      case 'eth_gasPrice':
        result = hex(fee);
      case 'eth_sendRawTransaction':
        expectSync(relay, isTrue);
        sends++;
        hash = '0x${NetCrypto.hex(core.keccak256(NetCrypto.unhex((params.single as String).substring(2))))}';
        final kept = phone.prefs.values.singleWhere((value) => value.contains(hash!));
        expectSync(kept, isNot(contains(params.single as String)));
        if (timeout) throw StateError('response lost');
        result = hash;
      case 'eth_getTransactionReceipt':
        expectSync(relay, isTrue);
        expectSync(params.single, hash);
        result = missing ? null : _receipt(other);
      default:
        throw StateError('unexpected request');
    }
    return (status: 200, body: Uint8List.fromList(utf8.encode(jsonEncode({'id': 1, 'jsonrpc': '2.0', 'result': result}))), passed: null);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('preview handles six-decimal inputs exactly and never rounds a purchase', () {
    expect(core.stardustSalePreview('2.50', 2000)?.stardust, 5000);
    expect(core.stardustSalePreview('0.0005', 2000)?.stardust, 1);
    for (final value in ['0.000001', '0', '1000.01', '1e6', '-1']) {
      expect(core.stardustSalePreview(value, 2000), isNull);
    }
  });
  test('only the pinned mainnet sale and permanent USDC recipient are supported', () {
    final pin = core.stardustSale()!;
    expect(pin.chain, 143);
    expect(pin.sale, '0x692B0fF75a7583E01C758421850AA4f7E9583d5B');
    expect(pin.treasury, '0xBEb2836305Ef8a5D8968200e344C8CC709252A45');
    expect(StardustPurchase.current(), isNull);
  });

  late _Sale f;
  setUp(() => f = _Sale());
  tearDown(() => f.owner.forget());

  test('a paused, empty, or unapproved pilot cannot start payment', () async {
    final flow = f.open();
    f.stock = 0;
    await expectLater(flow.rate(), throwsA(isA<StardustPurchaseError>()));
    await expectLater(flow.quote('5'), throwsA(isA<StardustPurchaseError>()));
    f.stock = 50000;
    f.pilot = '0x0000000000000000000000000000000000000000';
    await expectLater(flow.rate(), throwsA(isA<StardustPurchaseError>()));
    await expectLater(flow.quote('5'), throwsA(isA<StardustPurchaseError>()));
    expect((f.owner.signed, f.sends), (0, 0));
  });

  test('a change of sale invalidates the quote and requires a new review', () async {
    final flow = f.open();
    final old = await flow.quote('5');
    expect(old.contract, core.stardustSale()!.sale);
    f.activated = true;
    f.stock = 1500000;
    await expectLater(flow.submit(old, () => true), throwsA(isA<StardustPurchaseError>()));
    expect((f.owner.signed, f.sends), (0, 0));
    final approval = await flow.quote('5');
    expect(approval.contract, f.next.sale);
    expect(approval.approval, isTrue);
    expect((await flow.submit(approval, () => true)).pending, isFalse);
    f.allowance = f.usdc;
    final buy = await flow.quote('5');
    expect(buy.contract, f.next.sale);
    expect((await flow.submit(buy, () => true)).reverted, isFalse);
    expect((f.owner.signed, f.sends, f.updates), (2, 2, 1));
  });
  test('the reserve cannot fall back to pilot inventory after activation', () async {
    f.activated = true;
    final flow = f.open();
    for (final amount in [0, 1500001]) {
      f.stock = amount;
      await expectLater(flow.rate(), throwsA(isA<StardustPurchaseError>()));
      await expectLater(flow.quote('5'), throwsA(isA<StardustPurchaseError>()));
    }
    expect((f.owner.signed, f.sends), (0, 0));
  });
  test('approval and delivery each require fresh review and an independent signature', () async {
    final flow = f.open();
    expect(await flow.rate(), 2000);
    final quote = await flow.quote('5');
    expect(quote.approval, isTrue);
    expect(quote.sdust, '10,000');
    expect(quote.usdc, '5');
    expect(f.owner.signed, 0);
    final approval = await flow.submit(quote, () => true);
    expect(approval.pending, isFalse);
    expect(f.updates, 0);
    await expectLater(flow.submit(quote, () => true), throwsA(isA<StardustPurchaseError>()));
    f.allowance = f.usdc;
    final buy = await flow.quote('5');
    expect(buy.approval, isFalse);
    final paid = await flow.submit(buy, () => true);
    expect((paid.pending, paid.reverted), (false, false));
    expect((f.owner.signed, f.sends, f.updates), (2, 2, 1));
  });

  test('a local payment is never broadcast without a recoverable receipt', () async {
    f.allowance = f.usdc;
    final flow = f.open();
    final quote = await flow.quote('5');
    const channel = MethodChannel('ghost_messaging/sms');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'prefs') return <String, String>{};
      return null;
    });
    addTearDown(f.phone.install);
    await expectLater(flow.submit(quote, () => true), throwsA(isA<StardustPurchaseError>()));
    expect(f.sends, 0);
    expect(flow.pending, isNull);
  });

  test('an old nonzero allowance needs a separately confirmed zero reset', () async {
    f.allowance = 1;
    final flow = f.open();
    final quote = await flow.quote('5');
    expect((quote.approval, quote.reset), (true, true));
    final cleared = await flow.submit(quote, () => true);
    expect(cleared.pending, isFalse);
    expect(f.updates, 0);
  });

  test('rate, fee, account, nonce, authorization, wallet funds and stock are rechecked', () async {
    for (final change in ['rate', 'fee', 'valid', 'nonce', 'allowance', 'balance', 'stock', 'code', 'dismiss']) {
      final s = _Sale();
      final flow = s.open();
      final quote = await flow.quote('5');
      switch (change) {
        case 'rate':
          s.rate = 1000;
        case 'fee':
          s.fee += 100000000;
        case 'valid':
          s.valid = false;
        case 'nonce':
          s.nonce++;
        case 'allowance':
          s.allowance = s.usdc;
        case 'balance':
          s.usdc = 1;
        case 'stock':
          s.stock = 100;
        case 'code':
          s.changedCode = true;
      }
      await expectLater(flow.submit(quote, () => change != 'dismiss'), throwsA(anything), reason: change);
      expect((s.owner.signed, s.sends), (0, 0), reason: change);
      s.owner.forget();
    }
  });

  test('lost reply or inconsistent delivery remains pending across restarts without another send', () async {
    f.allowance = f.usdc;
    f.timeout = true;
    final flow = f.open();
    final waiting = await flow.submit(await flow.quote('5'), () => true);
    expect(waiting.pending, isTrue);
    expect(f.open(identity: 'bob').pending, isNull);
    final again = f.open();
    f.missing = true;
    expect((await again.refresh(again.pending!)).pending, isTrue);
    f.missing = false;
    f.mismatch = true;
    expect((await again.refresh(waiting)).pending, isTrue);
    await expectLater(again.quote('5'), throwsA(isA<StardustPurchaseError>()));
    f.mismatch = false;
    expect((await again.refresh(waiting)).pending, isFalse);
    expect(again.pending, isNull);
    expect((f.owner.signed, f.sends, f.updates), (1, 1, 1));
  });

  test('a confirmed revert clears the pending hash without crediting the wallet', () async {
    f.allowance = f.usdc;
    f.revert = true;
    final flow = f.open();
    final result = await flow.submit(await flow.quote('5'), () => true);
    expect((result.reverted, result.pending), (true, false));
    expect(flow.pending, isNull);
    expect(f.updates, 0);
  });

  test('connected checkout sees a reviewed purchase only and never signs locally', () async {
    f.allowance = f.usdc;
    final flow = f.open(
      peer: (s, r) async {
        expectSync(r.order.action, 'buy');
        expectSync(s.buyer, f.buyer);
        expectSync(r.order.to, f.pin.sale);
        return f.hash = _word(55);
      },
    );
    final done = await flow.submit(await flow.quote('5'), () => true);
    expect(done.pending, isFalse);
    expect((f.owner.signed, f.sends, f.updates), (0, 0, 1));
  });
}
