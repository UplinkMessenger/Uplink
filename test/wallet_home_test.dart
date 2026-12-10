import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ui/wallet/wallet_home.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/rpc.dart';
import 'package:ghost_messaging/wallet/wallet.dart';

import 'support/list_harness.dart';
import 'support/space_call_harness.dart';
import 'support/wallet_harness.dart';

/// The wallet's own page from the rail (lib/ui/wallet/wallet_home.dart; Matt, 2026-12-10: "add a wallet icon in the
/// sidebar to open the wallet ... make it a full screen experience with a sidebar and main content area"): its
/// sidebar of places on a computer, chips on a phone, the numbers large and grouped, and each place's way in and out.
const _words = 'test test test test test test test test test test test junk';
const _address = '0x70997970C51812dc3A010C7d01b50e0d17dc79C8';

/// Monad holding 12,345.678 MON and 42 SDUST for the address.
ChainRpc _monad() => ChainRpc(OwnChain.chain, post: (url, body) async {
      final j = jsonDecode(body) as Map;
      final result = switch (j['method']) {
        'eth_getBalance' => hexQuantity(BigInt.parse('12345678000000000000000')),
        'eth_call' => hexQuantity(BigInt.parse('42000000000000000000')),
        _ => '0x0',
      };
      return (status: 200, body: jsonEncode({'jsonrpc': '2.0', 'id': 1, 'result': result}));
    });

void main() {
  late FakeWcRelay relay;
  final wallets = <Wallet>[];

  setUp(() => relay = FakeWcRelay());
  tearDown(() async {
    for (final w in wallets) {
      await w.shut();
    }
    wallets.clear();
  });

  Future<Wallet> built(WidgetTester tester) async {
    final w = Wallet(config: testConfig, vault: MemoryVault(), dial: relay.dial, open: (_) async => true, rpc: (c) => _monad(), write: (_, _) async => true, words: () async => _words.split(' '));
    wallets.add(w);
    await tester.runAsync(w.load);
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

  for (final dark in [false, true]) {
    testWidgets('on a computer: the sidebar of places, the wallet at its head, and every place drawn (${dark ? 'dark' : 'light'})', (tester) async {
      final w = await built(tester);
      final h = await SpaceHarness.load(tester);
      final opened = <String>[];
      Future<bool> open(String url) async {
        opened.add(url);
        return true;
      }

      await h.shoot(tester, WalletHome(wallet: w, open: open), 'wallet-home', size: const Size(1280, 800), dark: dark, dir: '../build/shots');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await settle(tester);
      await h.again(tester, 'wallet-home', dark: dark, dir: '../build/shots');
      expect(find.byKey(const ValueKey('wallet-home-side')), findsOneWidget);
      expect(find.byKey(const ValueKey('wallet-home-chips')), findsNothing);
      for (final p in WalletPlace.values) {
        expect(find.byKey(ValueKey('wallet-home-place-${p.name}')), findsOneWidget, reason: p.name);
      }
      expect(find.text('Uplink wallet'), findsOneWidget);
      expect(find.text('12,345.678'), findsWidgets, reason: 'the MON held, whole and grouped');
      // Each place, from the sidebar.
      for (final p in WalletPlace.values) {
        await tester.tap(find.byKey(ValueKey('wallet-home-place-${p.name}')));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await settle(tester);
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

  testWidgets('on a phone: the places are chips over the page', (tester) async {
    final w = await built(tester);
    final h = await SpaceHarness.load(tester);
    await h.shoot(tester, WalletHome(wallet: w, open: (_) async => true), 'wallet-home-phone', dir: '../build/shots');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(tester);
    await h.again(tester, 'wallet-home-phone', dir: '../build/shots');
    expect(find.byKey(const ValueKey('wallet-home-chips')), findsOneWidget);
    expect(find.byKey(const ValueKey('wallet-home-side')), findsNothing);
    expect(tester.takeException(), isNull);
    await done(tester);
  });
}
