import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../../tool/dev/collectible_preview.dart' show LocalChain;

void main() {
  final config = Platform.environment['UPLINK_TEST_NAMES'];
  test('Anvil issues both local names and verifies ownership after payment', () async {
    final chain = await LocalChain.open(config!);
    addTearDown(chain.close);
    for (final (name, symbol) in [('Matt', 'MON'), ('mattmattmattmatt', 'USDC')]) {
      expect((await chain.ask(name, 'lookup')).canReserve, true);
      expect((await chain.ask(name, 'reserve')).status, 'held');
      expect(await chain.mint(name, symbol, (_) async => false), isNull);
      expect((await chain.ask(name, 'lookup')).status, 'held');
      final asks = <bool>[];
      final hash = await chain.mint(name, symbol, (payment) async {
        expect(payment.gas > BigInt.zero, true);
        expect(payment.token, symbol);
        expect(payment.amount, '1');
        asks.add(payment.allowance);
        return true;
      });
      expect(asks, symbol == 'MON' ? [false] : [true, false]);
      expect(hash, matches(RegExp(r'^0x[0-9a-f]{64}$')));
      expect(await chain.receiptFor(name), hash);
      expect((await chain.ask(name, 'lookup')).status, 'minted');
      await expectLater(chain.mint(name, symbol, (_) async => true), throwsStateError);
    }
  }, skip: config == null ? 'Requires a fresh disposable --local-admin Anvil fixture.' : false);
}
