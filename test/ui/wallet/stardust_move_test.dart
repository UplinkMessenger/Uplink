import 'dart:convert';
import 'dart:io' show File, SocketException;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/net/net.dart' show Net;
import 'package:ghost_messaging/stardust/stardust_bridge_api.dart';
import 'package:ghost_messaging/stardust/stardust_chain.dart';
import 'package:ghost_messaging/stardust/stardust_v2.dart';
import 'package:ghost_messaging/ui/people/referral_page.dart';
import 'package:ghost_messaging/ui/wallet/stardust_guide.dart';
import 'package:ghost_messaging/ui/wallet/stardust_move.dart';
import 'package:ghost_messaging/ui/wallet/wallet_screen.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:ghost_relay/eip712.dart' show Eip712;
import 'package:ghost_relay/stardust_bridge.dart' show Voucher;

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';
import '../../support/stardust_relay.dart' show NamedSigner;
import '../../support/still_clock.dart';
import '../../support/wallet_harness.dart';

/// Stardust between Uplink and the built-in wallet, where the relay counts it (lib/ui/wallet/stardust_move.dart): the relay
/// as services/relay/lib/stardust_bridge.dart answers, and the page. What is checked of a voucher, and the calls that claim
/// and deposit, are native/core/src/money/stardust's, and held there.
const _words = 'test test test test test test test test test test test junk';
const _address = '0x70997970C51812dc3A010C7d01b50e0d17dc79C8';

/// The wallet that signs the relay's vouchers.
final _signer = ownWallet(2);

/// A relay's /stardust routes, as their answers are shaped, keeping what it was asked.
class _Relay {
  final asked = <({String path, Map body})>[];
  String? wallet;
  int free = 5000;

  /// What it refuses withdrawing and linking with, and whether it can be reached to be asked.
  String? refuse;
  bool down = false;
  bool pending = false;

  Map<String, Object?> _voucher(int n) {
    final voucher = Voucher(to: _address, amount: BigInt.from(n) * BigInt.from(10).pow(18), id: List.filled(32, 0xab), deadline: 4102444800);
    // The bridge's name and version as its source has them (tool/vectors/contracts-fixture.mjs): signed under others, no
    // voucher can be claimed.
    final {'name': String name, 'version': String version} = (jsonDecode(File('test/fixtures/contracts/domains.json').readAsStringSync()) as Map)['domains']['StardustBridgeV2.sol'] as Map;
    final domain = Eip712.domainSeparator(name: name, version: version, chainId: OwnChain.chain.id, verifyingContract: StardustChain.bridge);
    final signed = _signer.sign(Uint8List.fromList(Eip712.digest(domain, voucher.structHash())));
    return {
      'to': voucher.to, 'amount': '${voucher.amount}', 'id': Eip712.hex0x(voucher.id), 'deadline': voucher.deadline, 'chain': OwnChain.chain.id, //
      'bridge': StardustChain.bridge, 'sig': Eip712.hex0x(signed), 'n': n, 'state': 'open',
    };
  }

  Future<({int status, Map<String, String> headers, Uint8List body})> call(String method, Uri url, Map<String, String> headers, List<int> body, {required int most}) async {
    if (down && method != 'GET') throw const SocketException('offline');
    final j = method == 'GET' ? const {} : jsonDecode(utf8.decode(body)) as Map, what = url.pathSegments.last;
    if (method != 'GET') asked.add((path: url.path, body: j));
    final Map<String, Object?> a = switch (what) {
      'withdraw' || 'wallet' when refuse != null => {'ok': false, 'error': refuse, 'message': 'x'},
      'stardust' => {'on': true, 'chain': OwnChain.chain.id, 'signer': _signer.address},
      'list' => {'ok': true, 'wallet': wallet, 'free': free, 'vouchers': [if (pending) _voucher(20)]},
      'wallet' => {'ok': true, 'wallet': wallet = (j['address'] as String).toLowerCase(), 'ready': 0},
      'withdraw' => {'ok': true, 'voucher': _voucher(j['n'] as int), 'n': free - (j['n'] as int)},
      'code' => {'ok': true, 'code': '0x${'cd' * 32}', 'until': 0, 'token': StardustChain.token, 'chain': OwnChain.chain.id},
      _ => {'ok': false, 'error': 'bad_request'},
    };
    return (status: a['ok'] == false ? 409 : 200, headers: const <String, String>{}, body: utf8.encode(jsonEncode(a)));
  }
}

class _Unavailable extends StardustV2 {
  _Unavailable({required super.wallet, required super.api});

  @override
  Future<void> readStanding() async => throw StardustSpendError.of('unreachable');

  @override
  Future<({int ready, int moved})> link() async => throw const SocketException('offline');
}

/// Monad's testnet, where the wallet holds 1.5 MON and 42 Stardust.
FakeChain _monad() => FakeChain()
  ..balances[_address.toLowerCase()] = parseCoins('1.5')!
  ..tokens[StardustChain.token.toLowerCase()] = {_address.toLowerCase(): parseCoins('42')!};

void main() {
  group('the page', () {
    late FakeWcRelay relay;
    final wallets = <Wallet>[];
    setUp(() => relay = FakeWcRelay());
    tearDown(() async {
      for (final w in wallets) {
        await w.shut();
        await w.seat.running.end();
      }
      wallets.clear();
    });

    bool accountHere = true;
    setUp(() => accountHere = true);
    Future<StardustV2> built(FakeChain chain, _Relay server) async {
      final w = Wallet(seat: pumpedCore(), config: testConfig, vault: MemoryVault(), dial: relay.dial, open: (_) async => true, post: chain.post, write: (_, _) async => true, words: () async => accountHere ? _words.split(' ') : null);
      wallets.add(w);
      await w.load();
      return StardustV2(wallet: w, api: StardustBridgeApi(hubUrl: 'wss://satellite.im/hub', signer: const NamedSigner('u1234'), transport: server.call));
    }

    Future<void> loadMove(WidgetTester t, FakeChain chain, _Relay server, {bool deposit = false}) async {
      final stardust = await built(chain, server);
      final h = await SpaceHarness.load(t);
      await h.shoot(t, StardustMoveScreen(deposit: deposit, stardust: stardust), 'move', size: const Size(560, 1350));
      await settle(t);
      expect(find.text('5000'), findsOneWidget);
    }

    Future<void> waitForMove(WidgetTester t) async {
      for (var i = 0; i < 60; i++) {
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
        final chain = _monad();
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
        expect(chain.raw, isEmpty);
        expect(find.byKey(const ValueKey('own-send-fee')), findsOneWidget);
        expect(server.asked.where((r) => r.path == '/stardust/withdraw'), hasLength(action == 'withdraw' ? 1 : 0));
        await t.tap(find.text('Approve'));
        await settle(t);
        await waitForMove(t);
        expect(chain.raw, hasLength(1));
        expect(find.byKey(const ValueKey('stardust-link-tx')), findsOneWidget);
        expect(find.textContaining(action == 'deposit' ? 'Sent. Your Stardust' : 'Claimed.'), findsOneWidget);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(minutes: 1));
      });
    }

    testWidgets('a refused withdrawal still shows the reason after the balance refresh', (t) async {
      final chain = _monad();
      final server = _Relay()
        ..wallet = _address.toLowerCase()
        ..refuse = 'wallet_new';
      await loadMove(t, chain, server);
      await move(t);
      expect(find.textContaining('a week after'), findsOneWidget);
      expect(chain.raw, isEmpty);
      expect(find.text('Approve'), findsNothing);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 1));
    });

    testWidgets('dismissing the deposit sheet keeps the amount and explains that nothing was sent', (t) async {
      final chain = _monad();
      await loadMove(t, chain, _Relay(), deposit: true);
      await move(t);
      await t.tapAt(const Offset(1, 1));
      await settle(t);
      await waitForMove(t);
      expect(chain.raw, isEmpty);
      expect(find.text('Deposit 20 Stardust'), findsOneWidget);
      expect(find.textContaining('Nothing was sent'), findsOneWidget);
      expect(find.byKey(const ValueKey('stardust-link-tx')), findsNothing);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 1));
    });

    testWidgets('the warning for a different linked wallet precedes any withdrawal', (t) async {
      final chain = _monad();
      final server = _Relay()..wallet = 'other-wallet';
      await loadMove(t, chain, server);
      expect(find.textContaining('Another wallet is linked'), findsOneWidget);
      expect(chain.raw, isEmpty);
      expect(server.asked.where((r) => r.path.endsWith('/withdraw')), isEmpty);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 1));
    });

    testWidgets('a pending deposit cannot complete after the account is closed', (t) async {
      final chain = _monad();
      await loadMove(t, chain, _Relay(), deposit: true);
      await move(t);
      expect(find.text('Approve'), findsOneWidget);
      accountHere = false;
      await wallets.single.refreshOwn();
      expect(wallets.single.own, isNull);
      await t.tap(find.text('Approve'));
      await settle(t);
      await waitForMove(t);
      expect(chain.raw, isEmpty);
      expect(find.byKey(const ValueKey('stardust-move-go')), findsNothing);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 1));
    });

    testWidgets('withdrawing: link first, then the amount, and the claim approved on the sheet', (tester) async {
      final r = _Relay();
      final stardust = await built(_monad(), r);
      final h = await SpaceHarness.load(tester);
      await h.shoot(tester, StardustMoveScreen(deposit: false, stardust: stardust), 'stardust-withdraw', dir: '../build/shots');
      await settle(tester);
      expect(find.text('5000'), findsOneWidget);
      expect(find.byKey(const ValueKey('stardust-move-link')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('stardust-move-link')));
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
      final stardust = await built(_monad(), _Relay());
      final h = await SpaceHarness.load(tester);
      await h.shoot(tester, StardustMoveScreen(deposit: true, stardust: stardust), 'stardust-deposit', dir: '../build/shots');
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

    testWidgets('a failed standing check still shows the wallet balance and explains the failure', (t) async {
      final server = _Relay();
      final live = await built(_monad(), server);
      final unavailable = _Unavailable(wallet: live.wallet, api: live.api);
      final h = await SpaceHarness.load(t);
      await h.shoot(t, StardustMoveScreen(deposit: false, stardust: unavailable), 'move-offline', size: const Size(560, 1350));
      await settle(t);
      expect(find.text('42'), findsOneWidget);
      expect(find.text("The relay can't be reached right now."), findsOneWidget);
      expect(server.asked, isEmpty);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 1));
    });

    Future<StardustV2> guide(WidgetTester t, _Relay server, {bool unavailable = false}) async {
      final live = await built(_monad(), server);
      final stardust = unavailable ? _Unavailable(wallet: live.wallet, api: live.api) : live;
      Me.instance.asking = (_) async => {'dir': 'referral', 'friends': const []};
      addTearDown(() => Me.instance.asking = null);
      await pumpScreen(
        t,
        await loadSheet(t),
        SingleChildScrollView(child: StardustGuide(startOnWallet: true, withWallet: true, stardust: stardust, open: (_) {})),
        AppState(),
        size: const Size(600, 1270),
      );
      await settle(t);
      return stardust;
    }

    testWidgets('a connection failure outside the relay protocol leaves the guide ready to retry', (t) async {
      final server = _Relay();
      await guide(t, server, unavailable: true);
      final link = find.byKey(const ValueKey('guide-link'));
      await t.tap(link);
      await settle(t);
      expect(find.text('The relay server did not answer.'), findsOneWidget);
      expect(link, findsOneWidget);
      expect(server.wallet, isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 1));
    });

    for (final offline in [false, true]) {
      testWidgets('the guide leaves the link option available after a failed attempt (offline: $offline)', (t) async {
        final server = _Relay()..refuse = 'paused';
        await guide(t, server);
        server.down = offline;
        final link = find.byKey(const ValueKey('guide-link'));
        await t.tap(link);
        await settle(t);
        expect(link, findsOneWidget);
        expect(server.wallet, isNull);
        expect(find.textContaining(offline ? 'can\'t be reached right now' : 'paused while something is checked'), findsOneWidget);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(minutes: 1));
      });
    }

    testWidgets('the open guide follows a change to automatic delivery and drops the withdrawal steps', (t) async {
      final server = _Relay(), stardust = await guide(t, server);
      stardust.watch();
      addTearDown(stardust.dispose);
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
      expect(server.wallet, isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 1));
    });

    testWidgets('the guide opens its wallet tab, explains a missing wallet and navigates to its settings', (t) async {
      accountHere = false;
      final stardust = await built(_monad(), _Relay());
      Me.instance.asking = (_) async => {'dir': 'referral', 'friends': const []};
      addTearDown(() => Me.instance.asking = null);
      await pumpScreen(t, await loadSheet(t), const Text('Launch'), AppState(), size: const Size(600, 1250));
      final sheet = showStardustGuide(t.element(find.text('Launch')), wallet: true, stardust: stardust);
      await settle(t);
      await settle(t);
      expect(find.textContaining('This device has no Uplink wallet'), findsOneWidget);
      expect(find.byKey(const ValueKey('guide-link')), findsNothing);
      final open = find.byKey(const ValueKey('guide-open-wallet'));
      await t.ensureVisible(open);
      await t.tap(open);
      await settle(t);
      await sheet;
      expect(find.byType(StardustGuide), findsNothing);
      expect(t.widget<WalletScreen>(find.byType(WalletScreen)).wallet, same(stardust.wallet));
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 1));
    });

    testWidgets('the Stardust guide: the invite steps with your code, then the wallet tab links the Uplink wallet', (tester) async {
      final r = _Relay();
      final stardust = await built(_monad(), r);
      await tester.runAsync(() => Me.instance.start(MemoryMeStore()..set('me_username', 'ana'), ValueNotifier(0), () => null));
      await tester.runAsync(() => Me.instance.relayGreeted(Net.defaultHub));
      Me.instance.asking = (what) async => {'dir': 'referral', 'code': 'K7PQ2MXR', 'needPhone': false, 'canClaim': false, 'friends': const [], 'earned': 0, 'locked': 0, 'amounts': const {'join': 50, 'active': 200, 'phone': 500, 'days': 15}};
      addTearDown(() => Me.instance.asking = null);
      final opened = <Widget>[];
      final urls = <String>[];
      final h = await SpaceHarness.load(tester);
      Widget guide() => SingleChildScrollView(
        child: StardustGuide(stardust: stardust, withWallet: true, open: opened.add, openUrl: (url) async {
          urls.add(url);
          return true;
        }),
      );
      await h.shoot(tester, guide(), 'stardust-guide-invite');
      for (var i = 0; i < 100 && find.text('Yours is K7PQ2MXR.').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await settle(tester);
      }
      expect(find.text('Yours is K7PQ2MXR.'), findsOneWidget);
      expect(find.textContaining('50 Stardust when they join, 200 more once they\'ve been active for 15 days, and 500 more'), findsOneWidget);
      await h.again(tester, 'stardust-guide-invite');
      await tester.tap(find.byKey(const ValueKey('guide-open-invite')));
      expect(opened.single, isA<ReferralPage>());

      await tester.tap(find.text('Your wallet'));
      await settle(tester);
      expect(find.byKey(const ValueKey('guide-link')), findsOneWidget);
      await h.again(tester, 'stardust-guide-wallet');
      await tester.tap(find.byKey(const ValueKey('guide-link')));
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
      expect(urls, [StardustChain.tokenPage, StardustChain.holdingsPage(_address)]);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });

    testWidgets('Settings › Wallet draws the wallet page in its pane', (tester) async {
      final w = (await built(_monad(), _Relay())).wallet;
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
