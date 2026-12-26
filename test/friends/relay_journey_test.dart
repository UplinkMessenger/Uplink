// One friend request between two relays, through the real screens on both sides, accepted and declined. The relays run
// in memory; test/live/relay_journey_live_test.dart does the same on the real ones.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/net/official_relays.dart';

import '../live/live_kit.dart' show networkStep;
import '../support/relay_app.dart';
import '../support/relay_net.dart';
import '../support/relay_pairs.dart';
import '../support/request_journey.dart';

void main() {
  testWidgets('a failed network step preserves the original error without repeating the action', (t) async {
    final failure = StateError('transfer failed');
    var attempts = 0;
    await expectLater(networkStep<void>(t, () async {
      attempts++;
      throw failure;
    }), throwsA(same(failure)));
    expect(attempts, 1);
    expect(await networkStep<String?>(t, () async => null), isNull);
  });

  testWidgets('one transfer can wait for both a pending widget refresh and a network callback', (tester) async {
    var refresh = false;
    var arrived = false;
    final pending = Future<void>.delayed(const Duration(milliseconds: 80), () => refresh = true);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      arrived = true;
    });
    expect(refresh, isFalse);
    await waitForUi(tester, 'file notification', () => arrived && refresh, within: const Duration(seconds: 3));
    await pending;
    expect(refresh, isTrue);
    expect(arrived, isTrue);
  });

  test('closing an account while its friends list is being saved does not notify a disposed list', () async {
    final net = RelayNet();
    final port = RelayApp(net, 'alex', net.relay('a.test'));
    addTearDown(port.stop);
    final list = Buddies(port);
    final saving = list.block('test-peer', username: 'maya');
    list.dispose();
    await saving;
    expect(port.list, contains('maya'));
  });

  test('A/B covers every official relay and never pairs a relay with itself', () {
    for (final codes in ['', 'sea,ewr,fra', 'sea,ewr']) {
      final pairs = relayPairs(codes);
      final expected = codes.isEmpty ? officialRelays.map((r) => r.code) : codes.split(',');
      expect({
        for (final (a, b) in pairs) ...[a.code, b.code],
      }, expected.toSet());
      expect(pairs.every((p) => p.$1 != p.$2), isTrue);
      expect(pairs.length, (expected.length + 1) ~/ 2);
    }
    expect(() => relayPairs('sea,nope'), throwsArgumentError);
    expect(() => relayPairs('sea,sea'), throwsArgumentError);
  });

  for (final direction in TextDirection.values) {
    for (final decline in [true, false]) {
      testWidgets('friend request across independent relays, ${decline ? 'declined' : 'accepted'} in ${direction.name}', (tester) async {
        final net = RelayNet();
        // Made where time is the real one, as their networks run.
        final (a, b) = (await tester.runAsync(() async => (RelayApp(net, 'alex', net.relay('a.test')), RelayApp(net, 'maya', net.relay('b.test')))))!;
        try {
          await tester.runAsync(() async {
            await a.start();
            await b.start();
          });
          await requestThroughUi(
            tester,
            a: a.buddies,
            b: b.buddies,
            from: a.name,
            to: b.name,
            address: 'maya@b.test',
            receivedAs: 'alex@a.test',
            decline: decline,
            direction: direction,
            size: direction == TextDirection.rtl ? const Size(360, 740) : const Size(1200, 790),
          );
          if (!decline) {
            expect(a.buddies.friends.single.id, b.id);
            expect(b.buddies.friends.single.id, a.id);
          }
        } finally {
          await tester.pumpWidget(const SizedBox());
          await tester.runAsync(() => Future.wait([a.stop(), b.stop()]));
          await tester.pump(const Duration(seconds: 5));
        }
      });
    }
  }
}
