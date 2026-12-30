import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/paid_circle.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/store_build.dart';
import 'package:ghost_messaging/ui/circles/circle_device.dart';
import 'package:ghost_messaging/ui/circles/circle_invite_card.dart';
import 'package:ghost_messaging/ui/circles/circle_paid.dart';
import 'package:ghost_messaging/ui/circles/new_circle.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/ui/circles/circle_screen.dart' show CircleScreen;
import 'package:ghost_messaging/ui/circles/circle_settings.dart';
import 'package:ghost_messaging/ui/wallet/wallet_screen.dart' show WalletScreen;
import 'package:ghost_messaging/voice/voice.dart' show SpaceKind;
import 'package:ghost_messaging/wallet/chains.dart' show OwnChain, WalletAsset;
import 'package:ghost_messaging/wallet/own_wallet.dart' show OwnWallet;
import 'package:ghost_messaging/wallet/wallet.dart';

import '../support/circle_widgets.dart';
import '../support/listed_friends.dart';
import '../support/circle_records.dart';
import '../support/list_harness.dart';
import '../support/pass_chain.dart';
import '../support/still_clock.dart';
import '../support/wallet_harness.dart' show ownWallet;

class _MissingAddress extends Fake implements OwnWallet {
  @override
  String get address => '';
}

class _IncompleteWallet extends Fake implements Wallet {
  @override
  final OwnWallet own = _MissingAddress();
}

class _RestrictedDevice extends CircleDevice {
  const _RestrictedDevice();
  @override
  bool get restrictPayments => true;
}

class _NoContract extends CircleDevice {
  const _NoContract();
  @override
  bool get restrictPayments => false;
  @override
  bool get paidCircles => false;
}

/// A device that loses its original wallet once the terms have been published.
class _LostAfterPublication extends NewCirclePricing {
  @override
  String? get wallet => Circles.instance.all.any((c) => c.name == 'Night Owls' && c.manifest.pay != null) ? null : super.wallet;
}

void main() {
  final owner = NetKeys.generate(), member = NetKeys.generate();
  final public = NetCrypto.hex(owner.public);
  final unit = BigInt.from(10).pow(18);
  final priorWallet = Wallet.instance;
  final circles = Circles.instance;
  const now = 1800000000;
  late PassChain chain;
  late PassWallet wallet;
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

  Future<void> press(WidgetTester tester, String label) async {
    final button = find.text(label).last;
    await tester.ensureVisible(button);
    await settle(tester);
    await tester.tap(button);
    await settle(tester);
  }

  /// Says no to what the wallet shows.
  Future<void> decline(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('You said no. Nothing was sent.'), findsOneWidget);
  }

  Future<void> enter(WidgetTester tester, String id, String value) async {
    await tester.enterText(find.descendant(of: key('circle-paid-$id'), matching: find.byType(EditableText)), value);
    await settle(tester);
  }

  /// The member's device, by what the chain says of them.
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
    chain
      ..paid(terms, member.id, until)
      ..putIn(terms, member.id, wallet.own!.address, terms.postPrice * BigInt.from(remaining))
      ..asks(terms, postPrice: postPrice);
  }

  Widget composer({bool news = false}) => CircleChatAccess(
    circles: circles,
    channel: circle.channelOf(news ? circle.spaces.last : circle.spaces.first),
    composer: (_) => const Text('Write a reply'),
  );

  Future<void> begin(WidgetTester tester) async {
    ListPhone(const []).install();
    final seat = pumpedCore(DateTime.fromMillisecondsSinceEpoch(now * 1000));
    chain = PassChain(now: () => seat.now().millisecondsSinceEpoch ~/ 1000);
    wallet = PassWallet(seat, chain, 7);
    Wallet.instance = wallet;
    await wallet.load();
    final address = wallet.own!.address;
    chain
      ..payer = PassChain.address(address)
      ..balances[address.toLowerCase()] = unit;
    circles
      ..seat = seat
      ..signerOverride = KeysSigner(owner);
    terms = CirclePay.make(owner: address, price: unit * BigInt.two, days: 30, postPrice: unit ~/ BigInt.from(4)).signedBy(owner);
    circle = Circle(
      seed: 'c4' * 32,
      owner: public,
      manifest: CircleManifest(owner: public, name: 'Studio', version: 1, extra: {'pay': jsonDecode(terms.text)}),
    );
    circle = circle.copyWith(manifest: await circle.manifest.signedBy(owner.id, owner.public, (b) async => NetCrypto.sign(owner, b)));
    expect(circle.manifest.pay, isNotNull);
    circles.all = [circle];
  }

  void testPaid(String name, Future<void> Function(WidgetTester tester) body) => testCircleWidgets(name, (tester) async {
    await begin(tester);
    await body(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });
  tearDown(() async {
    StoreBuild.testAs(null);
    circles.signerOverride = null;
    await circles.clear();
    Wallet.instance = priorWallet;
    await wallet.shut();
    wallet.dispose();
  });

  testPaid('a circle that names another contract cannot offer approval', (tester) async {
    final other = CirclePay.read(jsonEncode({...jsonDecode(terms.text) as Map, 'a': '0x${'9' * 40}'}..remove('g')))!;
    circle = circle.copyWith(manifest: circle.manifest.next(extra: {'pay': jsonDecode(other.signedBy(owner).text)}));
    asMember();
    await show(tester, PaidCircleCard(circle: circle, reading: false));
    expect(key('paid-circle-card'), findsNothing);
    expect(chain.sent, isEmpty);
  });

  testPaid('a post-only circle returns from wallet setup and refuses a lost address before creation', (tester) async {
    wallet.connected = false;
    await pumpScreen(
      tester,
      await loadSheet(tester),
      NewCircleScreen(buddies: Buddies(ListedFriends()), contacts: () async => const []),
      AppState(),
      size: const Size(1080, 1100),
    );
    await tester.enterText(find.byType(EditableText).first, 'Poetry');
    await settle(tester);
    await tap(tester, 'circle-make');
    await tap(tester, 'new-circle-posting');
    await tester.enterText(find.descendant(of: key('new-circle-post'), matching: find.byType(EditableText)), '1');
    await settle(tester);
    await tap(tester, 'new-circle-wallet');
    expect(find.byType(WalletScreen), findsOneWidget);
    wallet.connected = true;
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(key('new-circle-wallet'), findsNothing);
    await tap(tester, 'circle-make');
    await tap(tester, 'circle-make');
    expect(find.textContaining('Free to read'), findsWidgets);
    wallet.connected = false;
    await tap(tester, 'circle-make');
    expect(find.text('Check the wallet address.'), findsOneWidget);
    expect(chain.sent, isEmpty);
    expect(circles.all.where((c) => c.name == 'Poetry'), isEmpty);
  });

  testPaid('a device that restricts payments offers neither purchase nor pricing controls', (tester) async {
    const phone = _RestrictedDevice();
    await show(tester, CirclePaidSection(circle: circle, device: phone));
    expect(find.textContaining('Make a circle paid from Uplink'), findsOneWidget);
    asMember();
    await show(tester, PaidCircleCard(circle: circle, reading: false, device: phone));
    expect(find.textContaining('Pay for this circle from Uplink'), findsOneWidget);
    expect(key('paid-buy-1'), findsNothing);
    expect(chain.sent, isEmpty);
  });

  testPaid('a network without a contract explains to owners and members why they cannot transact', (tester) async {
    const device = _NoContract();
    await show(tester, CirclePaidSection(circle: circle, device: device));
    expect(find.text('Paid circles open once their contract is on ${OwnChain.chain.name}.'), findsOneWidget);
    expect(key('circle-paid-save'), findsNothing);
    asMember();
    await show(tester, PaidCircleCard(circle: circle, reading: false, device: device));
    expect(find.text("Paying isn't open on this network yet."), findsOneWidget);
    expect(key('paid-buy-1'), findsNothing);
    expect(chain.sent, isEmpty);
  });

  testPaid('the owner sees separate blend access and no charge on ordinary spaces', (tester) async {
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
    expect(chain.sent, isEmpty);
  });

  testPaid('a wallet without a receive address cannot produce terms to review', (tester) async {
    await show(tester, CirclePaidSection(circle: circle));
    await enter(tester, 'price', '3');
    Wallet.instance = _IncompleteWallet();
    await tap(tester, 'circle-paid-save');
    expect(find.text('Check the price and duration.'), findsOneWidget);
    expect(find.text('Save prices'), findsNothing);
    expect(find.textContaining('New terms ·'), findsNothing);
    expect(chain.sent, isEmpty);
  });

  testPaid('the owner sees an unverified terms warning instead of a price', (tester) async {
    circle = circle.copyWith(
      manifest: circle.manifest.next(extra: {
        'pay': {...jsonDecode(terms.text) as Map, 'd': 2},
      }),
    );
    circles.all = [circle];
    await show(tester, CirclePaidSection(circle: circle));
    expect(find.text('Access terms could not be verified.'), findsOneWidget);
    expect(find.textContaining('Now: 2 Stardust'), findsNothing);
    expect(chain.sent, isEmpty);
  });

  testPaid('owners can change access mode, invalid prices and periods never reach approval', (tester) async {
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
    expect(chain.sent, isEmpty);
    await enter(tester, 'post', '0.25');
    await tap(tester, 'circle-paid-save');
    expect(chain.sent, isEmpty);
    await press(tester, 'Save prices');
    expect(find.textContaining("Set Studio's price on the network"), findsOneWidget);
    await decline(tester);
    await tap(tester, 'circle-paid-free');
    await press(tester, 'Make it free again');
    await decline(tester);
    expect(chain.sent, isEmpty);
    expect(circles.bySeed(circle.seed)!.manifest.pay!.tag, terms.tag);
  });

  testPaid('a missing wallet or owner role cannot change the prices', (tester) async {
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
    expect(chain.sent, isEmpty);
  });

  for (final reading in [false, true]) {
    testPaid(reading ? 'post balance offers the displayed number of posts' : 'one, three and twelve periods cost the displayed amount', (tester) async {
      circles.signerOverride = KeysSigner(member);
      chain.asks(terms);
      await circles.paid.refresh(terms, member.id, wallet.own!.address);
      await show(tester, PaidCircleCard(circle: circle, reading: reading));
      final prefix = reading ? 'paid-deposit' : 'paid-buy';
      for (final n in reading ? [10, 50, 200] : [1, 3, 12]) {
        expect(key('$prefix-$n'), findsOneWidget);
      }
      final n = reading ? 50 : 3;
      final cost = (reading ? terms.postPrice : terms.price) * BigInt.from(n);
      expect(find.text(reading ? '50 posts for 12.5 Stardust' : '90 days for 6 Stardust'), findsOneWidget);
      await tap(tester, '$prefix-$n');
      final whole = WalletAsset.stardust.amount(cost);
      expect(find.text('Allow paying $whole for Studio?'), findsOneWidget);
      await decline(tester);
      expect(chain.sent, isEmpty);
      await tap(tester, '$prefix-$n');
      await press(tester, 'Approve');
      expect(find.text('Pay $whole for Studio?'), findsOneWidget);
      expect((chain.sent.single.name, chain.sent.single.to), ('approve', stardustContract));
      expect(chain.sent.single.words, [PassChain.address(passContract), cost]);
      await press(tester, 'Approve');
      expect(chain.sent, hasLength(2));
      expect((chain.sent.last.name, chain.sent.last.to), (reading ? 'deposit' : 'buy', passContract));
      final who = [PassChain.address(terms.owner), PassChain.address(terms.tag), PassChain.member(terms, member.id)];
      expect(chain.sent.last.words, [...who, if (!reading) ...[BigInt.from(n), BigInt.from(terms.periodDays)], cost]);
      expect(find.textContaining('Payment submitted.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
      expect(find.text('Access updated.'), findsOneWidget);
    });
  }

  testPaid('invites distinguish signed prices, a link awaiting terms, free access and a store build', (tester) async {
    circles.signerOverride = KeysSigner(member);
    Widget invite(Circle c) => CircleInviteCard(invite: CircleInvite(c, 'Rae', DateTime.now()), onJoin: () {}, onLater: () {});
    const cost = '30 days for 2 Stardust · 0.25 Stardust a post';
    await show(tester, invite(circle));
    expect(find.text(cost), findsOneWidget);
    expect(find.textContaining('Joining does not spend Stardust.'), findsOneWidget);
    expect(chain.asked, isEmpty);
    expect(chain.read, isEmpty);
    await show(tester, invite(Circle.fromLink(circle.link)!));
    expect(find.text('Access terms will appear after you join.'), findsOneWidget);
    circles.signerOverride = KeysSigner(owner);
    await show(tester, invite(circle));
    expect(find.text('You have free access'), findsOneWidget);
    StoreBuild.testAs(true);
    circles.signerOverride = KeysSigner(member);
    await show(tester, invite(circle));
    expect(find.textContaining('Stardust'), findsNothing);
    expect(chain.sent, isEmpty);
  });

  testPaid('pending invites can be saved and dismissed from My access on a narrow phone', (tester) async {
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
    expect(chain.sent, isEmpty);
  });

  testPaid('every paid receipt updates the composer, including the last post, while announcements stay free', (tester) async {
    asMember();
    await show(tester, composer());
    expect(find.text('3 days left · 0.25 Stardust a post · 2 posts left'), findsOneWidget);
    expect(find.text('Write a reply'), findsOneWidget);
    for (final id in ['first', 'last']) {
      expect(await circles.paid.stamp(circle.seed, id), isNotNull);
      await settle(tester);
      expect(find.textContaining(id == 'first' ? '1 post left' : '0 posts left'), findsOneWidget);
    }
    expect(find.text('Write a reply'), findsNothing);
    await show(tester, composer(news: true));
    expect(find.textContaining('Announcement replies are free.'), findsOneWidget);
    expect(find.text('Write a reply'), findsOneWidget);
    expect(chain.sent, isEmpty);
  });

  testPaid('expired access, a lifetime pass and store restrictions change the composer without a payment', (tester) async {
    asMember(until: now - 1);
    await show(tester, composer());
    expect(find.text('Pass expired'), findsOneWidget);
    expect(find.text('Write a reply'), findsNothing);
    StoreBuild.testAs(true);
    await show(tester, composer());
    expect(key('circle-access-indicator'), findsNothing);
    expect(find.text('You do not have access to this circle.'), findsOneWidget);
    StoreBuild.testAs(false);
    chain.paid(terms, member.id, -1);
    await circles.paid.refresh(terms, member.id, null);
    await settle(tester);
    expect(find.textContaining('Lifetime pass'), findsOneWidget);
    expect(find.text('Write a reply'), findsOneWidget);
    expect(chain.sent, isEmpty);
  });

  testPaid('My access filters expiring passes and opens extensions and top-ups together on a phone', (tester) async {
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
    expect(chain.sent, isEmpty);
  });

  for (final known in [true, false]) {
    testPaid('member pass shows the selected wallet with ${known ? 'a balance' : 'no estimate'} and never spends', (tester) async {
      asMember();
      chain
        ..quiet = !known
        ..tokens[stardustContract] = {wallet.own!.address.toLowerCase(): unit * BigInt.from(7)};
      await pumpScreen(tester, await loadSheet(tester), MemberPassPage(seed: circle.seed), AppState(), size: const Size(390, 844));
      await settle(tester);
      expect(find.text('Uplink wallet'), findsOneWidget);
      expect(find.textContaining('Stardust available'), known ? findsOneWidget : findsNothing);
      if (known) expect(find.text('7 Stardust available'), findsOneWidget);
      expect(chain.sent, isEmpty);
    });
  }

  testPaid('an offline pass stays unknown and offers a retry rather than a second purchase', (tester) async {
    asMember();
    chain.down = true;
    await pumpScreen(tester, await loadSheet(tester), MemberPassPage(seed: circle.seed), AppState());
    expect(find.text('Checking pass…'), findsWidgets);
    expect(key('paid-buy-1'), findsNothing);
    await tester.tap(find.text('Refresh access'));
    await settle(tester);
    expect(find.textContaining('Could not check access'), findsOneWidget);
    expect(chain.sent, isEmpty);
  });

  testPaid('unverified terms never offer a purchase and a changed post price never offers a send', (tester) async {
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
          'pay': {...jsonDecode(terms.text) as Map, 'd': 2},
        },
      ),
    );
    circles.all = [circle];
    await show(tester, CircleInviteTerms(invite: CircleInvite(circle, 'Rae', DateTime.now())));
    expect(find.text('Access terms could not be verified.'), findsOneWidget);
    expect(chain.sent, isEmpty);
  });

  testPaid('a free exception removes the cost and leaves the composer available with no wallet', (tester) async {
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
    expect(chain.sent, isEmpty);
  });

  testPaid('preview follows the draft, cancellation and discard leave saved prices alone', (tester) async {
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
    expect(chain.sent, isEmpty);
  });

  testPaid('a post balance distinguishes open, cooling down and claimable amounts', (tester) async {
    circles.signerOverride = KeysSigner(member);
    Future<void> put(int leavingAt) {
      chain.putIn(terms, member.id, wallet.own!.address, unit * BigInt.from(8), collected: unit, leavingAt: leavingAt);
      return circles.paid.refresh(terms, member.id, wallet.own!.address);
    }

    await put(0);
    await show(tester, const PostBalancesSection());
    expect(find.textContaining('7 Stardust left'), findsOneWidget);
    await tap(tester, 'wallet-post-balance-c4c4c4c4');
    expect(find.text('Ask for your balance in Studio back?'), findsOneWidget);
    await decline(tester);
    expect(chain.sent, isEmpty);
    await tap(tester, 'wallet-post-balance-c4c4c4c4');
    await press(tester, 'Approve');
    expect(chain.sentNames, ['leave']);
    expect(find.textContaining('Asked. The rest is yours'), findsOneWidget);
    // The chain has it, and a week is waited for.
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(find.textContaining('in 7 days'), findsOneWidget);
    for (final days in [3, 1, 0]) {
      await put(now + days * 86400);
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
    expect(find.text('Take your balance in Studio back?'), findsOneWidget);
    await press(tester, 'Approve');
    expect(chain.sentNames, ['leave', 'withdraw']);
    expect(find.textContaining('Taken back.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(key('wallet-post-balance-c4c4c4c4'), findsNothing);
  });

  group('circle pricing actions', () {
    Future<void> saved(WidgetTester tester, bool Function(CircleManifest) check) async {
      for (var i = 0; i < 100 && !check(circles.bySeed(circle.seed)!.manifest); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 25));
      }
      await settle(tester);
      expect(check(circles.bySeed(circle.seed)!.manifest), isTrue);
    }

    void offer(int days, {bool postsOnly = false}) {
      terms = CirclePay.make(
        owner: terms.owner,
        tag: terms.tag,
        price: postsOnly ? BigInt.zero : unit,
        days: days,
        postPrice: postsOnly ? terms.postPrice : BigInt.zero,
      ).signedBy(owner);
      circle = circle.copyWith(manifest: circle.manifest.next(extra: circle.manifest.withPay(terms)));
      circles.all = [circle];
    }

    testPaid('a pass needs separate confirmations for the allowance and payment', (tester) async {
      asMember(until: 0);
      await show(tester, PaidCircleCard(circle: circle, reading: false));
      await tap(tester, 'paid-buy-1');
      expect(find.textContaining('Allow paying'), findsOneWidget);
      expect(chain.sent, isEmpty);
      await press(tester, 'Approve');
      expect(find.textContaining('Pay 2'), findsWidgets);
      expect(chain.sentNames, ['approve']);
      await press(tester, 'Approve');
      expect(chain.sentNames, ['approve', 'buy']);
      expect(find.textContaining('Payment submitted'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
    });

    testPaid('leaving during the final payment confirmation cannot submit the payment', (tester) async {
      asMember(until: 0);
      await show(tester, PaidCircleCard(circle: circle, reading: false));
      await tap(tester, 'paid-buy-1');
      await press(tester, 'Approve');
      expect(find.textContaining('Pay 2'), findsWidgets);
      circles.all = [];
      await press(tester, 'Approve');
      expect(chain.sentNames, ['approve']);
      expect(find.textContaining('Access changed'), findsOneWidget);
    });

    testPaid('the owner losing authority during the final network price confirmation cancels publication', (tester) async {
      await show(tester, CirclePaidSection(circle: circle));
      await enter(tester, 'price', '4');
      await tap(tester, 'circle-paid-save');
      await press(tester, 'Save prices');
      expect(find.textContaining("Set Studio's price on the network"), findsOneWidget);
      circles.signerOverride = KeysSigner(member);
      await press(tester, 'Approve');
      expect(chain.sent, isEmpty);
      expect(circles.bySeed(circle.seed)!.manifest.pay, terms);
      expect(find.textContaining('Access changed'), findsOneWidget);
    });

    testPaid('a payment quote arriving after its screen closed cannot open a dialog or submit', (tester) async {
      asMember(until: 0);
      await show(tester, PaidCircleCard(circle: circle, reading: false));
      final answers = chain.holds = Completer<void>();
      await tap(tester, 'paid-buy-1');
      expect(find.textContaining('Allow paying'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      answers.complete();
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(chain.sent, isEmpty);
    });

    testPaid('a member can decline returning the post balance at final review', (tester) async {
      asMember();
      await show(tester, const PostBalancesSection());
      await tap(tester, 'wallet-post-balance-c4c4c4c4');
      expect(find.textContaining('Ask for your balance in Studio back'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(chain.sent, isEmpty);
      expect(find.text('You said no. Nothing was sent.'), findsOneWidget);
    });

    testPaid('wallet setup opens from owner pricing and member pass details without submitting any changes', (tester) async {
      final sheet = await loadSheet(tester);
      asMember(until: 0);
      circles.signerOverride = KeysSigner(owner);
      wallet.connected = false;
      await show(tester, CirclePaidSection(circle: circle));
      await press(tester, 'Set up your Uplink wallet');
      expect(find.byType(WalletScreen), findsOneWidget);
      await tester.binding.handlePopRoute();
      await settle(tester);
      circles.signerOverride = KeysSigner(member);
      await pumpScreen(tester, sheet, MemberPassPage(seed: circle.seed), AppState());
      await press(tester, 'Set up your Uplink wallet');
      expect(find.byType(WalletScreen), findsOneWidget);
      expect(chain.sent, isEmpty);
    });

    testPaid('an account balance links to the wallet without spending', (tester) async {
      asMember();
      await pumpScreen(tester, await loadSheet(tester), MemberPassPage(seed: circle.seed), AppState());
      await press(tester, 'Uplink wallet');
      expect(find.byType(WalletScreen), findsOneWidget);
      expect(chain.sent, isEmpty);
    });

    testPaid('joining from My access dismisses the invite and opens that circle', (tester) async {
      asMember();
      final other = Circle(seed: 'b2' * 32, owner: circle.owner, manifest: circle.manifest);
      circles.offer(other, from: 'Maya');
      await show(tester, const MyAccessLink());
      await tap(tester, 'my-access');
      await tap(tester, 'access-filter-invites');
      await tap(tester, 'circle-invite-join-${other.seed}');
      expect(circles.invites, isEmpty);
      expect(tester.widget<CircleScreen>(find.byType(CircleScreen)).seed, other.seed);
      expect(chain.sent, isEmpty);
    });

    testPaid('a successful refresh reads the terms, the current pass and the posting balance', (tester) async {
      asMember();
      chain.down = true;
      await pumpScreen(tester, await loadSheet(tester), MemberPassPage(seed: circle.seed), AppState(), size: const Size(450, 1400));
      expect(chain.read, isEmpty);
      chain.down = false;
      await press(tester, 'Refresh access');
      final who = [PassChain.address(terms.owner), PassChain.address(terms.tag), PassChain.member(terms, member.id)];
      Matcher call(String name, List<BigInt> words) => predicate<PassCall>((it) => it.name == name && it.to == passContract && listEquals(it.words, words), name);
      expect(chain.read, contains(call('termsOf', who.sublist(0, 2))));
      expect(chain.read, contains(call('accessUntil', who)));
      expect(chain.read, contains(call('accountOf', [...who, chain.payer])));
      expect(find.textContaining('3 days left'), findsWidgets);
      expect(chain.sent, isEmpty);
    });

    testPaid('a permitted composer remains writable on a restricted build and an unbilled space offers management', (tester) async {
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
      expect(chain.sent, isEmpty);
    });

    testPaid('archived testnet terms are visible but cannot be accepted on mainnet', (tester) async {
      final prior = CirclePay.read(jsonEncode({
        'o': terms.owner,
        't': terms.tag,
        'c': 10143,
        'a': '0x0756914Af1A02F5bfaC391eAEDeCE4d1C57EFF05',
        'p': '${terms.price}',
        'd': 30,
        'pp': '0',
      }))!.signedBy(owner);
      final manifest = CircleManifest(owner: public, name: 'Studio', version: 2, extra: {'pay': jsonDecode(prior.text)});
      circle = circle.copyWith(manifest: await manifest.signedBy(owner.id, owner.public, (b) async => NetCrypto.sign(owner, b)));
      circles.all = [circle];
      expect(circle.manifest.payBroken, isFalse);
      expect(circle.manifest.pay?.here, isFalse);
      await show(tester, CirclePaidSection(circle: circle));
      expect(find.textContaining('These prices are archived.', findRichText: true), findsOneWidget);
      expect(chain.sent, isEmpty);
    });

    testPaid('a stale paid circle cannot be priced a second time', (tester) async {
      await show(tester, const Text('Studio'));
      await expectLater(
        NewCirclePricing().confirm(tester.element(find.text('Studio')), circle, terms, terms.owner),
        throwsA(isA<WalletError>().having((e) => e.message, 'reason', 'Access changed. Review the current terms.')),
      );
      expect(chain.sent, isEmpty);
    });

    for (final lost in [false, true]) {
      testPaid(lost ? 'a wallet change after publication stops all invitations' : 'new paid circle waits for approval and sends one signed invite on retry', (tester) async {
        final friends = Buddies(ListedFriends())..all = const [Buddy(id: 'maya', username: 'maya', name: 'Maya', key: 'key')];
        final shared = <Circle>[];
        await pumpScreen(
          tester,
          await loadSheet(tester),
          NewCircleScreen(
            pricing: lost ? _LostAfterPublication() : null,
            buddies: friends,
            contacts: () async => const [],
            share: (circle, people) async {
              shared.add(circle);
              expect(people.single.id, 'maya');
              return [];
            },
          ),
          AppState(),
          size: const Size(1080, 900),
        );
        await tester.enterText(find.byType(EditableText).first, 'Night Owls');
        await settle(tester);
        await tap(tester, 'circle-make');
        await press(tester, 'Paid');
        Future<void> fill(String id, String words) async {
          await tester.enterText(find.descendant(of: key('new-circle-$id'), matching: find.byType(EditableText)), words);
          await settle(tester);
        }
        await fill('price', '25');
        await fill('days', '3651');
        expect(find.text('Say how many days a payment buys, 1 to 3650.'), findsOneWidget);
        await tap(tester, 'new-circle-lifetime');
        expect(key('new-circle-days'), findsNothing);
        await tap(tester, 'new-circle-period');
        await fill('days', '30');
        await tap(tester, 'new-circle-posting');
        await fill('post', '0.25');
        await tap(tester, 'circle-make');
        await tap(tester, 'new-circle-friend-maya');
        await tap(tester, 'circle-make');
        expect(shared, isEmpty);
        expect(chain.sent, isEmpty);
        await tap(tester, 'circle-make');
        Future<void> until(bool Function() ready) async {
          for (var i = 0; i < 180 && !ready(); i++) {
            await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
            await tester.pump(const Duration(milliseconds: 25));
          }
          await settle(tester);
          expect(ready(), isTrue);
        }
        await until(() => find.text('Approve').evaluate().isNotEmpty);
        expect(shared, isEmpty);
        expect(circles.all.where((c) => c.name == 'Night Owls'), hasLength(1));
        await decline(tester);
        expect(chain.sent, isEmpty);
        expect(shared, isEmpty);
        await tap(tester, 'circle-make');
        await until(() => find.text('Approve').evaluate().isNotEmpty);
        await press(tester, 'Approve');
        if (lost) {
          await until(() => find.text('Access changed. Review the current terms.').evaluate().isNotEmpty);
          expect(shared, isEmpty);
          expect(chain.sentNames, ['setTerms']);
          return;
        }
        await until(() => shared.isNotEmpty);
        expect(circles.all.where((c) => c.name == 'Night Owls'), hasLength(1));
        final signed = shared.single.manifest;
        expect(signed.isSigned, isTrue);
        expect((signed.pay?.price, signed.pay?.periodDays, signed.pay?.postPrice), (unit * BigInt.from(25), 30, unit ~/ BigInt.from(4)));
        expect(chain.sentNames, ['setTerms']);
      });
    }

    testPaid('owner reviews a price change, publishes the updated terms and can return to free access', (tester) async {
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
      expect(chain.sent, isEmpty);
      await press(tester, 'Save prices');
      await press(tester, 'Approve');
      await saved(tester, (m) => m.pay?.price == unit * BigInt.from(4));
      expect(find.text('Access updated.'), findsOneWidget);
      BigInt payee(PassCall call) => call.words[1];
      expect((chain.sent.single.name, payee(chain.sent.single)), ('setTerms', chain.payer));
      expect(chain.sent.single.words, [PassChain.address(terms.tag), chain.payer, unit * BigInt.from(4), BigInt.from(30), terms.postPrice]);
      await tap(tester, 'circle-paid-free');
      await press(tester, 'Make it free again');
      await press(tester, 'Approve');
      await saved(tester, (m) => m.pay == null);
      expect((chain.sent.last.name, payee(chain.sent.last)), ('setTerms', BigInt.zero));
      expect(find.text('It is free again.'), findsOneWidget);
    });

    testPaid('free guest access is reviewed per member and never requests a payment', (tester) async {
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
      expect(chain.sent, isEmpty);
    });

    testPaid('losing the owner role during review cancels a guest access change', (tester) async {
      circles.noteSeen(circle, {member.id: 'Kai'});
      await show(tester, CirclePaidSection(circle: circle));
      await tap(tester, 'circle-paid-comp-${member.id}');
      circles.signerOverride = KeysSigner(member);
      await press(tester, 'Give free access');
      expect(find.text('Access changed. Review the current terms.'), findsOneWidget);
      expect(circles.bySeed(circle.seed)!.manifest.comped, isEmpty);
      expect(chain.sent, isEmpty);
    });

    testPaid('a draft without a signed circle manifest cannot submit a wallet change', (tester) async {
      circle = circle.copyWith(
        manifest: CircleManifest(owner: public, name: 'Studio', version: 1, extra: {'pay': jsonDecode(terms.text)}),
      );
      circles.all = [circle];
      await show(tester, CirclePaidSection(circle: circle));
      await enter(tester, 'price', '4');
      await tap(tester, 'circle-paid-save');
      await press(tester, 'Save prices');
      expect(chain.sent, isEmpty);
      expect(find.textContaining('Review the current terms'), findsOneWidget);
      expect(circles.bySeed(circle.seed)!.manifest.pay, terms);
    });

    testPaid('losing the wallet after reviewing prices never submits a change', (tester) async {
      await show(tester, CirclePaidSection(circle: circle));
      await enter(tester, 'price', '3');
      await tap(tester, 'circle-paid-save');
      wallet.connected = false;
      await press(tester, 'Save prices');
      wallet.connected = true;
      expect(circles.bySeed(circle.seed)!.manifest.pay, terms);
      expect(chain.sent, isEmpty);
    });

    testPaid('collecting a receipt preserves a later one that arrived during approval', (tester) async {
      final payer = ownWallet(11);
      addTearDown(payer.forget);
      chain.putIn(terms, member.id, payer.address, unit * BigInt.from(10));
      Future<void> receive(int n) async =>
          expect(await circles.paid.pays(circle.seed, member.id, 'story-$n', receiptOf(terms, member.id, payer, unit * BigInt.from(n), post: 'story-$n')), isTrue);

      await receive(2);
      circles.noteSeen(circle, {member.id: 'Kai'});
      await show(tester, CirclePaidSection(circle: circle));
      expect(find.text('Up to 2 Stardust in all'), findsOneWidget);
      final collect = 'circle-paid-collect-${member.id}-${payer.address}';
      await tap(tester, collect);
      expect(find.text('Collect for posts in Studio?'), findsOneWidget);
      await decline(tester);
      expect(circles.paid.toCollect(terms), hasLength(1));
      await tap(tester, collect);
      await receive(4);
      await press(tester, 'Approve');
      expect((chain.sent.single.name, chain.sent.single.words[4]), ('collect', unit * BigInt.two));
      expect(circles.paid.toCollect(terms).single.total, '${unit * BigInt.from(4)}');
      expect(find.text('Up to 4 Stardust in all'), findsOneWidget);
      await tap(tester, collect);
      await press(tester, 'Approve');
      expect((chain.sent.last.name, chain.sent.last.words[4]), ('collect', unit * BigInt.from(4)));
      expect(circles.paid.toCollect(terms), isEmpty);
      expect(find.text('Nothing to collect yet.'), findsOneWidget);
    });

    testPaid('price and membership changes between allowance and payment abort the second request', (tester) async {
      asMember(until: 0);
      await show(tester, PaidCircleCard(circle: circle, reading: false));
      await tap(tester, 'paid-buy-1');
      final answers = chain.holds = Completer<void>();
      await press(tester, 'Approve');
      circles.all = [];
      answers.complete();
      await settle(tester);
      expect(find.text('Access changed. Review the current terms.'), findsOneWidget);
      expect(chain.sentNames, ['approve']);
    });

    for (final (days, label) in [(1, '1 Stardust a day'), (0, '1 Stardust, for life'), (-1, 'Free to read')]) {
      testPaid('an invite previews "$label" before any wallet interaction', (tester) async {
        offer(days.clamp(0, 1), postsOnly: days < 0);
        expect(payWords(terms), days < 0 ? '0.25 Stardust a post' : label);
        circles.signerOverride = KeysSigner(member);
        await show(tester, CircleInviteTerms(invite: CircleInvite(circle, 'Kai', DateTime.now())));
        expect(find.textContaining(label), findsOneWidget);
        expect(chain.sent, isEmpty);
        expect(chain.asked, isEmpty);
        expect(chain.read, isEmpty);
        if (days >= 0) {
          await show(tester, PaidCircleCard(circle: circle, reading: false));
          expect(find.text(days == 0 ? 'Pay 1 Stardust' : '1 day for 1 Stardust'), findsOneWidget);
        }
      });
    }

    testPaid('the owner can reach the pricing panel from My access', (tester) async {
      await show(tester, MyAccessLink(circle: circle));
      await tap(tester, 'circle-pass-link');
      expect(find.byType(MemberPassPage), findsOneWidget);
      await press(tester, 'Manage pricing');
      expect(find.byType(CircleSettingsPage, skipOffstage: false), findsOneWidget);
      expect(key('circle-paid-save'), findsOneWidget);
      expect(chain.sent, isEmpty);
    });

    testPaid('My access links to the complete passes list from a single circle or the home screen', (tester) async {
      asMember();
      await show(tester, MyAccessLink(circle: circle));
      await tap(tester, 'circle-pass-link');
      await press(tester, 'All passes and invites');
      expect(find.byType(MyAccessPage), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await show(tester, const MyAccessLink());
      await tap(tester, 'my-access');
      expect(find.byType(MyAccessPage), findsOneWidget);
      expect(chain.sent, isEmpty);
    });

    testPaid('a member without an account balance sees a check before any deposit', (tester) async {
      circles.signerOverride = KeysSigner(member);
      await show(tester, PaidCircleCard(circle: circle, reading: true));
      await tap(tester, 'paid-deposit-10');
      expect(find.text('Checking balance…'), findsOneWidget);
      expect(chain.sent, isEmpty);
      await show(tester, PaidCircleCard(circle: circle, reading: true, leaving: true));
      expect(find.text('Adding posts cancels your balance return.'), findsWidgets);
    });

    testPaid('restricted builds explain why purchasing and posting are unavailable', (tester) async {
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
      expect(chain.sent, isEmpty);
    });
  });
}
