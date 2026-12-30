import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/people/username_payment.dart';
import 'package:ghost_messaging/ui/people/username_steps.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/own_wallet.dart';
import 'package:ghost_messaging/wallet/username_chain.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../support/list_harness.dart';

const _address = '0x1111111111111111111111111111111111111111';

class _Local extends Fake implements OwnWallet {
  @override
  String get address => _address;
}

class _Payer extends Wallet {
  @override
  final own = _Local();
  @override
  bool usingOwn = true;
  @override
  core.WalletPeer get session => (topic: 'test', name: 'Peer wallet', url: '', about: '', icon: '', opens: false);

  @override
  String addressOn(WalletChain chain) => 'invalid';

  @override
  Future<void> useOwn(bool yes) async {
    usingOwn = yes;
    notifyListeners();
  }
}

UsernamePayment _payment({bool allowance = false, bool binding = false, BigInt? units}) => (
  name: 'maya',
  wallet: _address,
  contract: UsernameChain.collection,
  token: binding ? 'MON' : 'SDUST',
  amount: binding ? '0' : '5,000',
  network: 'Monad Mainnet',
  units: units ?? (binding ? BigInt.zero : UsernameChain.stardustUnits),
  gas: allowance || binding ? BigInt.from(10).pow(15) : BigInt.zero,
  allowance: allowance,
  expires: DateTime.now().millisecondsSinceEpoch + 60000,
);

Future<void> _tap(WidgetTester tester, String text) async {
  final button = find.text(text).last;
  await tester.ensureVisible(button);
  await settle(tester);
  await tester.tap(button);
  await settle(tester);
}

void main() {
  late ListPhone phone;
  setUp(() => phone = ListPhone([])..install());

  testWidgets('sponsored approval and mint each require a separate exact amount and consent', (tester) async {
    await pumpScreen(tester, await loadSheet(tester), const Text('Payment'), AppState());
    final context = tester.element(find.text('Payment'));
    expect(await approveUsernamePayment(context, _payment(units: BigInt.one), mainnet: true, linkGasCredit: '0.05'), isFalse);
    expect(await approveUsernamePayment(context, _payment(allowance: true, units: BigInt.one), mainnet: true, sponsoredAllowance: true), isFalse);
    final approval = approveUsernamePayment(context, _payment(allowance: true), mainnet: true, sponsoredAllowance: true);
    await settle(tester);
    expect(find.text('Allow 5,000 SDUST for @maya?'), findsOneWidget);
    expect(find.textContaining('stays active until used or revoked'), findsOneWidget);
    expect(find.text('0.001 MON'), findsOneWidget);
    await _tap(tester, 'Sign approval');
    expect(await approval, isTrue);

    final mint = approveUsernamePayment(context, _payment(), mainnet: true, linkGasCredit: '0.05');
    await settle(tester);
    expect(find.text('Paid by Uplink'), findsOneWidget);
    expect(find.text('0.05 MON'), findsOneWidget);
    expect(find.textContaining('only if your wallet receives the username'), findsOneWidget);
    await _tap(tester, 'Cancel');
    expect(await mint, isFalse);
  });

  testWidgets('linking with a connected wallet discloses the public association and fee', (tester) async {
    await pumpScreen(tester, await loadSheet(tester), const Text('Payment'), AppState());
    final link = approveUsernamePayment(tester.element(find.text('Payment')), _payment(binding: true), binding: true, mainnet: true, external: true);
    await settle(tester);
    expect(find.text('Link @maya to this account?'), findsOneWidget);
    expect(find.textContaining('public together'), findsOneWidget);
    expect(find.textContaining('before signing'), findsOneWidget);
    expect(find.text('0.001 MON'), findsNWidgets(2));
    await _tap(tester, 'Continue in wallet');
    expect(await link, isTrue);
  });

  testWidgets('only the built-in payer can choose Stardust and changing wallets requires a current checkout', (tester) async {
    final wallet = _Payer();
    final choices = <bool>[];
    var allowed = true;
    var changes = 0;
    final sheet = await loadSheet(tester);
    final app = AppState();
    Future<void> show(bool binding) => pumpScreen(tester, sheet, ListView(children: [
      UsernamePayer(wallet: wallet, allowed: () => allowed, binding: binding, stardust: !binding,
        selectStardust: choices.add, useWallet: () => changes++),
    ]), app);
    await show(false);
    await _tap(tester, '1 MON plus gas');
    expect(choices, [false]);
    await _tap(tester, 'Peer wallet');
    expect(wallet.usingOwn, isFalse);
    expect(find.byType(UsernameCurrency), findsNothing);
    await show(true);
    expect(find.textContaining('Linking only costs gas'), findsOneWidget);
    // A malformed peer address must be rejected before attempting a balance read.
    expect(find.text('Unavailable'), findsOneWidget);
    allowed = false;
    await _tap(tester, 'Your Uplink wallet');
    expect(changes, 1);
    await show(false);
    allowed = true;
    await _tap(tester, 'Your Uplink wallet');
    expect(changes, 2);
    expect(wallet.usingOwn, isTrue);
    expect(find.byType(UsernameCurrency), findsOneWidget);
  });

  testWidgets('both funding views copy the payer address to the clipboard', (tester) async {
    final sheet = await loadSheet(tester);
    for (final view in [
      MainnetFunds(address: _address, read: (_) async => BigInt.zero),
      UsernameFunding(address: _address, binding: false, funds: InsufficientUsernameFunds(BigInt.zero), refresh: null),
    ]) {
      await pumpScreen(tester, sheet, ListView(children: [view]), AppState());
      await _tap(tester, 'Copy');
    }
    expect(phone.copied, [_address, _address]);
    await tester.pump(const Duration(seconds: 5));
  });
}
