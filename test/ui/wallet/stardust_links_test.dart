import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/stardust/stardust_chain.dart';
import 'package:ghost_messaging/ui/wallet/stardust_links.dart';

import '../../support/list_harness.dart';

/// Stardust on the chain's explorer (lib/ui/wallet/stardust_links.dart): each row opens the page it says, and the
/// section reads right to left in Arabic, Persian, Hebrew and Urdu with its hashes still left to right.
const _wallet = '0x70997970C51812dc3A010C7d01b50e0d17dc79C8';
const _tx = '0x5c504ed432cb51138bcf09aa5e8a410dd4a1e204ef84bfed1be16dfba1b22060';

void main() {
  final chain = StardustChain.chain;

  test('the explorer\'s pages: a transaction, an address, the token and one wallet\'s Stardust', () {
    expect(chain.txPage(_tx), 'https://testnet.monadscan.com/tx/$_tx');
    expect(chain.addressPage(StardustChain.bridge), 'https://testnet.monadscan.com/address/0x792F43eF83F90c3577ee06D5C96921568E7e948D');
    expect(StardustChain.tokenPage, 'https://testnet.monadscan.com/token/0xaeeA20c8B730bE209a62D8D82375662ac8A1D7ab');
    expect(StardustChain.holdingsPage(_wallet), 'https://testnet.monadscan.com/token/0xaeeA20c8B730bE209a62D8D82375662ac8A1D7ab?a=$_wallet');
  });

  for (final direction in TextDirection.values) {
    testWidgets('each row opens its page (${direction.name})', (tester) async {
      final sheet = await loadSheet(tester);
      final opened = <String>[];
      await pumpScreen(
        tester,
        sheet,
        SingleChildScrollView(child: StardustChainLinks(address: _wallet, tx: _tx, open: (url) async {
          opened.add(url);
          return true;
        })),
        AppState(),
        direction: direction,
      );
      expect(find.text('STARDUST ON MONAD TESTNET'), findsOneWidget);
      for (final key in ['stardust-link-tx', 'stardust-link-mine', 'stardust-link-token', 'stardust-link-bridge']) {
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pump();
      }
      expect(opened, [chain.txPage(_tx), StardustChain.holdingsPage(_wallet), StardustChain.tokenPage, chain.addressPage(StardustChain.bridge)]);

      // The hash reads left to right either way; the row's mark sits at its start, the right when mirrored.
      final hash = find.text('0x5c50…2060');
      expect(Directionality.of(tester.element(hash)), TextDirection.ltr);
      final row = find.byKey(const ValueKey('stardust-link-tx'));
      final icon = tester.getCenter(find.descendant(of: row, matching: find.byType(AppIcon)).first);
      final label = tester.getCenter(find.descendant(of: row, matching: find.text('View this transaction')));
      expect(direction == TextDirection.rtl ? icon.dx > label.dx : icon.dx < label.dx, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('without a transaction or a wallet, only the contracts', (tester) async {
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const SingleChildScrollView(child: StardustChainLinks()), AppState());
    expect(find.byKey(const ValueKey('stardust-link-tx')), findsNothing);
    expect(find.byKey(const ValueKey('stardust-link-mine')), findsNothing);
    expect(find.byKey(const ValueKey('stardust-link-token')), findsOneWidget);
    expect(find.byKey(const ValueKey('stardust-link-bridge')), findsOneWidget);
  });
}
