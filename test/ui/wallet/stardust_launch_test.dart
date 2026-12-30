import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/wallet/stardust_launch.dart';
import '../../support/list_harness.dart';

void main() {
  Map<String, dynamic> reply(String state) => {
    'ok': true,
    'amount': 5000,
    'days': 90,
    'state': state,
    if (state == 'locked')
      'until': DateTime.utc(2027, 4, 15).millisecondsSinceEpoch,
  };
  const action = ValueKey('stardust-launch-action');
  testWidgets(
    'opening is read only, one deliberate claim and refresh after locking',
    (tester) async {
      final calls = <bool>[];
      final response = Completer<Map<String, dynamic>>();
      final sheet = await loadSheet(tester);
      await pumpScreen(
        tester,
        sheet,
        SingleChildScrollView(
          child: StardustLaunchCard(
            load: (claim) async {
              calls.add(claim);
              if (claim) return response.future;
              return reply(calls.length == 1 ? 'eligible' : 'review');
            },
          ),
        ),
        AppState(),
      );
      await tester.pump();
      expect(calls, [false]);
      expect(find.text('Claim 5,000 Stardust'), findsOneWidget);
      await tester.tap(find.byKey(action));
      await tester.pump();
      expect(calls, [false, true]);
      response.complete(reply('locked'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Locked until'), findsOneWidget);
      await tester.tap(find.byKey(action));
      await tester.pumpAndSettle();
      expect(calls, [false, true, false]);
      expect(find.textContaining('recovery review'), findsOneWidget);
    },
  );
  testWidgets('blocked and malformed states never offer a claim', (
    tester,
  ) async {
    final sheet = await loadSheet(tester);
    for (final s in [
      'account',
      'phone',
      'wallet',
      'paid',
      'used',
      'full',
      'pending',
      'wrong',
    ]) {
      await pumpScreen(
        tester,
        sheet,
        SingleChildScrollView(
          child: StardustLaunchCard(
            key: ValueKey(s),
            load: (claim) async {
              expect(claim, isFalse);
              return s == 'wrong'
                  ? {...reply('eligible'), 'amount': 1}
                  : reply(s);
            },
          ),
        ),
        AppState(),
      );
      await tester.pump();
      expect(find.text('Claim 5,000 Stardust'), findsNothing);
      expect(find.text('5,000 Stardust'), findsOneWidget);
    }
  });
}
