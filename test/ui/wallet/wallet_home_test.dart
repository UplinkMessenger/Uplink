import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/stardust/stardust_chain.dart';
import 'package:ghost_messaging/ui/motion/roll.dart' show RollFigure;
import 'package:ghost_messaging/ui/wallet/wallet_home.dart';
import 'package:ghost_messaging/ui/people/souls.dart' show SoulsChip, soulsCount;
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/wallet.dart';

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';
import '../../support/still_clock.dart';
import '../../support/wallet_harness.dart';

/// The wallet's own page from the rail (lib/ui/wallet/wallet_home.dart): its
/// sidebar of places on a computer, compact rail on a phone, the numbers large and grouped, and each place's way in and out.
const _words = 'test test test test test test test test test test test junk';
const _address = '0x70997970C51812dc3A010C7d01b50e0d17dc79C8';

/// Monad holding 12,345.678 MON and 42 Stardust for the address.
FakeChain _monad() => FakeChain()
  ..balances[_address.toLowerCase()] = BigInt.parse('12345678000000000000000')
  ..tokens[WalletAsset.stardust.contract!.toLowerCase()] = {_address.toLowerCase(): BigInt.parse('42000000000000000000')};

void main() {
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

  Future<Wallet> built(WidgetTester tester, [FakeChain? chain]) async {
    final w = Wallet(seat: pumpedCore(), config: testConfig, vault: MemoryVault(), dial: relay.dial, open: (_) async => true, post: (chain ?? _monad()).post, write: (_, _) async => true, words: () async => _words.split(' '));
    wallets.add(w);
    await w.load();
    return w;
  }

  Future<void> done(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  }

  test('numbers are grouped by thousands, their decimals cut to four', () {
    expect(groupedCoins(BigInt.parse('12345678000000000000000'), places: 18), '12,345.678');
    expect(groupedCoins(BigInt.parse('1234567891'), places: 6), '1,234.5678');
    expect(groupedCoins(BigInt.from(999), places: 0), '999');
    expect(groupedCoins(BigInt.from(1000000), places: 0), '1,000,000');
  });

  testWidgets('before linking, mainnet portfolio reads SDUST directly and keeps spending separate', (tester) async {
    final chain = _monad();
    final asset = WalletAsset.stardust;
    final balances = chain.tokens[asset.contract!.toLowerCase()]!;
    chain.tokens[WalletAsset.usdcMonad.contract!.toLowerCase()] = {_address.toLowerCase(): BigInt.from(12345678)};
    chain.tokens[WalletAsset.usdmMonad.contract!.toLowerCase()] = {_address.toLowerCase(): BigInt.parse('321250000000000000000')};
    balances[_address.toLowerCase()] = BigInt.from(62122) * BigInt.from(10).pow(asset.places);
    final w = await built(tester, chain);
    final me = Me.instance;
    me.seedChain(null);
    await me.seedSouls(0);
    me.seedChain({'chain': 143, 'token': StardustChain.token, 'balance': 0, 'locked': 100});
    addTearDown(() => me.seedChain(null));
    await pumpScreen(tester, await loadSheet(tester), WalletHome(wallet: w), AppState(), size: const Size(1280, 900), platform: 'desktop');
    await settle(tester);
    Finder item(String suffix) => find.byKey(ValueKey('wallet-home-$suffix'));
    expect(tester.widget<RollFigure>(item('stardust-n')).parts.first.$1, '62,122');
    expect(w.ownStardust, 62122);
    expect(tester.widget<RollFigure>(item('row-held-143:usdc')).value, 12.3456);
    expect(tester.widget<RollFigure>(item('row-held-143:usdm')).value, 321.25);
    expect(find.text('USDC'), findsOneWidget);
    expect(find.text('USDm'), findsOneWidget);
    expect(me.souls, 0);
    expect(find.text('No wallet is linked to your account yet.'), findsOneWidget);
    final invitation = find.byKey(const ValueKey('wallet-link-stardust'));
    expect(invitation, findsOneWidget);
    await tester.ensureVisible(invitation);
    await tester.tap(invitation);
    await settle(tester);
    expect(tester.widget<RollFigure>(item('stardust-count')).value, 62122);
    expect(find.descendant(of: item('place-stardust'), matching: find.text('62.1k')), findsOneWidget);
    // The wallet is now empty. Linking must discard its earlier unlinked reading.
    balances[_address.toLowerCase()] = BigInt.zero;
    me.seedChain({'chain': 143, 'token': StardustChain.token, 'wallet': _address, 'balance': 0});
    await settle(tester);
    expect(tester.widget<RollFigure>(item('stardust-count')).value, 0);
    await tester.tap(item('place-balances'));
    await settle(tester);
    expect(tester.widget<RollFigure>(item('row-held-143:usdm')).value, 321.25);
    expect(tester.widget<RollFigure>(item('row-held-143:usdc')).value, 12.3456);
    await tester.tap(item('place-overview'));
    await settle(tester);
    expect(invitation, findsNothing);
    await done(tester);
  });

  testWidgets('an incoming transfer reaches the open Send page, Stardust sidebar and title without restarting', (tester) async {
    final previous = Wallet.instance;
    final chain = _monad();
    final asset = WalletAsset.stardust;
    final holdings = chain.tokens[asset.contract!.toLowerCase()]!;
    void receive(int count) => holdings[_address.toLowerCase()] = BigInt.from(count) * BigInt.from(10).pow(asset.places);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    receive(1495);
    final w = Wallet.instance = await built(tester, chain);
    final me = Me.instance;
    me.seedChain(null);
    await me.seedSouls(1495);
    void relay(String address, int count) =>
        me.seedChain({'chain': 143, 'token': StardustChain.token, 'wallet': address, 'balance': count});
    relay(_address, 1495);
    addTearDown(() async {
      Wallet.instance = previous;
      me.seedChain(null);
      await me.seedSouls(0);
    });
    await pumpScreen(tester, await loadSheet(tester),
        Column(children: [const SoulsChip(), Expanded(child: WalletHome(wallet: w, place: WalletPlace.send))]),
        AppState(), size: const Size(1350, 980), platform: 'desktop');
    await settle(tester);
    Finder item(String key) => find.byKey(ValueKey('wallet-home-$key'));
    await tester.tap(item('out-asset-${asset.id}'));
    await settle(tester);
    void shown(int count) {
      final label = soulsCount(count);
      expect(find.descendant(of: item('place-stardust'), matching: find.text(label)), findsOneWidget);
      expect(find.descendant(of: find.byType(SoulsChip), matching: find.text(label, findRichText: true)), findsOneWidget);
    }
    shown(1495);
    receive(11495);
    await tester.pump(const Duration(seconds: 31));
    await settle(tester);
    expect(tester.widget<RollFigure>(item('held-${asset.id}')).value, 11495);
    shown(11495);
    expect(me.souls, 1495, reason: 'A display refresh cannot authorize any spending.');
    expect(me.chain!.balance, 1495);
    await tester.tap(item('place-overview'));
    await settle(tester);
    expect(tester.widget<RollFigure>(item('stardust-n')).value, 11495);
    await tester.tap(item('place-stardust'));
    await settle(tester);
    expect(tester.widget<RollFigure>(item('stardust-count')).value, 11495);
    expect(find.text('${soulsCount(11495)} in your wallet'), findsOneWidget);
    // A newer relay value wins even when the balance comes back to its
    // original value before a screen rebuilds.
    relay(_address, 11495);
    relay(_address, 1495);
    expect(w.displayStardust, 1495);
    receive(495);
    relay(_address, 495);
    await settle(tester);
    shown(495);
    relay('0x1111111111111111111111111111111111111111', 73);
    await settle(tester);
    shown(73);
    expect(chain.raw, isEmpty);
    await done(tester);
  });

  testWidgets('deposit uses the mainnet address with no network switch or faucet', (tester) async {
    final w = await built(tester);
    final h = await SpaceHarness.load(tester);
    await h.shoot(tester, WalletHome(wallet: w, place: WalletPlace.deposit), 'wallet-networks', size: const Size(1280, 800), dir: '../build/shots');
    await settle(tester);
    expect(find.byKey(const ValueKey('wallet-network-selector')), findsNothing);
    expect(find.text(_address), findsOneWidget);
    expect(find.byKey(const ValueKey('username-funding-balance')), findsOneWidget);
    expect(find.byKey(const ValueKey('wallet-home-faucet')), findsNothing);
    expect(find.byKey(const ValueKey('wallet-home-place-withdraw')), findsOneWidget);
    expect(find.byKey(const ValueKey('wallet-home-place-send')), findsOneWidget);
    expect(find.byKey(const ValueKey('wallet-home-place-stardust')), findsOneWidget);
    expect(find.text('Receive MON on Monad Mainnet.'), findsOneWidget);
    expect(find.text('Testnet'), findsNothing);
    await done(tester);
  });

  for (final dark in [false, true]) {
    testWidgets('on a computer: portfolio first, then every destination from the persistent sidebar (${dark ? 'dark' : 'light'})', (tester) async {
      final w = await built(tester);
      final h = await SpaceHarness.load(tester);
      final opened = <String>[];
      Future<bool> open(String url) async {
        opened.add(url);
        return true;
      }

      await pumpScreen(tester, h.sheet, WalletHome(wallet: w, open: open), AppState()..setTheme(dark ? 'dark' : 'light'),
          size: const Size(1280, 800), platform: 'desktop');
      await settle(tester);
      await h.again(tester, 'wallet-home', dark: dark, dir: '../build/shots');
      final sidebar = find.byKey(const ValueKey('wallet-home-side'));
      expect(sidebar, findsOneWidget);
      expect(find.byKey(const ValueKey('wallet-home-compact-side')), findsNothing);
      expect(find.descendant(of: sidebar, matching: find.text('Portfolio')), findsOneWidget);
      expect(find.descendant(of: sidebar, matching: find.text('Uplink wallet')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('wallet-home-head')), matching: find.text('Portfolio')), findsOneWidget);
      expect(find.text('12,345.678'), findsWidgets, reason: 'the MON held, whole and grouped');
      final activity = find.byKey(const ValueKey('wallet-home-action-activity'));
      final balance = find.byKey(const ValueKey('wallet-home-holdings'));
      expect(tester.getTopLeft(balance).dx, greaterThan(tester.getTopRight(sidebar).dx));
      expect(tester.getTopLeft(activity).dy, greaterThan(tester.getBottomLeft(balance).dy));
      await tester.tap(find.byKey(const ValueKey('wallet-home-action-deposit')));
      await settle(tester);
      expect(tester.state<WalletHomeState>(find.byType(WalletHome)).place, WalletPlace.deposit);
      expect(find.byKey(const ValueKey('wallet-home-side')), findsOneWidget);
      expect(find.byKey(const ValueKey('wallet-receive-account')), findsOneWidget);
      for (final p in WalletPlace.values) {
        expect(find.descendant(of: sidebar, matching: find.byKey(ValueKey('wallet-home-place-${p.name}'))), findsOneWidget, reason: p.name);
      }
      // Visit every detail, then return to the portfolio with its sidebar.
      for (final p in [...WalletPlace.values.skip(1), WalletPlace.overview]) {
        final destination = find.byKey(ValueKey('wallet-home-place-${p.name}'));
        await tester.ensureVisible(destination);
        await tester.tap(destination);
        await settle(tester);
        expect(sidebar, findsOneWidget);
        expect(tester.state<WalletHomeState>(find.byType(WalletHome)).place, p);
        expect(tester.takeException(), isNull, reason: p.name);
        await h.again(tester, 'wallet-home-${p.name}', dark: dark, dir: '../build/shots');
      }
      await done(tester);
    });
  }

  testWidgets('Deposit: the address in full with its QR code, and Copy', (tester) async {
    final w = await built(tester);
    final h = await SpaceHarness.load(tester);
    await h.shoot(tester, WalletHome(wallet: w, place: WalletPlace.deposit, open: (_) async => true), 'wallet-home-deposit-open', size: const Size(1280, 800), dir: '../build/shots');
    await settle(tester);
    expect(find.byKey(const ValueKey('wallet-home-qr')), findsOneWidget);
    expect(find.text(_address), findsOneWidget);
    expect(find.byKey(const ValueKey('wallet-home-deposit-copy')), findsOneWidget);
    await done(tester);
  });

  testWidgets('Withdraw and Activity lead out: a friend, and the explorer', (tester) async {
    final w = await built(tester);
    final h = await SpaceHarness.load(tester);
    final opened = <String>[];
    await h.shoot(tester, WalletHome(wallet: w, place: WalletPlace.activity, open: (u) async {
      opened.add(u);
      return true;
    }), 'wallet-home-activity-open', size: const Size(1280, 800), dir: '../build/shots');
    await settle(tester);
    await tester.tap(find.byKey(ValueKey('wallet-home-activity-${OwnChain.chain.id}')));
    await settle(tester);
    expect(opened, [OwnChain.chain.addressPage(_address)]);
    await tester.tap(find.byKey(const ValueKey('wallet-home-place-withdraw')));
    await settle(tester);
    expect(find.byKey(const ValueKey('wallet-home-withdraw-friend')), findsOneWidget);
    await done(tester);
  });

  Future<void> typeIn(WidgetTester tester, String key, String text) async {
    await tester.enterText(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(EditableText)), text);
    await settle(tester);
  }

  for (final place in [WalletPlace.send, WalletPlace.withdraw]) {
    testWidgets('Mainnet ${place.name} reviews the exact recipient, fee and total before signing', (tester) async {
      final chain = _monad();
      final w = await built(tester, chain);
      final h = await SpaceHarness.load(tester);
      final opened = <String>[];
      await pumpScreen(tester, h.sheet, WalletHome(wallet: w, open: (u) async {
        opened.add(u);
        return true;
      }), AppState()..setTheme('dark'), size: const Size(1280, 900), platform: 'desktop');
      await settle(tester);
      expect(find.text('Testnet'), findsNothing);
      await tester.tap(find.byKey(ValueKey('wallet-home-action-${place.name}')));
      await settle(tester);
      expect(find.byKey(const ValueKey('wallet-home-withdraw-stardust')), findsNothing);
      await typeIn(tester, 'wallet-home-out-to', _address);
      expect(find.text('That is your own address.'), findsWidgets);
      const to = '0x3535353535353535353535353535353535353535';
      await typeIn(tester, 'wallet-home-out-to', to);
      await typeIn(tester, 'wallet-home-out-amount', '1.5');
      for (final accept in [false, true]) {
        await tester.tap(find.byKey(const ValueKey('wallet-home-out-send')));
        await settle(tester);
        expect(chain.raw, isEmpty);
        expect(find.text('Monad Mainnet'), findsWidgets);
        expect(find.text(to), findsWidgets);
        expect(find.text(_address), findsWidgets);
        expect(find.text('About 0.001092 MON, at most 0.002142 MON'), findsOneWidget);
        expect(find.text('1.502142 MON'), findsOneWidget);
        await tester.tap(find.text(accept ? 'Approve and send' : 'Cancel').last);
        await settle(tester);
        expect(chain.raw, hasLength(accept ? 1 : 0));
      }
      await tester.tap(find.byKey(const ValueKey('wallet-home-out-tx')));
      await settle(tester);
      expect(opened, [WalletChain.monad.txPage(chain.raw.keys.single)]);
      await tester.tap(find.byKey(const ValueKey('wallet-home-place-balances')));
      await settle(tester);
      expect(find.byKey(const ValueKey('wallet-home-out-sent')), findsNothing);
      await done(tester);
    });
  }

  // Matt, 2026-12-10, asked whether to add withdrawing to any outside address: "carry on".
  testWidgets('Withdraw to an address: a wrong one, your own and the token contract are refused; a right one is asked about, then sent', (tester) async {
    final chain = _monad();
    final w = await built(tester, chain);
    final h = await SpaceHarness.load(tester);
    final opened = <String>[];
    await h.shoot(
      tester,
      WalletHome(
        wallet: w,
        place: WalletPlace.withdraw,
        open: (u) async {
          opened.add(u);
          return true;
        }
      ),
      'wallet-home-withdraw-open',
      size: const Size(1280, 800),
      dir: '../build/shots'
    );
    await settle(tester);
    expect(find.byKey(const ValueKey('wallet-home-out')), findsOneWidget);
    expect(find.byKey(const ValueKey('wallet-home-out-bad')), findsNothing, reason: 'nothing typed yet');

    await typeIn(tester, 'wallet-home-out-to', '0x1234');
    expect(find.byKey(const ValueKey('wallet-home-out-bad')), findsOneWidget);
    expect(find.text('That isn\'t an address on ${OwnChain.chain.name}.'), findsWidgets);
    await typeIn(tester, 'wallet-home-out-to', _address.toLowerCase());
    expect(find.text('That is your own address.'), findsWidgets);
    await typeIn(tester, 'wallet-home-out-to', WalletAsset.stardust.contract!);
    expect(find.byKey(const ValueKey('wallet-home-out-bad')), findsNothing, reason: 'MON is chosen, so the token contract is an address like any');

    const to = '0x3535353535353535353535353535353535353535';
    await typeIn(tester, 'wallet-home-out-to', to);
    expect(find.byKey(const ValueKey('wallet-home-out-good')), findsOneWidget);
    expect(find.text('Say how much to send.'), findsWidgets);
    await typeIn(tester, 'wallet-home-out-amount', '99999');
    expect(find.textContaining('Your wallet holds'), findsWidgets);
    await typeIn(tester, 'wallet-home-out-amount', '1.5');
    await h.again(tester, 'wallet-home-withdraw-filled', dir: '../build/shots');
    expect(find.textContaining('Review and send 1.5 MON'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('wallet-home-out-send')));
    await settle(tester);
    expect(find.text(to), findsWidgets, reason: 'the whole address, on the approval sheet');
    await tester.tap(find.text('Approve and send'));
    await settle(tester);
    expect(chain.raw, hasLength(1));
    expect(find.byKey(const ValueKey('wallet-home-out-sent')), findsOneWidget);
    expect(find.textContaining('Sent 1.5 MON'), findsWidgets);
    await h.again(tester, 'wallet-home-withdraw-sent', dir: '../build/shots');
    await tester.tap(find.byKey(const ValueKey('wallet-home-out-tx')));
    await settle(tester);
    expect(opened, [OwnChain.chain.txPage(chain.raw.keys.single)]);
    await done(tester);
  });

  testWidgets('Withdraw to an address: Stardust refuses its own contract', (tester) async {
    final w = await built(tester);
    final h = await SpaceHarness.load(tester);
    await h.shoot(
      tester,
      WalletHome(wallet: w, place: WalletPlace.withdraw, open: (_) async => true),
      'wallet-home-withdraw-sdust',
      size: const Size(1280, 800),
      dir: '../build/shots'
    );
    await settle(tester);
    final chips = find.descendant(
      of: find.byKey(const ValueKey('wallet-home-out-assets')),
      matching: find.byWidgetPredicate((x) => x.key is ValueKey<String> && (x.key! as ValueKey<String>).value.startsWith('wallet-home-out-asset-'))
    );
    expect(chips, findsAtLeastNWidgets(2));
    await tester.tap(chips.at(1));
    await settle(tester);
    await typeIn(tester, 'wallet-home-out-to', WalletAsset.stardust.contract!);
    expect(find.byKey(const ValueKey('wallet-home-out-bad')), findsOneWidget);
    expect(find.textContaining('contract itself'), findsWidgets);
    await done(tester);
  });

  testWidgets('on a phone: activity stacks below assets, with the compact rail on every page', (tester) async {
    final w = await built(tester);
    final h = await SpaceHarness.load(tester);
    await h.shoot(tester, WalletHome(wallet: w, open: (_) async => true), 'wallet-home-phone', dir: '../build/shots');
    await settle(tester);
    await h.again(tester, 'wallet-home-phone', dir: '../build/shots');
    final compact = find.byKey(const ValueKey('wallet-home-compact-side'));
    expect(compact, findsOneWidget);
    final assets = find.byKey(const ValueKey('wallet-home-stardust'));
    final activity = find.byKey(const ValueKey('wallet-home-action-activity'));
    expect(tester.getTopLeft(activity).dy, greaterThan(tester.getBottomLeft(assets).dy));
    await tester.tap(find.byKey(const ValueKey('wallet-home-action-deposit')));
    await settle(tester);
    expect(compact, findsOneWidget);
    expect(find.byKey(const ValueKey('wallet-receive-account')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('wallet-home-place-balances')));
    await settle(tester);
    expect(compact, findsOneWidget);
    expect(tester.state<WalletHomeState>(find.byType(WalletHome)).place, WalletPlace.balances);
    expect(find.byKey(const ValueKey('wallet-home-side')), findsNothing);
    expect(tester.takeException(), isNull);
    await done(tester);
  });
}
