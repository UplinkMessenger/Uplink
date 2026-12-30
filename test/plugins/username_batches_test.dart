import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/plugins/username_batches.dart';
import 'package:ghost_messaging/wallet/username_chain.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_plugin_sdk/username_marketplace.dart';

import '../../packages/uplink_plugin_sdk/example/username_marketplace.dart';
import '../../packages/uplink_plugin_sdk/example/username_marketplace_demo.dart' as demo;

const _payer = '0x1111111111111111111111111111111111111111';
const _recipient = '0x2222222222222222222222222222222222222222';
const _helper = '0x3333333333333333333333333333333333333333';
const _item = UsernameBatchItem('alice');
final _mon = BigInt.from(10).pow(18);

core.BatchApproval _approval(List<UsernameBatchItem> items, String? mismatch) {
  final rows = [for (final item in items) (name: item.name, recipient: item.recipient ?? _payer)];
  final total = BigInt.from(rows.length) * _mon;
  final gas = 200000 + 500000 * rows.length;
  final fee = BigInt.from(gas) * BigInt.two;
  return (
    order: (
      helper: mismatch == 'helper' ? _recipient : _helper,
      payer: mismatch == 'payer' ? _recipient : _payer,
      collection: mismatch == 'collection' ? _recipient : UsernameChain.collection,
      rows: switch (mismatch) {
        'recipient' => [(name: items.first.name, recipient: _recipient)],
        'name' => [(name: 'luna', recipient: _payer)],
        'count' => [],
        _ => rows,
      },
      deadline:
          DateTime.now().millisecondsSinceEpoch ~/ 1000 +
          switch (mismatch) {
            'expired' => -30,
            'tooLong' => 7200,
            _ => 300,
          },
      value: mismatch == 'price' ? '1' : total.toString(),
      data: '0x0123',
    ),
    fees: (nonce: '1', gas: gas.toString(), tip: '1', most: mismatch == 'gas' ? '3' : '2'),
    maximumFee: fee.toString(),
    maximumTotal: mismatch == 'total' ? '1' : (total + fee).toString(),
  );
}

void main() {
  test('offline marketplace example runs without a signing account', demo.main);

  test('pasted rows preserve explicit recipients and reject ambiguous gift columns', () {
    final rows = BatchExample.parse('\uFEFF"Username",Recipient\r\n@Alice,\n"luna","$_recipient"\n\nmaya');
    expect(rows.map((i) => i.name), ['@Alice', 'luna', 'maya']);
    expect(rows.map((i) => i.recipient), [null, _recipient, null]);
    for (final text in ['', 'username,recipient', ',$_recipient', 'alice,one,two', 'alice,"bad', 'alice\n' * 33, 'x' * 8193]) {
      expect(() => BatchExample.parse(text), throwsFormatException);
    }
  });

  late UsernameBatches batches;
  late Set<UsernameBatchScope> granted;
  late Object generation;
  late int chain;
  late List<List<UsernameBatchItem>> checks;
  late int reviews;
  late List<UsernameBatchReview<String>> submissions;
  late bool confirmed;
  late bool previewOnly;
  late bool uncertain;
  String? mismatch;
  Completer<void>? checking;
  Completer<void>? confirming;
  core.BatchSettlement? settlement;

  setUp(() {
    granted = UsernameBatchScope.values.toSet();
    generation = Object();
    chain = 143;
    checks = [];
    reviews = 0;
    submissions = [];
    confirmed = true;
    previewOnly = false;
    uncertain = false;
    mismatch = null;
    checking = confirming = null;
    settlement = null;
    batches = UsernameBatchHost<String>(
      session: (scope) => !granted.contains(scope) ? null : (generation: generation, payer: _payer, chain: chain, registrar: _helper, revision: 2),
      preview: (items, session, current) async => UsernameBatchCheck(
        rows: [for (final item in items) (item: item, availability: UsernameBatchAvailability.available)],
        expiresAt: DateTime.now().add(const Duration(minutes: 1)),
      ),
      check: (items, session, current) async {
        checks.add(items);
        if (mismatch == 'offline') throw StateError('Issuer rejected native request');
        await checking?.future;
        final rows = <UsernameBatchRow>[
          for (final item in items)
            (
              item: item,
              availability: switch (item.name) {
                'deferred' => UsernameBatchAvailability.deferred,
                'unavailable' => UsernameBatchAvailability.taken,
                _ => UsernameBatchAvailability.available,
              },
            ),
        ];
        if (previewOnly) return UsernameBatchCheck(rows: rows, expiresAt: DateTime.now().add(const Duration(minutes: 1)));
        final available = [
          for (final row in rows)
            if (row.availability == UsernameBatchAvailability.available) row.item,
        ];
        return UsernameBatchCheck.fromApproval(rows: rows, authorization: 'native-only', approval: _approval(available, mismatch));
      },
      confirm: (order, current) async {
        reviews++;
        await confirming?.future;
        return confirmed;
      },
      submit: (review) async {
        submissions.add(review);
        if (uncertain) throw TimeoutException('Lost connection after signing');
      },
      refresh: (review) async {
        if (settlement != null) review.settleVerified(settlement!);
      },
    );
  });

  test('local filtering preserves row positions and excludes every duplicate and invalid destination', () async {
    final quote = (await batches.quote(const [
      UsernameBatchItem('@Maya', recipient: _recipient),
      UsernameBatchItem('maya'),
      UsernameBatchItem('maya#1234'),
      UsernameBatchItem('admin'),
      UsernameBatchItem('xena', recipient: '@alice'),
      UsernameBatchItem('sara', recipient: '0x0000000000000000000000000000000000000000'),
      UsernameBatchItem('luca', recipient: _helper),
      UsernameBatchItem('kai', recipient: UsernameChain.collection),
      UsernameBatchItem('UNAVAILABLE'),
      UsernameBatchItem('@Alice'),
    ]))!;
    expect(checks.single.map((i) => i.name), ['unavailable', 'alice']);
    expect(quote.rows.map((row) => row.availability.name), [
      'duplicate',
      'duplicate',
      'invalid',
      'protected',
      'invalidRecipient',
      'invalidRecipient',
      'invalidRecipient',
      'invalidRecipient',
      'taken',
      'available',
    ]);
    expect(quote.rows.clear, throwsUnsupportedError);
    expect(quote.prepaidWei, _mon);
    expect(quote.maximumTotalWei, _mon + BigInt.from(1400000));
    expect(quote.canRegister, isTrue);
    expect(quote.rows.last.item.recipient, isNull);
  });

  test('local rejects and revoked grants never reach the issuer', () async {
    for (final items in <List<UsernameBatchItem>>[
      [],
      List.filled(33, _item),
      [UsernameBatchItem('x' * 129)],
    ]) {
      await expectLater(batches.quote(items), throwsArgumentError);
    }
    final invalid = (await batches.quote(const [UsernameBatchItem('@@')]))!;
    expect(invalid.canRegister, isFalse);
    chain = 10143;
    expect(await batches.quote([_item]), isNull);
    chain = 143;
    granted.remove(UsernameBatchScope.quote);
    expect(await batches.quote([_item]), isNull);
    expect(checks, isEmpty);
  });

  test('a preview cannot gain a signing grant later', () async {
    granted.remove(UsernameBatchScope.register);
    final readOnly = (await batches.quote([_item]))!;
    granted.add(UsernameBatchScope.register);
    expect(checks, isEmpty);
    expect(readOnly.maximumGasWei, isNull);
    expect(await batches.register(readOnly), isNull);
    previewOnly = true;
    final preview = (await batches.quote([_item]))!;
    expect(preview.canRegister, isFalse);
    expect(await batches.register(preview), isNull);
    expect(reviews, 0);
  });

  test('native authorization must match the selected deployment, rows, value, gas and lifetime', () async {
    for (final field in ['helper', 'payer', 'collection', 'recipient', 'name', 'count', 'price', 'gas', 'total', 'expired', 'tooLong']) {
      mismatch = field;
      expect(await batches.quote([_item]), isNull, reason: field);
    }
    expect(reviews, 0);
  });

  test('the issuer cap applies to a submitted chunk independently of the larger import limit', () async {
    final tooMany = List.generate(UsernameChain.batchLimit + 1, (i) => UsernameBatchItem('user$i'));
    expect(await batches.quote(tooMany), isNull);
    expect(checks.single, hasLength(UsernameChain.batchLimit + 1));
    expect(reviews, 0);
  });

  test('private provider errors stay inside the host and release the quote lock', () async {
    mismatch = 'offline';
    expect(await batches.quote([_item]), isNull);
    mismatch = null;
    expect((await batches.quote([_item]))!.canRegister, isTrue);
  });

  test('ignore a check finishing after an account or wallet change', () async {
    checking = Completer<void>();
    final quote = batches.quote([_item]);
    expect(await batches.quote([_item]), isNull);
    generation = Object();
    checking!.complete();
    expect(await quote, isNull);
  });

  test('a single exact quote can request one native confirmation', () async {
    final first = (await batches.quote([_item]))!;
    final current = (await batches.quote([_item]))!;
    final forged = UsernameBatchQuote(
      rows: current.rows,
      expiresAt: current.expiresAt,
      prepaidWei: current.prepaidWei,
      maximumGasWei: current.maximumGasWei,
    );
    expect(await batches.register(first), isNull);
    expect(await batches.register(forged), isNull);
    confirmed = false;
    expect(await batches.register(current), isNull);
    confirmed = true;
    expect(await batches.register(current), isNull);
    expect(reviews, 1);
    expect(submissions, isEmpty);
  });

  test('no concurrent prompts or submission after permission changes', () async {
    confirming = Completer<void>();
    final quote = (await batches.quote([_item]))!;
    final receipt = batches.register(quote);
    expect(await batches.register(quote), isNull);
    expect(await batches.quote([_item]), isNull);
    granted.remove(UsernameBatchScope.register);
    confirming!.complete();
    expect(await receipt, isNull);
    expect(reviews, 1);
    expect(submissions, isEmpty);
  });

  test('uncertain broadcast blocks retries and reconciliation checks row order and exact refund', () async {
    uncertain = true;
    final quote = (await batches.quote(const [
      _item,
      UsernameBatchItem('admin'),
      UsernameBatchItem('luna', recipient: _recipient),
      UsernameBatchItem('maya'),
      UsernameBatchItem('deferred'),
    ]))!;
    final pending = (await batches.register(quote))!;
    expect(pending.pending, isTrue);
    expect(pending.chargedWei, isNull);
    expect(pending.results.clear, throwsUnsupportedError);
    expect(await batches.progress('other-client'), isNull);
    expect(await batches.quote([_item]), isNull);
    final review = submissions.single;
    expect(review.allowed(), isFalse);
    expect(review.order.authorization, 'native-only');
    for (final bad in <core.BatchSettlement>[
      (outcomes: ['minted'], refunded: '0'),
      (outcomes: ['minted', 'minted', 'skipped'], refunded: _mon.toString()),
      (outcomes: ['minted', 'gifted', 'skipped'], refunded: '0'),
      (outcomes: ['minted', 'gifted', 'pending'], refunded: '0'),
    ]) {
      expect(review.settleVerified(bad), isFalse);
    }
    settlement = (outcomes: ['minted', 'gifted', 'skipped'], refunded: _mon.toString());
    final done = (await batches.progress(pending.ticket))!;
    expect(done.pending, isFalse);
    expect(done.results.map((result) => result.name), ['minted', 'excluded', 'gifted', 'skipped', 'excluded']);
    expect(done.refundedWei, _mon);
    expect(done.chargedWei, _mon * BigInt.two);
    expect(review.settleVerified(settlement!), isFalse);
    expect(await batches.register(quote), isNull);
    expect(submissions, hasLength(1));
    generation = Object();
    expect(await batches.progress(done.ticket), isNull);
  });

  test('verified failure leaves zero mint charges, with gas handled separately', () async {
    final quote = (await batches.quote([_item]))!;
    final pending = (await batches.register(quote))!;
    submissions.single.failed();
    final failed = (await batches.progress(pending.ticket))!;
    expect(failed.results.single, UsernameBatchResult.failed);
    expect(failed.chargedWei, BigInt.zero);
    expect(failed.pending, isFalse);
  });
}
