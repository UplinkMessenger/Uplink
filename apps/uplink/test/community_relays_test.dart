import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/net/relay_rewards.dart';
import 'package:ghost_messaging/ui/community_relays.dart';

import 'support/list_harness.dart';

/// "Run a relay, earn Stardust" with relay proofs on (relay/lib/relay_proofs.dart, docs/relay_proofs.md): the rules
/// say a relay is paid only where enough of Uplink's relays saw it up, and each relay how many did yesterday.
void main() {
  RelayRewards answering(Map<String, Object?> j) => RelayRewards(
        base: Uri.parse('https://deepspaceshipping.co/rewards'),
        transport: (method, url, headers, sent, {required most}) async => (status: 200, headers: const <String, String>{}, body: Uint8List.fromList(utf8.encode(jsonEncode(j)))),
      );

  testWidgets('with proofs, the quorum and how many relays saw each one up', (tester) async {
    final sheet = await loadSheet(tester);
    ListPhone(const []).install();
    await pumpScreen(
      tester,
      sheet,
      CommunityRelaysScreen(
        rewards: answering({
          'rules': {'daily': 20, 'proofs': true, 'quorum': 3},
          'relays': [
            {'relay': 'aa' * 16, 'host': 'seen.example', 'probes': 10, 'up': 10, 'paid': 50, 'seen': 4},
            {'relay': 'bb' * 16, 'host': 'new.example', 'probes': 10, 'up': 10},
          ],
        }),
      ),
      AppState(),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await settle(tester);
    expect(find.textContaining('at least 3 of Uplink\'s relays saw it up'), findsOneWidget);
    expect(find.textContaining('Seen up by 4 relays yesterday'), findsOneWidget);
    expect(find.textContaining('Seen up by'), findsOneWidget, reason: 'a relay not yet paid with proofs says nothing of it');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('from a relay without proofs, nothing of them', (tester) async {
    final sheet = await loadSheet(tester);
    ListPhone(const []).install();
    await pumpScreen(tester, sheet, CommunityRelaysScreen(rewards: answering({'rules': {'daily': 20}, 'relays': []})), AppState());
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await settle(tester);
    expect(find.textContaining('of Uplink\'s relays saw it up'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
