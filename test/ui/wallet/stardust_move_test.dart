import 'dart:convert';
import 'dart:io' show SocketException;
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
import 'package:ghost_messaging/ui/wallet/wallet_screen.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/wallet.dart';

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';
import '../../support/stardust_relay.dart' show NamedSigner;
import '../../support/still_clock.dart';
import '../../support/wallet_harness.dart';

/// Mainnet is the only ledger. Old move requests must stop before any signature or API request.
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
  Future<({int status, Map<String, String> headers, Uint8List body})> call(String method, Uri url, Map<String, String> headers, List<int> body, {required int most}) async {
    if (down && method != 'GET') throw const SocketException('offline');
    final j = method == 'GET' ? const {} : jsonDecode(utf8.decode(body)) as Map, what = url.pathSegments.last;
    if (method != 'GET') asked.add((path: url.path, body: j));
    final Map<String, Object?> a = switch (what) {
      'wallet' when refuse != null => {'ok': false, 'error': refuse, 'message': 'x'},
      'stardust' => {'on': true, 'chain': OwnChain.chain.id, 'signer': _signer.address, 'v2': {
        'chain': 143, 'token': StardustChain.token, 'bridge': StardustChain.bridge, 'spender': _signer.address, 'deep': 1,
      }},
      'list' => {'ok': true, 'wallet': wallet, 'free': free, 'vouchers': []},
      'wallet' => {'ok': true, 'wallet': wallet = (j['address'] as String).toLowerCase(), 'ready': 0},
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

/// A simulated mainnet ledger where the wallet holds 1.5 MON and 42 Stardust.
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

    for (final deposit in [true, false]) {
      for (final linked in [null, _address, '0x3333333333333333333333333333333333333333']) {
        test('retired transfer deposit=$deposit wallet=$linked stops before approval', () async {
          final chain = _monad();
          final relay = _Relay()..wallet = linked;
          final sd = await built(chain, relay);
          Future<bool> reject(_) => throw StateError('unexpected signing prompt');
          await expectLater(deposit ? sd.deposit(1, reject) : sd.withdraw(1, reject),
              throwsA(isA<StardustSpendError>().having((e) => e.code, 'cause', 'chain_only')));
          expect(chain.raw, isEmpty);
          expect(relay.asked, isEmpty);
        });
      }
    }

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

    testWidgets('the guide shows automatic delivery before and after linking', (t) async {
      final server = _Relay(), stardust = await guide(t, server);
      stardust.watch();
      addTearDown(stardust.dispose);
      expect(find.byKey(const ValueKey('guide-step-v2')), findsOneWidget);
      addTearDown(() => Me.instance.hear({'dir': 'souls', 'n': 0}));
      Me.instance.hear({
        'dir': 'souls',
        'n': 45,
        'chain': {
          'chain': 143,
          'token': StardustChain.token,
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
      expect(find.text('Withdraw Stardust'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('guide-open-wallet')));
      expect(opened.last, isA<WalletScreen>());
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
