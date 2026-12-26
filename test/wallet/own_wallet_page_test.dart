import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/kit/settings_kit.dart';
import 'package:ghost_messaging/stardust/stardust_chain.dart';
import 'package:ghost_messaging/ui/wallet/coin_icon.dart' show NetworkIcon;
import 'package:ghost_messaging/ui/wallet/own_approve.dart';
import 'package:ghost_messaging/ui/wallet/stardust_move.dart';
import 'package:ghost_messaging/ui/wallet/wallet_screen.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/own_wallet.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:uplink_core/uplink_core.dart' show WalletPeer, WebSaid;

import '../support/list_harness.dart';
import '../support/space_call_harness.dart';
import '../support/wallet_harness.dart';

/// Settings › Wallet with the built-in wallet (lib/ui/wallet/wallet_screen.dart): its address and QR code, MON and
/// Stardust, how to fund it, what its key is, another wallet instead; right to left too; and the approval sheet a
/// transfer from it waits on (lib/ui/wallet/own_approve.dart).
const _words = 'test test test test test test test test test test test junk';
const _address = '0x70997970C51812dc3A010C7d01b50e0d17dc79C8';

/// Monad holding 1.5 MON for the address.
Future<WebSaid> _monad(Uri _, String body) async => chainSaid({
  'jsonrpc': '2.0',
  'id': 1,
  'result': switch ((jsonDecode(body) as Map)['method']) {
    'eth_getBalance' => hexQuantity(BigInt.parse('1500000000000000000')),
    'eth_call' => hexQuantity(BigInt.parse('42000000000000000000')),
    _ => '0x0',
  },
});

/// A saved session still attached after the peer stopped sharing a Monad address.
class _MissingAccount extends Wallet {
  _MissingAccount() : super(vault: MemoryVault());
  @override
  bool get loaded => true;
  @override
  Future<void> load() async {}
  @override
  final WalletPeer session = (topic: '', name: 'Travel', url: '', about: '', icon: '', opens: false);
}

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
    final w = Wallet(config: testConfig, vault: MemoryVault(), dial: relay.dial, open: (_) async => true, post: _monad, write: (_, _) async => true, words: () async => _words.split(' '));
    wallets.add(w);
    await w.load();
    return w;
  }

  Future<void> done(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  }

  test('the funding notes distinguish the main network from the test faucet', () {
    expect(ownFundWords(test: false), contains('network called Monad'));
    expect(ownFundWords(test: false), isNot(contains('faucet')));
    expect(ownFundWords(test: true), contains('faucet.monad.xyz'));
  });

  testWidgets('a session missing a Monad address never offers the other network for copying', (t) async {
    final w = _MissingAccount();
    wallets.add(w);
    await pumpScreen(t, await loadSheet(t), WalletScreen(wallet: w), AppState());
    expect(find.textContaining('Travel shared no account on Monad.'), findsOneWidget);
    expect(find.text(_address), findsNothing);
    expect(t.widget<SettingRow>(find.byKey(const ValueKey('wallet-address-143'))).onPress, isNull);
    await done(t);
  });

  testWidgets('the Stardust balance opens only this wallet on the token explorer', (t) async {
    final opened = <String>[];
    final w = await built(t);
    await pumpScreen(
      t,
      await loadSheet(t),
      WalletScreen(
        wallet: w,
        open: (url) async {
          opened.add(url);
          return true;
        },
      ),
      AppState(),
    );
    final row = find.byKey(const ValueKey('wallet-own-stardust'));
    await t.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).first);
    await settle(t);
    await t.tap(row);
    await settle(t);
    expect(opened, [StardustChain.holdingsPage(_address)]);
    expect(relay.dialled, isEmpty);
    await done(t);
  });

  testWidgets('a press on the built-in wallet\'s address copies it', (t) async {
    final w = await built(t);
    await pumpScreen(t, await loadSheet(t), WalletScreen(wallet: w), AppState());
    final copied = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add(call.arguments['text'] as String);
      return null;
    });
    final row = find.byKey(const ValueKey('wallet-own-address'));
    await t.scrollUntilVisible(row, 240, scrollable: find.byType(Scrollable).first);
    await settle(t);
    await t.tap(row);
    await settle(t);
    expect(copied, [_address]);
    await t.pump(const Duration(seconds: 6));
    expect(relay.dialled, isEmpty);
    await done(t);
  });

  for (final action in ['deposit', 'withdraw']) {
    testWidgets('opening $action from settings and going back refreshes balances without moving tokens', (t) async {
      final w = await built(t);
      await pumpScreen(t, await loadSheet(t), WalletScreen(wallet: w), AppState());
      final row = find.byKey(ValueKey('wallet-own-$action'));
      await t.ensureVisible(row);
      await settle(t);
      await t.tap(row);
      await settle(t);
      final move = find.byType(StardustMoveScreen);
      expect(t.widget<StardustMoveScreen>(move).deposit, action == 'deposit');
      Navigator.of(t.element(move)).pop();
      await settle(t);
      expect(find.text('1.5 MON'), findsOneWidget);
      expect(find.text('42 SDUST'), findsOneWidget);
      expect(relay.dialled, isEmpty);
      await done(t);
    });
  }

  testWidgets('a failed balance read can be refreshed while linking another wallet is unavailable', (t) async {
    var offline = true;
    final w = Wallet(
      config: const WcRelayConfig(projectId: ''),
      vault: MemoryVault(),
      dial: relay.dial,
      words: () async => _words.split(' '),
      post: (server, body) async => offline ? chainSaid('', status: 503) : await _monad(server, body),
    );
    wallets.add(w);
    await w.load();
    await pumpScreen(t, await loadSheet(t), WalletScreen(wallet: w), AppState());
    await settle(t);
    expect(find.text("Couldn't read"), findsWidgets);
    expect(t.takeException(), isNull);
    offline = false;
    final mon = find.byKey(const ValueKey('wallet-own-mon'));
    await t.ensureVisible(mon);
    await settle(t);
    await t.tap(mon);
    await settle(t);
    expect(find.text('1.5 MON'), findsOneWidget);
    final unavailable = find.byKey(const ValueKey('wallet-not-set-up'));
    await t.scrollUntilVisible(unavailable, 240, scrollable: find.byType(Scrollable).first);
    expect(unavailable, findsOneWidget);
    expect(relay.dialled, isEmpty);
    await done(t);
  });

  testWidgets('the built-in wallet: its address and code, MON and Stardust, how to fund it, and what its key is', (tester) async {
    final w = await built(tester);
    final h = await SpaceHarness.load(tester);
    await h.shoot(tester, WalletScreen(wallet: w), 'wallet-own', dir: '../build/shots');
    await settle(tester);
    expect(find.text('YOUR UPLINK WALLET'), findsOneWidget);
    expect(find.text(_address), findsOneWidget);
    expect(find.byKey(const ValueKey('wallet-own-qr')), findsOneWidget);
    expect(find.text('1.5 MON'), findsOneWidget);
    expect(find.text('42 SDUST'), findsOneWidget);
    expect(find.text('Your address on Monad testnet'), findsOneWidget);
    // Stardust moves between Uplink and the wallet from here (test/ui/wallet/stardust_move_test.dart).
    expect(find.text('Withdraw Stardust from Uplink'), findsOneWidget);
    expect(find.text('Deposit Stardust into Uplink'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('wallet-own-mon')), matching: find.textContaining('faucet.monad.xyz')), findsOneWidget);
    expect(find.textContaining('never leaves this device'), findsOneWidget);
    expect(find.textContaining('Anyone with your recovery words has this wallet too'), findsOneWidget);
    expect(find.textContaining('never holds your keys'), findsNothing, reason: 'not so of the built-in wallet');
    await tester.scrollUntilVisible(find.byKey(const ValueKey('wallet-connect')), 200, scrollable: find.byType(Scrollable).first);
    expect(find.byKey(const ValueKey('wallet-connect')), findsOneWidget, reason: 'another wallet can still be connected');
    // Nothing but Monad: no other network's address, no USDC.
    expect(find.textContaining('USDC'), findsNothing);
    expect(find.text('Ethereum'), findsNothing);
    expect(find.byKey(const ValueKey('wallet-own-stardust')), findsOneWidget);
    await done(tester);
  });

  testWidgets('right to left: the row\'s mark at the start, on the right, and the address still left to right', (tester) async {
    final w = await built(tester);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, WalletScreen(wallet: w), AppState(), direction: TextDirection.rtl);
    final row = find.byKey(const ValueKey('wallet-own-address'));
    final icon = tester.getCenter(find.descendant(of: row, matching: find.byType(NetworkIcon)));
    final label = tester.getCenter(find.descendant(of: row, matching: find.text('Your address on Monad testnet')));
    expect(icon.dx, greaterThan(label.dx));
    final address = find.text(_address);
    expect(Directionality.of(tester.element(address)), TextDirection.ltr);
    expect(tester.takeException(), isNull);
    await done(tester);
  });

  testWidgets('Settings\' row says it is built in', (tester) async {
    final w = await built(tester);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, WalletSettingsRow(wallet: w), AppState());
    expect(find.textContaining('Your Uplink wallet · 0x7099…79C8'), findsOneWidget);
    expect(find.text('Built in'), findsOneWidget);
    await done(tester);
  });

  testWidgets('a connected wallet takes over, and the page offers the built-in one back', (tester) async {
    final w = await built(tester);
    final theirs = FakeWallet(relay);
    await w.startConnecting();
    theirs.pair(w.connectUri!);
    await settle(tester);
    expect(w.usingOwn, isFalse);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, WalletScreen(wallet: w), AppState());
    expect(find.text('CONNECTED WALLET'), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('wallet-use-own')), 200, scrollable: find.byType(Scrollable).first);
    tester.widget<SettingRow>(find.byKey(const ValueKey('wallet-use-own'))).onPress!();
    await settle(tester);
    expect(w.usingOwn, isTrue);
    expect(find.text('YOUR UPLINK WALLET'), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('wallet-use-other')), 200, scrollable: find.byType(Scrollable).first);
    expect(find.byKey(const ValueKey('wallet-use-other')), findsOneWidget);
    await done(tester);
  });

  testWidgets('the approval: to whom, how much and the fee, and nothing goes unless it is pressed', (tester) async {
    final fee = BigInt.from(21000) * BigInt.from(52000000000), mostFee = BigInt.from(21000) * BigInt.from(102000000000);
    final q = OwnSendQuote((coin: WalletAsset.mon.id, to: '0x3535353535353535353535353535353535353535', amount: '250000000000000000', fee: '$fee', mostFee: '$mostFee', held: '1000000000000000000', what: ''));
    final sheet = await loadSheet(tester);
    bool? said;
    await pumpScreen(
      tester,
      sheet,
      Builder(builder: (context) => GestureDetector(key: const ValueKey('go'), behavior: HitTestBehavior.opaque, onTap: () async => said = await approveOwnSend(context, q, name: 'Maya'), child: const SizedBox.expand())),
      AppState(),
    );
    await tester.tap(find.byKey(const ValueKey('go')));
    await settle(tester);
    expect(find.text('Send 0.25 MON on Monad to Maya?'), findsOneWidget);
    expect(find.text('0x3535353535353535353535353535353535353535'), findsOneWidget);
    expect(find.text('About 0.001092 MON, at most 0.002142 MON'), findsOneWidget);
    await tester.tap(find.text('Approve and send'));
    await settle(tester);
    expect(said, isTrue);

    // Closed without pressing it: no.
    await tester.tap(find.byKey(const ValueKey('go')));
    await settle(tester);
    await tester.tapAt(const Offset(10, 10));
    await settle(tester);
    expect(said, isFalse);
    await done(tester);
  });
}
