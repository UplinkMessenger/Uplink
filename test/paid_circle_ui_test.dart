import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/paid_circle.dart';
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/ui/circles/circle_paid.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/own_wallet.dart';
import 'package:ghost_messaging/wallet/wallet.dart';

import 'support/list_harness.dart';

// Capture the approval requests at the wallet boundary. Never broadcast.
class _Wallet extends Wallet {
  final account = OwnWallet.fromSeed(List.filled(64, 7));
  bool connected = true;
  String? refuse;
  final calls = <({String action, String contract, BigInt amount, String data})>[];

  @override
  OwnWallet? get own => connected ? account : null;

  @override
  Future<String> callOwn({
    required WalletAsset asset,
    required String contract,
    required String data,
    required String to,
    required BigInt value,
    required String call,
    required Future<bool> Function(OwnSendQuote quote) approve,
  }) async {
    calls.add((action: call, contract: contract, amount: value, data: data));
    if (refuse == call) throw const WalletError('Approval cancelled');
    return '0x${'12' * 32}';
  }
}

void main() {
  final owner = NetKeys.generate(), member = NetKeys.generate();
  final public = NetCrypto.hex(owner.public);
  final unit = BigInt.from(10).pow(18);
  final priorWallet = Wallet.instance, priorAccess = PaidAccess.instance;
  final circles = Circles.instance;
  const now = 1800000000;
  late _Wallet wallet;
  late Circle circle;
  late CirclePay terms;
  Finder key(String id) => find.byKey(ValueKey(id));
  Future<void> show(WidgetTester tester, Widget child) async {
    await pumpScreen(tester, await loadSheet(tester), SingleChildScrollView(child: child), AppState(), size: const Size(450, 2200));
  }

  Future<void> tap(WidgetTester tester, String id) async {
    await tester.tap(key(id));
    await settle(tester);
  }

  Future<void> enter(WidgetTester tester, String id, String value) async {
    await tester.enterText(find.descendant(of: key('circle-paid-$id'), matching: find.byType(EditableText)), value);
    await settle(tester);
  }

  setUp(() {
    ListPhone(const []).install();
    wallet = _Wallet();
    Wallet.instance = wallet;
    PaidAccess.instance = PaidAccess(clock: () => now * 1000, call: (_, _, _) async => List.filled(128, 255));
    circles.signerOverride = KeysSigner(owner);
    final draft = CirclePay(
      owner: wallet.account.address,
      tag: CirclePay.newTag(),
      chain: OwnChain.chain.id,
      contract: OwnChain.circlePass!,
      price: unit * BigInt.two,
      periodDays: 30,
      postPrice: unit ~/ BigInt.from(4),
    );
    terms = draft.signedWith(NetCrypto.hex(NetCrypto.sign(owner, draft.signedText)));
    circle = Circle(
      seed: 'c4' * 32,
      owner: public,
      manifest: CircleManifest(owner: public, name: 'Studio', version: 1, extra: {'pay': terms.toJson()}),
    );
    expect(circle.manifest.pay, isNotNull);
    circles.all = [circle];
  });
  tearDown(() async {
    circles.signerOverride = null;
    await circles.clear();
    PaidAccess.instance.dispose();
    PaidAccess.instance = priorAccess;
    Wallet.instance = priorWallet;
    wallet.account.forget();
    wallet.dispose();
  });

  testWidgets('owners can change access mode, invalid prices and periods never reach approval', (tester) async {
    wallet.refuse = 'terms';
    await show(tester, CirclePaidSection(circle: circle));
    expect(find.textContaining('2 Stardust every 30 days'), findsOneWidget);
    expect(find.text('Nothing to collect yet.'), findsOneWidget);
    await tap(tester, 'circle-paid-once');
    expect(key('circle-paid-days'), findsNothing);
    await enter(tester, 'price', '0');
    await tap(tester, 'circle-paid-save');
    expect(find.text('Say a price in Stardust.'), findsOneWidget);
    await tap(tester, 'circle-paid-period');
    await enter(tester, 'price', '2');
    for (final days in ['', '0', '3651']) {
      await enter(tester, 'days', days);
      await tap(tester, 'circle-paid-save');
      expect(find.textContaining('1 to 3650'), findsOneWidget);
    }
    await tap(tester, 'circle-paid-none');
    expect(key('circle-paid-price'), findsNothing);
    await enter(tester, 'post', '1.2.3');
    await tap(tester, 'circle-paid-save');
    expect(find.textContaining('leave it empty'), findsOneWidget);
    await enter(tester, 'post', '');
    await tap(tester, 'circle-paid-save');
    expect(find.textContaining('Choose a price'), findsOneWidget);
    expect(wallet.calls, isEmpty);
    await enter(tester, 'post', '0.25');
    await tap(tester, 'circle-paid-save');
    expect(find.text('Approval cancelled'), findsOneWidget);
    await tap(tester, 'circle-paid-free');
    expect(wallet.calls.map((c) => c.action), ['terms', 'terms']);
    expect(wallet.calls.last.data, PassCalls.setTermsCall(terms, '0x${'0' * 40}'));
    expect(circles.bySeed(circle.seed)!.manifest.pay!.tag, terms.tag);
  });

  testWidgets('a missing wallet or owner role cannot change the prices', (tester) async {
    circles.signerOverride = KeysSigner(member);
    wallet.connected = false;
    await show(
      tester,
      Column(
        children: [
          CirclePaidSection(circle: circle),
          PaidCircleCard(circle: circle, reading: false),
        ],
      ),
    );
    expect(find.textContaining('Make one in Settings'), findsOneWidget);
    expect(find.textContaining('to pay.'), findsOneWidget);
    expect(key('paid-buy-1'), findsNothing);
    wallet.connected = true;
    await show(tester, CirclePaidSection(circle: circle));
    expect(find.textContaining('owner sets its prices'), findsOneWidget);
    await tap(tester, 'circle-paid-save');
    expect(wallet.calls, isEmpty);
  });

  for (final reading in [false, true]) {
    testWidgets(reading ? 'post balance offers the displayed number of posts' : 'one, three and twelve periods cost the displayed amount', (tester) async {
      circles.signerOverride = KeysSigner(member);
      await show(tester, PaidCircleCard(circle: circle, reading: reading));
      final prefix = reading ? 'paid-deposit' : 'paid-buy';
      for (final n in reading ? [10, 50, 200] : [1, 3, 12]) {
        expect(key('$prefix-$n'), findsOneWidget);
      }
      final n = reading ? 50 : 3;
      final cost = (reading ? terms.postPrice : terms.price) * BigInt.from(n);
      expect(find.text(reading ? '50 posts for 12.5 Stardust' : '90 days for 6 Stardust'), findsOneWidget);
      wallet.refuse = 'allow';
      await tap(tester, '$prefix-$n');
      expect(wallet.calls.single.action, 'allow');
      expect(wallet.calls.single.amount, cost);
      expect(wallet.calls.single.contract, OwnChain.stardustToken);
      expect(find.text('Approval cancelled'), findsOneWidget);
      wallet.refuse = null;
      await tap(tester, '$prefix-$n');
      expect(wallet.calls.map((c) => c.action), ['allow', 'allow', 'pay']);
      expect(wallet.calls.last.data, reading ? PassCalls.depositCall(terms, member.id, cost) : PassCalls.buyCall(terms, member.id, n, cost));
      expect(wallet.calls.last.contract, terms.contract);
      expect(find.textContaining('Paid. The circle opens'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
    });
  }

  testWidgets('a post balance distinguishes open, cooling down and claimable amounts', (tester) async {
    circles.signerOverride = KeysSigner(member);
    wallet.refuse = 'leave';
    void hold(int at) {
      PaidAccess.instance.hold(
        terms,
        member.id,
        wallet: wallet.account.address,
        account: PassAccount(deposited: unit * BigInt.from(8), collected: unit, leavingAt: at, epoch: 1),
      );
    }

    hold(0);
    await show(tester, const PostBalancesSection());
    expect(find.textContaining('7 Stardust left'), findsOneWidget);
    await tap(tester, 'wallet-post-balance-c4c4c4c4');
    expect(wallet.calls.single.action, 'leave');
    expect(find.text('Approval cancelled'), findsOneWidget);
    for (final days in [3, 1, 0]) {
      hold(now + days * 86400);
      await show(tester, PostBalancesSection(key: ValueKey(days)));
      expect(
        find.textContaining(switch (days) {
          3 => 'in 3 days',
          1 => 'tomorrow',
          _ => 'is ready to come back',
        }),
        findsOneWidget,
      );
    }
    await tap(tester, 'wallet-post-balance-c4c4c4c4');
    expect(wallet.calls.last.action, 'takeback');
    expect(find.textContaining('Taken back.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
  });
}
