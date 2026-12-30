import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/stardust/stardust_chain.dart';
import 'package:ghost_messaging/stardust/stardust_v2.dart';
import 'package:ghost_messaging/ui/wallet/stardust_launch.dart';
import '../../support/list_harness.dart';
import '../../support/stardust_relay.dart';

class _Bonus extends StardustV2 {
  _Bonus(this.reply) : super(api: StardustRelay().api());
  final Map<String, dynamic> reply;
  final requests = <bool>[];

  @override
  Future<Map<String, dynamic>> launchBonus(bool claim) async {
    requests.add(claim);
    return reply;
  }
}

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
  testWidgets('a launch reminder cannot claim after the linked wallet changes', (tester) async {
    final previous = StardustV2.instance;
    final bonus = StardustV2.instance = _Bonus(reply('eligible'));
    addTearDown(() {
      StardustV2.instance = previous;
      bonus.dispose();
      Me.instance.seedChain(null);
    });
    Me.instance.seedChain(null);
    await pumpScreen(tester, await loadSheet(tester), const Text('Wallet'), AppState());
    final drawer = showLaunchReminder(tester.element(find.text('Wallet')));
    await settle(tester);
    expect(find.text('5,000 Stardust launch bonus'), findsOneWidget);
    expect(find.text('Claim 5,000 Stardust'), findsOneWidget);
    expect(bonus.requests, [false]);
    Me.instance.seedChain({
      'chain': 143,
      'token': StardustChain.token,
      'wallet': StardustRelay.holder,
      'balance': 0,
    });
    await tester.tap(find.byKey(action));
    await settle(tester);
    expect(bonus.requests, [false]);
    expect(find.text('Claim 5,000 Stardust'), findsNothing);
    Navigator.of(tester.element(find.byKey(action))).pop();
    await settle(tester);
    await drawer;
  });

  testWidgets(
    'the portfolio banner opens details without claiming and hides completed offers',
    (tester) async {
      final sheet = await loadSheet(tester);
      var views = 0;
      for (final state in [
        'eligible',
        'phone',
        'wallet',
        'locked',
        'full',
        'used',
        'paid',
        'review',
        'pending',
      ]) {
        final calls = <bool>[];
        await pumpScreen(
          tester,
          sheet,
          StardustLaunchCard(
            key: ValueKey(state),
            load: (claim) async {
              calls.add(claim);
              return reply(state);
            },
            onView: () => views++,
          ),
          AppState(),
          size: const Size(360, 720),
        );
        await tester.pumpAndSettle();
        final banner = find.byKey(const ValueKey('wallet-launch-banner'));
        if (const {'eligible', 'phone', 'wallet'}.contains(state)) {
          expect(banner, findsOneWidget);
          await tester.tap(banner);
          await tester.pumpAndSettle();
        } else {
          expect(banner, findsNothing);
        }
        expect(calls, [false]);
      }
      expect(views, 3);
    },
  );

  testWidgets(
    'reminder counts only foreground time and runs once per account',
    (tester) async {
      final app = AppState();
      var foreground = false, shows = 0;
      final calls = <bool>[];
      StardustLaunchReminder begin() => StardustLaunchReminder(
        app: app,
        ready: () => foreground,
        owner: () => 'first',
        read: (claim) async {
          calls.add(claim);
          return reply('eligible');
        },
        show: () => shows++,
      );
      final reminder = begin();
      await tester.pump(const Duration(minutes: 8));
      foreground = true;
      await tester.pump(const Duration(minutes: 2, seconds: 59));
      expect(calls, isEmpty);
      await tester.pump(const Duration(seconds: 1));
      expect(shows, 1);
      reminder.dispose();
      final again = begin();
      await tester.pump(const Duration(minutes: 4));
      again.dispose();
      expect(shows, 1);
      expect(calls, [false]);
    },
  );

  testWidgets(
    'a changed account or existing claim suppresses a delayed reminder',
    (tester) async {
      var owner = 'first', shows = 0;
      final response = Completer<Map<String, dynamic>>();
      final reminder = StardustLaunchReminder(
        app: AppState(),
        ready: () => true,
        owner: () => owner,
        read: (claim) async =>
            owner == 'first' ? response.future : reply('locked'),
        show: () => shows++,
      );
      await tester.pump(const Duration(minutes: 3));
      owner = 'second';
      response.complete(reply('eligible'));
      await tester.pump(const Duration(minutes: 4));
      reminder.dispose();
      expect(shows, 0);
    },
  );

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
