import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account_crypto.dart';
import 'package:ghost_messaging/circles/paid_circle.dart';
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/stardust/stardust_chain.dart';
import 'package:ghost_messaging/ui/circles/circle_paid.dart' show payWords;

/// Paid circles (docs/paid_circles.md): terms as the manifest carries them, the CirclePass's call data, post receipts
/// held to the vector the contract's tests are (contracts/stardust/test/CirclePass.t.sol), and the checks every reader
/// makes of a post that costs.
void main() {
  final one = StardustUnits.one;
  // Key 1 and 2's addresses, as Ethereum's own tests use them.
  final aliceKey = Uint8List.fromList([...List.filled(31, 0), 1]);
  final otherKey = Uint8List.fromList([...List.filled(31, 0), 2]);
  final alice = AccountCrypto.addressOf(AccountCrypto.publicOf(aliceKey));
  Uint8List signA(Uint8List d) => AccountCrypto.signHash(aliceKey, d);
  Uint8List signB(Uint8List d) => AccountCrypto.signHash(otherKey, d);

  CirclePay pay({BigInt? price, int days = 0, BigInt? post}) => CirclePay(
    owner: '0x7E5F4552091A69125d5DfCb7b8C2659029395Bdf',
    tag: '0x${'01' * 32}',
    chain: 10143,
    contract: '0x5FbDB2315678afecb367f032d93F642f64180aa3',
    price: price ?? BigInt.zero,
    periodDays: days,
    postPrice: post ?? BigInt.zero,
  );

  test('a receipt\'s digest is the one the contract signs for', () {
    final d = SpendReceipt.digestOf(pay(), Uint8List.fromList(List.filled(32, 2)), one * BigInt.from(15) ~/ BigInt.from(10));
    expect('0x${NetCrypto.hex(d)}', '0x686e6333fa51860a803884fd5631c8a832d7a5d5ed505eaa46c6cd726128426c');
  });

  test('terms go round the manifest, and nonsense is no terms', () {
    final p = pay(price: one * BigInt.from(100), days: 30, post: one ~/ BigInt.from(10));
    expect(CirclePay.fromJson(p.toJson()), p);
    expect(CirclePay.fromJson({...p.toJson(), 'p': '-1'}), isNull);
    expect(CirclePay.fromJson({...p.toJson(), 'o': 'nobody'}), isNull);
    expect(CirclePay.fromJson('pay'), isNull);
    expect(p.sellsAccess && !p.forever && p.billsPosts, isTrue);
  });

  test('a member on the chain is their id hashed with the tag, not their id', () {
    final m = memberOf(pay().tag, 'someone');
    expect(m.length, 32);
    expect(NetCrypto.hex(m), isNot(contains(NetCrypto.hex('someone'.codeUnits))));
    expect(memberOf('0x${'03' * 32}', 'someone'), isNot(m));
  });

  test('call data is the ABI\'s', () {
    final p = pay(price: one, days: 7);
    final buy = PassCalls.buyCall(p, 'someone', 2, one * BigInt.two);
    // A selector and five words.
    expect(buy.length, 2 + 8 + 5 * 64);
    expect(buy.substring(2, 10), NetCrypto.hex(PassCalls.buy));
    final r = SpendReceipt.sign(pay(post: one), 'someone', one, signA);
    final collect = PassCalls.collectCall(pay(post: one), 'someone', r);
    // Five head words (the last the bytes' offset), the bytes' length, and 65 bytes in three words.
    expect(collect.length, 2 + 8 + (5 + 1 + 3) * 64);
    expect(collect.substring(2 + 8 + 4 * 64, 2 + 8 + 5 * 64), (5 * 32).toRadixString(16).padLeft(64, '0'));
    final account = PassAccount.fromWords([...List.filled(12, 0), ...NetCrypto.unhex(alice.substring(2)), ...List.filled(31, 0), 9, ...List.filled(31, 0), 4, ...List.filled(32, 0)])!;
    expect(account.wallet, alice);
    expect(account.deposited, BigInt.from(9));
    expect(account.open, isTrue);
  });

  group('access', () {
    test('read from what is held, forever and lapsed', () async {
      var now = 1767225600000;
      final access = PaidAccess(call: (_, _, _) async => List.filled(32, 0), clock: () => now);
      final p = pay(price: one, days: 7);
      expect(access.reads(pay(), 'free'), isTrue, reason: 'nothing sold: free to read');
      expect(access.reads(p, 'new'), isNull, reason: 'not asked yet');
      await Future<void>.delayed(Duration.zero);
      expect(access.reads(p, 'new'), isFalse, reason: 'the chain said never');
      access.hold(p, 'paid', until: now ~/ 1000 + 60);
      expect(access.reads(p, 'paid'), isTrue);
      now += 61000;
      expect(access.reads(p, 'paid'), isFalse, reason: 'ran out');
      access.hold(p, 'forever', until: -1);
      expect(access.reads(p, 'forever'), isTrue);
    });

    test('forever on the chain is forever here', () async {
      final access = PaidAccess(call: (_, _, _) async => List.filled(32, 0xff));
      expect(await access.until(pay(price: one), 'x'), -1);
    });
  });

  group('posts', () {
    final p = pay(post: one ~/ BigInt.from(10));
    late PaidAccess access;
    late PaidPosts posts;
    setUp(() {
      access = PaidAccess(call: (_, _, _) async => throw StateError('not asked in these'));
      posts = PaidPosts(access: access);
      access.hold(
        p,
        'alice',
        account: PassAccount(wallet: alice, deposited: one ~/ BigInt.from(4), collected: BigInt.zero, leavingAt: 0),
      );
    });

    test('each post signs a higher total, until the balance runs out', () async {
      final a = posts.next(p, 'alice', signA)!, b = posts.next(p, 'alice', signA)!;
      expect(a.total, one ~/ BigInt.from(10));
      expect(b.total, one ~/ BigInt.from(5));
      expect(posts.next(p, 'alice', signA), isNull, reason: '0.25 holds two posts at 0.1');
      expect(posts.mayPost(p, 'alice'), isFalse);
      final reader = PaidPosts(access: access);
      expect(await reader.pays(p, 'alice', 'm1', a), isTrue);
      expect(await reader.pays(p, 'alice', 'm2', b), isTrue);
    });

    test('a receipt pays for one post only', () async {
      final a = posts.next(p, 'alice', signA)!;
      expect(await posts.pays(p, 'alice', 'm1', a), isTrue);
      expect(await posts.pays(p, 'alice', 'm1', a), isTrue, reason: 'the same post again');
      expect(await posts.pays(p, 'alice', 'm2', a), isFalse, reason: 'copied onto another');
    });

    test('a receipt that isn\'t good pays for nothing', () async {
      expect(await posts.pays(p, 'alice', 'm', null), isFalse);
      expect(await posts.pays(p, 'alice', 'm', SpendReceipt.sign(p, 'alice', one ~/ BigInt.from(10), signB)), isFalse, reason: 'not their wallet');
      expect(await posts.pays(p, 'alice', 'm', SpendReceipt.sign(p, 'alice', one ~/ BigInt.from(20), signA)), isFalse, reason: 'not a whole post');
      expect(await posts.pays(p, 'alice', 'm', SpendReceipt.sign(p, 'alice', one ~/ BigInt.from(10) * BigInt.from(3), signA)), isFalse, reason: 'above the deposit');
      expect(await posts.pays(p, 'bob', 'm', SpendReceipt.sign(p, 'alice', one ~/ BigInt.from(10), signA)), isFalse, reason: 'another member\'s');
      access.hold(
        p,
        'alice',
        account: PassAccount(wallet: alice, deposited: one, collected: BigInt.zero, leavingAt: 1),
      );
      expect(await posts.pays(p, 'alice', 'm', SpendReceipt.sign(p, 'alice', one ~/ BigInt.from(10), signA)), isFalse, reason: 'leaving');
    });

    test('where posts cost nothing, nothing is asked', () async {
      expect(await posts.pays(pay(), 'anyone', 'm', null), isTrue);
    });

    test('totals signed are kept across a restart, and learned from its own posts', () async {
      final kept = <String, String>{};
      posts.onSpent = kept.addAll;
      posts.next(p, 'alice', signA);
      final again = PaidPosts(access: access)..load(kept);
      expect(again.spent(p), one ~/ BigInt.from(10));
      final other = PaidPosts(access: access);
      await other.pays(p, 'alice', 'm', SpendReceipt.sign(p, 'alice', one ~/ BigInt.from(5), signA), me: 'alice');
      expect(other.spent(p), one ~/ BigInt.from(5));
    });
  });

  test('what a circle costs, in words', () {
    expect(payWords(pay(price: one * BigInt.from(10))), '10 Stardust, for life');
    expect(payWords(pay(price: one * BigInt.from(10), days: 30)), '10 Stardust every 30 days');
    expect(payWords(pay(price: one, days: 1, post: one ~/ BigInt.from(4))), '1 Stardust a day · 0.25 Stardust a post');
  });
}
