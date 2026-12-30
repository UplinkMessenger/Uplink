import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/paid_circle.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/ui/circles/circle_paid.dart' show payWords;
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:uplink_core/uplink_core.dart' show PassAccount;
import 'package:uplink_crypto/crypto.dart';

import '../support/circle_records.dart';
import '../support/pass_chain.dart';
import '../support/still_clock.dart';
import '../support/wallet_harness.dart' show mayaAddress;

/// Paid circles (docs/payments/paid-circles.md), from the chain's word to a post that is paid for: the rules themselves are
/// native/core/src/circles/pay.rs and native/core/src/money/passes.rs, and held there to what the contract takes.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final one = BigInt.from(10).pow(18), tenth = one ~/ BigInt.from(10);
  CirclePay pay({BigInt? price, int days = 0, BigInt? post}) =>
      CirclePay.make(owner: mayaAddress, tag: '0x${'01' * 32}', price: price ?? BigInt.zero, days: days, postPrice: post ?? BigInt.zero);

  test('terms go round the record, and nonsense is no terms', () {
    final p = pay(price: one * BigInt.from(100), days: 30, post: tenth), said = jsonDecode(p.text) as Map;
    expect(CirclePay.read(p.text), p);
    expect((p.here, said['c'], (said['a'] as String).toLowerCase()), (true, 143, '0x3e0f20d250c43a0a513795d0e64e6d2a53060fba'));
    final retired = CirclePay.read(jsonEncode({...said, 'c': 10143, 'a': '0x0756914Af1A02F5bfaC391eAEDeCE4d1C57EFF05'}))!;
    expect((retired.here, retired.price), (false, p.price));
    expect(CirclePay.read(jsonEncode({...said, 'c': 10143}))!.here, isFalse);
    expect((p.sellsAccess, p.forever, p.billsPosts), (true, false, true));
    expect(CirclePay.read(jsonEncode({...said, 'p': '-1'})), isNull);
    expect(CirclePay.read(jsonEncode({...said, 'o': 'nobody'})), isNull);
    expect(CirclePay.read('pay'), isNull);
  });

  test('what a circle costs, in words', () {
    expect(payWords(pay(price: one * BigInt.from(10))), '10 Stardust, for life');
    expect(payWords(pay(price: one * BigInt.from(10), days: 30)), '10 Stardust every 30 days');
    expect(payWords(pay(price: one, days: 1, post: one ~/ BigInt.from(4))), '1 Stardust a day · 0.25 Stardust a post');
  });

  test('taking a post balance back: open, a week\'s notice, then ready; nothing where nothing is left', () {
    final paid = PaidAccess(() => throw StateError('nothing is asked')), t = paid.now;
    (bool, bool, String, int)? back(int deposited, int collected, int leavingAt) {
      final PassAccount it = (pass: '', id: '', wallet: '', deposited: '$deposited', collected: '$collected', leavingAt: leavingAt, epoch: 0, left: '');
      final back = paid.takeBack(it);
      return back == null ? null : (back.open, back.ready, back.rest, back.days);
    }

    expect(back(5, 5, 0), isNull);
    expect(back(0, 0, 0), isNull);
    expect(back(5, 2, 0), (true, false, '3', 0));
    expect(back(5, 2, t + 6 * 86400 + 60), (false, false, '3', 7));
    expect(back(5, 2, t + 3600), (false, false, '3', 1));
    expect(back(5, 2, t), (false, true, '3', 0));
  });

  group('by the chain\'s word', () {
    final owner = NetKeys.generate(), member = NetKeys.generate();
    late StillClock clock;
    late PassChain chain;
    final ends = <Future<void> Function()>[];
    setUp(() {
      clock = StillClock();
      chain = PassChain(now: () => clock.now().millisecondsSinceEpoch ~/ 1000);
    });
    tearDown(() async {
      for (final end in ends) {
        await end();
      }
      ends.clear();
    });

    /// A device of [who] with the wallet that [number] makes, in the circle that asks [terms].
    Future<({Circles circles, Wallet wallet, Circle circle})> device(NetKeys who, int number, CirclePay terms) async {
      final seat = clock.core();
      final circles = Circles.forTest(signer: KeysSigner(who), seat: seat);
      final wallet = PassWallet(seat, chain, number);
      await wallet.load();
      final public = NetCrypto.hex(owner.public);
      final record = await CircleManifest(owner: public, name: 'Studio', version: 1, extra: {'pay': jsonDecode(terms.signedBy(owner).text)})
          .signedBy(owner.id, owner.public, (b) async => NetCrypto.sign(owner, b));
      final circle = await circles.join(Circle(seed: 'c4' * 32, owner: public, manifest: record));
      ends.add(() async {
        await circles.clear();
        await wallet.shut();
        await seat.running.end();
      });
      return (circles: circles, wallet: wallet, circle: circle);
    }

    test('access is what was paid for, for a time or for good', () async {
      final terms = pay(price: one, days: 7), paid = (await device(member, 1, terms)).circles.paid;
      final at = clock.now().millisecondsSinceEpoch ~/ 1000;
      expect(paid.reads(pay(), 'free'), isTrue, reason: 'nothing sold: free to read');
      chain
        ..paid(terms, 'paid', at + 60)
        ..paid(terms, 'forever', -1);
      expect([for (final who in ['new', 'paid', 'forever']) paid.until(terms, who)], everyElement(isNull), reason: 'not asked yet');
      await clock.pass(Duration.zero);
      expect([for (final who in ['new', 'paid', 'forever']) paid.until(terms, who)], [0, at + 60, -1]);
      expect([for (final who in ['new', 'paid', 'forever']) paid.reads(terms, who)], [false, true, true]);
      await clock.pass(const Duration(seconds: 61));
      expect([for (final who in ['paid', 'forever']) paid.reads(terms, who)], [false, true], reason: 'one ran out');
    });

    test('each post goes with a receipt for more, until the balance runs out, and every reader checks it', () async {
      final terms = pay(post: tenth);
      final hers = await device(member, 1, terms), reader = await device(owner, 2, terms);
      final wallet = hers.wallet.own!, seed = hers.circle.seed, paid = hers.circles.paid;
      chain
        ..asks(terms)
        ..putIn(terms, member.id, wallet.address, one ~/ BigInt.from(4));
      await paid.refresh(hers.circle.manifest.pay!, member.id, wallet.address);

      final receipts = [await paid.stamp(seed, 'm1'), await paid.stamp(seed, 'm2')];
      expect(receipts, [receiptOf(terms, member.id, wallet, tenth, post: 'm1'), receiptOf(terms, member.id, wallet, tenth * BigInt.two, post: 'm2')], reason: 'as the contract checks it');
      expect(await paid.stamp(seed, 'm3'), isNull, reason: '0.25 holds two posts at 0.1');
      expect(paid.mayPost(hers.circle.manifest.pay!, member.id, wallet.address), isFalse);

      final checks = reader.circles.paid;
      expect(await checks.pays(seed, member.id, 'm3', receipts[1]), isFalse, reason: 'a copy arriving first is still invalid');
      expect(await checks.pays(seed, member.id, 'm2', receipts[1]), isTrue, reason: 'the later first');
      expect(await checks.pays(seed, member.id, 'm1', receipts[0]), isTrue);
      expect(await checks.pays(seed, member.id, 'm1', receipts[0]), isTrue, reason: 'the same post again');
      expect(await checks.pays(seed, member.id, 'm3', receipts[0]), isFalse, reason: 'copied onto another');
      expect(await checks.pays(seed, member.id, 'm3', null), isFalse);
      expect(await checks.pays(seed, member.id, 'm3', {...receipts[1]!, 'n': '${tenth ~/ BigInt.two}'}), isFalse, reason: 'not a whole post');
      expect(await checks.pays(seed, member.id, 'm3', receiptOf(terms, member.id, wallet, one, post: 'm3')), isFalse, reason: 'above what was put in');
      expect(await checks.pays(seed, member.id, 'm3', receiptOf(terms, member.id, wallet, tenth, epoch: 2, post: 'm3')), isFalse, reason: 'another epoch');
      expect(await checks.pays(seed, 'bob', 'm3', receiptOf(terms, member.id, wallet, tenth, post: 'm3')), isFalse, reason: 'another member\'s');
      expect(await checks.pays(seed, member.id, 'm3', {...receiptOf(terms, member.id, reader.wallet.own!, tenth, post: 'm3'), 'w': wallet.address}), isFalse, reason: 'not the wallet it names');
      final newest = checks.toCollect(reader.circle.manifest.pay!).single;
      expect((newest.id, newest.wallet, newest.total), (member.id, wallet.address, '${tenth * BigInt.two}'), reason: 'for the payee');
    });

    // A post price that is raised in the circle's record alone is never signed for.
    test('nothing is signed where the price isn\'t the chain\'s', () async {
      final terms = pay(post: tenth), hers = await device(member, 1, terms), wallet = hers.wallet.own!;
      chain
        ..asks(terms, postPrice: tenth ~/ BigInt.two)
        ..putIn(terms, member.id, wallet.address, one);
      await hers.circles.paid.refresh(hers.circle.manifest.pay!, member.id, wallet.address);
      expect(hers.circles.paid.mayPost(hers.circle.manifest.pay!, member.id, wallet.address), isFalse);
      expect(await hers.circles.paid.stamp(hers.circle.seed, 'm1'), isNull);
    });
  });
}
