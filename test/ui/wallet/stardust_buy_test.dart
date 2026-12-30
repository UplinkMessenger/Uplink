import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/l10n/words.dart';
import 'package:ghost_messaging/stardust/stardust_here.dart';
import 'package:ghost_messaging/store_build.dart';
import 'package:ghost_messaging/ui/wallet/stardust_buy.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/stardust_purchase.dart';

import '../../support/list_harness.dart';

const _treasury = '0x3333333333333333333333333333333333333333';
const _contract = '0x2222222222222222222222222222222222222222';
final _hash = '0x${'a' * 64}';

class _Sale implements StardustPurchase {
  @override
  final buyer = '0x1111111111111111111111111111111111111111';
  @override
  bool active = true;
  @override
  StardustReceipt? pending;
  bool reset = false, approval = false, delayed = false, reverted = false, expired = false, offline = false;
  int rates = 0, checks = 0;
  int price = 1000;
  bool priceChanged = false;
  final quotes = <String>[];
  final signed = <String>[];
  final opened = <String>[];
  Completer<void>? hold;

  @override
  Future<int> rate() async {
    rates++;
    if (offline) throw const FormatException();
    return price;
  }

  @override
  Future<StardustQuote> quote(String usdc) async {
    quotes.add(usdc);
    if (offline) throw const StardustPurchaseError('Unable to read the network fee.');
    return StardustQuote(
      usdc: usdc,
      sdust: priceChanged ? '4,000' : '5,000',
      approval: approval || reset,
      reset: reset,
      contract: _contract,
      treasury: _treasury,
      maximumFee: approval || reset ? '0.002' : '0.006',
      expires: expired ? DateTime.utc(2000) : DateTime.now().add(const Duration(minutes: 4)),
      rate: priceChanged ? 800 : price,
    );
  }

  StardustReceipt receipt({required bool waiting}) =>
      StardustReceipt(hash: _hash, usdc: '5', sdust: '5,000', approval: approval || reset, reset: reset, pending: waiting, reverted: !waiting && reverted);

  StardustReceipt _settled() {
    pending = null;
    final result = receipt(waiting: false);
    if (reset) {
      reset = false;
    } else {
      approval = false;
    }
    return result;
  }

  @override
  Future<StardustReceipt> submit(StardustQuote quote, bool Function() current) async {
    await hold?.future;
    if (!current()) throw const FormatException();
    signed.add(
      quote.reset
          ? 'reset'
          : quote.approval
          ? 'approve'
          : 'pay',
    );
    if (delayed) {
      pending = receipt(waiting: true);
      throw TimeoutException('Lost the response after broadcasting');
    }
    return _settled();
  }

  @override
  Future<StardustReceipt> refresh(StardustReceipt sent) async {
    expectSync(sent.hash, pending!.hash);
    checks++;
    return delayed ? sent : _settled();
  }
}

Finder _key(String id) => find.byKey(ValueKey('dust-$id'));

Future<void> _open(WidgetTester tester, _Sale sale, {bool desktop = false, TextDirection? direction}) async {
  ListPhone([]).install();
  await pumpScreen(
    tester,
    await loadSheet(tester),
    StardustBuyPage(
      key: UniqueKey(),
      purchase: sale,
      open: (url) async {
        sale.opened.add(url);
        return true;
      },
    ),
    AppState(),
    size: desktop ? const Size(1160, 860) : const Size(340, 680),
    theme: desktop ? 'light' : 'dark',
    direction: direction,
    platform: desktop ? 'desktop' : 'mobile',
  );
  await settle(tester);
}

Future<void> _tap(WidgetTester tester, String id) async {
  final target = _key(id);
  expect(target, findsOneWidget, reason: id);
  await tester.ensureVisible(target);
  await settle(tester);
  await tester.tap(target);
  await settle(tester);
}

Future<void> _enter(WidgetTester tester, String amount) async {
  if (_key('custom').evaluate().isNotEmpty) await _tap(tester, 'custom');
  await tester.enterText(find.byType(EditableText), amount);
  await settle(tester);
}

void main() {
  testWidgets('submitting a custom amount by keyboard reviews a changed price without signing', (tester) async {
    final sale = _Sale();
    await _open(tester, sale);
    await _enter(tester, '5');
    sale.priceChanged = true;
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(sale.quotes, ['5']);
    expect(find.text('5,000 SDUST → 4,000 SDUST'), findsOneWidget);
    expect(_key('pay'), findsNothing);
    expect(sale.signed, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a failed fee lookup after approval retries only the review', (tester) async {
    final sale = _Sale()..approval = true;
    await _open(tester, sale);
    await _enter(tester, '5');
    await _tap(tester, 'review');
    sale.offline = true;
    await _tap(tester, 'approve');
    expect(find.text('Unable to read the network fee.'), findsOneWidget);
    expect(_key('pay'), findsNothing);
    expect(_key('edit'), findsOneWidget);
    sale.offline = false;
    await _tap(tester, 'review');
    expect(sale.quotes, ['5', '5', '5']);
    expect(_key('pay'), findsOneWidget);
    expect(sale.signed, ['approve']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('pack prices use the live Rust preview and only the selected amount goes to review', (tester) async {
    final sale = _Sale()..price = 2000;
    await _open(tester, sale);
    for (final label in ['1,000 SDUST', '2,000 SDUST', '5,000 SDUST', '10,000 SDUST', '0.50 USDC', '1.00 USDC', '2.50 USDC', '5.00 USDC']) {
      expect(find.text(label), findsOneWidget);
    }
    await _tap(tester, 'review');
    expect(sale.quotes, isEmpty);
    await _tap(tester, 'pack-5.00');
    await _tap(tester, 'pack-2.50');
    expect(sale.quotes, isEmpty);
    await _tap(tester, 'review');
    expect(sale.quotes, ['2.50']);
    expect(sale.signed, isEmpty);
    expect(find.text('Sign and pay 2.50 USDC'), findsOneWidget);
    expect(find.text('5,000 SDUST'), findsOneWidget);
    await _tap(tester, 'edit');
    await _tap(tester, 'custom');
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, isEmpty);
    await _enter(tester, '0.717');
    expect(find.text('1,434 SDUST'), findsOneWidget);
    await _tap(tester, 'packs');
    await _tap(tester, 'review');
    expect(sale.quotes, ['2.50']);
    expect(sale.signed, isEmpty);
  });
  testWidgets('the rate is read once, Rust previews the full amount, and only a reviewed purchase signs', (tester) async {
    final sale = _Sale();
    await _open(tester, sale);
    expect(sale.rates, 1);
    expect(find.text('1 USDC = 1,000 SDUST'), findsOneWidget);
    expect(find.text(sale.buyer), findsOneWidget);
    await _enter(tester, '0.000001');
    expect(find.textContaining('buys whole Stardust'), findsOneWidget);
    await _tap(tester, 'review');
    expect(sale.quotes, isEmpty);
    await _enter(tester, '123.456');
    expect(find.text('123,456 SDUST'), findsOneWidget);
    expect(sale.rates, 1);
    await _enter(tester, '5');
    expect(find.text('5,000 SDUST'), findsOneWidget);
    await _tap(tester, 'review');
    expect(sale.quotes, ['5']);
    expect(sale.signed, isEmpty);
    expect(find.text(_contract), findsOneWidget);
    expect(find.text(_treasury), findsOneWidget);
    expect(find.text('0.006 MON'), findsOneWidget);
    expect(find.text('Sign and pay 5 USDC'), findsOneWidget);
    await _tap(tester, 'pay');
    expect(sale.signed, ['pay']);
    expect(find.text('You received'), findsOneWidget);
    expect(find.text('5,000 SDUST'), findsOneWidget);
    expect(_key('pay'), findsNothing);
    await _tap(tester, 'explorer');
    expect(sale.opened, [WalletChain.monad.txPage(_hash)]);
  });

  testWidgets('reset, exact approval and purchase each require a new review and a separate press', (tester) async {
    final sale = _Sale()
      ..reset = true
      ..approval = true;
    await _open(tester, sale, desktop: true);
    await _enter(tester, '5');
    await _tap(tester, 'review');
    expect(find.textContaining('allowance to zero'), findsOneWidget);
    expect(find.text('0.002 MON'), findsOneWidget);
    expect(_key('pay'), findsNothing);
    await _tap(tester, 'reset');
    expect(sale.signed, ['reset']);
    expect(find.textContaining('spend up to 5 USDC'), findsOneWidget);
    expect(_key('pay'), findsNothing);
    await _tap(tester, 'approve');
    expect(sale.signed, ['reset', 'approve']);
    expect(sale.quotes, ['5', '5', '5']);
    expect(find.text('0.006 MON'), findsOneWidget);
    await _tap(tester, 'pay');
    expect(sale.signed, ['reset', 'approve', 'pay']);
    expect(find.text('Confirmed'), findsOneWidget);
  });

  testWidgets('an ambiguous submission reopens the same receipt without offering a second payment', (tester) async {
    final sale = _Sale()..delayed = true;
    await _open(tester, sale);
    await _enter(tester, '5');
    await _tap(tester, 'review');
    await _tap(tester, 'pay');
    expect(sale.signed, ['pay']);
    expect(find.text(_hash), findsOneWidget);
    expect(find.textContaining('Try again'), findsNothing);
    expect(_key('pay'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await _open(tester, sale);
    expect(sale.checks, 1);
    expect(sale.rates, 1);
    expect(_key('input'), findsNothing);
    expect(_key('review'), findsNothing);
    sale.delayed = false;
    await _tap(tester, 'check');
    expect(sale.checks, 2);
    expect(sale.signed, ['pay']);
    expect(find.text('You received'), findsOneWidget);
  });

  testWidgets('a different price after an approval needs a separate review before any payment', (tester) async {
    final sale = _Sale()..approval = true;
    await _open(tester, sale);
    await _enter(tester, '5');
    await _tap(tester, 'review');
    sale.priceChanged = true;
    await _tap(tester, 'approve');
    expect(_key('pay'), findsNothing);
    expect(find.text('Price changed'), findsOneWidget);
    expect(find.text('5,000 SDUST → 4,000 SDUST'), findsOneWidget);
    await _tap(tester, 'changed');
    expect(find.text('1 USDC = 800 SDUST'), findsOneWidget);
    expect(_key('pay'), findsOneWidget);
    expect(sale.signed, ['approve']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('pending receipts poll five times then leave a manual check, without another signature', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final sale = _Sale()..delayed = true;
    await _open(tester, sale);
    await _enter(tester, '5');
    await _tap(tester, 'review');
    await _tap(tester, 'pay');
    await tester.pump(const Duration(seconds: 3));
    expect(sale.checks, 0);
    for (var i = 0; i < 7; i++) {
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
    }
    expect(sale.checks, 5);
    sale.delayed = false;
    await _tap(tester, 'check');
    expect(sale.checks, 6);
    expect(sale.signed, ['pay']);
    expect(find.text('You received'), findsOneWidget);
  });

  for (final lang in ['de', 'ar']) {
    testWidgets('a narrow phone in $lang keeps fees and full wallet details visible', (tester) async {
      Map<String, String> catalog(String code) => Words.parseArb(File('assets/l10n/app_$code.arb').readAsStringSync());
      final en = catalog('en'), translated = catalog(lang);
      Words.instance.setForTest(lang, {for (final entry in translated.entries) ?en[entry.key]: entry.value});
      addTearDown(() => Words.instance.setForTest('en', const {}));
      final sale = _Sale()..approval = true;
      await _open(tester, sale, direction: lang == 'ar' ? TextDirection.rtl : TextDirection.ltr);
      expect('Buy Stardust'.t, isNot('Buy Stardust'));
      await _enter(tester, '5');
      await _tap(tester, 'review');
      expect(find.text('Maximum network fee'.t), findsOneWidget);
      expect(find.text('0.002 MON'), findsOneWidget);
      expect(tester.widget<Text>(find.text(sale.buyer)).textDirection, TextDirection.ltr);
      expect(tester.widget<Text>(find.text(_contract)).textDirection, TextDirection.ltr);
      expect(tester.takeException(), isNull);
      await _tap(tester, 'approve');
      expect(_key('pay'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a pending approval resumes with a fresh quote, a revert never credits the purchase', (tester) async {
    final sale = _Sale()..approval = true;
    sale.pending = sale.receipt(waiting: true);
    await _open(tester, sale);
    expect(sale.quotes, ['5']);
    expect(sale.signed, isEmpty);
    sale.reverted = true;
    await _tap(tester, 'pay');
    expect(sale.signed, ['pay']);
    expect(find.textContaining('transaction reverted'), findsOneWidget);
    expect(find.text('You received'), findsNothing);
    await _tap(tester, 'retry');
    expect(sale.signed, ['pay']);
    expect(_key('input'), findsOneWidget);
  });

  testWidgets('an expired quote can only refresh and editing discards the fresh review', (tester) async {
    final sale = _Sale()..expired = true;
    await _open(tester, sale);
    await _enter(tester, '5');
    await _tap(tester, 'review');
    expect(find.text('Quote expired'), findsOneWidget);
    expect(_key('pay'), findsNothing);
    sale.expired = false;
    await _tap(tester, 'requote');
    expect(_key('pay'), findsOneWidget);
    await _tap(tester, 'edit');
    expect(_key('pay'), findsNothing);
    expect(sale.quotes, ['5', '5']);
    expect(sale.signed, isEmpty);
  });

  testWidgets('a failed rate read can retry and a change of wallet during signing stops submission', (tester) async {
    final sale = _Sale()..offline = true;
    await _open(tester, sale);
    sale.offline = false;
    await _tap(tester, 'retry');
    expect(sale.rates, 2);
    await _enter(tester, '5');
    await _tap(tester, 'review');
    sale.hold = Completer<void>();
    await _tap(tester, 'pay');
    sale.active = false;
    sale.hold!.complete();
    await settle(tester);
    expect(sale.signed, isEmpty);
    expect(_key('pay'), findsNothing);
    expect(find.text(sale.buyer), findsNothing);
  });

  testWidgets('store builds and iOS open no payment or balance path', (tester) async {
    final sale = _Sale();
    addTearDown(() {
      StoreBuild.testAs(null);
      StardustHere.testAsIPhone(null);
    });
    StoreBuild.testAs(true);
    await _open(tester, sale);
    expect(_key('input'), findsNothing);
    StoreBuild.testAs(false);
    StardustHere.testAsIPhone(true);
    await _open(tester, sale);
    expect(_key('input'), findsNothing);
    expect(sale.rates, 0);
    expect(sale.quotes, isEmpty);
  });
}
