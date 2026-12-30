import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/stardust/stardust_chain.dart';
import 'package:ghost_messaging/stardust/stardust_here.dart';
import 'package:ghost_messaging/stardust/stardust_v2.dart' show StardustSpendError;
import 'package:ghost_messaging/wallet/own_wallet.dart';
import 'package:ghost_messaging/wallet/username_chain.dart';
import 'package:ghost_messaging/wallet/username_market.dart';
import 'package:ghost_messaging/wallet/username_purchase.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/account_crypto.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/signer.dart';

const _pin = (
  helper: '0x5555555555555555555555555555555555555555',
  codeHash: '0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  linkGasCredit: '50000000000000000',
);
final _tx = '0x${'d' * 64}';
final _public = '0x${'0' * 40}';
const _name = 'maya';
int get _now => DateTime.now().millisecondsSinceEpoch;
String _word(String address) => '0x${address.substring(2).padLeft(64, '0')}';
String _uint(String text) => BigInt.parse(text).toRadixString(16).padLeft(64, '0');

class _Signer implements OwnWallet {
  _Signer(int number) : scalar = Uint8List(32)..last = number;
  final Uint8List scalar;
  int signatures = 0;
  @override
  String get address => AccountCrypto.addressOf(AccountCrypto.publicOf(scalar)).toLowerCase();
  @override
  Uint8List sign(Uint8List digest) {
    signatures++;
    return AccountCrypto.signHash(scalar, digest);
  }

  @override
  void forget() => scalar.fillRange(0, scalar.length, 0);
}

/// No network. Only the block reads and the directory are simulated. Both
/// wallets sign the native core's own payloads, including in the timeout case.
class _Exchange extends UsernameChain {
  final seller = _Signer(2), buyer = _Signer(3);
  late core.StardustListing listing;
  late String signature;
  bool active = true, sent = false, lost = false, resolved = true, badReceipt = false, reverted = false;
  int buys = 0, cancels = 0, checks = 0, buyReads = 0;
  String? digest;
  int offset = 0, confirmedOffset = 0;
  String nonce = '4', spendNonce = '7';
  String allowance = UsernameChain.stardustUnits.toString();
  String balance = UsernameChain.stardustUnits.toString();
  String? approved = _pin.helper;
  core.StardustSaleQuote get saleQuote => core.stardustSaleQuote(listing, _now)!;
  void publish({String? target}) {
    listing = (
      helper: _pin.helper,
      name: _name,
      seller: seller.address,
      buyer: target ?? _public,
      price: UsernameChain.stardustUnits.toString(),
      epoch: '2',
      revision: '3',
      nonce: '4',
      deadline: _now ~/ 1000 + 3600,
    );
    final hash = core.stardustListingHash(listing: listing, approved: true, now: _now)!;
    signature = core.stardustListingSigned(listing: listing, approved: true, now: _now, signature: seller.sign(hash))!;
  }

  Future<StardustMarket> market({bool selling = false}) async {
    final wallet = selling ? seller : buyer;
    Me.instance.seedChain(null);
    await Me.instance.seedSouls(5000);
    Me.instance.seedChain({'chain': 143, 'token': StardustChain.token, 'wallet': wallet.address, 'balance': 5000});
    return StardustMarket(
      UsernamePurchase(chain: this, identity: KeysSigner(NetKeys.fromScalar(Uint8List(32)..last = 1)), wallet: wallet, allowed: () => active, request: request),
      _name,
      pin: _pin,
      now: () => _now + offset * 1000,
    );
  }

  Future<String> request(String frame, String reply) async {
    final row = jsonDecode(frame) as Map;
    final action = row['action'];
    expectSync((reply, row['expectedHelper']), ('premiumStardust', _pin.helper));
    String answer(Map fields) => jsonEncode({'dir': reply, 'ok': true, 'action': action, ...fields});
    switch (action) {
      case 'fundSell':
      case 'fundBuy':
        expectSync(row['nonce'], 1);
        expectSync(row['gas'], 90000);
        expectSync(row['buyer'], action == 'fundBuy' ? buyer.address : seller.address);
        expectSync(row['signature'], matches(RegExp(r'^0x[0-9a-f]{128}1[bc]$')));
        expectSync(row.containsKey('raw'), false);
        funded = row['buyer'];
        grants++;
        return answer({'tx': grant});
      case 'offer':
        return answer({
          'offer': {
            'seller': seller.address,
            'target': listing.buyer,
            'price': listing.price,
            'epoch': '2',
            'revision': '3',
            'nonce': '4',
            'deadline': listing.deadline,
            'listing': saleQuote.listing,
            'signature': signature,
          },
        });
      case 'list':
        listing = (
          helper: _pin.helper,
          name: _name,
          seller: seller.address,
          buyer: row['target'],
          price: row['price'],
          epoch: '2',
          revision: '3',
          nonce: '4',
          deadline: row['deadline'],
        );
        signature = row['signature'];
        return answer({'listing': saleQuote.listing});
      case 'buy':
        buys++;
        expectSync(row['listing'], saleQuote.listing);
        final hash = core.stardustBuyHash(
          trade: (listing: listing, buyer: buyer.address, nonce: '7', deadline: row['deadline'], sellerSignature: signature),
          approved: true,
          now: _now,
        )!;
        digest = '0x${NetCrypto.hex(hash)}';
        sent = true;
        if (lost) throw TimeoutException('lost at transport');
        return answer({'tx': _tx});
      case 'marketStatus':
        checks++;
        expectSync(row['digest'], digest);
        return answer({'tx': resolved ? _tx : null});
      case 'cancel':
        cancels++;
        return answer({'tx': _tx});
      default:
        throw StateError('Unexpected request');
    }
  }

  @override
  Future<NameState> snapshot(String name, String wallet, {bool bind = false, String? nonceCall}) async {
    final owner = sent ? buyer.address : seller.address;
    final lookup = '${_word(owner)}${'0' * 64}${_uint('2')}${_uint('3')}${'0' * 256}';
    return (
      context: (network: UsernameChain.network, alias: (name: name, reply: lookup), wallet: wallet, now: _now),
      nonce: _tx,
      priorityEnd: 0,
      holder: '',
      accountNonce: 0,
    );
  }

  @override
  Future<StardustMarketState> stardustMarketState(SponsoredPin pin, String name, String wallet, {bool buying = false}) async {
    if (buying) buyReads++;
    return (
      state: await snapshot(name, wallet),
      finalizedAt: _now ~/ 1000 + confirmedOffset,
      nonce: spendNonce,
      listingNonce: nonce,
      approved: approved,
      allowance: allowance,
      balance: balance,
    );
  }

  final grant = '0x${'b' * 64}';
  String? funded, approvalHash;
  int grants = 0;
  BigInt mon = BigInt.zero;
  @override
  Future<core.BatchFees> stardustApprovalFees(String owner) async => (gas: '90000', most: '110000000000', tip: '2000000000', nonce: '1');

  @override
  Future<BigInt> approvalBalance(String owner) async => mon;

  @override
  Future<void> submit(core.CollectibleSent signed) async {
    expectSync(approvalHash, isNull);
    expectSync(mon, BigInt.from(90000) * BigInt.from(110000000000));
    approvalHash = signed.hash;
  }

  @override
  Future<List<Map>?> confirmedTransaction(String hash, String sender, String to) async {
    if (hash == grant || hash == approvalHash) {
      if (hash == grant) {
        expectSync((sender, to), (UsernameChain.sponsor, funded));
        mon = BigInt.from(90000) * BigInt.from(110000000000);
      } else {
        expectSync(sender, funded);
        if (sender == seller.address) {
          expectSync(to, UsernameChain.collection);
          approved = _pin.helper;
        } else {
          expectSync(to, StardustChain.token.toLowerCase());
          allowance = listing.price;
        }
      }
      return [
        {'status': '0x1'},
        {'status': '0x1'},
      ];
    }
    expectSync((hash, sender, to), (_tx, UsernameChain.sponsor, _pin.helper));
    const transfer = '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef';
    const sale = '0x8e7e828a53dc72fbf542f7c66d0c9bdb19222943e619157ab7b9e17b3bca93c2';
    const cancel = '0xd8b903b45b812ecba293ee1b008b3412d7135b053b5d38969c6d0f9512023385';
    final key = '0x${core.collectibleRead(_name, 'lookup')!.substring(10)}';
    final from = _word(seller.address), dest = _word(buyer.address);
    final token = StardustChain.token.toLowerCase();
    final logs = [
      if (sent) ...[
        {
          'address': token,
          'topics': [transfer, dest, _word(UsernameChain.treasury)],
          'data': '0x${_uint(saleQuote.fee)}',
        },
        if (!badReceipt)
          {
            'address': token,
            'topics': [transfer, dest, from],
            'data': '0x${_uint(saleQuote.proceeds)}',
          },
        {
          'address': UsernameChain.collection,
          'topics': [transfer, from, dest, key],
          'data': '0x',
        },
        {
          'address': to,
          'topics': [sale, key, from, dest],
          'data': '0x${_uint(listing.price)}${_uint(saleQuote.fee)}${saleQuote.listing.substring(2)}${_uint("7")}',
        },
      ] else
        {
          'address': to,
          'topics': [cancel, key, from],
          'data': '0x${_uint("4")}',
        },
    ];
    final row = {'transactionHash': hash, 'from': sender, 'to': to, 'status': reverted ? '0x0' : '0x1', 'logs': logs};
    return [row, row];
  }
}

Future<bool> _yes(String action, core.StardustListing listing, BigInt cost) async => true;

void main() {
  setUp(() => StardustHere.testAsIPhone(false));
  tearDown(() {
    StardustHere.testAsIPhone(null);
    Me.instance.seedChain(null);
  });

  test('a missing link explains why sales are unavailable before querying the relay', () async {
    final x = _Exchange()..publish();
    final m = await x.market();
    Me.instance.seedChain(null);
    await expectLater(m.offer(), throwsA(isA<StardustSpendError>()));
    expect((x.buys, x.buyer.signatures), (0, 0));
  });

  for (final selling in [true, false]) {
    test('a zero-MON ${selling ? "seller" : "buyer"} signs one specific approval before a separate order', () async {
      final x = _Exchange()..allowance = '0';
      if (selling) {
        x.approved = null;
      } else {
        x.publish();
      }
      final m = await x.market(selling: selling);
      final steps = <String>[];
      Future<bool> review(String action, core.StardustListing item, BigInt fee) async {
        expect(item.price, UsernameChain.stardustUnits.toString());
        expect(fee, steps.isEmpty ? BigInt.from(90000) * BigInt.from(110000000000) : BigInt.zero);
        steps.add(action);
        return true;
      }

      if (selling) {
        final draft = await m.draft(wholePrice: 5000, days: 7);
        expect(await m.list(draft, review), isTrue);
        expect(steps, ['allowSell', 'list']);
        expect(x.seller.signatures, 2);
      } else {
        expect(await m.buy(x.listing, review), isTrue);
        expect(steps, ['allowBuy', 'buy']);
        expect(x.buyer.signatures, 2);
      }
      expect(x.grants, 1);
      expect(x.approvalHash, isNotNull);
    });
  }

  test('a dropped sale reply checks its signed digest without signing or sending again', () async {
    final x = _Exchange()
      ..publish()
      ..lost = true
      ..resolved = false;
    final m = await x.market();
    final offer = await m.offer();
    expect(offer, x.listing);
    expect(x.saleQuote.fee, '150000000000000000000');
    expect(x.saleQuote.proceeds, '4850000000000000000000');
    expect(await m.buy(offer!, _yes), false);
    expect((m.pending, m.hash, x.checks, x.buys, x.buyer.signatures, x.buyReads), (true, null, 1, 1, 1, 2));
    await expectLater(m.buy(offer, _yes), throwsFormatException);
    x.resolved = true;
    expect(await m.confirm(), true);
    expect((m.pending, m.hash, x.checks, x.buys, x.buyer.signatures), (false, _tx, 2, 1, 1));
  });

  test('a missing order needs a finalized deadline and unchanged buyer nonce before leaving pending', () async {
    final x = _Exchange()
      ..publish()
      ..lost = true
      ..resolved = false;
    final m = await x.market();
    expect(await m.buy(x.listing, _yes), isFalse);
    x.offset = 600;
    expect(await m.confirm(), isFalse);
    x.confirmedOffset = 600;
    x.spendNonce = '8';
    expect(await m.confirm(), isFalse);
    x.spendNonce = '7';
    await expectLater(m.confirm(), throwsA(isA<StardustSpendError>()));
    expect((m.pending, x.buyer.signatures), (false, 1));
  });

  test('a finalized revert ends polling and never marks the payment complete', () async {
    final x = _Exchange()
      ..publish()
      ..reverted = true;
    final m = await x.market();
    await expectLater(m.buy(x.listing, _yes), throwsA(isA<StardustSpendError>()));
    expect(m.pending, isFalse);
    expect(x.buys, 1);
  });

  test('a successful receipt missing seller proceeds cannot complete the sale', () async {
    final x = _Exchange()
      ..publish()
      ..badReceipt = true;
    final m = await x.market();
    await expectLater(m.buy(x.listing, _yes), throwsFormatException);
    expect(m.pending, isTrue);
    x.badReceipt = false;
    expect(await m.confirm(), true);
    expect(x.buys, 1);
  });

  test('declines, wrong recipients and changes during review leave the wallet untouched', () async {
    final x = _Exchange()..publish(target: _Signer(4).address);
    final m = await x.market();
    await expectLater(m.offer(), throwsFormatException);
    x.publish(target: x.buyer.address);
    expect(await m.buy(x.listing, (_, _, _) async => false), false);
    x.allowance = '42';
    await expectLater(m.buy(x.listing, _yes), throwsA(isA<DifferentStardustAllowance>()));
    x.allowance = x.listing.price;
    await expectLater(
      m.buy(x.listing, (_, _, _) async {
        x.nonce = '5';
        return true;
      }),
      throwsFormatException,
    );
    x.nonce = '4';
    x.balance = '0';
    await expectLater(m.buy(x.listing, _yes), throwsA(isA<StardustSpendError>()));
    expect((x.buys, x.buyer.signatures), (0, 0));
  });

  test('seller reviews a private listing, then separately signs cancellation', () async {
    final x = _Exchange();
    final m = await x.market(selling: true);
    await expectLater(m.draft(wholePrice: 4999, days: 1), throwsFormatException);
    final item = await m.draft(wholePrice: 5000, target: x.buyer.address, days: 7);
    expect(await m.list(item, _yes), true);
    expect(await m.cancel(item, (_, _, _) async => false), false);
    expect(await m.cancel(item, _yes), true);
    expect((m.pending, x.cancels, x.seller.signatures), (false, 1, 2));
  });
}
