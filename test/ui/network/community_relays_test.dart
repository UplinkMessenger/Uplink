import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/net/relay_rewards.dart';
import 'package:ghost_messaging/ui/network/community_relays.dart';

import '../../support/list_harness.dart';

/// "Run a relay, earn Stardust" with relay proofs on (services/relay/lib/relay_proofs.dart, docs/payments/relay-proofs.md): the rules
/// say a relay is paid only where enough of Uplink's relays saw it up, and each relay how many did yesterday.
void main() {
  RelayRewards answering(Map<String, Object?> j) => RelayRewards(
        base: Uri.parse('https://deepspaceshipping.co/rewards'),
        transport: (method, url, headers, sent, {required most}) async => (status: 200, headers: const <String, String>{}, body: Uint8List.fromList(utf8.encode(jsonEncode(j)))),
      );

  Future<void> page(WidgetTester t, CommunityRelaysScreen screen) async {
    ListPhone(const []).install();
    await pumpScreen(t, await loadSheet(t), screen, AppState(), size: const Size(650, 1850));
  }

  final input = find.descendant(of: find.byKey(const ValueKey('reward-hub')), matching: find.byType(EditableText));
  final claim = find.byKey(const ValueKey('reward-claim'));

  testWidgets('an unsigned user can copy the template but cannot submit a claim from the keyboard', (tester) async {
    await page(tester, CommunityRelaysScreen(rewards: answering({'relays': []})));
    final setup = tester.widget<Text>(find.byKey(const ValueKey('reward-lines'))).data;
    expect(setup, contains('GHOST_REWARD_TO=<your Uplink id>'));
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        if (copied.isNotEmpty) throw PlatformException(code: 'denied');
        copied.add(call.arguments['text'] as String);
      }
      return null;
    });
    await tester.tap(find.text('Copy these lines'));
    await settle(tester);
    expect(copied, [setup]);
    expect(find.text('Copied.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await settle(tester);
    await tester.tap(find.text('Copy these lines'));
    await settle(tester);
    expect(find.text("Couldn't copy to the clipboard"), findsOneWidget);
    expect(find.text('Copied.'), findsNothing);
    await tester.enterText(input, 'wss://relay.example/hub');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.text('Sign in first.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('a pending claim ignores Return, preserves the next address and refreshes the list only after success', (tester) async {
    final signer = KeysSigner(NetKeys.generate());
    final pending = Completer<void>();
    final posted = <String>[];
    var reads = 0;
    final rewards = RelayRewards(
      base: Uri.parse('https://relay.invalid/rewards'),
      transport: (method, url, headers, sent, {required most}) async {
        var status = 200;
        Map<String, Object?> answer;
        if (method == 'GET') {
          reads++;
          answer = {
            'relays': [
              if (reads > 1) {'relay': 'aa' * 16, 'host': 'one.example'},
            ],
          };
        } else {
          posted.add(jsonDecode(utf8.decode(sent))['hub'] as String);
          await pending.future;
          if (posted.length == 2) {
            status = 409;
            answer = {'err': 'This name is already claimed'};
          } else {
            answer = {'relay': 'aa' * 16, 'host': 'one.example'};
          }
        }
        return (status: status, headers: const <String, String>{}, body: Uint8List.fromList(utf8.encode(jsonEncode(answer))));
      },
    );
    await page(tester, CommunityRelaysScreen(rewards: rewards, signer: signer));
    expect(tester.widget<Text>(find.byKey(const ValueKey('reward-lines'))).data, contains('GHOST_REWARD_TO=${signer.id}'));
    await tester.tap(claim);
    await settle(tester);
    expect(find.textContaining("Your relay's address first"), findsOneWidget);
    expect(posted, isEmpty);
    const first = 'wss://one.example/hub', second = 'wss://next.example/hub';
    await tester.enterText(input, ' $first ');
    await tester.tap(claim);
    await settle(tester);
    await tester.enterText(input, second);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(posted, [first]);
    expect(reads, 1);
    pending.complete();
    await settle(tester);
    expect(reads, 2);
    expect(find.textContaining('one.example is yours'), findsOneWidget);
    expect(tester.widget<EditableText>(input).controller.text, second);
    await tester.tap(claim);
    await settle(tester);
    expect(posted, [first, second]);
    expect(reads, 2);
    expect(find.textContaining('This name is already claimed'), findsOneWidget);
    expect(tester.widget<EditableText>(input).controller.text, second);
    await tester.tap(claim);
    await settle(tester);
    expect(reads, 3);
    expect(tester.widget<EditableText>(input).controller.text, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 7));
  });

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
