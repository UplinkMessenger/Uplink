import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/kit/settings_kit.dart';
import 'package:ghost_messaging/sms.dart' show Message;
import 'package:ghost_messaging/ui/wallet/coin_icon.dart';
import 'package:ghost_messaging/ui/wallet/wallet_cards.dart';
import 'package:ghost_messaging/ui/wallet/wallet_panel.dart';
import 'package:ghost_messaging/ui/wallet/wallet_request.dart';
import 'package:ghost_messaging/ui/wallet/wallet_screen.dart';
import 'package:ghost_messaging/ui/wallet/wallet_send.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/pay_card.dart';
import 'package:ghost_messaging/wallet/payments.dart';
import 'package:ghost_messaging/wallet/wallet.dart';

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';
import '../../support/wallet_harness.dart';

/// The wallet in a chat's message bar: its panel, and asking a friend for an amount.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('a request, as words', () {
    final request = WalletRequest(asset: WalletAsset.usdcMonad, value: BigInt.from(25000000), to: myAddress, id: 'a1b2c3d4e5f60718', note: 'concert tickets');

    test('says what, how much and on which network, and reads back whole', () {
      expect(request.words.split('\n'), [
        'I\'m asking for 25 USDC on Monad.',
        'concert tickets',
        'Wallet request: {"c":143,"id":"a1b2c3d4e5f60718","t":"${WalletAsset.usdcMonad.contract}","to":"$myAddress","v":"25000000"}',
      ]);
      final back = WalletRequest.of(request.words)!;
      expect((back.asset, back.value, back.to, back.id, back.note), (WalletAsset.usdcMonad, BigInt.from(25000000), myAddress, 'a1b2c3d4e5f60718', 'concert tickets'));
      expect(walletPreview(request.words), 'I\'m asking for 25 USDC on Monad.\nconcert tickets');
      expect(walletCardLike(request.words), isTrue);
      final mon = WalletRequest(asset: WalletAsset.mon, value: parseCoins('0.1')!, to: myAddress, id: WalletRequest.newId());
      expect(WalletRequest.of(mon.words)!.label, '0.1 MON on Monad');
      expect(WalletRequest.goodId(mon.id), isTrue);
      // One an older build wrote, for coins on Ethereum: words now.
      final eth = 'I\'m asking for 25 USDC on Ethereum.\nWallet request: {"c":1,"id":"a1b2c3d4e5f60718","t":"0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48","to":"$myAddress","v":"25000000"}';
      expect(WalletRequest.of(eth), isNull);
    });

    test('words that don\'t agree with themselves are words', () {
      final lines = request.words.split('\n');
      expect(WalletRequest.of('I\'m asking for 25 USDC on Ethereum.\n${lines.last}'), isNull);
      expect(WalletRequest.of('I\'m asking for 250 USDC on Monad.\n${lines.last}'), isNull);
      expect(WalletRequest.of(lines.last), isNull);
      expect(WalletRequest.of('${lines.first}\n${lines.last.replaceFirst('a1b2c3d4e5f60718', 'xyz')}'), isNull);
      expect(WalletRequest.of('${lines.first}\n${lines.last.replaceFirst(myAddress, EthAddress.zero)}'), isNull);
    });

    test('a payment can name the request it pays', () {
      final paid = WalletPayment(chain: WalletChain.monad, value: BigInt.from(25000000), to: myAddress, tx: txHash(3), asset: WalletAsset.usdcMonad, request: request.id);
      final back = WalletPayment.of(paid.words)!;
      expect(back.request, request.id);
      expect(back.asset, WalletAsset.usdcMonad);
      expect(WalletPayment.of(paid.words.replaceFirst('"r":"a1b2c3d4e5f60718"', '"r":"no"')), isNull);
    });
  });

  test('built-in wallet requests, payments and chat totals agree on the full network name', () {
    for (final asset in WalletAsset.builtIn) {
      final amount = BigInt.from(5) * BigInt.from(10).pow(asset.places);
      final request = WalletRequest(asset: asset, value: amount, to: mayaAddress, id: 'a1b2c3d4e5f60718');
      final payment = WalletPayment(chain: asset.chain, asset: asset, value: amount, to: mayaAddress, request: request.id, tx: txHash(2));
      expect(WalletRequest.of(request.words)?.asset, asset);
      expect(WalletPayment.of(payment.words)?.asset, asset);
      expect(WalletPayment.of(payment.words)?.request, request.id);
      expect(totalsWords({asset: amount}), asset.amount(amount));
      expect(WalletAddress.on(asset.chain, mayaAddress).receiveWords, contains(asset.symbol));
      expect(WalletPayment.of(payment.words.replaceFirst(asset.chain.name, 'Wrong network')), isNull);
      expect(WalletRequest.of(request.words.replaceFirst(asset.chain.name, 'Wrong network')), isNull);
    }
  });

  test('what has gone each way counts confirmed transfers once each, and says how many are on their way', () {
    final a = WalletPayment(chain: WalletChain.monad, value: BigInt.from(25000000), to: mayaAddress, tx: txHash(1), asset: WalletAsset.usdcMonad);
    final b = WalletPayment(chain: WalletChain.monad, value: parseCoins('0.05')!, to: mayaAddress, tx: txHash(2));
    final c = WalletPayment(chain: WalletChain.monad, value: BigInt.from(5000000), to: myAddress, tx: txHash(3), asset: WalletAsset.usdcMonad);
    final d = WalletPayment(chain: WalletChain.monad, value: BigInt.from(1000000), to: myAddress, tx: txHash(4), asset: WalletAsset.usdcMonad);
    final states = {a.claim: PaymentState.confirmed, b.claim: PaymentState.confirmed, c.claim: PaymentState.confirmed, d.claim: PaymentState.pending};
    final totals = chatTotals([(card: a, mine: true), (card: a, mine: true), (card: b, mine: true), (card: c, mine: false), (card: d, mine: false)], (p) => states[p.claim] ?? PaymentState.unknown);
    expect(totalsWords(totals.sent), '0.05 MON on Monad · 25 USDC on Monad');
    expect(totalsWords(totals.received), '5 USDC on Monad');
    expect(totals.waiting, 1);
    expect(totalsWords(const {}), 'Nothing yet');
  });

  group('drawn', () {
    late FakeWcRelay relay;
    late FakeWallet theirs;
    late FakeChain chain;
    late List<String> written;
    final wallets = <Wallet>[];

    WalletFriend maya() => (
          id: 'maya-id',
          name: 'Maya',
          address: '@maya',
          write: (words) async {
            written.add(words);
            return true;
          },
        );

    Future<Wallet> connected(WidgetTester tester) async {
      final w = Wallet(config: testConfig, vault: MemoryVault(), dial: relay.dial, rpc: (_) => chain.rpc, write: (a, words) async {
        written.add(words);
        return true;
      });
      wallets.add(w);
      await w.startConnecting();
      theirs.pair(w.connectUri!);
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      return w;
    }

    Future<void> done(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 6));
    }

    setUp(() {
      relay = FakeWcRelay();
      theirs = FakeWallet(relay);
      chain = FakeChain(WalletChain.monad);
      written = [];
    });
    tearDown(() async {
      for (final w in wallets) {
        await w.shut();
      }
      wallets.clear();
    });

    final request = WalletRequest(
      asset: WalletAsset.usdcMonad,
      value: BigInt.from(25000000),
      to: myAddress,
      id: 'a1b2c3d4e5f60718',
    );

    for (final variant in ['matching', 'amount', 'recipient', 'asset', 'direction', 'older', 'notice', 'attachment']) {
      testWidgets('a request only links to its own payment card ($variant)', (tester) async {
        final reply = WalletPayment(
          chain: WalletChain.monad,
          value: variant == 'amount' ? BigInt.one : request.value,
          to: variant == 'recipient' ? mayaAddress : request.to,
          tx: txHash(1),
          asset: variant == 'asset' ? WalletAsset.mon : request.asset,
          request: request.id,
        );
        final ask = Message.from({'id': 1, 'date': 1, 'kind': 'sms', 'body': request.words, 'outgoing': true});
        final answer = Message.from({
          'id': 2,
          'date': variant == 'older' ? 0 : 2,
          'kind': 'sms',
          'body': reply.words,
          'outgoing': variant == 'direction',
          if (variant == 'notice') 'notice': 'edit',
          if (variant == 'attachment')
            'parts': [
              {'id': 2, 'type': 'image/png'},
            ],
        });
        final messages = variant == 'older' ? [ask, answer] : [answer, ask];
        await pumpScreen(
          tester,
          await loadSheet(tester),
          Builder(
            builder: (context) {
              return walletCardFor(context, ask, maya(), messages, messages.indexOf(ask), line: (s) => Text(s))!;
            },
          ),
          AppState(),
        );
        final linked = variant == 'matching';
        expect(tester.widget<WalletRequestCard>(find.byType(WalletRequestCard)).paid, linked);
        expect(find.textContaining('Not paid yet'), linked ? findsNothing : findsOneWidget);
        expect(find.textContaining('Paid.'), findsNothing, reason: 'a message alone is not a confirmed payment');
        await done(tester);
      });
    }

    Future<void> panel(WidgetTester tester, Wallet w, {WalletFriend? friend}) async {
      await pumpScreen(
        tester,
        await loadSheet(tester),
        Builder(
          builder: (context) {
            return GestureDetector(
              onTap: () => showWalletPanel(
                context,
                friend ?? maya(),
                wallet: w,
                requests: [(card: request, mine: true, paid: false)],
              ),
              child: const Text('Open panel'),
            );
          },
        ),
        AppState(),
        size: const Size(520, 1120),
      );
      await tester.tap(find.text('Open panel'));
      await settle(tester);
    }

    Future<void> action(WidgetTester tester, String key) async {
      final target = find.byKey(ValueKey('wallet-panel-$key'));
      await tester.ensureVisible(target);
      await settle(tester);
      await tester.tap(target);
      await settle(tester);
    }

    for (final (key, page) in [
      ('send', SendCoinsScreen),
      ('request', RequestCoinsScreen),
      ('manage', WalletScreen),
      ('connect', WalletScreen),
    ]) {
      testWidgets('the wallet panel opens $key above the chat, closing only the drawer', (tester) async {
        final w = await connected(tester);
        if (key == 'connect') await w.disconnect();
        await panel(tester, w);
        if (key != 'connect') {
          expect(find.textContaining('You asked for 25 USDC on Monad. Not paid yet.'), findsOneWidget);
          chain.balances[myAddress.toLowerCase()] = parseCoins('1.5')!;
          await action(tester, 'refresh');
          expect(tester.widget<Text>(find.byKey(const ValueKey('wallet-panel-held-143'))).data, '1.5');
        }
        await action(tester, key);
        expect(find.byType(page), findsOneWidget);
        expect(find.byType(WalletPanelScreen, skipOffstage: false), findsNothing);
        Navigator.of(tester.element(find.byType(page))).pop();
        await settle(tester);
        expect(find.text('Open panel'), findsOneWidget);
        expect(written, isEmpty);
        await done(tester);
      });
    }

    for (final variant in ['share', 'offline', 'disconnected']) {
      testWidgets('wallet address sharing asks before writing and rechecks the connected wallet ($variant)', (
        tester,
      ) async {
        final w = await connected(tester);
        final friend = maya();
        await panel(
          tester,
          w,
          friend: variant == 'offline'
              ? (id: friend.id, name: friend.name, address: friend.address, write: (String _) async => false)
              : friend,
        );
        await action(tester, 'share');
        expect(written, isEmpty);
        expect(find.text('Share my address'), findsOneWidget);
        if (variant == 'disconnected') await w.disconnect();
        await tester.tap(find.text('Share my address'));
        await settle(tester);
        if (variant == 'share') {
          expect(written.single, w.shareable!.words);
          expect(find.text('Shared your wallet address with Maya'), findsOneWidget);
        } else {
          expect(written, isEmpty);
          expect(find.textContaining(variant == 'offline' ? "Couldn't share it" : 'wallet changed'), findsOneWidget);
        }
        await done(tester);
      });
    }

    testWidgets('the panel: what the wallet holds on each network, what went each way with Maya, her request to pay, and the actions', (tester) async {
      final h = await SpaceHarness.load(tester);
      final w = await connected(tester);
      chain.balances[myAddress.toLowerCase()] = parseCoins('12.5')!;
      chain.tokens[WalletAsset.usdcMonad.contract!.toLowerCase()] = {myAddress.toLowerCase(): BigInt.from(80250000)};
      final ledger = Payments(app: AppState(), rpc: (_) => chain.rpc);
      final sent = WalletPayment(chain: WalletChain.monad, value: BigInt.from(25000000), to: mayaAddress, tx: txHash(1), asset: WalletAsset.usdcMonad);
      final got = WalletPayment(chain: WalletChain.monad, value: parseCoins('3')!, to: myAddress, tx: txHash(2));
      chain.putToken(sent.tx, contract: WalletAsset.usdcMonad.contract!, to: mayaAddress, value: sent.value, block: 900);
      chain.put(got.tx, to: myAddress, value: got.value, from: mayaAddress, block: 900);
      final hers = WalletRequest(asset: WalletAsset.usdcMonad, value: BigInt.from(10000000), to: mayaAddress, id: '0011223344556677', note: 'pizza');
      await h.shoot(
        tester,
        WalletPanelScreen(friend: maya(), wallet: w, ledger: ledger, payments: [(card: sent, mine: true), (card: got, mine: false)], requests: [(card: hers, mine: false, paid: false)]),
        'wallet-panel',
      );
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
      expect(tester.widget<WalletPanelScreen>(find.byType(WalletPanelScreen)).usagePage, 'wallet/friend');
      expect(find.text('Monad'), findsOneWidget, reason: 'a heading for the network, with its icon');
      expect(find.text('Ethereum'), findsNothing);
      expect(find.byType(CoinIcon), findsAtLeastNWidgets(2));
      expect(tester.widget<Text>(find.byKey(const ValueKey('wallet-panel-held-143'))).data, '12.5');
      expect(tester.widget<Text>(find.byKey(const ValueKey('wallet-panel-held-143:usdc'))).data, '80.25');
      expect(find.text('USDC on Monad'), findsOneWidget);
      expect(find.text('USDC on Ethereum'), findsNothing);
      expect(find.descendant(of: find.byKey(const ValueKey('wallet-panel-sent')), matching: find.text('25 USDC')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('wallet-panel-received')), matching: find.text('3 MON')), findsOneWidget);
      expect(tester.getSemantics(find.byKey(const ValueKey('wallet-panel-sent'))).label, contains('You sent: 25 USDC on Monad'));
      expect(find.text('Maya asks for 10 USDC on Monad'), findsOneWidget);
      await h.again(tester, 'wallet-panel');
      // Her request opens the send page, filled in.
      await tester.scrollUntilVisible(find.byKey(const ValueKey('wallet-panel-request-0011223344556677')), 300, scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first);
      await tester.tap(find.byKey(const ValueKey('wallet-panel-pay-0011223344556677')));
      await settle(tester);
      final pay = tester.widget<SendCoinsScreen>(find.byType(SendCoinsScreen));
      expect(pay.usagePage, 'wallet/send');
      expect(pay.paying!.id, '0011223344556677');
      expect(find.text('Pay Maya'), findsOneWidget);
      await done(tester);
    });

    testWidgets('asking offline preserves the amount, note, and destination for retry', (t) async {
      final w = await connected(t);
      final tries = <WalletRequest>[];
      await pumpScreen(
        t,
        await loadSheet(t),
        RequestCoinsScreen(
          name: 'Maya',
          wallet: w,
          write: (words) async {
            tries.add(WalletRequest.of(words)!);
            if (tries.length == 1) throw StateError('Offline');
            return true;
          },
        ),
        AppState(),
        size: const Size(440, 1600),
      );
      await settle(t);
      await t.enterText(find.byKey(const ValueKey('request-coins-amount')), '3');
      await t.enterText(find.byKey(const ValueKey('request-coins-note')), 'Coffee');
      await settle(t);
      final send = find.byKey(const ValueKey('request-coins-send'));
      await t.tap(send);
      await settle(t);
      expect(find.textContaining("Couldn't send the request"), findsOneWidget);
      expect(t.widget<RequestCoinsScreen>(find.byType(RequestCoinsScreen)).usagePage, 'wallet/request');
      expect(tries.single.to, myAddress);
      await t.tap(send);
      await settle(t);
      expect(tries, hasLength(2));
      expect(tries.last.note, 'Coffee');
      expect(tries.last.value, tries.first.value);
      expect(tries.last.to, tries.first.to);
      expect(find.byType(RequestCoinsScreen), findsNothing);
      await done(t);
    });

    testWidgets('a disconnected wallet can be connected from a request before any card is written', (t) async {
      final w = Wallet(config: testConfig, vault: MemoryVault(), dial: relay.dial, rpc: (_) => chain.rpc);
      wallets.add(w);
      await pumpScreen(
        t,
        await loadSheet(t),
        RequestCoinsScreen(name: 'Maya', wallet: w, write: maya().write),
        AppState(),
      );
      await settle(t);
      await t.tap(find.byKey(const ValueKey('request-coins-connect')));
      await settle(t);
      expect(t.widget<WalletScreen>(find.byType(WalletScreen)).wallet, same(w));
      expect(written, isEmpty);
      await done(t);
    });

    testWidgets('a request: chosen by network, sent as a card naming this wallet\'s address there', (tester) async {
      final sheet = await loadSheet(tester);
      final w = await connected(tester);
      await pumpScreen(tester, sheet, RequestCoinsScreen(name: 'Maya', write: maya().write, wallet: w), AppState());
      await settle(tester);
      tester.widget<Pick>(find.descendant(of: find.byKey(const ValueKey('request-coins-asset-143:usdc')), matching: find.byType(Pick))).onPress();
      await tester.enterText(find.byKey(const ValueKey('request-coins-amount')), '25');
      await tester.enterText(find.byKey(const ValueKey('request-coins-note')), 'concert tickets');
      await settle(tester);
      await tester.scrollUntilVisible(find.byKey(const ValueKey('request-coins-send')), 300, scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first);
      final send = tester.widget<SettingRow>(find.byKey(const ValueKey('request-coins-send')));
      expect(send.label, 'Ask Maya for 25 USDC on Monad');
      send.onPress!();
      await settle(tester);
      final r = WalletRequest.of(written.single)!;
      expect((r.asset, r.value, r.to, r.note), (WalletAsset.usdcMonad, BigInt.from(25000000), myAddress, 'concert tickets'));
      expect(theirs.requests, isEmpty, reason: 'a request is a message: nothing is asked of the wallet');
      await done(tester);
    });

    testWidgets('paying a request: its coin, amount and address are its own, and the payment names it', (tester) async {
      final sheet = await loadSheet(tester);
      final w = await connected(tester);
      chain.tokens[WalletAsset.usdcMonad.contract!.toLowerCase()] = {myAddress.toLowerCase(): BigInt.from(100000000)};
      final hers = WalletRequest(asset: WalletAsset.usdcMonad, value: BigInt.from(10000000), to: mayaAddress, id: '0011223344556677');
      await pumpScreen(tester, sheet, SendCoinsScreen(friend: 'maya-id', name: 'Maya', address: '@maya', write: maya().write, wallet: w, book: WalletBook(app: AppState()), paying: hers), AppState());
      await settle(tester);
      expect(find.byKey(const ValueKey('send-coins-asset-143:usdc')), findsOneWidget);
      expect(find.byKey(const ValueKey('send-coins-asset-143')), findsNothing, reason: 'only what was asked for');
      await tester.scrollUntilVisible(find.byKey(const ValueKey('send-coins-send')), 300, scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first);
      final send = tester.widget<SettingRow>(find.byKey(const ValueKey('send-coins-send')));
      expect(send.label, 'Send 10 USDC on Monad to Maya');
      send.onPress!();
      await settle(tester);
      await tester.tap(find.text('Send 10 USDC on Monad'));
      await settle(tester);
      final asked = theirs.requests.single;
      expect(((asked.params as List).single as Map)['data'], erc20Transfer(mayaAddress, BigInt.from(10000000)));
      theirs.answer(asked.id, txHash(6));
      await settle(tester);
      final card = WalletPayment.of(written.single)!;
      expect((card.request, card.asset, card.to), ('0011223344556677', WalletAsset.usdcMonad, mayaAddress));
      await done(tester);
    });
  });
}
