import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/paid_circle.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/stardust/stardust_voucher.dart' show Eip712;
import 'package:ghost_messaging/store_build.dart';
import 'package:ghost_messaging/ui/circles/circle_device.dart';
import 'package:ghost_messaging/ui/circles/circle_invite_card.dart';
import 'package:ghost_messaging/ui/circles/circle_paid.dart';
import 'package:ghost_messaging/ui/circles/circle_screen.dart' show CircleScreen;
import 'package:ghost_messaging/ui/circles/circle_settings.dart';
import 'package:ghost_messaging/ui/wallet/wallet_screen.dart' show WalletScreen;
import 'package:ghost_messaging/voice/voice.dart' show SpaceKind;
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/eth_tx.dart';
import 'package:ghost_messaging/wallet/own_wallet.dart';
import 'package:ghost_messaging/wallet/wallet.dart';

import '../support/circle_records.dart';
import '../support/list_harness.dart';

// Capture the approval requests at the wallet boundary. Never broadcast.
class _Wallet extends Wallet {
  final account = OwnWallet.fromSeed(List.filled(64, 7));
  bool connected = true;
  bool ownSelected = false;
  BigInt? available;
  final reads = <(WalletChain, WalletAsset?)>[];
  String? refuse;
  bool review = false;
  final approved = <String>[];
  Completer<void>? pending;
  final calls = <({String action, String contract, BigInt amount, String data})>[];

  @override
  OwnWallet? get own => connected ? account : null;

  @override
  bool get usingOwn => connected && ownSelected;

  @override
  void hold() {}
  @override
  void release() {}
  @override
  Future<bool> wake() async => false;
  @override
  void cancelConnecting() {}

  @override
  Future<BigInt?> balance(WalletChain chain, {WalletAsset? asset}) async {
    reads.add((chain, asset));
    return available;
  }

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
    if (pending != null) await pending!.future;
    if (review) {
      final tx = Eip1559Tx(
        chainId: asset.chain.id,
        nonce: BigInt.zero,
        maxPriorityFeePerGas: BigInt.one,
        maxFeePerGas: BigInt.two,
        gasLimit: BigInt.from(21000),
        to: contract,
        value: BigInt.zero,
      );
      final quote = OwnSendQuote(asset: asset, to: to, value: value, tx: tx, fee: tx.mostFee, held: BigInt.from(10).pow(18), call: call);
      if (!await approve(quote)) throw const WalletError('Approval cancelled');
      approved.add(call);
    }
    return '0x${'12' * 32}';
  }
}

class _RestrictedDevice extends CircleDevice {
  const _RestrictedDevice();
  @override
  bool get restrictPayments => true;
}

void main() {
  final owner = NetKeys.generate(), member = NetKeys.generate();
  final public = NetCrypto.hex(owner.public);
  final unit = BigInt.from(10).pow(18);
  final priorWallet = Wallet.instance, priorAccess = PaidAccess.instance, priorPosts = PaidPosts.instance;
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

  void asMember({int until = now + 3 * 86400, int remaining = 2, BigInt? postPrice}) {
    circles.signerOverride = KeysSigner(member);
    circle = circle.copyWith(
      manifest: circle.manifest.next(
        spaces: [
          CircleSpace.make('Showcase', kind: SpaceKind.text),
          CircleSpace.make('News', kind: SpaceKind.text, order: 1, extra: const {'rdo': true}),
        ],
      ),
    );
    circles.all = [circle];
    PaidAccess.instance.hold(
      terms,
      member.id,
      until: until,
      wallet: wallet.account.address,
      account: PassAccount(deposited: terms.postPrice * BigInt.from(remaining), collected: BigInt.zero, leavingAt: 0, epoch: 1),
      terms: PassTerms(payee: terms.owner, price: terms.price, periodDays: terms.periodDays, postPrice: postPrice ?? terms.postPrice),
    );
  }

  Widget composer({bool news = false}) => CircleChatAccess(
    circles: circles,
    channel: circle.channelOf(news ? circle.spaces.last : circle.spaces.first),
    composer: (_) => const Text('Write a reply'),
  );

  setUp(() async {
    ListPhone(const []).install();
    wallet = _Wallet();
    Wallet.instance = wallet;
    PaidAccess.instance = PaidAccess(clock: () => now * 1000, call: (_, _, _) async => [...List.filled(32, 255), ...List.filled(96, 0)]);
    PaidPosts.instance = PaidPosts();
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
    circle = circle.copyWith(manifest: await circle.manifest.signedBy(owner.id, owner.public, (b) async => NetCrypto.sign(owner, b)));
    expect(circle.manifest.pay, isNotNull);
    circles.all = [circle];
  });
  tearDown(() async {
    StoreBuild.testAs(null);
    circles.signerOverride = null;
    await circles.clear();
    PaidAccess.instance.dispose();
    PaidAccess.instance = priorAccess;
    PaidPosts.instance = priorPosts;
    Wallet.instance = priorWallet;
    wallet.account.forget();
    wallet.dispose();
  });

  testWidgets('a network with no pass contract cannot offer approval or change prices', (tester) async {
    final contract = OwnChain.circlePass;
    addTearDown(() => OwnChain.circlePass = contract);
    OwnChain.circlePass = null;
    await show(tester, CirclePaidSection(circle: circle));
    expect(find.textContaining('Paid circles open once'), findsOneWidget);
    final other = CirclePay(owner: terms.owner, tag: terms.tag, chain: terms.chain, contract: '0x${'9' * 40}', price: terms.price, periodDays: terms.periodDays, postPrice: terms.postPrice);
    circle = circle.copyWith(
      manifest: circle.manifest.next(extra: {'pay': other.signedWith(NetCrypto.hex(NetCrypto.sign(owner, other.signedText))).toJson()}),
    );
    asMember();
    await show(tester, PaidCircleCard(circle: circle, reading: false));
    expect(key('paid-circle-card'), findsNothing);
    expect(wallet.calls, isEmpty);
  });

  testWidgets('a device that restricts payments offers neither purchase nor pricing controls', (tester) async {
    const phone = _RestrictedDevice();
    await show(tester, CirclePaidSection(circle: circle, device: phone));
    expect(find.textContaining('Make a circle paid from Uplink'), findsOneWidget);
    asMember();
    await show(tester, PaidCircleCard(circle: circle, reading: false, device: phone));
    expect(find.textContaining('Pay for this circle from Uplink'), findsOneWidget);
    expect(key('paid-buy-1'), findsNothing);
    expect(wallet.calls, isEmpty);
  });

  testWidgets('the owner sees separate blend access and no charge on ordinary spaces', (tester) async {
    circle = circle.copyWith(
      manifest: circle.manifest.next(
        spaces: [
          CircleSpace.make('Main', kind: SpaceKind.text),
          CircleSpace.make('Together', order: 1).withBlendHost(newBlend()),
        ],
      ),
    );
    circles.all = [circle];
    await pumpScreen(tester, await loadSheet(tester), MemberPassPage(seed: circle.seed), AppState(), size: const Size(540, 1800));
    expect(find.text('Separate blend access'), findsOneWidget);
    expect(find.text('No post charge'), findsOneWidget);
    expect(wallet.calls, isEmpty);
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
    expect(wallet.calls, isEmpty);
    await tester.tap(find.text('Save prices').last);
    await settle(tester);
    expect(find.text('Approval cancelled'), findsOneWidget);
    await tap(tester, 'circle-paid-free');
    await tester.tap(find.text('Make it free again').last);
    await settle(tester);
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
      PaidAccess.instance.hold(terms, member.id, until: 0, wallet: wallet.account.address, account: PassAccount.none);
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
      expect(find.textContaining('Payment submitted.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
      expect(find.text('Access updated.'), findsOneWidget);
    });
  }

  testWidgets('invites distinguish signed prices, a link awaiting terms, free access and a store build', (tester) async {
    circles.signerOverride = KeysSigner(member);
    Widget invite(Circle c) => CircleInviteCard(invite: CircleInvite(c, 'Rae', DateTime.now()), onJoin: () {}, onLater: () {});
    const cost = '30 days for 2 Stardust · 0.25 Stardust a post';
    await show(tester, invite(circle));
    expect(find.text(cost), findsOneWidget);
    expect(find.textContaining('Joining does not spend Stardust.'), findsOneWidget);
    expect(PaidAccess.instance.heldUntil(terms, member.id), isNull);
    await show(tester, invite(Circle.fromLink(circle.link)!));
    expect(find.text('Access terms will appear after you join.'), findsOneWidget);
    circles.signerOverride = KeysSigner(owner);
    await show(tester, invite(circle));
    expect(find.text('You have free access'), findsOneWidget);
    StoreBuild.testAs(true);
    circles.signerOverride = KeysSigner(member);
    await show(tester, invite(circle));
    expect(find.textContaining('Stardust'), findsNothing);
    expect(wallet.calls, isEmpty);
  });

  testWidgets('pending invites can be saved and dismissed from My access on a narrow phone', (tester) async {
    circles.signerOverride = KeysSigner(member);
    circles.all = [];
    await circles.offer(circle, from: 'Rae');
    await pumpScreen(tester, await loadSheet(tester), const MyAccessPage(), AppState(), size: const Size(320, 640), direction: TextDirection.rtl);
    expect(find.text('Invites · 1'), findsOneWidget);
    await tap(tester, 'circle-invite-later-${circle.seed}');
    expect(circles.invites.single.later, isTrue);
    expect(find.textContaining('0.25 Stardust a post'), findsOneWidget);
    await tap(tester, 'circle-invite-dismiss-${circle.seed}');
    expect(circles.invites, isEmpty);
    expect(circles.all, isEmpty);
    expect(wallet.calls, isEmpty);
  });

  testWidgets('every paid receipt updates the composer, including the last post, while announcements stay free', (tester) async {
    asMember();
    await show(tester, composer());
    expect(find.text('3 days left · 0.25 Stardust a post · 2 posts left'), findsOneWidget);
    expect(find.text('Write a reply'), findsOneWidget);
    for (final id in ['first', 'last']) {
      expect(PaidPosts.instance.next(terms, member.id, id, wallet.account.address, wallet.account.signDigest), isNotNull);
      await settle(tester);
      expect(find.textContaining(id == 'first' ? '1 post left' : '0 posts left'), findsOneWidget);
    }
    expect(find.text('Write a reply'), findsNothing);
    await show(tester, composer(news: true));
    expect(find.textContaining('Announcement replies are free.'), findsOneWidget);
    expect(find.text('Write a reply'), findsOneWidget);
    expect(wallet.calls, isEmpty);
  });

  testWidgets('expired access, a lifetime pass and store restrictions change the composer without a payment', (tester) async {
    asMember(until: now - 1);
    await show(tester, composer());
    expect(find.text('Pass expired'), findsOneWidget);
    expect(find.text('Write a reply'), findsNothing);
    StoreBuild.testAs(true);
    await show(tester, composer());
    expect(key('circle-access-indicator'), findsNothing);
    expect(find.text('You do not have access to this circle.'), findsOneWidget);
    StoreBuild.testAs(false);
    PaidAccess.instance.hold(terms, member.id, until: -1);
    await settle(tester);
    expect(find.textContaining('Lifetime pass'), findsOneWidget);
    expect(find.text('Write a reply'), findsOneWidget);
    expect(wallet.calls, isEmpty);
  });

  testWidgets('My access filters expiring passes and opens extensions and top-ups together on a phone', (tester) async {
    asMember();
    await pumpScreen(tester, await loadSheet(tester), const MyAccessPage(), AppState(), size: const Size(390, 844));
    expect(find.text('Needs attention · 1'), findsOneWidget);
    await tap(tester, 'access-filter-invites');
    expect(find.text('No pending invites.'), findsOneWidget);
    await tap(tester, 'access-filter-attention');
    await tap(tester, 'member-pass-${circle.seed}');
    expect(find.text('Extend pass'), findsOneWidget);
    expect(key('paid-buy-1'), findsOneWidget);
    expect(key('paid-deposit-10'), findsOneWidget);
    expect(wallet.calls, isEmpty);
  });

  for (final known in [true, false]) {
    testWidgets('member pass shows the selected wallet with ${known ? 'a balance' : 'no estimate'} and never spends', (tester) async {
      asMember();
      wallet
        ..ownSelected = true
        ..available = known ? unit * BigInt.from(7) : null;
      await pumpScreen(tester, await loadSheet(tester), MemberPassPage(seed: circle.seed), AppState(), size: const Size(390, 844));
      await settle(tester);
      expect(find.text('Uplink wallet'), findsOneWidget);
      expect(find.textContaining('Stardust available'), known ? findsOneWidget : findsNothing);
      if (known) expect(find.text('7 Stardust available'), findsOneWidget);
      expect(wallet.reads, [(OwnChain.chain, WalletAsset.stardust)]);
      expect(wallet.calls, isEmpty);
    });
  }

  testWidgets('an offline pass stays unknown and offers a retry rather than a second purchase', (tester) async {
    asMember();
    PaidAccess.instance.dispose();
    PaidAccess.instance = PaidAccess(clock: () => now * 1000, call: (_, _, _) async => throw StateError('offline'));
    PaidPosts.instance = PaidPosts();
    await pumpScreen(tester, await loadSheet(tester), MemberPassPage(seed: circle.seed), AppState());
    expect(find.text('Checking pass…'), findsWidgets);
    expect(key('paid-buy-1'), findsNothing);
    await tester.tap(find.text('Refresh access'));
    await settle(tester);
    expect(find.textContaining('Could not check access'), findsOneWidget);
    expect(wallet.calls, isEmpty);
  });

  testWidgets('unverified terms never offer a purchase and a changed post price never offers a send', (tester) async {
    asMember(postPrice: unit);
    await show(tester, composer());
    expect(find.textContaining('Price changed'), findsOneWidget);
    expect(find.text('Write a reply'), findsNothing);
    await tap(tester, 'circle-access-indicator');
    expect(find.textContaining('Refresh access before paying'), findsOneWidget);
    expect(key('paid-deposit-10'), findsNothing);
    expect(key('paid-buy-1'), findsNothing);
    circle = circle.copyWith(
      manifest: circle.manifest.next(
        extra: {
          'pay': {...terms.toJson(), 'd': 2},
        },
      ),
    );
    circles.all = [circle];
    await show(tester, CircleInviteTerms(invite: CircleInvite(circle, 'Rae', DateTime.now())));
    expect(find.text('Access terms could not be verified.'), findsOneWidget);
    expect(wallet.calls, isEmpty);
  });

  testWidgets('a free exception removes the cost and leaves the composer available with no wallet', (tester) async {
    asMember(until: 0, remaining: 0);
    circle = circle.copyWith(
      manifest: circle.manifest.next(
        extra: {
          ...circle.manifest.extra,
          'pc': [member.id],
        },
      ),
    );
    circles.all = [circle];
    wallet.connected = false;
    await show(tester, composer());
    expect(find.text('Write a reply'), findsOneWidget);
    expect(key('circle-access-indicator'), findsNothing);
    expect(wallet.calls, isEmpty);
  });

  testWidgets('preview follows the draft, cancellation and discard leave saved prices alone', (tester) async {
    await show(tester, CirclePaidSection(circle: circle));
    await tap(tester, 'circle-paid-once');
    await enter(tester, 'price', '4.5');
    expect(find.textContaining('4.5 Stardust, for life'), findsOneWidget);
    await tap(tester, 'circle-paid-save');
    await tester.tap(find.text('Cancel').last);
    await settle(tester);
    await tap(tester, 'circle-paid-discard');
    expect(find.textContaining('30 days for 2 Stardust'), findsOneWidget);
    expect(key('circle-paid-days'), findsOneWidget);
    expect(circles.bySeed(circle.seed)!.manifest.pay, terms);
    expect(wallet.calls, isEmpty);
  });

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

  group('circle pricing actions', () {
    Future<void> press(WidgetTester tester, String label) async {
      final button = find.text(label).last;
      await tester.ensureVisible(button);
      await settle(tester);
      await tester.tap(button);
      await settle(tester);
    }

    Future<void> saved(WidgetTester tester, bool Function(CircleManifest) check) async {
      for (var i = 0; i < 100 && !check(circles.bySeed(circle.seed)!.manifest); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 25));
      }
      await settle(tester);
      expect(check(circles.bySeed(circle.seed)!.manifest), isTrue);
    }

    void offer(int days, {bool postsOnly = false}) {
      final draft = CirclePay(
        owner: terms.owner,
        tag: terms.tag,
        chain: terms.chain,
        contract: terms.contract,
        price: postsOnly ? BigInt.zero : unit,
        periodDays: days,
        postPrice: postsOnly ? terms.postPrice : BigInt.zero,
      );
      terms = draft.signedWith(NetCrypto.hex(NetCrypto.sign(owner, draft.signedText)));
      circle = circle.copyWith(manifest: circle.manifest.next(extra: circle.manifest.withPay(terms)));
      circles.all = [circle];
    }

    testWidgets('a pass needs separate confirmations for the allowance and payment', (tester) async {
      asMember(until: 0);
      wallet.review = true;
      await show(tester, PaidCircleCard(circle: circle, reading: false));
      await tap(tester, 'paid-buy-1');
      expect(find.textContaining('Allow paying'), findsOneWidget);
      expect(wallet.approved, isEmpty);
      await press(tester, 'Approve');
      expect(find.textContaining('Pay 2'), findsWidgets);
      expect(wallet.approved, ['allow']);
      await press(tester, 'Approve');
      expect(wallet.approved, ['allow', 'pay']);
      expect(find.textContaining('Payment submitted'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
    });

    testWidgets('leaving during the final payment confirmation cannot submit the payment', (tester) async {
      asMember(until: 0);
      wallet.review = true;
      await show(tester, PaidCircleCard(circle: circle, reading: false));
      await tap(tester, 'paid-buy-1');
      await press(tester, 'Approve');
      expect(wallet.calls.last.action, 'pay');
      circles.all = [];
      await press(tester, 'Approve');
      expect(wallet.approved, ['allow']);
      expect(find.textContaining('Access changed'), findsOneWidget);
    });

    testWidgets('the owner losing authority during the final network price confirmation cancels publication', (tester) async {
      wallet.review = true;
      await show(tester, CirclePaidSection(circle: circle));
      await enter(tester, 'price', '4');
      await tap(tester, 'circle-paid-save');
      await press(tester, 'Save prices');
      expect(find.textContaining("Set Studio's price on the network"), findsOneWidget);
      circles.signerOverride = KeysSigner(member);
      await press(tester, 'Approve');
      expect(wallet.approved, isEmpty);
      expect(circles.bySeed(circle.seed)!.manifest.pay, terms);
      expect(find.textContaining('Access changed'), findsOneWidget);
    });

    testWidgets('a payment quote arriving after its screen closed cannot open a dialog or submit', (tester) async {
      asMember(until: 0);
      wallet.review = true;
      wallet.pending = Completer<void>();
      await show(tester, PaidCircleCard(circle: circle, reading: false));
      await tap(tester, 'paid-buy-1');
      expect(wallet.calls.single.action, 'allow');
      await tester.pumpWidget(const SizedBox());
      wallet.pending!.complete();
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(wallet.approved, isEmpty);
    });

    testWidgets('a member can decline returning the post balance at final review', (tester) async {
      asMember();
      wallet.review = true;
      await show(tester, const PostBalancesSection());
      await tap(tester, 'wallet-post-balance-c4c4c4c4');
      expect(find.textContaining('Ask for your balance in Studio back'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(wallet.approved, isEmpty);
      expect(find.text('Approval cancelled'), findsOneWidget);
    });

    testWidgets('wallet setup opens from owner pricing and member pass details without submitting any changes', (tester) async {
      wallet.connected = false;
      final sheet = await loadSheet(tester);
      await show(tester, CirclePaidSection(circle: circle));
      await press(tester, 'Set up your Uplink wallet');
      expect(find.byType(WalletScreen), findsOneWidget);
      await tester.binding.handlePopRoute();
      await settle(tester);
      asMember(until: 0);
      await pumpScreen(tester, sheet, MemberPassPage(seed: circle.seed), AppState());
      await press(tester, 'Set up your Uplink wallet');
      expect(find.byType(WalletScreen), findsOneWidget);
      expect(wallet.calls, isEmpty);
    });

    testWidgets('an account balance links to the wallet without spending', (tester) async {
      asMember();
      wallet.ownSelected = true;
      await pumpScreen(tester, await loadSheet(tester), MemberPassPage(seed: circle.seed), AppState());
      await press(tester, 'Uplink wallet');
      expect(find.byType(WalletScreen), findsOneWidget);
      expect(wallet.calls, isEmpty);
    });

    testWidgets('joining from My access dismisses the invite and opens that circle', (tester) async {
      asMember();
      final other = Circle(seed: 'b2' * 32, owner: circle.owner, manifest: circle.manifest);
      circles.offer(other, from: 'Maya');
      await show(tester, const MyAccessLink());
      await tap(tester, 'my-access');
      await tap(tester, 'access-filter-invites');
      await tap(tester, 'circle-invite-join-${other.seed}');
      expect(circles.invites, isEmpty);
      expect(tester.widget<CircleScreen>(find.byType(CircleScreen)).seed, other.seed);
      expect(wallet.calls, isEmpty);
    });

    testWidgets('a successful refresh reads terms, the current pass and the posting balance in order', (tester) async {
      asMember();
      final reads = <String>[];
      var connected = false;
      PaidAccess.instance.dispose();
      PaidAccess.instance = PaidAccess(
        clock: () => now * 1000,
        call: (_, _, data) async {
          if (!connected) throw StateError('offline');
          reads.add(data);
          if (data == PassCalls.termsOfCall(terms)) {
            return [
              ...Eip712.address(terms.owner),
              ...Eip712.uint(terms.price),
              ...Eip712.uint(BigInt.from(terms.periodDays)),
              ...Eip712.uint(terms.postPrice),
            ];
          }
          if (data == PassCalls.accessUntilCall(terms, member.id)) return Eip712.uint(BigInt.from(now + 86400));
          return List.filled(128, 0);
        },
      );
      PaidPosts.instance = PaidPosts();
      await pumpScreen(tester, await loadSheet(tester), MemberPassPage(seed: circle.seed), AppState(), size: const Size(450, 1400));
      connected = true;
      await press(tester, 'Refresh access');
      expect(
        reads,
        containsAllInOrder([
          PassCalls.termsOfCall(terms),
          PassCalls.accessUntilCall(terms, member.id),
          PassCalls.accountOfCall(terms, member.id, wallet.account.address),
        ]),
      );
      expect(wallet.calls, isEmpty);
    });

    testWidgets('a permitted composer remains writable on a restricted build and an unbilled space offers management', (tester) async {
      asMember(until: now + 60 * 86400);
      StoreBuild.testAs(true);
      await show(tester, composer(news: true));
      expect(find.text('Write a reply'), findsOneWidget);
      StoreBuild.testAs(false);
      await show(tester, composer(news: true));
      expect(find.text('Manage'), findsOneWidget);
      wallet.connected = false;
      await show(tester, composer());
      expect(find.text('Manage'), findsOneWidget);
      expect(wallet.calls, isEmpty);
    });

    testWidgets('owner reviews a price change, publishes the updated terms and can return to free access', (tester) async {
      await pumpScreen(
        tester,
        await loadSheet(tester),
        SingleChildScrollView(child: CirclePaidSection(circle: circle)),
        AppState(),
        size: const Size(1080, 1700),
      );
      expect(tester.getTopLeft(key('circle-member-preview')).dx, greaterThan(tester.getTopLeft(key('circle-paid-price')).dx));
      await enter(tester, 'price', '4');
      await tap(tester, 'circle-paid-save');
      expect(wallet.calls, isEmpty);
      await press(tester, 'Save prices');
      await saved(tester, (m) => m.pay?.price == unit * BigInt.from(4));
      expect(find.text('Access updated.'), findsOneWidget);
      expect(wallet.calls.single.action, 'terms');
      await tap(tester, 'circle-paid-free');
      await press(tester, 'Make it free again');
      await saved(tester, (m) => m.pay == null);
      expect(wallet.calls, hasLength(2));
      expect(find.text('It is free again.'), findsOneWidget);
    });

    testWidgets('free guest access is reviewed per member and never requests a payment', (tester) async {
      circles.noteSeen(circle, {member.id: 'Kai', 'another': 'Sam'});
      await show(tester, CirclePaidSection(circle: circle));
      await enter(tester, 'search', 'Kai');
      final access = 'circle-paid-comp-${member.id}';
      expect(key('circle-paid-comp-another'), findsNothing);
      await tap(tester, access);
      expect(circles.bySeed(circle.seed)!.manifest.comped, isEmpty);
      await press(tester, 'Give free access');
      await saved(tester, (m) => m.comped.contains(member.id));
      expect(find.text('Access updated.'), findsOneWidget);
      await tap(tester, access);
      await press(tester, 'Remove free access');
      await saved(tester, (m) => !m.comped.contains(member.id));
      expect(wallet.calls, isEmpty);
    });

    testWidgets('losing the owner role during review cancels a guest access change', (tester) async {
      circles.noteSeen(circle, {member.id: 'Kai'});
      await show(tester, CirclePaidSection(circle: circle));
      await tap(tester, 'circle-paid-comp-${member.id}');
      circles.signerOverride = KeysSigner(member);
      await press(tester, 'Give free access');
      expect(find.text('Access changed. Review the current terms.'), findsOneWidget);
      expect(circles.bySeed(circle.seed)!.manifest.comped, isEmpty);
      expect(wallet.calls, isEmpty);
    });

    testWidgets('a draft without a signed circle manifest cannot submit a wallet change', (tester) async {
      circle = circle.copyWith(
        manifest: CircleManifest(owner: public, name: 'Studio', version: 1, extra: {'pay': terms.toJson()}),
      );
      circles.all = [circle];
      await show(tester, CirclePaidSection(circle: circle));
      await enter(tester, 'price', '4');
      await tap(tester, 'circle-paid-save');
      await press(tester, 'Save prices');
      expect(wallet.calls, isEmpty);
      expect(find.textContaining('Review the current terms'), findsOneWidget);
      expect(circles.bySeed(circle.seed)!.manifest.pay, terms);
    });

    testWidgets('losing the wallet after reviewing prices never submits a change', (tester) async {
      await show(tester, CirclePaidSection(circle: circle));
      await enter(tester, 'price', '3');
      await tap(tester, 'circle-paid-save');
      wallet.connected = false;
      await press(tester, 'Save prices');
      wallet.connected = true;
      expect(circles.bySeed(circle.seed)!.manifest.pay, terms);
      expect(wallet.calls, isEmpty);
    });

    testWidgets('collecting a receipt preserves a later one that arrived during approval', (tester) async {
      final payer = OwnWallet.fromSeed(List.filled(64, 11));
      addTearDown(payer.forget);
      final address = payer.address;
      void receive(int n) {
        final receipt = SpendReceipt.sign(terms, member.id, 'story-$n', address, 1, unit * BigInt.from(n), payer.signDigest);
        PaidPosts.instance.loadReceipts({
          terms.tag: {
            '${member.id}:${address.toLowerCase()}': {'i': member.id, 'r': receipt.toJson()},
          },
        });
      }

      receive(2);
      circles.noteSeen(circle, {member.id: 'Kai'});
      await show(tester, CirclePaidSection(circle: circle));
      expect(find.text('Up to 2 Stardust in all'), findsOneWidget);
      final collect = 'circle-paid-collect-${member.id}-$address';
      wallet.refuse = 'collect';
      await tap(tester, collect);
      expect(find.text('Approval cancelled'), findsOneWidget);
      expect(PaidPosts.instance.toCollect(terms), hasLength(1));
      wallet.refuse = null;
      wallet.pending = Completer<void>();
      await tap(tester, collect);
      receive(4);
      wallet.pending!.complete();
      await settle(tester);
      expect(PaidPosts.instance.toCollect(terms).single.r.total, unit * BigInt.from(4));
      expect(find.text('Up to 4 Stardust in all'), findsOneWidget);
      wallet.review = true;
      await tap(tester, collect);
      expect(find.text('Collect for posts in Studio?'), findsOneWidget);
      await press(tester, 'Approve');
      expect(wallet.approved, ['collect']);
      expect(wallet.calls.map((x) => x.action), ['collect', 'collect', 'collect']);
      expect(PaidPosts.instance.toCollect(terms), isEmpty);
      expect(find.text('Nothing to collect yet.'), findsOneWidget);
    });

    testWidgets('price and membership changes between allowance and payment abort the second request', (tester) async {
      asMember(until: 0);
      wallet.pending = Completer<void>();
      await show(tester, PaidCircleCard(circle: circle, reading: false));
      await tap(tester, 'paid-buy-1');
      expect(wallet.calls.single.action, 'allow');
      circles.all = [];
      wallet.pending!.complete();
      await settle(tester);
      expect(find.text('Access changed. Review the current terms.'), findsOneWidget);
      expect(wallet.calls, hasLength(1));
    });

    for (final (days, label) in [(1, '1 Stardust a day'), (0, '1 Stardust, for life'), (-1, 'Free to read')]) {
      testWidgets('an invite previews "$label" before any wallet interaction', (tester) async {
        offer(days.clamp(0, 1), postsOnly: days < 0);
        expect(payWords(terms), days < 0 ? '0.25 Stardust a post' : label);
        circles.signerOverride = KeysSigner(member);
        await show(tester, CircleInviteTerms(invite: CircleInvite(circle, 'Kai', DateTime.now())));
        expect(find.textContaining(label), findsOneWidget);
        expect(wallet.calls, isEmpty);
        expect(wallet.reads, isEmpty);
        if (days >= 0) {
          await show(tester, PaidCircleCard(circle: circle, reading: false));
          expect(find.text(days == 0 ? 'Pay 1 Stardust' : '1 day for 1 Stardust'), findsOneWidget);
        }
      });
    }

    testWidgets('the owner can reach the pricing panel from My access', (tester) async {
      await show(tester, MyAccessLink(circle: circle));
      await tap(tester, 'circle-pass-link');
      expect(find.byType(MemberPassPage), findsOneWidget);
      await press(tester, 'Manage pricing');
      expect(find.byType(CircleSettingsPage, skipOffstage: false), findsOneWidget);
      expect(key('circle-paid-save'), findsOneWidget);
      expect(wallet.calls, isEmpty);
    });

    testWidgets('My access links to the complete passes list from a single circle or the home screen', (tester) async {
      asMember();
      await show(tester, MyAccessLink(circle: circle));
      await tap(tester, 'circle-pass-link');
      await press(tester, 'All passes and invites');
      expect(find.byType(MyAccessPage), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await show(tester, const MyAccessLink());
      await tap(tester, 'my-access');
      expect(find.byType(MyAccessPage), findsOneWidget);
      expect(wallet.calls, isEmpty);
    });

    testWidgets('a member without an account balance sees a check before any deposit', (tester) async {
      circles.signerOverride = KeysSigner(member);
      await show(tester, PaidCircleCard(circle: circle, reading: true));
      await tap(tester, 'paid-deposit-10');
      expect(find.text('Checking balance…'), findsOneWidget);
      expect(wallet.calls, isEmpty);
      await show(tester, PaidCircleCard(circle: circle, reading: true, leaving: true));
      expect(find.text('Adding posts cancels your balance return.'), findsWidgets);
    });

    testWidgets('restricted builds explain why purchasing and posting are unavailable', (tester) async {
      circles.signerOverride = KeysSigner(member);
      StoreBuild.testAs(true);
      await show(
        tester,
        Column(
          children: [
            PaidCircleCard(circle: circle, reading: false),
            PaidCircleCard(circle: circle, reading: true),
          ],
        ),
      );
      expect(find.text('You do not have access to this circle.'), findsOneWidget);
      expect(find.text('You do not have permission to post here.'), findsOneWidget);
      expect(wallet.calls, isEmpty);
    });
  });
}
