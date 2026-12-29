import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/ui/people/username_payment.dart';
import 'package:ghost_messaging/ui/people/username_editor.dart';
import 'package:ghost_messaging/ui/people/collectible_names.dart';
import 'package:ghost_messaging/web/app.dart' show reservationFromFragment;
import 'package:uplink_core/uplink_core.dart' as core;

import '../../support/list_harness.dart';

class _Local implements LocalNameCheckout {
  @override
  List<String> get examples => ['mattmattmattmatt', 'Matt'];
  @override
  Future<String?> receiptFor(String typed) async => null;
  String? held;
  final minted = <String>[];

  @override
  Future<core.CollectibleStatus> ask(String typed, String op) async {
    final name = typed.toLowerCase();
    if (op == 'reserve') held = name;
    if (op == 'cancel') held = null;
    return (name: name, status: minted.contains(name) ? 'minted' : held == name ? 'held' : 'available',
      canReserve: held != name && !minted.contains(name),
      expires: held == name ? DateTime.now().millisecondsSinceEpoch + 600000 : null);
  }

  @override
  Future<String?> mint(String typed, String symbol, ApproveUsernamePayment approve) async {
    if (!await approve((name: typed.toLowerCase(), wallet: 'test wallet', contract: 'collection', token: symbol, amount: '1',
        units: BigInt.from(1000000), network: 'Anvil', gas: BigInt.from(1000000), allowance: false,
        expires: DateTime.now().millisecondsSinceEpoch + 300000))) {
      return null;
    }
    expect(held, typed.toLowerCase());
    expect(symbol, 'USDC');
    minted.add(held!);
    held = null;
    return '0x${'a' * 64}';
  }
}

void main() {
  test('only canonical names prefill checkout, never a command or admin name', () {
    expect(reservationFromFragment('reserve=maya.chen'), 'maya.chen');
    for (final fragment in ['reserve=matt', 'reserve=admin', 'reserve=maya&op=reserve', 'reserve=@maya', 'reserve=../', 'invite=maya']) {
      expect(reservationFromFragment(fragment), isNull, reason: fragment);
    }
  });

  Future<void> open(WidgetTester tester, CollectibleNamesPage page) async {
    ListPhone([]).install();
    await pumpScreen(tester, await loadSheet(tester), page, AppState()..setTheme('dark'),
      theme: 'dark', size: const Size(350, 660), platform: 'mobile');
  }

  testWidgets('Display as selects a linked name or restores the original without renaming it', (tester) async {
    await open(tester, const CollectibleNamesPage(initialName: 'maya'));
    final saved = <String>[];
    Future<void> choose(String? current, String next) async {
      final context = tester.element(find.byType(CollectibleNamesPage));
      final sheet = chooseUsername(context, original: 'maya', selected: current, names: ['sunrise', 'moonrise'],
        save: (name) async { saved.add(name); return true; });
      await settle(tester);
      expect(find.text('Display as'), findsOneWidget);
      expect(find.text('@maya'), findsOneWidget);
      expect(find.text('@moonrise'), findsOneWidget);
      await tester.tap(find.text(next));
      await settle(tester);
      await sheet;
    }
    await choose(null, '@sunrise');
    await choose('sunrise', '@maya');
    expect(saved, ['sunrise', '']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('portal prefill requires an explicit lookup and a separate signed-in confirmation', (tester) async {
    final store = MemoryMeStore()..set('acct_address', '0x1234567890abcdef');
    Account.instance.store = store;
    final me = Me.instance;
    await me.start(store, ValueNotifier(0), () => null);
    final requests = <String>[];
    me.asking = (request) async {
      requests.add(request['op']! as String);
      final held = request['op'] == 'reserve';
      return {...request, 'ok': true, 'status': held ? 'held' : 'available',
        if (held) 'expires': DateTime.now().millisecondsSinceEpoch + 600000};
    };
    addTearDown(() {
      me.asking = null;
      Account.instance = null;
    });
    await open(tester, const CollectibleNamesPage(initialName: 'maya'));
    expect(requests, isEmpty);
    for (final action in ['Check availability', 'Reserve for 10 minutes', 'Cancel reservation']) {
      if (action == 'Reserve for 10 minutes') {
        expect(find.textContaining('secondary username'), findsOneWidget);
      }
      await tester.tap(find.text(action));
      await settle(tester);
    }
    expect(requests, ['lookup', 'reserve', 'cancel']);
    expect(me.username, isNull);
  });

  testWidgets('preview explicitly chooses currency and confirms, then offers the other name', (tester) async {
    final local = _Local();
    await open(tester, CollectibleNamesPage(initialName: 'Matt', local: local));
    for (final label in ['Check availability', 'Reserve for 10 minutes', 'USDC', 'Mint username']) {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await settle(tester);
    }
    expect(local.minted, isEmpty);
    expect(find.text('Network fee'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(local.minted, isEmpty);
    await tester.tap(find.text('Mint username'));
    await settle(tester);
    await tester.tap(find.text('Sign and pay 1 USDC'));
    await settle(tester);
    expect(local.minted, ['matt']);
    expect(find.text('LOCAL TEST WALLET'), findsOneWidget);
    await tester.tap(find.text('@mattmattmattmatt'));
    await settle(tester);
    expect(find.text('Reserve for 10 minutes'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
