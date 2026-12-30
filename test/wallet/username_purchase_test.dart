import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/plugins/username_checkout.dart';
import 'package:ghost_messaging/plugins/username_batches.dart';
import 'package:uplink_plugin_sdk/username_marketplace.dart';
import 'package:ghost_messaging/wallet/ledger_wallet.dart';
import 'package:ghost_messaging/wallet/own_wallet.dart';
import 'package:ghost_messaging/wallet/username_chain.dart';
import 'package:ghost_messaging/wallet/username_purchase.dart';
import 'package:ghost_messaging/wallet/wallet.dart' show WalletError;
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/account_crypto.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/signer.dart';

const _name = 'maya';
const _fees = (gas: 110000, tip: 2000000000, maxFee: 4000000000, nonce: 3);
final _emptyHolder = '0x${'60'.padLeft(64, '0')}${'0' * 192}';
final _issuer = Uint8List(32)..last = 1;
final _network = (
  chain: 143,
  contract: UsernameChain.collection,
  registrar: AccountCrypto.addressOf(AccountCrypto.publicOf(_issuer)),
  usdc: UsernameChain.token,
);

/// Use the public Anvil mnemonic. Count wallet signatures independently of
/// broadcast attempts and the account's separate P-256 binding proof.
class _Wallet implements OwnWallet {
  final _own = OwnWallet.fromWords('test test test test test test test test test test test junk'.split(' '))!;
  int signatures = 0;
  @override
  String get address => _own.address;
  @override
  Uint8List sign(Uint8List hash) {
    signatures++;
    return _own.sign(hash);
  }

  @override
  void forget() => _own.forget();
}

/// Both the directory and chain terminate here. The real core still verifies
/// the disposable issuer, account proof, review and signed transaction.
class _Checkout implements UsernameChain {
  @override
  Future<List<core.PortfolioSample>> portfolioHistory(String address, int seconds) => throw StateError('Checkout cannot fetch portfolio history.');
  @override
  Future<List<BigInt>> history(String address, int seconds) => throw StateError('Checkout cannot fetch portfolio history.');
  @override
  Future<core.LedgerTransfer> ledgerOrder(String from, String to, BigInt amount) => throw StateError('Checkout cannot create a MON transfer.');

  @override
  Future<bool> revertedGift(String hash, String wallet) async => false;
  @override
  Future<int> usernameCount(String address) async => owned ? 1 : 0;
  @override
  Future<List<core.CollectibleView>> portfolio(List<String> names) async => [
    if (names.contains(_name))
      core.collectibleView(network:_network, alias:_state.context.alias, now:_state.context.now)!,
  ];
  final wallet = _Wallet();
  final identity = KeysSigner(NetKeys.fromScalar(Uint8List(32)..last = 1));
  final expires = DateTime.now().millisecondsSinceEpoch + 300000;
  final requests = <Map>[];
  final reviews = <core.CollectibleReview>[];
  final submitted = <String>[];
  final sent = <core.CollectibleSent>[];
  String? externalHash;
  bool allowed = true;
  bool owned = false;
  bool failSubmit = false;
  int snapshots = 0, quotes = 0, receipts = 0;
  String? bound;
  String? owner;
  String nonce = '0x${'7'.padLeft(64, '0')}';
  NameFees fees = _fees;
  String get buyer => wallet.address.toLowerCase();

  String get _lookup {
    if (!owned) return '0x${'0' * 512}';
    final address = (owner ?? buyer).substring(2).padLeft(64, '0');
    final account = (bound ?? '').padRight(64, '0');
    final epoch = '1'.padLeft(64, '0');
    return '0x$address$account$epoch$epoch${'0' * 256}';
  }

  NameState get _state => (
    context: (network: _network, alias: (name: _name, reply: _lookup), wallet: buyer, now: DateTime.now().millisecondsSinceEpoch),
    nonce: nonce,
    priorityEnd: expires ~/ 1000 - 600,
    holder: _emptyHolder,
    accountNonce: 0,
  );

  Map<String, Object?> voucher() {
    final state = _state;
    final checkout = (
      context: state.context,
      directory: UsernameChain.directory,
      priorityEndsAt: state.priorityEnd,
      nonce: nonce,
      deadline: expires ~/ 1000,
      mode: 'mint',
      signature: '',
      legacy: (holder: state.holder, nonce: 0),
    );
    final digest = core.collectibleCheckoutDigest(checkout, identity.publicKey)!;
    return {
      'dir': 'premiumCheckout',
      'ok': true,
      'buyer': buyer,
      'name': _name,
      'nonce': nonce,
      'deadline': checkout.deadline,
      'mode': checkout.mode,
      'signature': '0x${NetCrypto.hex(AccountCrypto.signHash(_issuer, digest))}',
    };
  }

  Future<String?> transact({int? hold, String name = _name, String? response, RegistrationApproval? approve}) {
    // A second tap can create an entirely new page and purchase object.
    final purchase = UsernamePurchase(
      chain: this,
      identity: identity,
      wallet: wallet,
      allowed: () => allowed,
      request: (frame, reply) async {
        expectSync(reply, 'premiumCheckout');
        requests.add(jsonDecode(frame) as Map);
        return response ?? jsonEncode(voucher());
      },
    );
    return purchase.transact(
      name: name,
      expires: hold,
      submitted: submitted.add,
      approve: (review, cost) async {
        reviews.add(review);
        expectSync(cost, BigInt.from(_fees.gas) * BigInt.from(_fees.maxFee));
        return approve == null ? true : await approve(review, cost);
      },
    );
  }

  @override
  Future<NameState> snapshot(String name, String wallet, {bool bind = false, String? nonceCall}) async {
    snapshots++;
    expectSync((name, wallet), (_name, buyer));
    return _state;
  }

  @override
  Future<NameFees> quote(core.CollectibleReview review) async {
    quotes++;
    return fees;
  }

  @override
  Future<void> submit(core.CollectibleSent signed) async {
    expectSync(submitted.single, signed.hash);
    sent.add(signed);
    if (failSubmit) throw TimeoutException('Broadcast outcome unknown');
  }

  @override
  Future<bool> finalizedReceipt(String hash, String wallet) async {
    receipts++;
    expectSync((hash, wallet), (externalHash ?? sent.single.hash, buyer));
    return true;
  }

  int batchReads = 0, batchQuotes = 0;
  bool batchReverted = false, notYet = false;
  @override
  Future<List<NameState>> batchStates(UsernameBatchPin pin, List<String> names) async {
    batchReads++;
    expectSync(pin, _pin);
    return [for (final name in names) _batchState(name)];
  }

  NameState _batchState(String name) => (
    context: (network: _network, alias: (name: name, reply: _lookup), wallet: _pin.helper, now: DateTime.now().millisecondsSinceEpoch),
    nonce: nonce,
    priorityEnd: _state.priorityEnd,
    holder: _emptyHolder,
    accountNonce: 0,
  );

  @override
  Future<NameFees> batchQuote(UsernameBatchPin pin, core.BatchOrder order) async {
    batchQuotes++;
    expectSync(order.helper, _pin.helper);
    expectSync(order.payer.toLowerCase(), buyer);
    expectSync(order.data, startsWith('0x60e9c5d4'));
    return (gas: 100000 + order.rows.length * 540000, tip: fees.tip, maxFee: fees.maxFee, nonce: fees.nonce);
  }

  @override
  Future<BatchConfirmation?> batchReceipt(UsernameBatchPin pin, core.BatchOrder order, String hash) async {
    receipts++;
    expectSync(hash, sent.single.hash);
    if (notYet) return null;
    if (batchReverted) return (reverted: true, settlement: null);
    return (reverted: false, settlement: (outcomes: ['minted', 'gifted', 'skipped'], refunded: '1000000000000000000'));
  }

  // Build delivery authorizations independently of the Rust decoder.
  Map _proof(Map row) {
    final state = _batchState(row['name'] as String);
    final checkout = (
      context: state.context,
      directory: UsernameChain.directory,
      priorityEndsAt: state.priorityEnd,
      nonce: nonce,
      deadline: expires ~/ 1000,
      mode: 'mint',
      signature: '',
      legacy: (holder: state.holder, nonce: 0),
    );
    final digest = core.collectibleCheckoutDigest(checkout, identity.publicKey)!;
    Uint8List hash(List<int> bytes) => core.keccak256(Uint8List.fromList(bytes));
    Uint8List word(String hex) => NetCrypto.unhex(hex.substring(2).padLeft(64, '0'));
    final domain = hash([
      ...hash(utf8.encode('EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)')),
      ...hash(utf8.encode('Uplink Batch Registrar')),
      ...hash(utf8.encode('1')),
      ...word('0x8f'),
      ...word(_pin.helper),
    ]);
    final delivery = hash([
      0x19,
      0x01,
      ...domain,
      ...hash([
        ...hash(utf8.encode('Delivery(bytes32 checkout,address payer,address recipient)')),
        ...digest,
        ...word(buyer),
        ...word(row['recipient'] as String),
      ]),
    ]);
    return {
      ...row,
      'nonce': nonce,
      'deadline': checkout.deadline,
      'mode': 'mint',
      'signature': '0x${NetCrypto.hex(AccountCrypto.signHash(_issuer, digest))}',
      'delivery': '0x${NetCrypto.hex(AccountCrypto.signHash(_issuer, delivery))}',
    };
  }

  int holds = 0, confirmations = 0;
  bool permit = true, confirm = true, redirect = false, registration = true;
  void Function()? onReview;
  final grant = Object();
  UsernameBatches batches({UsernameBatchPin pin = _pin}) => usernameBatchCheckout(
    pin: pin,
    purchase: UsernamePurchase(
      chain: this,
      identity: identity,
      wallet: wallet,
      allowed: () => allowed,
      request: (frame, reply) async {
        final input = jsonDecode(frame) as Map;
        requests.add(input);
        expectSync(input['dir'], reply);
        if (reply == 'premiumBatchLookup') {
          expectSync(input.keys, unorderedEquals(['dir', 'names']));
          return jsonEncode({
            'dir': reply,
            'ok': true,
            'limit': 3,
            'rows': [
              for (final name in input['names'] as List) {'name': name, 'status': name == 'ava' ? 'taken' : 'available'},
            ],
          });
        }
        expectSync(reply, 'premiumBatch');
        expectSync(input['expectedHelper'], _pin.helper);
        expectSync(input['payer'], buyer);
        final items = [for (final r in (input['items'] as List).cast<Map>()) _proof(r)];
        if (redirect) items[1]['recipient'] = buyer;
        return jsonEncode({'dir': reply, 'ok': true, 'payer': buyer, 'helper': _pin.helper, 'items': items});
      },
    ),
    generation: (scope) => scope == UsernameBatchScope.register && !registration ? null : grant,
    hold: (rows, payer, current) async {
      expectSync(current(), isTrue);
      expectSync(payer, buyer);
      holds++;
      return permit;
    },
    pay: (quote, payer, current) async {
      expectSync(current(), isTrue);
      expectSync(payer, buyer);
      confirmations++;
      onReview?.call();
      return confirm;
    },
    submitted: submitted.add,
  );

  void noPayment() {
    expect(wallet.signatures, 0);
    expect(submitted, isEmpty);
    expect(sent, isEmpty);
    expect(receipts, 0);
  }
}

class _Hardware extends LedgerDevice {
  _Hardware(this.checkout);
  final _Checkout checkout;
  final payments = <core.CollectiblePayment>[];
  bool disconnected = false;

  @override
  Future<core.LedgerSigned> username(int account, String expected, core.CollectiblePayment payment) async {
    expectSync(account, 3);
    expectSync(expected, checkout.buyer);
    expectSync(payment.reviewed.wallet.toLowerCase(), expected);
    expectSync(payment.approved, isTrue);
    payments.add(payment);
    checkout.owned = true;
    return (issue: null, sent: (raw: '0x0102', hash: '0x${'a' * 64}'));
  }
}

const _pin = (helper: '0x5555555555555555555555555555555555555555', codeHash: '0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa');
const _inputs = [
  UsernameBatchItem('maya'),
  UsernameBatchItem('ava'),
  UsernameBatchItem('mira', recipient: '0x4444444444444444444444444444444444444444'),
  UsernameBatchItem('river'),
  UsernameBatchItem('sunrise'),
];
void main() {
  // Day-one test response captured from services/relay/test/premium_checkout_test.dart.
  // Synthetic issuer and account both use public fixtures. No production keys.
  test('Rust accepts the relay holder-mint and delivery pair with the signed recipients', () {
    final answer =
        jsonDecode(
              r'''{"ok":true,"helper":"0x5555555555555555555555555555555555555555","payer":"0x3333333333333333333333333333333333333333","items":[{"name":"maya","recipient":"0x3333333333333333333333333333333333333333","mode":"holderMint","nonce":"0x0000000000000000000000000000000000000000000000000000000000000007","deadline":1800000600,"signature":"0xa715375383461a5d04c226bc2c4f5441dd91fb71ee858c3904519530fd93d66b1f4b7b13a2a87b4246e42a37ba3cd96de961feaafc6543fe5cb2cb53bf0f24451b","delivery":"0x8487f1203a594cfa048f3af7fdea147df8adb7fa9c163267013fae4a375a756604390c6f62eace9e93b1186ae042ae937b4b2085870f279b1f38a754918956201c"},{"name":"mira","recipient":"0x4444444444444444444444444444444444444444","mode":"holderMint","nonce":"0x0000000000000000000000000000000000000000000000000000000000000007","deadline":1800000600,"signature":"0x6f4748f9569908c94cd8be9bce80a3f3cade9c5c4ef29c0bf97199c92bf1d4226bf70578678edef5b43fa7e20249c0d15e70e183a4e6487f65c246602d9b870d1c","delivery":"0x584843ee706e266eadb43ba4fd960944d55a5323eb72610638289d076ea2ed2658f8190303cd3948c7c02a88ade6391631a117d5a52161d5f5fa2f84499673251b"}],"dir":"premiumBatch"}''',
            )
            as Map;
    final network = (chain: 143, contract: '0x1111111111111111111111111111111111111111', registrar: _network.registrar, usdc: _network.usdc);
    final core.BatchRegistration request = (
      payer: answer['payer'] as String,
      helper: answer['helper'] as String,
      key: core.publicKey(_issuer)!,
      items: [
        for (final row in (answer['items'] as List).cast<Map>())
          (
            recipient: row['recipient'] as String,
            delivery: row['delivery'] as String,
            checkout: (
              context: (network: network, wallet: _pin.helper, alias: (name: row['name'] as String, reply: '0x${'0' * 512}'), now: 1800000000000),
              directory: '0x2222222222222222222222222222222222222222',
              priorityEndsAt: 1800086400,
              nonce: row['nonce'] as String,
              mode: row['mode'] as String,
              deadline: row['deadline'] as int,
              signature: row['signature'] as String,
              legacy: (holder: _emptyHolder, nonce: 0),
            ),
          ),
      ],
    );
    final order = core.collectibleBatchOrder(request)!;
    expect(order.rows.map((r) => r.name), ['maya', 'mira']);
    expect(order.rows.last.recipient, '0x4444444444444444444444444444444444444444');
    expect(order.value, '2000000000000000000');
    expect(order.deadline, 1800000600);
  });

  test('companion checkout buys and gifts in one signature and reconciles skipped fees', () async {
    final f = _Checkout();
    final host = f.batches();
    final got = await host.quote(_inputs);
    expect(got, isNotNull, reason: [f.requests.length, f.holds, f.batchReads, f.batchQuotes].toString());
    final quote = got!;
    expect(quote.canRegister, isTrue);
    expect(quote.rows.map((r) => r.availability), [
      UsernameBatchAvailability.available,
      UsernameBatchAvailability.taken,
      UsernameBatchAvailability.available,
      UsernameBatchAvailability.available,
      UsernameBatchAvailability.deferred,
    ]);
    expect(quote.prepaidWei, BigInt.parse('3000000000000000000'));
    expect(quote.maximumTotalWei, BigInt.parse('3006880000000000000'));
    expect(f.holds, 1);
    expect(f.requests, hasLength(2));
    f.noPayment();
    final result = (await host.register(quote))!;
    expect(result.results, [
      UsernameBatchResult.minted,
      UsernameBatchResult.excluded,
      UsernameBatchResult.gifted,
      UsernameBatchResult.skipped,
      UsernameBatchResult.excluded,
    ]);
    expect(result.refundedWei, BigInt.parse('1000000000000000000'));
    expect(result.chargedWei, BigInt.parse('2000000000000000000'));
    expect(await host.register(quote), isNull);
    expect((f.confirmations, f.wallet.signatures, f.batchReads, f.batchQuotes, f.sent.length), (1, 1, 2, 2, 1));
  });
  test('missing pins, preview, rejection, revocation, stale terms and substituted gifts never sign', () async {
    for (final reason in ['off', 'preview', 'noHold', 'redirect', 'decline', 'revoked', 'nonce', 'gas']) {
      final f = _Checkout()
        ..permit = reason != 'noHold'
        ..redirect = reason == 'redirect'
        ..registration = reason != 'preview'
        ..confirm = reason != 'decline';
      final host = f.batches(pin: reason == 'off' ? (helper: '', codeHash: '') : _pin);
      f.onReview = () {
        if (reason == 'revoked') f.allowed = false;
        if (reason == 'nonce') f.nonce = '0x${'1' * 64}';
        if (reason == 'gas') f.fees = (gas: 110000, tip: 2000000000, maxFee: 5000000000, nonce: 3);
      };
      final q = await host.quote(_inputs);
      if (reason == 'off' || reason == 'redirect') {
        expect(q, isNull, reason: reason);
      } else if (reason == 'preview' || reason == 'noHold') {
        expect(q!.canRegister, isFalse);
        expect(f.requests, hasLength(1));
      } else {
        final r = await host.register(q!);
        if (reason == 'nonce' || reason == 'gas') {
          expect(r!.results, contains(UsernameBatchResult.failed));
        } else {
          expect(r, isNull);
        }
      }
      f.noPayment();
    }
  });
  test('a lost response is pending until the same hash finalizes, never rebroadcast', () async {
    final f = _Checkout()
      ..failSubmit = true
      ..notYet = true;
    final host = f.batches();
    final quote = (await host.quote(_inputs))!;
    final r = (await host.register(quote))!;
    expect(r.pending, isTrue);
    expect(await host.register(quote), isNull);
    expect(await host.quote(_inputs), isNull);
    expect((await host.progress(r.ticket))!.pending, isTrue);
    f
      ..notYet = false
      ..batchReverted = true;
    final reverted = (await host.progress(r.ticket))!;
    expect(reverted.pending, isFalse);
    expect(reverted.chargedWei, BigInt.zero);
    expect((f.wallet.signatures, f.sent.length), (1, 1));
  });
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Checkout checkout;
  setUp(() => checkout = _Checkout());
  tearDown(() => checkout.wallet.forget());

  testWidgets('Ledger receives a reviewed mint only while its wallet is active, then submits once', (tester) async {
    final usb = _Hardware(checkout);
    final ledger = LedgerSession(device: usb, account: 3, address: checkout.buyer, active: () => !usb.disconnected, network: checkout);
    final purchase = UsernamePurchase.hardware(
      ledger: ledger, identity: checkout.identity,
      request: (_, _) async => jsonEncode(checkout.voucher()),
      allowed: () => checkout.allowed,
    );
    Future<String?> run(bool yes) => purchase.transact(name: _name, expires: checkout.expires,
      approve: (_, _) async => yes, submitted: checkout.submitted.add);
    expect(await run(false), isNull);
    usb.disconnected = true;
    await expectLater(run(true), throwsA(isA<WalletError>()));
    checkout.noPayment();
    expect(usb.payments, isEmpty);
    usb.disconnected = false;
    final result = run(true);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(await result, checkout.sent.single.hash);
    expect(checkout.submitted, [checkout.sent.single.hash]);
    expect(checkout.wallet.signatures, 0);
    expect(usb.payments.single.reviewed.value, '1000000000000000000');
    expect(checkout.receipts, 1);
  });

  testWidgets('a connected wallet explicitly approves a verified mint, without a local signature or rebroadcast', (tester) async {
    final payments = <core.CollectiblePayment>[];
    final purchase = UsernamePurchase.connected(
      address: checkout.buyer, chain: checkout, identity: checkout.identity,
      request: (_, _) async => jsonEncode(checkout.voucher()),
      allowed: () => checkout.allowed,
      send: (p) async {
        payments.add(p);
        checkout.owned = true;
        return checkout.externalHash = '0x${'a' * 64}';
      },
    );
    Future<String?> run(bool yes) => purchase.transact(name: _name, expires: checkout.expires,
      approve: (_, _) async => yes, submitted: checkout.submitted.add);
    expect(await run(false), isNull);
    expect(payments, isEmpty);
    final result = run(true);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(await result, checkout.externalHash);
    expect(checkout.submitted, [checkout.externalHash]);
    expect(checkout.wallet.signatures, 0);
    expect(payments.single.reviewed.value, '1000000000000000000');
    expect(payments.single.reviewed.wallet.toLowerCase(), checkout.buyer);
    expect(checkout.sent, isEmpty);
    expect(checkout.receipts, 1);
  });

  test('an expired hold, tagged alias or changed account never reaches the directory', () async {
    await expectLater(checkout.transact(hold: DateTime.now().millisecondsSinceEpoch - 1), throwsFormatException);
    await expectLater(checkout.transact(hold: checkout.expires, name: 'maya#1023'), throwsFormatException);
    checkout.allowed = false;
    await expectLater(checkout.transact(hold: checkout.expires), throwsFormatException);
    expect(checkout.requests, isEmpty);
    expect(checkout.snapshots, 0);
    checkout.noPayment();
  });

  test('reject malformed, misdirected, stale and unverified vouchers before the payment prompt', () async {
    final valid = checkout.voucher();
    for (final response in [
      '{',
      for (final patch in <Map<String, Object?>>[
        {'dir': 'other'},
        {'ok': false},
        {'buyer': UsernameChain.issuer},
        {'name': 'alice'},
        {'deadline': DateTime.now().millisecondsSinceEpoch ~/ 1000 - 1},
        {'deadline': checkout.expires ~/ 1000 + 1},
        {'mode': 'upgrade'},
        {'mode': 'other'},
        {'nonce': '0x8'},
        {'signature': '0x${'0' * 130}'},
      ])
        jsonEncode({...valid, ...patch}),
    ]) {
      await expectLater(checkout.transact(hold: checkout.expires, response: response), throwsFormatException);
    }
    expect(checkout.reviews, isEmpty);
    expect(checkout.quotes, 0);
    checkout.noPayment();
  });

  test('declining the reviewed 1 MON mint consumes no wallet signature or transaction', () async {
    expect(await checkout.transact(hold: checkout.expires, approve: (_, _) async => false), isNull);
    expect(checkout.requests.single, {'dir': 'premiumCheckout', 'name': _name, 'buyer': checkout.buyer, 'expires': checkout.expires});
    final review = checkout.reviews.single;
    expect((review.action, review.name, review.value, review.chain), ('mint', _name, '1000000000000000000', 143));
    expect(review.contract.toLowerCase(), UsernameChain.collection);
    expect(review.wallet.toLowerCase(), checkout.buyer);
    expect(checkout.quotes, 1);
    checkout.noPayment();
  });

  test('only one review per wallet across pages and rejection unlocks the wallet', () async {
    final shown = Completer<void>(), decision = Completer<bool>();
    final first = checkout.transact(
      hold: checkout.expires,
      approve: (_, _) {
        shown.complete();
        return decision.future;
      },
    );
    await shown.future;
    await expectLater(checkout.transact(hold: checkout.expires), throwsFormatException);
    await expectLater(checkout.transact(), throwsFormatException);
    expect(checkout.requests, hasLength(1));
    expect(checkout.reviews, hasLength(1));
    decision.complete(false);
    expect(await first, isNull);
    checkout.owned = true;
    expect(await checkout.transact(approve: (_, _) async => false), isNull);
    expect(checkout.reviews.map((r) => r.action), ['mint', 'bind']);
    checkout.noPayment();
  });

  for (final change in ['account', 'owner', 'binding nonce', 'transaction nonce', 'gas', 'max fee']) {
    test('binding stops if the $change changes during review', () async {
      checkout.owned = true;
      await expectLater(
        checkout.transact(
          approve: (_, _) async {
            switch (change) {
              case 'account':
                checkout.allowed = false;
              case 'owner':
                checkout.owner = UsernameChain.issuer;
              case 'binding nonce':
                checkout.nonce = '0x${'8'.padLeft(64, '0')}';
              case 'transaction nonce':
                checkout.fees = (gas: _fees.gas, tip: _fees.tip, maxFee: _fees.maxFee, nonce: _fees.nonce + 1);
              case 'gas':
                checkout.fees = (gas: _fees.gas + 1, tip: _fees.tip, maxFee: _fees.maxFee, nonce: _fees.nonce);
              case 'max fee':
                checkout.fees = (gas: _fees.gas, tip: _fees.tip, maxFee: _fees.maxFee + 1, nonce: _fees.nonce);
            }
            return true;
          },
        ),
        throwsFormatException,
      );
      expect(checkout.reviews.single.action, 'bind');
      checkout.noPayment();
    });
  }

  test('a mint already claimed during approval stops before wallet signing', () async {
    await expectLater(
      checkout.transact(
        hold: checkout.expires,
        approve: (_, _) async {
          checkout.owned = true;
          checkout.owner = UsernameChain.issuer;
          return true;
        },
      ),
      throwsFormatException,
    );
    expect(checkout.quotes, 2);
    checkout.noPayment();
  });

  test('a broadcast timeout retains the locally computed hash without retrying', () async {
    checkout.failSubmit = true;
    await expectLater(checkout.transact(hold: checkout.expires), throwsA(isA<TimeoutException>()));
    expect(checkout.submitted.single, checkout.sent.single.hash);
    expect(checkout.wallet.signatures, 1);
    expect(checkout.receipts, 0);
  });

  const destination = '0x1111111111111111111111111111111111111111';
  Future<String?> gift(RegistrationApproval approval,{String to=destination}) =>
      UsernamePurchase(chain:checkout,identity:checkout.identity,wallet:checkout.wallet,
         allowed:()=>checkout.allowed,request:(_,_) async=>throw StateError('No mint voucher for a gift'))
        .gift(name:_name,recipient:to,approve:approval,submitted:checkout.submitted.add);

  test('the deployed helper cannot receive a gift even when batch checkout is disabled', () async {
    checkout.owned = true;
    await expectLater(
      gift((_, _) async => fail('Never ask for approval'), to: UsernameChain.deployedBatch.helper.toUpperCase()),
      throwsFormatException,
    );
    expect(checkout.wallet.signatures, 0);
    expect(checkout.sent, isEmpty);
  });

  test('gift refuses a different owner, self, changed fees, a stale approval and cancellation', () async {
    Future<bool> yes(core.CollectibleReview review,BigInt gas) async=>true;
    await expectLater(gift(yes),throwsFormatException);
    checkout.owned=true;
    await expectLater(gift(yes,to:checkout.buyer),throwsFormatException);
    expect(await gift((_,_) async=>false),isNull);
    await expectLater(gift((_,_) async {checkout.owner=destination; return true;}),throwsFormatException);
    checkout.owner=null;
    await expectLater(gift((_,_) async {checkout.fees=(gas:120000,tip:_fees.tip,maxFee:_fees.maxFee,nonce:_fees.nonce);return true;}),throwsFormatException);
    await expectLater(gift((_,_) async {checkout.allowed=false;return true;}),throwsFormatException);
    checkout.noPayment();
  });

  testWidgets('one reviewed gift transfers just the name and verifies the new owner', (tester) async {
    checkout.owned=true;
    checkout.bound=checkout.identity.id;
    final pending=gift((review,gas) async {
      expectSync((review.action,review.name,review.other,review.value,review.clearsBinding), ('gift',_name,destination,'0',true));
      expectSync(gas,BigInt.from(_fees.gas)*BigInt.from(_fees.maxFee));
      expectSync(review.data,startsWith('0x42842e0e'));
      return true;
    });
    await tester.pump();
    expect(checkout.wallet.signatures,1);
    expect(checkout.sent,hasLength(1));
    checkout.owner=destination;
    checkout.bound=null;
    await tester.pump(const Duration(seconds:2));
    expect(await pending,checkout.sent.single.hash);
    expect(checkout.requests,isEmpty);
    expect(checkout.receipts,1);
  });

  testWidgets('mint and bind require separate approvals, verified receipts and fresh ownership reads', (tester) async {
    final mint = checkout.transact(hold: checkout.expires);
    await tester.pump();
    expect(checkout.sent, hasLength(1));
    expect(checkout.receipts, 0);
    checkout.owned = true;
    await tester.pump(const Duration(seconds: 2));
    expect(await mint, checkout.sent.single.hash);
    expect(checkout.reviews.single.action, 'mint');
    expect(checkout.receipts, 1);
    expect(checkout.snapshots, 3);
    checkout.submitted.clear();
    checkout.sent.clear();

    final bind = checkout.transact();
    await tester.pump();
    final review = checkout.reviews.last;
    expect((review.action, review.identity, review.value), ('bind', checkout.identity.id, '0'));
    final signed = checkout.sent.single;
    expect(signed.raw, startsWith('0x02'));
    expect(signed.hash, '0x${NetCrypto.hex(AccountCrypto.keccak(NetCrypto.unhex(signed.raw.substring(2))))}');
    checkout.bound = checkout.identity.id;
    await tester.pump(const Duration(seconds: 2));
    expect(await bind, signed.hash);
    expect(checkout.requests, hasLength(1));
    expect(checkout.wallet.signatures, 2);
    expect(checkout.receipts, 2);
    expect(checkout.snapshots, 6);
    expect(checkout.quotes, 4);
  });

  testWidgets('a receipt alone cannot confirm a binding to another account', (tester) async {
    checkout.owned = true;
    final result = expectLater(checkout.transact(), throwsFormatException);
    await tester.pump();
    checkout.bound = 'a' * 32;
    await tester.pump(const Duration(seconds: 2));
    await result;
    expect(checkout.sent, hasLength(1));
    expect(checkout.receipts, 1);
    expect(checkout.snapshots, 3);
  });
}
