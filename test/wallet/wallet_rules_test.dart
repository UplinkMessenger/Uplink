import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/wallet/pay_card.dart';
import 'package:ghost_messaging/wallet/wallet.dart';

void main() {
  test('WalletConnect accepts exactly 32 lower case hex digits', () {
    expect(
      [
        for (final id in ['af' * 16, 'aF' * 16, '0' * 31, 'x' * 32, 'a' * 33, '']) WcRelayConfig(projectId: id).ready,
      ],
      [true, false, false, false, false, false],
    );
    expect(const WalletApp('example', 'https://wallet.test').pairLink("wc:a+b !'()*~#é"), "https://wallet.test/wc?uri=wc%3Aa%2Bb%20!'()*~%23%C3%A9");
  });

  test('a request id is eight bytes and notes stop after eighty characters', () {
    expect(walletNoteMost, 80);
    expect(WalletPayment.tidyNote('x' * 81), 'x' * 80);
    expect(WalletRequest.newId(), matches(RegExp(r'^[0-9a-f]{16}$')));
  });
}
