import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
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

void main() {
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
