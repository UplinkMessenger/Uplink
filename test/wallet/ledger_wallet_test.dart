import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/wallet/ledger_wallet.dart';
import 'package:ghost_messaging/wallet/username_chain.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:uplink_core/uplink_core.dart' as core;

const _from = '0x3535353535353535353535353535353535353535';
const _to = '0x1234567890123456789012345678901234567890';
final _amount = BigInt.from(1000000000000000000);
final _hash = '0x${'ab' * 32}';

class _Signer extends LedgerDevice {
  int prompts = 0;
  bool live = true;
  bool cancel = false;
  bool leave = false;
  @override
  Future<core.LedgerSigned> send(int account, core.LedgerTransfer order, core.PaymentAsked review) async {
    expect(account, 2);
    expect(order.from, _from);
    expect(review.to, _to);
    expect(review.amount, _amount.toString());
    prompts++;
    if (leave) live = false;
    if (cancel) return (issue: core.LedgerIssue.rejected, sent: null);
    return (issue: null, sent: (raw: '0x010203', hash: _hash));
  }
}

void main() {
  for (final scenario in [
    'approve',
    'decline',
    'cancel on Ledger',
    'leave',
    'switch',
    'higher fee',
    'nonce change',
    'disagree',
    'contract',
    'underfunded',
    'unknown outcome',
  ]) {
    test('hardware MON payment, $scenario', () async {
      var posted = 0, reviews = 0;
      final device = _Signer();
      final chain = UsernameChain(
        via: (uri, body) async {
          final q = jsonDecode(body) as Map;
          final params = q['params'] as List;
          Object submit() {
            posted++;
            expect(params.single, '0x010203');
            if (scenario == 'unknown outcome') throw StateError('timeout');
            return _hash;
          }

          final value = switch (q['method']) {
            'eth_getBalance' => scenario == 'underfunded' ? '0x1' : '0x4563918244f40000',
            'eth_getTransactionCount' =>
              scenario == 'disagree' && uri.host.contains('rpc3') || scenario == 'nonce change' && reviews > 0 ? '0x3' : '0x2',
            'eth_gasPrice' => scenario == 'higher fee' && reviews > 0 ? '0xb2d05e00' : '0x77359400',
            'eth_getCode' => scenario == 'contract' ? '0x01' : '0x',
            'eth_sendRawTransaction' => submit(),
            _ => throw StateError('Unhandled request'),
          };
          return (status: 200, body: utf8.encode(jsonEncode({'jsonrpc': '2.0', 'id': q['id'], 'result': value})), passed: null);
        },
      );
      final session = LedgerSession(device: device, account: 2, address: _from, active: () => device.live, network: chain);
      device.cancel = scenario == 'cancel on Ledger';
      device.leave = scenario == 'leave';
      final payment = session.sendMon(
        to: _to,
        amount: _amount,
        current: () => scenario != 'switch' || reviews == 0,
        approve: (quote) async {
          reviews++;
          expect(quote.value, _amount);
          expect(quote.to, _to);
          expect(quote.mostFee, BigInt.from(46200000000000));
          return scenario != 'decline';
        },
      );
      if (scenario == 'approve') {
        await expectLater(session.sendMon(to: _to, amount: _amount, current: () => true, approve: (_) async => true), throwsA(isA<WalletError>()));
        expect((await payment).hash, _hash);
      } else if (scenario == 'unknown outcome') {
        await expectLater(payment, throwsA(isA<WalletError>().having((e) => e.unsure, 'unsure', true)));
      } else {
        await expectLater(payment, throwsA(isA<WalletError>().having((e) => e.unsure, 'unsure', false)));
      }
      expect(reviews, {'disagree', 'contract', 'underfunded'}.contains(scenario) ? 0 : 1);
      expect(device.prompts, {'approve', 'cancel on Ledger', 'leave', 'unknown outcome'}.contains(scenario) ? 1 : 0);
      expect(posted, {'approve', 'unknown outcome'}.contains(scenario) ? 1 : 0);
    });
  }
}
