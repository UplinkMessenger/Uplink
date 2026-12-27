import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/pay_card.dart';
import 'package:ghost_messaging/wallet/payments.dart';
import 'package:ghost_messaging/wallet/wallet.dart';

import '../../support/still_clock.dart';
import '../../support/wallet_harness.dart';

/// The wallet's amounts and its cards, as the app has them from the core (lib/wallet/chains.dart, pay_card.dart,
/// payments.dart). What is an amount, a card and a payment that the chain has is held in native/core/src/money/tests.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('an amount is read as it is typed, and written back exactly', () {
    for (final (typed, units) in [('0.1', '100000000000000000'), ('0,25', '250000000000000000'), (' 12.000000000000000001 ', '12000000000000000001'), ('0', '0')]) {
      expect(parseCoins(typed), BigInt.parse(units), reason: typed);
    }
    for (final bad in ['', '.', '1.2.3', '1,000.5', '-1', '1e18', 'one', '1 000', '0.0000000000000000001', '١']) {
      expect(parseCoins(bad), isNull, reason: bad);
    }
    for (final typed in ['0.05', '1', '123456.789', '0.000000000000000001', '98765432109876543210.123456789012345678']) {
      expect(coinsWords(parseCoins(typed)!), typed);
    }
    expect(coinsAbout(BigInt.parse('1999999999999999999')), '1.9999', reason: 'cut, never rounded up');
  });

  test('Monad alone, with MON and USDC on it, and its testnet for Stardust', () {
    expect((WalletChain.monad.id, WalletChain.monad.symbol), (143, 'MON'));
    expect(WalletChain.monad.txPage(txHash(1)), 'https://monadscan.com/tx/${txHash(1)}');
    expect(WalletChain.all, [WalletChain.monad]);
    expect(WalletAsset.all, [WalletAsset.mon, WalletAsset.usdcMonad]);
    expect(WalletAsset.builtIn, [WalletAsset.monTestnet, WalletAsset.stardust]);
    expect([for (final id in [1, 8453, 137]) WalletChain.of(id)], everyElement(isNull));
    expect([for (final id in ['1', '1:usdc', '8453:usdc']) WalletAsset.ofId(id)], everyElement(isNull));
  });

  test('an address is read with its checksum, and shown short', () {
    expect(readAddress(mayaAddress.toLowerCase()), mayaAddress, reason: 'written in one case it carries no checksum');
    expect(readAddress('0x5aaeb6053F3E94C9b9A09f33669435E7Ef1BeAed'), isNull, reason: 'a wrong capital');
    expect(readAddress('maya.eth'), isNull);
    expect(sameAddress(mayaAddress, mayaAddress.toLowerCase()), isTrue);
    expect(shortAddress(mayaAddress), '0x5aAe…eAed');
  });

  group('the cards, as words', () {
    test('a payment reads as a sentence, and only what the sentence says is a card', () {
      final paid = paymentCard(value: parseCoins('0.05')!, tx: txHash(7), note: '  for   the pizza ');
      final line = 'Wallet payment: {"c":143,"to":"$mayaAddress","tx":"${txHash(7)}","v":"50000000000000000"}';
      expect(paid.words, 'I sent you 0.05 MON on Monad.\nfor the pizza\n$line');
      final back = WalletCard.of(paid.words)! as WalletPayment;
      expect((back.asset, back.value, back.to, back.tx, back.note, back.label), (WalletAsset.mon, paid.value, mayaAddress, txHash(7), 'for the pizza', '0.05 MON on Monad'));
      expect(walletPreview(paid.words), 'I sent you 0.05 MON on Monad.\nfor the pizza');
      expect(walletPreview('I sent you the photos yesterday'), 'I sent you the photos yesterday');
      for (final words in ['I sent you 5 MON on Monad.\n$line', 'I sent you 0.05 ETH on Ethereum.\n${line.replaceFirst('143', '1')}', 'Look: ${paid.words}', '${paid.words}\nand more']) {
        expect(WalletCard.of(words), isNull, reason: words);
      }
    });

    test('an address card names the address and the chains it is good on', () {
      const card = WalletAddress(address: mayaAddress, chains: [143]);
      expect(card.words, 'My wallet address is $mayaAddress.\nWallet address: {"a":"$mayaAddress","c":[143]}');
      expect(WalletCard.of(card.words), card);
      expect((card.chainWords, card.receiveWords), ('Monad', 'MON and USDC on Monad'));
      expect((card.goodOn(WalletChain.monad), card.addressOn(WalletChain.monadTestnet)), (true, null));
      expect(walletPreview(card.words), 'My wallet address is $mayaAddress.');
    });

    test('asking for an address, or for an amount', () {
      expect(const WalletAsk().words, 'What\'s your wallet address? I\'d like to send you some coins.\nWallet ask: 1');
      expect(WalletCard.of(const WalletAsk().words), isA<WalletAsk>());
      expect((walletCardLike(const WalletAsk().words), walletCardLike('hello')), (true, false));
      final request = WalletRequest(asset: WalletAsset.usdcMonad, value: BigInt.from(25000000), to: myAddress, id: WalletRequest.newId(), note: 'dinner');
      final back = WalletCard.of(request.words)! as WalletRequest;
      expect((back.id, back.to, back.label, back.note), (request.id, myAddress, '25 USDC on Monad', 'dinner'));
      expect(request.isPaidBy(paymentCard(asset: WalletAsset.usdcMonad, value: request.value, to: myAddress, tx: txHash(1), request: request.id).words), isTrue);
      expect(request.isPaidBy(paymentCard(asset: WalletAsset.usdcMonad, value: BigInt.one, to: myAddress, tx: txHash(1), request: request.id).words), isFalse);
    });
  });

  group('kept by the core', () {
    late FakeChain chain;
    late StillClock clock;
    final made = <Wallet>[];
    setUp(() {
      chain = FakeChain();
      clock = StillClock();
    });
    tearDown(() async {
      for (final it in made) {
        await it.shut();
        await it.seat.running.end();
      }
      made.clear();
    });

    Future<Wallet> open(AppState app) async {
      final wallet = Wallet(seat: clock.core(), config: testConfig, vault: MemoryVault(), post: chain.post, words: () async => null, app: app);
      made.add(wallet);
      await wallet.load();
      return wallet;
    }

    test('a payment is true once three blocks stand on it; that is asked no more, and known the next time too', () async {
      final app = AppState(), wallet = await open(app), payments = wallet.payments;
      final card = paymentCard(value: parseCoins('0.05')!, tx: txHash(7));
      expect(payments.stateOf(card), PaymentState.unknown);
      chain.put(card.tx, to: mayaAddress, value: card.value, block: 1000);
      payments.show(card, true);
      await clock.pass(Duration.zero);
      expect(payments.stateOf(card), PaymentState.pending, reason: 'in the newest block: it could still be taken back');
      chain.head = 1003;
      await clock.pass(const Duration(seconds: 5));
      expect(payments.stateOf(card), PaymentState.confirmed);
      final asked = chain.asked.length;
      await clock.pass(const Duration(hours: 1));
      expect(chain.asked, hasLength(asked));
      expect(jsonDecode(app.choice('wallet_paid', '[]')), [card.claim]);

      final again = await open(app);
      again.payments.show(card, true);
      await clock.pass(Duration.zero);
      expect(again.payments.stateOf(card), PaymentState.confirmed);
      expect(chain.asked, hasLength(asked));
    });

    test('a transfer that failed, or carried other coins, is no payment; one that no server says anything of is unknown', () async {
      final wallet = await open(AppState());
      WalletPayment card(int n) => paymentCard(value: parseCoins('0.05')!, tx: txHash(n));
      chain
        ..put(txHash(1), to: mayaAddress, value: card(1).value, block: 10, ok: false)
        ..put(txHash(2), to: mayaAddress, value: BigInt.one, block: 10)
        ..putSmart(txHash(3), to: mayaAddress, value: card(3).value, block: 10);
      expect([for (final n in [1, 2, 3]) await standsOf(wallet, card(n))], [PaymentState.failed, PaymentState.unmatched, PaymentState.confirmed]);
      chain.down = true;
      expect(await standsOf(wallet, card(4)), PaymentState.unknown);
    });

    test('a friend\'s address is the newest they shared, and is there the next time', () async {
      final app = AppState(), book = (await open(app)).book;
      const old = WalletAddress(address: mayaAddress, chains: [143]), other = WalletAddress(address: myAddress, chains: [143]);
      await book.learn('maya', other, 200);
      await book.learn('maya', old, 100);
      expect(book.of('maya')!.card, other, reason: 'an older card that is drawn later changes nothing');
      await book.learn('maya', old, 300);
      final again = (await open(app)).book;
      expect((again.of('maya')!.card, again.of('maya')!.at, again.of('sam')), (old, 300, null));
    });
  });
}
