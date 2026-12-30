import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/stardust/stardust_v2.dart';
import 'package:ghost_messaging/ui/people/collectible_names.dart';
import 'package:ghost_messaging/ui/wallet/wallet_username_market.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:ghost_messaging/wallet/username_chain.dart';
import 'package:ghost_messaging/wallet/username_market.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../support/list_harness.dart';

const _buyer = '0x1111111111111111111111111111111111111111';
const _seller = '0x2222222222222222222222222222222222222222';
const _helper = '0x3333333333333333333333333333333333333333';
const _public = '0x0000000000000000000000000000000000000000';

class _Market implements StardustMarket {
  _Market(this.wallet, {this.listed = true});
  @override
  final String wallet;
  bool listed;
  bool expired = false;
  Object? failure;
  List<String> publicNames = [];

  @override
  Future<List<String>> names() async => publicNames;
  @override
  SponsoredPin get pin => (helper: _helper, codeHash: '0x${'1' * 64}', linkGasCredit: '50000000000000000');
  @override
  String? hash;
  @override
  bool pending = false;
  final actions = <String>[];
  core.StardustListing? preview;
  int? daysChosen;
  int confirmations = 0;
  int purchases = 0;

  @override
  Future<core.StardustListing?> offer() async {
    if (failure case final error?) throw error;
    return listed ? _listing(5000, _public, 7) : null;
  }

  core.StardustListing _listing(int price, String buyer, int days) => (
    helper: _helper,
    name: 'alice',
    seller: _seller,
    buyer: buyer,
    price: (BigInt.from(price) * BigInt.from(10).pow(18)).toString(),
    epoch: '1',
    revision: '1',
    nonce: '0',
    deadline: DateTime.now().millisecondsSinceEpoch ~/ 1000 + (expired ? -1 : 86400 * days),
  );

  @override
  Future<core.StardustListing> draft({required int wholePrice, String? target, required int days}) async {
    daysChosen = days;
    return preview = _listing(wholePrice, target ?? _public, days);
  }

  @override
  core.StardustSaleQuote? quote(core.StardustListing listing) => core.stardustSaleQuote(listing, DateTime.now().millisecondsSinceEpoch);

  @override
  Future<bool> list(core.StardustListing listing, StardustMarketReview review) async {
    if (!await review('allowSell', listing, BigInt.from(10).pow(15))) return false;
    actions.add('allowSell');
    if (!await review('list', listing, BigInt.zero)) return false;
    actions.add('list');
    return true;
  }

  @override
  Future<bool> buy(core.StardustListing listing, StardustMarketReview review) async {
    purchases++;
    if (!await review('allowBuy', listing, BigInt.from(10).pow(15))) return false;
    actions.add('allowBuy');
    if (!await review('buy', listing, BigInt.zero)) return false;
    actions.add('buy');
    // The response can disappear before a hash arrives.
    pending = true;
    return false;
  }

  @override
  Future<bool> cancel(core.StardustListing listing, StardustMarketReview review) async {
    if (!await review('cancel', listing, BigInt.zero)) return false;
    actions.add('cancel');
    return true;
  }

  @override
  Future<bool> confirm() async {
    pending = false;
    confirmations++;
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _open(WidgetTester tester, _Market market, {String name = 'alice'}) async {
  ListPhone([]).install();
  await pumpScreen(
    tester,
    await loadSheet(tester),
    WalletUsernameMarket(name: name, selling: market.wallet == _seller, market: market),
    AppState()..setTheme('dark'),
    theme: 'dark',
    size: const Size(350, 720),
    platform: 'mobile',
  );
  await settle(tester);
}

Future<void> _tap(WidgetTester tester, String label) async {
  final widget = find.text(label).last;
  await tester.ensureVisible(widget);
  await settle(tester);
  await tester.tap(widget);
  await settle(tester);
}

void main() {
  testWidgets('the directory filters malformed and duplicate names and refreshes on return', (tester) async {
    final market = _Market(_buyer);
    await _open(tester, market, name: '');
    expect(find.text('No public listings yet.'), findsOneWidget);
    market.publicNames = ['alice', 'alice', 'bad name', 'Alice'];
    await _tap(tester, 'Refresh');
    expect(find.text('@alice'), findsOneWidget);
    expect(find.text('@Alice'), findsNothing);
    expect(find.text('@bad name'), findsNothing);
    await _tap(tester, '@alice');
    expect(find.text('Choose your built-in wallet on Monad Mainnet.'), findsOneWidget);
    market.publicNames = [];
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('No public listings yet.'), findsOneWidget);
    expect(market.purchases, 0);
  });

  testWidgets('an expired or withdrawn offer cannot be reviewed', (tester) async {
    final market = _Market(_buyer)..expired = true;
    await _open(tester, market);
    expect(find.textContaining('expired or changed'), findsOneWidget);
    expect(find.text('Review purchase'), findsNothing);
    market.listed = false;
    await _tap(tester, 'Refresh');
    expect(find.textContaining('no active listing'), findsOneWidget);
    expect(market.purchases, 0);
  });

  testWidgets('a failed sale lookup can be retried without opening a payment review', (tester) async {
    final market = _Market(_buyer)..failure = const DifferentStardustAllowance();
    await _open(tester, market);
    expect(find.textContaining('different SDUST amount'), findsOneWidget);
    for (final (error, message) in [
      (const StardustSpendError('not_enough', 'Insufficient Stardust'), 'Insufficient Stardust'),
      (const WalletError('Wallet offline'), 'Wallet offline'),
      (const FormatException('untrusted reply'), 'Couldn’t verify the sale'),
    ]) {
      market.failure = error;
      await _tap(tester, 'Refresh');
      expect(find.textContaining(message), findsOneWidget);
      expect(find.text('Review purchase'), findsNothing);
    }
    market.failure = null;
    await _tap(tester, 'Refresh');
    expect(find.text('Review purchase'), findsOneWidget);
    expect(market.purchases, 0);
  });

  testWidgets('a seller can edit before reviewing the transfer approval and listing separately', (tester) async {
    final market = _Market(_seller, listed: false);
    await _open(tester, market);
    await _tap(tester, 'Preview listing');
    await _tap(tester, 'Edit listing');
    await tester.enterText(find.byType(EditableText), '6000');
    await _tap(tester, 'Preview listing');
    await _tap(tester, 'Review listing');
    expect(find.textContaining('transfer only @alice'), findsOneWidget);
    expect(market.actions, isEmpty);
    await _tap(tester, 'Sign approval');
    expect(market.actions, ['allowSell']);
    expect(find.text('6000 SDUST').last, findsOneWidget);
    await _tap(tester, 'Sign listing');
    expect(market.actions, ['allowSell', 'list']);
    expect(find.text('Your listing is active.'), findsOneWidget);
  });

  testWidgets('private listing validates target and price before previewing the 3% seller fee', (tester) async {
    final market = _Market(_seller, listed: false);
    await _open(tester, market);
    await tester.enterText(find.byType(EditableText).first, '4999');
    await _tap(tester, 'Preview listing');
    expect(market.preview, isNull);
    expect(find.textContaining('Enter a whole number'), findsOneWidget);
    await tester.enterText(find.byType(EditableText).first, '5000');
    await _tap(tester, 'One wallet');
    await _tap(tester, 'Preview listing');
    expect(market.preview, isNull);
    await tester.enterText(find.byType(EditableText).last, _buyer);
    await _tap(tester, '30 days');
    await _tap(tester, 'Preview listing');
    expect(market.preview!.buyer, _buyer);
    expect(market.daysChosen, 30);
    expect(find.text('150 SDUST'), findsOneWidget);
    expect(find.text('4850 SDUST'), findsOneWidget);
    expect(find.text('Review listing'), findsOneWidget);
    expect(market.actions, isEmpty);
  });

  testWidgets('buyer reviews exact allowance and purchase, then only checks the pending transaction', (tester) async {
    final market = _Market(_buyer);
    await _open(tester, market);
    expect(find.text('5000 SDUST'), findsOneWidget);
    expect(find.text('0.05 MON'), findsOneWidget);
    await _tap(tester, 'Review purchase');
    expect(market.actions, isEmpty);
    expect(find.text('0.001 MON'), findsOneWidget);
    await _tap(tester, 'Sign approval');
    expect(market.actions, ['allowBuy']);
    await _tap(tester, 'Sign and pay 5000 SDUST');
    expect(market.actions, ['allowBuy', 'buy']);
    expect(find.text('Review purchase'), findsNothing);
    await _tap(tester, 'Check again');
    expect(market.confirmations, 1);
    expect(market.purchases, 1);
    expect(find.text('Link to your account'), findsOneWidget);
    await _tap(tester, 'Link to your account');
    expect(tester.widget<CollectibleNamesPage>(find.byType(CollectibleNamesPage)).initialName, 'alice');
    expect(market.purchases, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a seller sees cancellation instead of buy and can back out before signing', (tester) async {
    final market = _Market(_seller);
    await _open(tester, market);
    expect(find.text('Review purchase'), findsNothing);
    await _tap(tester, 'Cancel listing');
    await _tap(tester, 'Back');
    expect(market.actions, isEmpty);
    await _tap(tester, 'Cancel listing');
    await _tap(tester, 'Sign cancellation');
    expect(market.actions, ['cancel']);
    expect(find.text('Your listing was cancelled.'), findsOneWidget);
  });
}
