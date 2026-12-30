import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/plugins/username_registrations.dart';
import 'package:uplink_plugin_sdk/username_marketplace.dart';
import 'package:ghost_messaging/ui/people/username_editor.dart';
import 'package:ghost_messaging/ui/wallet/wallet_usernames.dart';
import 'package:ghost_messaging/wallet/username_book.dart';
import 'package:ghost_messaging/wallet/username_chain.dart';
import 'package:ghost_messaging/wallet/username_purchase.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/signer.dart';

import '../../support/list_harness.dart';

const _owner = '0x1111111111111111111111111111111111111111';
const _recipient = '0x2222222222222222222222222222222222222222';
Finder _key(String key) => find.byKey(ValueKey(key));

class _Names extends UsernameChain {
  String owner = _owner;
  String get reply {
    final address = owner.substring(2).padLeft(64, '0');
    final epoch = '1'.padLeft(64, '0');
    return '0x$address${'0' * 64}$epoch$epoch${'0' * 256}';
  }

  @override
  Future<int> usernameCount(String address) async => 2;
  @override
  Future<List<core.CollectibleView>> portfolio(List<String> names) async => [
    for (final name in names)
      core.collectibleView(network: UsernameChain.network, alias: (name: name, reply: reply), now: DateTime.now().millisecondsSinceEpoch)!,
  ];
  @override
  Future<NameState> snapshot(String name, String wallet, {bool bind = false, String? nonceCall}) async => (
    context: (network: UsernameChain.network, alias: (name: name, reply: reply), wallet: wallet, now: DateTime.now().millisecondsSinceEpoch),
    nonce: '0x${'0' * 64}',
    priorityEnd: 0,
    holder: '',
    accountNonce: 0,
  );
  @override
  Future<NameFees> quote(core.CollectibleReview review) async => (nonce: 0, gas: 100000, tip: 2000000000, maxFee: 4000000000);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppState app;
  late UsernamePurchase purchase;
  late _Names chain;
  late List<String> lookups;
  late List<core.CollectiblePayment> payments;
  setUp(() {
    ListPhone([]).install();
    app = AppState()..setTheme('dark');
    chain = _Names();
    lookups = [];
    payments = [];
    purchase = UsernamePurchase.connected(
      chain: chain,
      identity: KeysSigner(NetKeys.fromScalar(Uint8List(32)..last = 1)),
      address: _owner,
      allowed: () => true,
      send: (payment) async {
        payments.add(payment);
        return '0x${'f' * 64}';
      },
      request: (frame, reply) async {
        final request = jsonDecode(frame) as Map;
        expectSync(request['op'], 'lookup');
        final name = request['name'] as String;
        lookups.add(name);
        return jsonEncode({...request, 'status': name == 'takenname' ? 'taken' : 'available', 'ok': true});
      },
    );
  });

  Future<void> open(WidgetTester tester, Widget page) async {
    await pumpScreen(tester, await loadSheet(tester), page, app, theme: 'dark', size: const Size(360, 740), platform: 'mobile');
    await settle(tester);
  }

  UsernameBook book() => UsernameBook(app, purchase.identity.id, purchase.buyer);

  testWidgets('bulk checks distinct names only and restores the wallet queue without authorizing payment', (tester) async {
    await open(tester, WalletUsernames(source: purchase, bulk: true));
    await tester.enterText(find.byType(EditableText), '@Maya, maya Luna takenname admin');
    await tester.tap(_key('bulk-check'));
    await settle(tester);
    expect(lookups, ['maya', 'luna', 'takenname']);
    expect(payments, isEmpty);
    expect(book().queue.toList(), lookups);
    expect(UsernameBook(app, 'other', _owner).queue, isEmpty);
    expect(UsernameBook(app, purchase.identity.id, _recipient).queue, isEmpty);
    expect(find.textContaining('2 ready · 2 MON'), findsOneWidget);
    expect(find.textContaining('Remove invalid'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), '');
    await settle(tester);
    expect(_key('review-next-name'), findsOneWidget);
    book().remember('maya');
    expect(book().queue, ['luna', 'takenname']);
    expect(book().known, contains('maya'));
  });

  testWidgets('a script review has no automatic lookups or access to the saved queue', (tester) async {
    final room = book()..queue.add('privatealias');
    room.save();
    final done = Completer<void>();
    late UsernameRegistrationReview review;
    final client = UsernameRegistrationHost(
      bind: () =>
          () => true,
      present: (value) {
        review = value;
        return done.future;
      },
    );
    final job = (await client.register(['maya', 'takenname']))!;
    await open(tester, WalletUsernames(source: purchase, bulk: true, registration: review));
    expect(lookups, isEmpty);
    expect(find.textContaining('privatealias'), findsNothing);
    expect(find.byType(EditableText), findsNothing);
    expect(find.textContaining('An app requested'), findsOneWidget);
    await tester.tap(_key('bulk-check'));
    await settle(tester);
    expect(lookups, ['maya', 'takenname']);
    expect(payments, isEmpty);
    expect((await client.progress(job.ticket))!.states, {
      'maya': UsernameRegistrationState.ready,
      'takenname': UsernameRegistrationState.unavailable,
    });
    expect(book().queue, ['privatealias']);
    done.complete();
    await tester.pump();
    expect((await client.progress(job.ticket))!.closed, isTrue);
  });

  testWidgets('a remembered name needs new proof and a gift shows the fee and exact recipient before signing', (tester) async {
    book().remember('maya');
    await open(tester, WalletUsernames(source: purchase));
    expect(_key('registered-maya'), findsOneWidget);
    expect(find.textContaining('owns 2 usernames'), findsOneWidget);
    await tester.tap(find.text('Transfer'));
    await settle(tester);
    await tester.enterText(find.byType(EditableText), _owner);
    await tester.tap(_key('review-gift'));
    await settle(tester);
    expect(find.textContaining('different Monad'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), _recipient);
    await tester.tap(_key('review-gift'));
    await settle(tester);
    expect(find.text('Transfer @maya?'), findsOneWidget);
    expect(find.textContaining('0.0004 MON'), findsOneWidget);
    expect(find.text('Confirm transfer'), findsOneWidget);
    expect(find.text(_recipient), findsWidgets);
    await tester.ensureVisible(find.text('Cancel').last);
    await tester.tap(find.text('Cancel').last);
    await settle(tester);
    expect(payments, isEmpty);
    expect(book().known, contains('maya'));
  });

  testWidgets('a transferred name disappears when this wallet no longer owns it', (tester) async {
    book().remember('maya');
    chain.owner = _recipient;
    await open(tester, WalletUsernames(source: purchase));
    expect(_key('registered-maya'), findsNothing);
    expect(book().known, isEmpty);
    expect(payments, isEmpty);
  });

  testWidgets('profile displays linked aliases and directly switches back to the original', (tester) async {
    String? selected = 'luna';
    final calls = <String>[];
    await open(
      tester,
      StatefulBuilder(
        builder: (context, change) => RegisteredUsernames(
          original: 'maya#0123',
          selected: selected,
          names: const ['luna', 'luna', 'sunrise'],
          save: (name) async {
            calls.add(name);
            change(() => selected = name.isEmpty ? null : name);
            return true;
          },
        ),
      ),
    );
    expect(find.text('@luna'), findsOneWidget);
    expect(find.text('Currently displayed'), findsOneWidget);
    await tester.tap(_key('display-as-sunrise'));
    await settle(tester);
    await tester.tap(_key('display-as-'));
    await settle(tester);
    expect(calls, ['sunrise', '']);
    expect(find.text('@maya#0123'), findsOneWidget);
  });
}
