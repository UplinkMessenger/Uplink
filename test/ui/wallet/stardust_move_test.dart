import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_crypto/account_crypto.dart';
import 'package:ghost_messaging/app_state.dart';

import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show NetSigner;
import 'package:ghost_messaging/stardust/stardust_bridge_api.dart';
import 'package:ghost_messaging/stardust/stardust_chain.dart';
import 'package:ghost_messaging/stardust/stardust_voucher.dart';
import 'package:ghost_messaging/ui/wallet/stardust_move.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/eth_tx.dart';
import 'package:ghost_messaging/wallet/own_wallet.dart';
import 'package:ghost_messaging/wallet/rpc.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:ghost_relay/secp256k1.dart';

import 'package:ghost_messaging/ui/wallet/stardust_guide.dart';
import 'package:ghost_messaging/ui/people/referral_page.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/ui/wallet/wallet_screen.dart';
import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';
import '../../support/wallet_harness.dart';

/// Stardust between Uplink and the built-in wallet (lib/stardust/stardust_bridge_api.dart, lib/ui/wallet/
/// stardust_move.dart): the relay asked as services/relay/lib/stardust_bridge.dart answers, the voucher checked before it is
/// claimed, the claim and the deposit as contract calls the wallet works out, and the page.
const _words = 'test test test test test test test test test test test junk';
const _address = '0x70997970C51812dc3A010C7d01b50e0d17dc79C8';

/// The relay's bridge signer, for the test's vouchers: Anvil's index 2.
final _signer = NetCrypto.unhex('5de4111afa1a4b94908f83103eb1f1706367c2e68ca870fc3fb9a804cdab365a');

StardustVoucher _voucher({String to = _address, int n = 1000, int deadline = 4102444800}) {
  final chain = StardustChain.monadTestnet;
  final v = StardustVoucher(to: to, amount: StardustUnits.of(n), id: '0x${'ab' * 32}', deadline: deadline, chain: chain.id, bridge: chain.bridge!);
  return v.withSignature(AccountCrypto.signHash(_signer, v.digest!));
}

/// A relay's /stardust routes, as their answers are shaped, keeping what it was asked.
class _Relay {
  final asked = <({String path, Map<String, String> headers, Map body})>[];
  String? wallet;
  int free = 5000;
  StardustVoucher Function(int n)? voucherFor;
  String? refuse;
  bool pending = false;
  String? withdrawalError;

  /// The bridge's signer as GET /stardust says it: the test's own.
  String signer = AccountCrypto.addressOf(AccountCrypto.publicOf(_signer));

  Future<({int status, Map<String, String> headers, Uint8List body})> call(String method, Uri url, Map<String, String> headers, List<int> body, {required int most}) async {
    if (method == 'GET') {
      return (status: 200, headers: const <String, String>{}, body: Uint8List.fromList(utf8.encode(jsonEncode({'on': true, 'chain': 10143, 'signer': signer}))));
    }
    final j = jsonDecode(utf8.decode(body)) as Map;
    asked.add((path: url.path, headers: headers, body: j));
    Map<String, Object?> a;
    var status = 200;
    if (url.pathSegments.last == 'withdraw' && withdrawalError != null) {
      status = 409;
      a = {'ok': false, 'error': withdrawalError};
    } else if (refuse != null) {
      status = 409;
      a = {'ok': false, 'error': refuse, 'message': 'x'};
    } else {
      a = switch (url.pathSegments.last) {
        'list' => {'ok': true, 'wallet': wallet, 'free': free, 'vouchers': [
          if (pending) {..._voucher(n: 20).toJson(), 'n': 20, 'state': 'open'},
        ]},
        'wallet' => {'ok': true, 'wallet': (wallet = (j['address'] as String).toLowerCase()), 'ready': 0},
        'withdraw' => {'ok': true, 'voucher': {...(voucherFor ?? (n) => _voucher(n: n))(j['n'] as int).toJson(), 'n': j['n'], 'state': 'open'}, 'n': free - (j['n'] as int)},
        'code' => {'ok': true, 'code': '0x${'cd' * 32}', 'until': 0, 'token': StardustChain.monadTestnet.token, 'chain': 10143},
        _ => {'ok': false, 'error': 'bad_request'},
      };
    }
    return (status: status, headers: const <String, String>{}, body: Uint8List.fromList(utf8.encode(jsonEncode(a))));
  }
}

class _Signer implements NetSigner {
  @override
  String get id => 'u1234';
  @override
  Uint8List get publicKey => Uint8List(33)..[0] = 2;
  @override
  Future<Uint8List> sign(List<int> message) async => Uint8List(64);
}

StardustBridgeApi _api(_Relay r) => StardustBridgeApi(hubUrl: 'wss://satellite.im/hub', signer: _Signer(), transport: r.call);

/// A stand-in Monad testnet for the page and the calls.
class _Monad {
  final asked = <String>[];
  final sent = <String>[];
  Object? estimateError;
  ChainRpc get rpc => ChainRpc(OwnChain.chain, post: (url, body) async {
        final j = jsonDecode(body) as Map;
        final method = j['method'] as String;
        asked.add(method);
        if (method == 'eth_estimateGas' && estimateError != null) {
          return (status: 200, body: jsonEncode({'jsonrpc': '2.0', 'id': 1, 'error': {'code': 3, 'message': 'execution reverted: used'}}));
        }
        final result = switch (method) {
          'eth_getBalance' => hexQuantity(BigInt.parse('1500000000000000000')),
          'eth_call' => hexQuantity(StardustUnits.of(42)),
          'eth_getBlockByNumber' => {'baseFeePerGas': hexQuantity(BigInt.from(50000000000))},
          'eth_maxPriorityFeePerGas' => hexQuantity(BigInt.from(2000000000)),
          'eth_estimateGas' => hexQuantity(BigInt.from(80000)),
          'eth_getTransactionCount' => '0x3',
          'eth_sendRawTransaction' => () {
              final raw = (j['params'] as List)[0] as String;
              sent.add(raw);
              return txHashOf(hexBytes(raw));
            }(),
          _ => '0x0',
        };
        return (status: 200, body: jsonEncode({'jsonrpc': '2.0', 'id': 1, 'result': result}));
      });
}

class _GuideApi extends Fake implements StardustBridgeApi {
  Object? failure;
  int requests = 0;
  @override
  Future<StardustStanding> standing() async => const StardustStanding(wallet: null, free: 0, vouchers: []);
  @override
  Future<int> link(String address, String Function(String text) signText) async {
    requests++;
    throw failure!;
  }
}

void main() {
  test('one place names the contracts: the built-in wallet\'s token is Stardust\'s on its chain', () {
    expect(OwnChain.chain.id, StardustChain.monadTestnet.id);
    expect(OwnChain.stardustToken, StardustChain.monadTestnet.token);
  });

  group('the relay', () {
    test('asked at /stardust/<what> on the hub\'s address, signed under ghost-stardust v1', () async {
      final r = _Relay();
      await _api(r).standing();
      expect(r.asked.single.path, '/stardust/list');
      expect(stardustUrlFor('wss://satellite.im/hub').toString(), 'https://satellite.im/stardust');
      expect(stardustUrlFor('wss://satellite.im/hub', 'code').toString(), 'https://satellite.im/stardust/code');
      expect(r.asked.single.headers.keys, containsAll(['x-ghost-key', 'x-ghost-time', 'x-ghost-sig']));
    });

    test('linking: the wallet signs the relay\'s own words, which recover to it', () async {
      final r = _Relay();
      final own = OwnWallet.fromSeed(AccountCrypto.seedOf(_words.split(' ')));
      await _api(r).link(own.address, own.signText);
      final b = r.asked.single.body;
      final words = 'Uplink Stardust: link ${_address.toLowerCase()} to u1234 at ${b['at']}';
      expect(Secp256k1.signer(utf8.encode(words), NetCrypto.unhex((b['sig'] as String).substring(2))), _address.toLowerCase());
    });

    test('a voucher for another wallet, or another amount, is not claimed', () async {
      final r = _Relay()..voucherFor = (n) => _voucher(to: '0x3535353535353535353535353535353535353535', n: n);
      await expectLater(_api(r).withdraw(1000, to: _address), throwsA(isA<StardustMoveError>().having((e) => e.code, 'code', 'bad_voucher')));
      r.voucherFor = (n) => _voucher(n: n + 1);
      await expectLater(_api(r).withdraw(1000, to: _address), throwsA(isA<StardustMoveError>()));
      // Signed by another key than the bridge's: the bridge would refuse it, and the app does first.
      r.voucherFor = null;
      r.signer = '0x3535353535353535353535353535353535353535';
      await expectLater(_api(r).withdraw(1000, to: _address), throwsA(isA<StardustMoveError>().having((e) => e.code, 'code', 'bad_voucher')));
      r.signer = AccountCrypto.addressOf(AccountCrypto.publicOf(_signer));
      final v = await _api(r).withdraw(1000, to: _address);
      expect(v.whole, BigInt.from(1000));
      expect(r.asked.last.body['ask'], matches(RegExp(r'^[0-9a-f]{32}$')));
    });

    test('a refusal in the app\'s own words', () async {
      final r = _Relay()..refuse = 'wallet_new';
      await expectLater(_api(r).withdraw(1000, to: _address), throwsA(isA<StardustMoveError>().having((e) => e.message, 'message', contains('a week after'))));
    });
  });

  group('the calls', () {
    test('claiming: a call to the bridge with the voucher, the fee checked, signed for the testnet', () async {
      final m = _Monad();
      final own = OwnWallet.fromSeed(AccountCrypto.seedOf(_words.split(' ')));
      final v = _voucher();
      final q = await own.quoteCall(m.rpc, WalletAsset.stardust!, contract: StardustChain.monadTestnet.bridge!, data: v.claimCall(), to: own.address, value: v.amount, call: 'withdraw');
      expect(q.tx.to, StardustChain.monadTestnet.bridge);
      expect(q.tx.chainId, 10143);
      expect(q.tx.value, BigInt.zero);
      expect(hexOf(q.tx.data), v.claimCall());
      expect(q.tx.gasLimit, BigInt.from(88000));
      await own.send(m.rpc, q);
      expect(m.sent, hasLength(1));
    });

    test('a call the chain would refuse is said, and nothing is signed', () async {
      final m = _Monad()..estimateError = true;
      final own = OwnWallet.fromSeed(AccountCrypto.seedOf(_words.split(' ')));
      final v = _voucher();
      await expectLater(own.quoteCall(m.rpc, WalletAsset.stardust!, contract: StardustChain.monadTestnet.bridge!, data: v.claimCall(), to: own.address, value: v.amount, call: 'withdraw'), throwsA(isA<WalletError>()));
      expect(m.sent, isEmpty);
    });
  });

  group('the page', () {
    late FakeWcRelay relay;
    final wallets = <Wallet>[];
    setUp(() => relay = FakeWcRelay());
    tearDown(() async {
      for (final w in wallets) {
        await w.shut();
      }
      wallets.clear();
    });

    bool accountHere = true;
    setUp(() => accountHere = true);
    Future<Wallet> built(WidgetTester tester, _Monad m) async {
      final w = Wallet(config: testConfig, vault: MemoryVault(), dial: relay.dial, open: (_) async => true, rpc: (c) => m.rpc, write: (_, _) async => true, words: () async => accountHere ? _words.split(' ') : null);
      wallets.add(w);
      await tester.runAsync(w.load);
      return w;
    }

    Future<void> loadMove(WidgetTester t, _Monad chain, _Relay server, {bool deposit = false}) async {
      final wallet = await built(t, chain);
      final h = await SpaceHarness.load(t);
      await h.shoot(
        t,
        StardustMoveScreen(deposit: deposit, wallet: wallet, api: _api(server)),
        'move',
        size: const Size(560, 1350),
      );
      await settle(t);
      expect(find.text('5000'), findsOneWidget);
    }

    Future<void> waitForMove(WidgetTester t) async {
      for (var i = 0; i < 60; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await settle(t);
        if (find.text('Approve').evaluate().isNotEmpty || find.text('Working…').evaluate().isEmpty) return;
      }
      fail('The wallet request never reached confirmation or a final state');
    }

    Future<void> move(WidgetTester t) async {
      await t.enterText(find.byKey(const ValueKey('stardust-move-amount')), '20');
      await settle(t);
      await t.tap(find.byKey(const ValueKey('stardust-move-go')));
      await waitForMove(t);
    }

    for (final action in ['withdraw', 'deposit', 'claim']) {
      testWidgets('a $action reaches the fake chain exactly once after explicit approval', (t) async {
        final chain = _Monad();
        final server = _Relay()
          ..wallet = _address.toLowerCase()
          ..pending = action == 'claim';
        await loadMove(t, chain, server, deposit: action == 'deposit');
        if (action == 'claim') {
          await t.tap(find.text('Claim 20 Stardust'));
          await waitForMove(t);
        } else {
          await move(t);
        }
        expect(chain.sent, isEmpty);
        expect(find.byKey(const ValueKey('own-send-fee')), findsOneWidget);
        expect(server.asked.where((r) => r.path.endsWith('/withdraw')), hasLength(action == 'withdraw' ? 1 : 0));
        await t.tap(find.text('Approve'));
        await settle(t);
        await waitForMove(t);
        expect(chain.sent, hasLength(1));
        expect(find.byKey(const ValueKey('stardust-link-tx')), findsOneWidget);
        expect(find.textContaining(action == 'deposit' ? 'Sent. Your Stardust' : 'Claimed.'), findsOneWidget);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(minutes: 1));
      });
    }

    testWidgets('a refused withdrawal still shows the reason after the balance refresh', (t) async {
      final chain = _Monad();
      final server = _Relay()
        ..wallet = _address.toLowerCase()
        ..withdrawalError = 'wallet_new';
      await loadMove(t, chain, server);
      await move(t);
      expect(find.textContaining('a week after'), findsOneWidget);
      expect(chain.sent, isEmpty);
      expect(find.text('Approve'), findsNothing);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 1));
    });

    testWidgets('dismissing the deposit sheet keeps the amount and explains that nothing was sent', (t) async {
      final chain = _Monad();
      await loadMove(t, chain, _Relay(), deposit: true);
      await move(t);
      await t.tapAt(const Offset(1, 1));
      await settle(t);
      await waitForMove(t);
      expect(chain.sent, isEmpty);
      expect(find.text('Deposit 20 Stardust'), findsOneWidget);
      expect(find.textContaining('Nothing was sent'), findsOneWidget);
      expect(find.byKey(const ValueKey('stardust-link-tx')), findsNothing);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 1));
    });

    testWidgets('the warning for a different linked wallet precedes any withdrawal', (t) async {
      final chain = _Monad();
      final server = _Relay()..wallet = 'other-wallet';
      await loadMove(t, chain, server);
      expect(find.textContaining('Another wallet is linked'), findsOneWidget);
      expect(chain.sent, isEmpty);
      expect(server.asked.where((r) => r.path.endsWith('/withdraw')), isEmpty);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 1));
    });

    testWidgets('a pending deposit cannot complete after the account is closed', (t) async {
      final chain = _Monad();
      await loadMove(t, chain, _Relay(), deposit: true);
      await move(t);
      expect(find.text('Approve'), findsOneWidget);
      accountHere = false;
      await t.runAsync(wallets.single.refreshOwn);
      expect(wallets.single.own, isNull);
      await t.tap(find.text('Approve'));
      await settle(t);
      await waitForMove(t);
      expect(chain.sent, isEmpty);
      expect(find.byKey(const ValueKey('stardust-move-go')), findsNothing);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 1));
    });

    testWidgets('withdrawing: link first, then the amount, and the claim approved on the sheet', (tester) async {
      final m = _Monad();
      final r = _Relay();
      final w = await built(tester, m);
      final h = await SpaceHarness.load(tester);
      await h.shoot(tester, StardustMoveScreen(deposit: false, wallet: w, api: _api(r)), 'stardust-withdraw', dir: '../build/shots');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await settle(tester);
      expect(find.text('5000'), findsOneWidget);
      expect(find.byKey(const ValueKey('stardust-move-link')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('stardust-move-link')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await settle(tester);
      expect(r.wallet, _address.toLowerCase());
      expect(find.byKey(const ValueKey('stardust-move-link')), findsNothing);
      await tester.enterText(find.byKey(const ValueKey('stardust-move-amount')), '1000');
      await settle(tester);
      expect(find.text('Withdraw 1000 Stardust'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('stardust-move-amount')), '9000');
      await settle(tester);
      expect(find.textContaining('5000 of your Stardust can be withdrawn now'), findsOneWidget);
      expect(find.byKey(const ValueKey('stardust-link-bridge')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });

    testWidgets('depositing: no more than the wallet holds', (tester) async {
      final m = _Monad();
      final w = await built(tester, m);
      final h = await SpaceHarness.load(tester);
      await h.shoot(tester, StardustMoveScreen(deposit: true, wallet: w, api: _api(_Relay())), 'stardust-deposit', dir: '../build/shots');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await settle(tester);
      expect(find.text('42'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('stardust-move-amount')), '50');
      await settle(tester);
      expect(find.textContaining('Your wallet holds 42 Stardust'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('stardust-move-amount')), '40');
      await settle(tester);
      expect(find.text('Deposit 40 Stardust'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });

    Future<Wallet> guide(WidgetTester t, _GuideApi api) async {
      final w = await built(t, _Monad());
      Me.instance.asking = (_) async => {'dir': 'referral', 'friends': const []};
      addTearDown(() => Me.instance.asking = null);
      await pumpScreen(
        t,
        await loadSheet(t),
        SingleChildScrollView(
          child: StardustGuide(startOnWallet: true, withWallet: true, wallet: w, api: api, open: (_) {}),
        ),
        AppState(),
        size: const Size(600, 1270),
      );
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await settle(t);
      return w;
    }

    for (final offline in [false, true]) {
      testWidgets('the guide leaves the link option available after a failed attempt (offline: $offline)', (t) async {
        final api = _GuideApi()
          ..failure = offline ? StateError('offline') : const StardustMoveError('not_ready', 'Try tomorrow');
        await guide(t, api);
        final link = find.byKey(const ValueKey('guide-link'));
        await t.tap(link);
        await settle(t);
        expect(api.requests, 1);
        expect(link, findsOneWidget);
        expect(find.text(offline ? 'The relay server did not answer.' : 'Try tomorrow'), findsOneWidget);
        await t.pumpWidget(const SizedBox());
      });
    }

    testWidgets('the open guide follows a change to automatic delivery and drops the withdrawal steps', (t) async {
      final api = _GuideApi();
      await guide(t, api);
      expect(find.text('Wait for it to unlock'), findsOneWidget);
      addTearDown(() => Me.instance.hear({'dir': 'souls', 'n': 0}));
      Me.instance.hear({
        'dir': 'souls',
        'n': 45,
        'chain': {
          'chain': 10143,
          'token': '0x1111111111111111111111111111111111111111',
          'wallet': _address.toLowerCase(),
          'balance': 45,
          'coming': 0,
          'spending': 0,
          'locked': 0,
          'held': const [],
        },
      });
      await settle(t);
      expect(find.byKey(const ValueKey('guide-step-v2')), findsOneWidget);
      expect(find.byKey(const ValueKey('guide-link')), findsNothing);
      expect(find.text('Withdraw Stardust'), findsNothing);
      expect(api.requests, 0);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('the guide opens its wallet tab, explains a missing wallet and navigates to its settings', (t) async {
      accountHere = false;
      final w = await built(t, _Monad());
      Me.instance.asking = (_) async => {'dir': 'referral', 'friends': const []};
      addTearDown(() => Me.instance.asking = null);
      await pumpScreen(t, await loadSheet(t), const Text('Launch'), AppState(), size: const Size(600, 1250));
      final sheet = showStardustGuide(t.element(find.text('Launch')), wallet: true, walletFor: w, api: _GuideApi());
      await settle(t);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await settle(t);
      expect(find.textContaining('This device has no Uplink wallet'), findsOneWidget);
      expect(find.byKey(const ValueKey('guide-link')), findsNothing);
      final open = find.byKey(const ValueKey('guide-open-wallet'));
      await t.ensureVisible(open);
      await t.tap(open);
      await settle(t);
      await sheet;
      expect(find.byType(StardustGuide), findsNothing);
      expect(t.widget<WalletScreen>(find.byType(WalletScreen)).wallet, same(w));
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 1));
    });

    testWidgets('the Stardust guide: the invite steps with your code, then the wallet tab links the Uplink wallet', (tester) async {
      final m = _Monad();
      final w = await built(tester, m);
      final r = _Relay();
      Me.instance.asking = (what) async => {'dir': 'referral', 'code': 'K7PQ2MXR', 'needPhone': false, 'canClaim': false, 'friends': const [], 'earned': 0, 'locked': 0, 'amounts': const {'join': 50, 'active': 200, 'phone': 500, 'days': 15}};
      addTearDown(() => Me.instance.asking = null);
      final opened = <Widget>[];
      final urls = <String>[];
      final h = await SpaceHarness.load(tester);
      Widget guide() => SingleChildScrollView(
        child: StardustGuide(wallet: w, api: _api(r), withWallet: true, open: opened.add, openUrl: (url) async {
          urls.add(url);
          return true;
        }),
      );
      await h.shoot(tester, guide(), 'stardust-guide-invite');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await settle(tester);
      expect(find.text('Yours is K7PQ2MXR.'), findsOneWidget);
      expect(find.textContaining('50 Stardust when they join, 200 more once they\'ve been active for 15 days, and 500 more'), findsOneWidget);
      await h.again(tester, 'stardust-guide-invite');
      await tester.tap(find.byKey(const ValueKey('guide-open-invite')));
      expect(opened.single, isA<ReferralPage>());

      await tester.tap(find.text('Your wallet'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await settle(tester);
      expect(find.byKey(const ValueKey('guide-link')), findsOneWidget);
      await h.again(tester, 'stardust-guide-wallet');
      await tester.tap(find.byKey(const ValueKey('guide-link')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await settle(tester);
      expect(r.wallet, _address.toLowerCase());
      expect(find.byKey(const ValueKey('guide-link')), findsNothing);
      expect(find.text('Withdraw Stardust'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('guide-open-wallet')));
      expect(opened.last, isA<StardustMoveScreen>());
      // The token and this wallet's own Stardust, on the explorer.
      await tester.ensureVisible(find.byKey(const ValueKey('guide-view-mine')));
      await tester.tap(find.byKey(const ValueKey('guide-view-token')));
      await tester.tap(find.byKey(const ValueKey('guide-view-mine')));
      expect(urls, [StardustChain.monadTestnet.tokenPage, StardustChain.monadTestnet.holdingsPage(_address)]);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });

    testWidgets('Settings › Wallet draws the wallet page in its pane', (tester) async {
      final w = await built(tester, _Monad());
      final h = await SpaceHarness.load(tester);
      await h.shoot(tester, SingleChildScrollView(child: WalletScreen(wallet: w, pane: true)), 'settings-wallet');
      await settle(tester);
      expect(find.byKey(const ValueKey('wallet-own-address')), findsOneWidget);
      expect(find.byKey(const ValueKey('wallet-connect')), findsOneWidget);
      expect(find.byKey(const ValueKey('stardust-link-mine')), findsOneWidget);
      expect(find.byKey(const ValueKey('stardust-link-token')), findsOneWidget);
      expect(walletSummary(wallet: w), 'Your Uplink wallet');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });
  });
}
