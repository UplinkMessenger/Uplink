import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/stardust/stardust_v2.dart' show StardustSpendError;
import 'package:ghost_messaging/ui/people/collectible_names.dart';
import 'package:ghost_messaging/ui/common/username_spotlight.dart';
import 'package:ghost_messaging/ui/wallet/wallet_username_market.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/ledger_wallet.dart';
import 'package:ghost_messaging/wallet/own_wallet.dart';
import 'package:ghost_messaging/wallet/rpc.dart';
import 'package:ghost_messaging/wallet/username_book.dart';
import 'package:ghost_messaging/wallet/username_chain.dart';
import 'package:ghost_messaging/wallet/username_purchase.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/signer.dart';

import '../../support/list_harness.dart';

const _buyer = '0x1111111111111111111111111111111111111111';
const _peer = '0x2222222222222222222222222222222222222222';
final _hash = '0x${'f' * 64}';
final _mon = BigInt.from(10).pow(18);
final _fee = _mon ~/ BigInt.from(1000);

class _Identity extends Fake implements NetSigner {
  @override
  String get id => 'maya-id';
}

class _Address extends Fake implements OwnWallet {
  @override
  String get address => _buyer;
}

class _Wallet extends Wallet {
  bool locked = false;
  int wakes = 0;
  @override
  bool usingOwn = true;
  @override
  final own = _Address();
  @override
  core.WalletPeer get session => (topic: 'topic', name: 'Connected wallet', url: '', about: '', icon: '', opens: false);

  @override
  String addressOn(WalletChain chain) => _peer;

  @override
  Future<void> useOwn(bool yes) async {
    usingOwn = yes;
    notifyListeners();
  }

  @override
  Future<void> wake() async {
    wakes++;
    if (locked) throw StateError('Locked');
  }
}

/// No keys or signing operations. Only the callbacks normally issued by the
/// wallet run, including the distinct approval and confirmation steps.
class _Purchase extends Fake implements UsernamePurchase {
  _Purchase(this.checkout, this.allowed, this.buyer);

  final _Checkout checkout;
  @override
  final bool Function() allowed;
  @override
  final String buyer;
  @override
  final identity = _Identity();
  @override
  final chain = UsernameChain();
  @override
  bool get external => buyer != _buyer;

  @override
  Future<core.CollectibleView> ownership(String name) async =>
      (name: name, owner: checkout.owner, identity: checkout.linked, epoch: '1', revision: '1', offer: null);

  @override
  Future<String?> transact({
    required String name,
    required int? expires,
    required RegistrationApproval approve,
    required void Function(String) submitted,
  }) async {
    if (checkout.failure case final error?) throw error;
    final binding = expires == null;
    final accepted = await approve((
      action: binding ? 'bind' : 'mint',
      name: name,
      chain: 143,
      contract: UsernameChain.collection,
      wallet: buyer,
      other: null,
      price: null,
      currency: null,
      value: binding ? '0' : '$_mon',
      data: '',
      approvalData: null,
      deadline: checkout.expires ~/ 1000,
      identity: binding ? identity.id : null,
      clearsBinding: false,
      sale: null,
    ), checkout.fee);
    if (!accepted) return null;
    checkout.approved.add(binding ? 'link' : 'mint');
    submitted(_hash);
    await checkout.confirmation?.future;
    return _hash;
  }
}

class _Sponsor extends Fake implements SponsoredUsername {
  _Sponsor(this.name, this.expires);

  @override
  final String name;
  @override
  final int expires;
  @override
  String get buyer => _buyer;
  @override
  String get account => _Identity().id;
  @override
  SponsoredPin get pin => (helper: _peer, codeHash: _hash, linkGasCredit: '50000000000000000');
  @override
  bool eligible = true;
  @override
  bool submitted = false;
  @override
  String? hash;
  int polls = 0, payments = 0;
  bool? receipt = true;
  Object? failure;

  @override
  Future<bool> pay({
    required Future<bool> Function(core.SponsoredReview) approve,
    required Future<bool> Function(core.StardustApproval, BigInt) allow,
    required void Function(String) allowanceSent,
    required void Function() submitted,
  }) async {
    if (failure case final error?) throw error;
    final accepted = await allow((
      name: name,
      purpose: 'mint',
      helper: pin.helper,
      owner: buyer,
      amount: UsernameChain.stardustUnits.toString(),
      fees: (gas: '100000', most: '10000000000', nonce: '1', tip: '1000000000'),
    ), _fee);
    if (!accepted) return false;
    allowanceSent('0x${'a' * 64}');
    if (!await approve((
      name: name,
      buyer: buyer,
      helper: pin.helper,
      count: 5000,
      mode: 'mint',
      checkout: '',
      nonce: '1',
      purchase: '',
      deadline: expires ~/ 1000,
    ))) {
      return false;
    }
    payments++;
    this.submitted = true;
    submitted();
    return true;
  }

  @override
  Future<bool?> confirmation() async {
    polls++;
    hash = _hash;
    return receipt;
  }
}

class _Profile extends Fake with ChangeNotifier implements Me {
  @override
  final linkedNames = <String>[];
  @override
  String? username;
  @override
  String? freeUsername;

  final requests = <String>[];
  final expires = DateTime.now().millisecondsSinceEpoch + 300000;
  Completer<void>? lookup;
  bool indexed = false;
  int refreshes = 0;
  final remembered = <String?>[];
  @override
  String? displayAs;

  @override
  Future<String> moneyDirectory(String frame, String reply) async {
    final request = jsonDecode(frame) as Map;
    final op = request['op'] as String;
    requests.add(op);
    if (op == 'lookup') await lookup?.future;
    return jsonEncode({...request, 'ok': true, 'status': op == 'reserve' ? 'held' : 'available', if (op == 'reserve') 'expires': expires});
  }

  @override
  Future<bool> displayUsername({String? name, bool select = false}) async {
    if (!select) remembered.add(name);
    if (indexed && select) {
      displayAs = name;
      notifyListeners();
    }
    return indexed;
  }

  @override
  void askSouls() => refreshes++;
}

class _Checkout implements NativeNameCheckout {
  final wallet = _Wallet();
  final app = AppState()..setTheme('dark');
  @override
  final _Profile profile = _Profile();
  final approved = <String>[];
  final events = <(String, bool)>[];
  int get expires => profile.expires;
  bool connected = true, mismatch = false;
  String? owner, linked;
  Object? failure;
  Completer<void>? confirmation;
  BigInt? balance = _mon * BigInt.two;
  BigInt fee = _fee;
  _Sponsor? sponsor;
  @override
  bool sponsored = false;

  UsernameBook get book => UsernameBook(app, _Identity().id, _buyer);

  @override
  UsernamePurchase? Function(bool Function(), {LedgerSession? ledger}) get current =>
      (allowed, {ledger}) => !connected ? null : _Purchase(this, allowed, ledger?.address ?? (wallet.usingOwn ? _buyer : _peer));

  @override
  Future<SponsoredUsername?> Function(UsernamePurchase, String, int, {void Function()? onDifferentAllowance}) get offer =>
      (purchase, name, until, {onDifferentAllowance}) async {
        if (mismatch) {
          onDifferentAllowance?.call();
          return null;
        }
        return sponsor = _Sponsor(name, until);
      };

  Future<core.WebSaid> balanceRead(Uri server, String body) async {
    final request = jsonDecode(body) as Map;
    if (request['method'] != 'eth_getBalance' || balance == null) throw const FormatException();
    return (status: 200, body: utf8.encode(jsonEncode({'jsonrpc': '2.0', 'id': 1, 'result': '0x${balance!.toRadixString(16)}'})), passed: null);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Checkout f;

  setUp(() {
    ListPhone([]).install();
    final wallet = Wallet.instance, post = ChainRpc.post, direct = ChainRpc.straight, clock = AppCore.clock;
    f = _Checkout();
    Wallet.instance = f.wallet;
    ChainRpc.post = ChainRpc.straight = f.balanceRead;
    Account.instance.store = MemoryMeStore()..set('acct_address', _buyer);
    addTearDown(() {
      AppCore.clock = clock;
      Account.instance = null;
      Wallet.instance = wallet;
      ChainRpc.post = post;
      ChainRpc.straight = direct;
    });
  });

  Future<void> open(WidgetTester tester, {LedgerSession? ledger, UsernamePurchase? queue}) async {
    await pumpScreen(
      tester,
      await loadSheet(tester),
      CollectibleNamesPage(
        initialName: 'maya',
        checkout: f,
        ledger: ledger,
        queueOwner: queue,
        onMint: (name, confirmed) => f.events.add((name, confirmed)),
      ),
      f.app,
      theme: 'dark',
      size: const Size(460, 1040),
    );
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final action = find.text(label);
    expect(action, findsOneWidget, reason: label);
    await tester.ensureVisible(action);
    await tester.tap(action);
    await settle(tester);
  }

  Future<void> reserve(WidgetTester tester, {bool sponsored = false}) async {
    f.sponsored = sponsored;
    await open(tester);
    await tap(tester, 'Check availability');
    await tap(tester, 'Reserve for 10 minutes');
    if (sponsored && !f.mismatch) await tap(tester, '5,000 SDUST');
  }

  Future<void> order(WidgetTester tester, {bool sponsored = false}) async {
    await reserve(tester, sponsored: sponsored);
    await tap(tester, 'Continue to payment');
    expect(find.text('Mint your username'), findsOneWidget);
    expect(f.approved, isEmpty);
  }

  Future<void> sponsorReview(WidgetTester tester) async {
    await tap(tester, 'Review payment');
    expect(find.text('Allow 5,000 SDUST for @maya?'), findsOneWidget);
    await tap(tester, 'Sign approval');
    expect(find.text('Mint @maya?'), findsOneWidget);
    expect(f.sponsor!.payments, 0);
    await tap(tester, 'Sign and pay 5,000 SDUST');
  }

  testWidgets('Spotlight distinguishes typing, verified availability and changing the displayed name', (tester) async {
    f.profile
      ..username = 'robin'
      ..indexed = true
      ..linkedNames.addAll(['echo', 'ember']);
    await open(tester);
    UsernameField field() => tester.widget<UsernameField>(find.byKey(const ValueKey('reserve-name-field')));
    expect(field().available, isFalse);
    await tester.enterText(find.byType(EditableText), '@nova');
    await settle(tester);
    expect(find.text('4 / 20'), findsOneWidget);
    expect(f.profile.requests, isEmpty);
    await tap(tester, 'Check availability');
    expect(field().available, isTrue);
    await tester.enterText(find.byType(EditableText), 'nova2');
    await settle(tester);
    expect(field().available, isFalse);
    await tester.tap(find.byKey(const ValueKey('display-as-echo')));
    await settle(tester);
    expect(f.profile.displayAs, 'echo');
    expect(find.descendant(of: find.byKey(const ValueKey('display-as-echo')), matching: find.text('Currently displayed')), findsOneWidget);
    expect(f.profile.requests, ['lookup']);
    expect(f.profile.username, 'robin');
    expect(field().controller.text, 'nova2');
  });

  testWidgets('resume retries wallet setup and a queued name only checks availability', (tester) async {
    f.wallet.locked = true;
    await open(tester);
    expect(find.textContaining('finish setup'), findsOneWidget);
    f.wallet.locked = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(f.wallet.wakes, 2);
    await tester.pumpWidget(const SizedBox());
    f.profile.lookup = Completer<void>();
    await open(tester, queue: f.current(() => true));
    expect(find.text('Please wait…'), findsOneWidget);
    f.profile.lookup!.complete();
    await settle(tester);
    expect(f.profile.requests, ['lookup']);
    expect(tester.widget<EditableText>(find.byType(EditableText)).readOnly, isTrue);
    await tap(tester, 'Reserve for 10 minutes');
    expect(find.text('5,000 SDUST'), findsNothing);
    await tap(tester, 'Continue to payment');
    await f.wallet.useOwn(false);
    await tap(tester, 'Review payment');
    expect(find.textContaining('choose a wallet on Monad'), findsOneWidget);
    expect(f.approved, isEmpty);
  });

  testWidgets('a Ledger hold shows only its verified address, never a wallet switch', (tester) async {
    final ledger = LedgerSession(device: const LedgerDevice(), account: 0, address: _peer, active: () => true);
    await open(tester, ledger: ledger);
    await tap(tester, 'Check availability');
    await tap(tester, 'Reserve for 10 minutes');
    expect(find.text('Ledger'), findsOneWidget);
    expect(find.text(_peer), findsOneWidget);
    await tap(tester, 'Continue to payment');
    expect(find.text('Change'), findsNothing);
    await tap(tester, 'Review payment');
    expect(find.text('Continue in wallet'), findsOneWidget);
    await tap(tester, 'Cancel');
    expect(f.approved, isEmpty);
  });

  testWidgets('funding verifies the chosen address on each refresh and allows changing wallets before review', (tester) async {
    await reserve(tester);
    f.connected = false;
    await tap(tester, 'Continue to payment');
    expect(find.textContaining('choose a wallet on Monad'), findsOneWidget);
    f.connected = true;
    f.balance = null;
    await tap(tester, 'Continue to payment');
    expect(find.textContaining('check your balance'), findsOneWidget);
    f.balance = BigInt.zero;
    await tap(tester, 'Continue to payment');
    expect(find.text('Fund your wallet'), findsOneWidget);
    await f.wallet.useOwn(false);
    await tap(tester, 'Refresh balance');
    expect(find.textContaining('choose a wallet on Monad'), findsOneWidget);
    await tap(tester, 'Pay with another wallet');
    await tap(tester, 'Your Uplink wallet');
    expect(f.wallet.usingOwn, isTrue);
    await tap(tester, 'Continue to payment');
    f.balance = _mon * BigInt.two;
    await tap(tester, 'Refresh balance');
    expect(find.text('Review payment'), findsOneWidget);
    expect(f.approved, isEmpty);
  });

  testWidgets('MON approval and linking are separate, with pending and confirmed mint notifications', (tester) async {
    await order(tester);
    f.confirmation = Completer<void>();
    final pending = f.book;
    pending.queue.add('maya');
    pending.save();
    await tap(tester, 'Review payment');
    expect(find.text('Mint @maya?'), findsOneWidget);
    expect(f.events, isEmpty);
    await tap(tester, 'Sign and pay 1.001 MON');
    expect(f.events, [('maya', false)]);
    expect(find.text('Waiting for confirmation…'), findsOneWidget);
    expect(find.text(_hash), findsOneWidget);
    expect(f.book.known, contains('maya'));
    expect(f.book.queue, contains('maya'));
    f.confirmation!.complete();
    await settle(tester);
    expect(f.events, [('maya', false), ('maya', true)]);
    expect(f.approved, ['mint']);
    expect(f.book.queue, isEmpty);
    await tap(tester, 'Link username');
    expect(find.text('Link @maya to this account?'), findsOneWidget);
    await tap(tester, 'Sign and pay 0.001 MON');
    expect(f.approved, ['mint', 'link']);
    expect(find.text('Linked to your account.'), findsOneWidget);
    await tap(tester, 'Display as @maya');
    expect(find.textContaining('Couldn’t verify this username'), findsOneWidget);
    f.profile.indexed = true;
    await tester.pump(const Duration(seconds: 3));
    expect(f.profile.remembered, ['maya', 'maya']);
    await tap(tester, 'Display as @maya');
    expect(f.profile.displayAs, 'maya');
    expect(find.text('Now showing @maya.'), findsOneWidget);
    await tap(tester, 'Done');
  });

  testWidgets('a timeout after sending keeps the transaction visible and blocks a duplicate mint', (tester) async {
    await order(tester);
    f.confirmation = Completer<void>();
    await tap(tester, 'Review payment');
    await tap(tester, 'Sign and pay 1.001 MON');
    f.confirmation!.completeError(TimeoutException('Waiting for receipt'));
    await settle(tester);
    expect(find.text(_hash), findsOneWidget);
    expect(find.textContaining('Check this transaction in your wallet'), findsOneWidget);
    expect(find.text('Review payment'), findsNothing);
    expect(find.text('Check status'), findsOneWidget);
    expect(f.events, [('maya', false)]);
  });

  testWidgets('proof of ownership restores the link step without a second mint', (tester) async {
    f.owner = _buyer;
    await open(tester);
    await tap(tester, 'Check availability');
    expect(find.text('Link username'), findsOneWidget);
    expect(find.text('Review payment'), findsNothing);
    expect(f.book.known, contains('maya'));
    f.balance = BigInt.zero;
    await tap(tester, 'Link username');
    expect(find.text('Fund your wallet'), findsOneWidget);
    expect(find.text('Pay with another wallet'), findsNothing);
  });

  testWidgets('checking another wallet’s listing refreshes ownership on return', (tester) async {
    f.sponsored = true;
    f.owner = _peer;
    await open(tester);
    await tap(tester, 'Check availability');
    expect(find.text('Someone already uses @maya.'), findsOneWidget);
    expect(f.book.known, isEmpty);
    await tap(tester, 'Check Stardust listing');
    expect(find.byType(WalletUsernameMarket), findsOneWidget);
    f.owner = _buyer;
    f.linked = _Identity().id;
    Navigator.of(tester.element(find.byType(WalletUsernameMarket))).pop();
    await settle(tester);
    expect(f.profile.requests, ['lookup', 'lookup']);
    expect(find.text('Choose your display name'), findsOneWidget);
  });

  testWidgets('a hold expires even while funding or authorizing a payment', (tester) async {
    await reserve(tester);
    AppCore.clock = () => DateTime.fromMillisecondsSinceEpoch(f.expires);
    await tap(tester, 'Continue to payment');
    expect(find.text('The hold expired. Check availability again.'), findsOneWidget);
    AppCore.clock = DateTime.now;
    await tap(tester, 'Check availability');
    await tap(tester, 'Reserve for 10 minutes');
    await tap(tester, 'Continue to payment');
    AppCore.clock = () => DateTime.fromMillisecondsSinceEpoch(f.expires);
    f.failure = const FormatException();
    await tap(tester, 'Review payment');
    expect(find.text('The hold expired. Check availability again.'), findsOneWidget);
    expect(f.approved, isEmpty);
  });

  testWidgets('an ambiguous payment prompts a status check before another attempt', (tester) async {
    await order(tester);
    f.failure = const FormatException();
    await tap(tester, 'Review payment');
    expect(find.textContaining('Couldn’t verify this reservation'), findsOneWidget);
    expect(find.text('Change'), findsNothing);
    f.failure = const WalletError('unknown', unsure: true);
    await tap(tester, 'Review payment');
    expect(f.events, [('maya', false)]);
    expect(find.textContaining('payment may have been sent'), findsOneWidget);
    f.owner = _buyer;
    await tap(tester, 'Check status');
    expect(find.text('Link username'), findsOneWidget);
    expect(f.approved, isEmpty);
  });

  testWidgets('an approval for a different amount blocks the Stardust option but keeps MON available', (tester) async {
    f.mismatch = true;
    await reserve(tester, sponsored: true);
    expect(find.textContaining('different SDUST amount'), findsOneWidget);
    expect(find.text('5,000 SDUST'), findsNothing);
    await tap(tester, 'Continue to payment');
    expect(find.text('1 MON'), findsOneWidget);
  });

  testWidgets('an ineligible Stardust purchase never falls back to MON or opens an approval', (tester) async {
    await reserve(tester, sponsored: true);
    f.sponsor!.eligible = false;
    await tap(tester, 'Continue to payment');
    expect(find.textContaining('Stardust registration is unavailable'), findsOneWidget);
    f.sponsor!.eligible = true;
    await tap(tester, 'Continue to payment');
    f.sponsor!.eligible = false;
    await tap(tester, 'Review payment');
    expect(find.textContaining('Stardust registration is unavailable'), findsOneWidget);
    expect(f.sponsor!.payments, 0);
    expect(f.approved, isEmpty);
  });

  testWidgets('a changed allowance or sponsor refusal stops the purchase before signing', (tester) async {
    await order(tester, sponsored: true);
    f.sponsor!.failure = const DifferentStardustAllowance();
    await tap(tester, 'Review payment');
    expect(find.textContaining('different SDUST amount'), findsOneWidget);
    f.sponsor!.failure = StardustSpendError.of('paused');
    await tap(tester, 'Review payment');
    expect(find.textContaining('Stardust is paused'), findsOneWidget);
    expect(f.sponsor!.payments, 0);
  });

  testWidgets('a pending Stardust order can be rechecked without a second payment and its link fee is capped', (tester) async {
    await order(tester, sponsored: true);
    final sponsor = f.sponsor!..receipt = null;
    await sponsorReview(tester);
    expect(find.text(_hash), findsOneWidget);
    await tester.pump(const Duration(seconds: 24));
    await settle(tester);
    expect(sponsor.polls, 12);
    expect(f.events, isEmpty);
    sponsor.receipt = true;
    await tap(tester, 'Check status');
    expect(f.events, [('maya', true)]);
    expect(sponsor.payments, 1);
    expect(f.profile.refreshes, 1);
    expect(find.text('0.05 MON'), findsOneWidget);
    f.fee = _mon;
    await tap(tester, 'Link username');
    expect(find.textContaining('exceeds the linking credit'), findsOneWidget);
    f.balance = BigInt.zero;
    await tap(tester, 'Link username');
    expect(find.textContaining('exceeds the linking credit'), findsOneWidget);
    expect(find.text('Fund your wallet'), findsNothing);
    expect(f.approved, isEmpty);
  });

  testWidgets('a reverted Stardust payment clears the order without reporting ownership', (tester) async {
    await order(tester, sponsored: true);
    f.sponsor!.receipt = false;
    await sponsorReview(tester);
    expect(find.textContaining('Nothing was spent'), findsOneWidget);
    expect(find.text('Check availability'), findsOneWidget);
    expect(f.events, isEmpty);
  });
}
