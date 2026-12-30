import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/desktop/ui/qr.dart';
import 'package:ghost_messaging/wallet/username_chain.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/ui/people/username_payment.dart';
import 'package:ghost_messaging/ui/people/username_steps.dart';
import 'package:ghost_messaging/ui/people/username_editor.dart';
import 'package:ghost_messaging/ui/people/collectible_names.dart';
import 'package:ghost_messaging/ui/wallet/wallet_usernames.dart';
import 'package:ghost_messaging/web/app.dart' show reservationFromFragment;
import 'package:uplink_core/uplink_core.dart' as core;

import '../../support/list_harness.dart';

class _Local implements LocalNameCheckout {
  @override
  List<String> get examples => ['mattmattmattmatt', 'Matt'];
  @override
  Future<String?> receiptFor(String typed) async => receipts[typed.toLowerCase()];
  final receipts = <String, String>{};
  bool offline = false;
  String? held;
  final minted = <String>[];

  @override
  Future<core.CollectibleStatus> ask(String typed, String op) async {
    if (offline) throw StateError('Local chain stopped');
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
        units: BigInt.from(10).pow(18), network: 'Anvil', gas: BigInt.from(10).pow(15), allowance: false,
        expires: DateTime.now().millisecondsSinceEpoch + 300000))) {
      return null;
    }
    expect(held, typed.toLowerCase());
    expect(symbol, 'MON');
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

  testWidgets('checkout offers exact Stardust or MON and shows the separate link credit without a funding step', (tester) async {
    ListPhone([]).install();
    final sheet = await loadSheet(tester);
    var selected = false;
    await pumpScreen(tester, sheet, ListView(children: [
      UsernameCurrency(stardust: false, select: (choice) { selected = choice; }),
    ]), AppState()..setTheme('dark'), theme: 'dark', size: const Size(350, 720), platform: 'mobile');
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('username-pay-stardust')));
    await settle(tester);
    expect(selected, isTrue);
    await tester.tap(find.byKey(const ValueKey('username-pay-mon')));
    await settle(tester);
    expect(selected, isFalse);
    for (final binding in [false, true]) {
      await pumpScreen(tester, sheet, ListView(children: [
        UsernameOrder(address: '0x${'a' * 40}', wallet: 'Your Uplink wallet', binding: binding, linkGasCredit: '0.05', review: () {}),
      ]), AppState()..setTheme('dark'), theme: 'dark', size: const Size(350, 720), platform: 'mobile');
      await settle(tester);
      expect(find.text('0.05 MON'), findsOneWidget);
      expect(find.text('1 MON'), findsNothing);
      expect(find.text('5,000 SDUST'), binding ? findsNothing : findsOneWidget);
      expect(find.text('Paid by Uplink'), binding ? findsNothing : findsOneWidget);
      expect(find.text(binding ? 'Link username' : 'Review payment'), findsOneWidget);
    }
  });

  testWidgets('each payment step has one action, with a separate gas-only link after minting', (tester) async {
    ListPhone([]).install();
    final sheet = await loadSheet(tester);
    var changed = 0, reviewed = 0;
    for (final binding in [false, true]) {
      await pumpScreen(tester, sheet, ListView(children:[
        UsernameProgress(stage: binding ? UsernameStage.link : UsernameStage.mint, name: 'mattmattmattmatt'),
        UsernameOrder(address: '0x${'a' * 40}', wallet: 'Your Uplink wallet', binding: binding,
          change: binding ? null : () {changed++;}, review: () {reviewed++;}),
      ]), AppState()..setTheme('dark'), theme: 'dark', size: const Size(350, 720), platform: 'mobile');
      await settle(tester);
      expect(find.text('1 MON'), binding ? findsNothing : findsOneWidget);
      expect(find.text('Change'), binding ? findsNothing : findsOneWidget);
      if (!binding) await tester.tap(find.text('Change'));
      final action = find.text(binding ? 'Link username' : 'Review payment');
      await tester.ensureVisible(action);
      await tester.tap(action);
      await settle(tester);
    }
    expect(changed, 1);
    expect(reviewed, 2);
  });

  testWidgets('only the payer address is in the receive QR, and linking keeps the owner fixed', (tester) async {
    ListPhone([]).install();
    final sheet = await loadSheet(tester);
    const address = '0x3535353535353535353535353535353535353535';
    var reads = 0, swaps = 0;
    for (final binding in [false, true]) {
      final stage = binding ? UsernameStage.link : UsernameStage.mint;
      final funds = InsufficientUsernameFunds(BigInt.zero, total: binding ? BigInt.from(2) * BigInt.from(10).pow(15) : null);
      await pumpScreen(tester, sheet, ListView(children: [
        UsernameProgress(stage: stage, name: 'mattmattmattmatt', funding: true, extraStep: stage),
        UsernameFunding(address: address, binding: binding, funds: funds, refresh: () {reads++;}, change: () {swaps++;}),
      ]), AppState()..setTheme('dark'), theme: 'dark', size: const Size(350, 710), platform: 'mobile');
      await settle(tester);
      expect(find.text(binding ? 'Step 4 of 6' : 'Step 3 of 6'), findsOneWidget);
      expect(find.text(binding ? '0.002 MON' : '1 MON'), findsOneWidget);
      expect(find.text(address), findsOneWidget);
      expect(tester.widget<QrView>(find.byKey(const ValueKey('username-funding-qr'))).data, address);
      expect(find.text('Review payment'), findsNothing);
      final refresh = find.byKey(const ValueKey('username-funding-refresh'));
      await tester.ensureVisible(refresh);
      await settle(tester);
      await tester.tap(refresh);
      await settle(tester);
      final change = find.byKey(const ValueKey('username-funding-switch'));
      if (!binding) {
        await tester.ensureVisible(change);
        await settle(tester);
        await tester.tap(change);
      } else {
        expect(change, findsNothing);
      }
      await settle(tester);
    }
    expect(reads, 2);
    expect(swaps, 1);
  });

  testWidgets('funding panel shows the paying address, mainnet balance and refresh action', (tester) async {
    ListPhone([]).install();
    final address = '0x${'a' * 40}';
    var reads = 0;
    await pumpScreen(tester, await loadSheet(tester), MainnetFunds(address: address, read: (given) async {
      expect(given, address);
      return BigInt.from(++reads) * BigInt.from(10).pow(18);
    }), AppState()..setTheme('dark'), theme: 'dark', size: const Size(350, 660), platform: 'mobile');
    await settle(tester);
    expect(find.text(address), findsOneWidget);
    expect(find.text('1 MON'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('username-funding-balance')));
    await settle(tester);
    expect(find.text('2 MON'), findsOneWidget);
    expect(reads, 2);
  });

  Future<void> open(WidgetTester tester, CollectibleNamesPage page) async {
    ListPhone([]).install();
    await pumpScreen(tester, await loadSheet(tester), page, AppState()..setTheme('dark'),
      theme: 'dark', size: const Size(350, 660), platform: 'mobile');
  }

  testWidgets('the native username page offers batch checkout, plugin previews do not', (tester) async {
    const shortcut = ValueKey('profile-batch-usernames');
    await open(tester, const CollectibleNamesPage());
    expect(find.byKey(shortcut), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await open(tester, CollectibleNamesPage(initialName: 'maya', stillAllowed: () => true));
    expect(find.byKey(shortcut), findsNothing);
    expect(find.byKey(const ValueKey('reserve-name-field')), findsOneWidget);
  });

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
      if (action == 'Cancel reservation') {
        expect(find.text('Step 2 of 5'), findsOneWidget);
        expect(find.text('Choose a wallet'), findsOneWidget);
        expect(find.byKey(const ValueKey('reserve-name-field')), findsNothing);
        expect(find.text('Review payment'), findsNothing);
      } else {
        expect(find.text('Step 1 of 5'), findsOneWidget);
      }
      await tester.tap(find.text(action));
      await settle(tester);
    }
    expect(requests, ['lookup', 'reserve', 'cancel']);
    expect(me.username, isNull);
  });

  testWidgets('local recovery verifies stored receipts and refreshes ownership on reload and hold expiry', (tester) async {
    final local = _Local();
    local.receipts['matt'] = '0x${'a' * 64}';
    local.receipts['mattmattmattmatt'] = '0x${'b' * 64}';
    local.minted.add('matt');
    await open(tester, CollectibleNamesPage(initialName: 'Matt', local: local));
    expect(find.text('@matt is in your local test wallet.'), findsOneWidget);
    expect(find.textContaining('0xaaaaaaaa'), findsOneWidget);
    expect(find.textContaining('0xbbbbbbbb'), findsNothing);
    local.minted.add('mattmattmattmatt');
    await tester.tap(find.text('@mattmattmattmatt'));
    await settle(tester);
    expect(find.textContaining('0xbbbbbbbb'), findsOneWidget);
    local.offline = true;
    final reload = tester.binding.reassembleApplication();
    await settle(tester);
    await reload;
    expect(find.text('Check the local chain and try again.'), findsOneWidget);
    local.offline = false;
    local.minted.clear();
    local.held = 'matt';
    await tester.tap(find.text('@Matt'));
    await settle(tester);
    expect(find.text('Cancel reservation'), findsOneWidget);
    local.held = null;
    await tester.pump(const Duration(minutes: 11));
    await settle(tester);
    expect(find.text('@matt is available.'), findsOneWidget);
  });

  testWidgets('the profile shortcut offers the unnumbered spelling and opens batch registration', (tester) async {
    ListPhone([]).install();
    final me = Me.instance;
    await me.start(MemoryMeStore(), ValueNotifier(0), () => null);
    me.asking = (request) async => {...request, 'ok': true, 'name': 'maya#0003'};
    addTearDown(() => me.asking = null);
    await me.freeName(claim: 'maya');
    await pumpScreen(tester, await loadSheet(tester), Builder(builder: (context) => Center(child: collectibleNamesRow(context))), AppState());
    expect(find.text('Get @maya without the number'), findsOneWidget);
    await tester.tap(find.text('Register premium username'));
    await settle(tester);
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, 'maya');
    await tester.tap(find.byKey(const ValueKey('profile-batch-usernames')));
    await settle(tester);
    expect(tester.widget<WalletUsernames>(find.byType(WalletUsernames)).bulk, isTrue);
  });

  testWidgets('plugin access is rechecked before sending and after a delayed response', (tester) async {
    final pending = Completer<Map<String, dynamic>>();
    var allowed = true, asks = 0;
    Me.instance.asking = (request) async {
      asks++;
      return {...request, ...await pending.future};
    };
    addTearDown(() => Me.instance.asking = null);
    await open(tester, CollectibleNamesPage(initialName: 'maya', stillAllowed: () => allowed));
    await tester.tap(find.text('Check availability'));
    await settle(tester);
    expect(find.text('Please wait…'), findsOneWidget);
    allowed = false;
    pending.complete({'ok': true, 'status': 'available'});
    await settle(tester);
    expect(find.text('Check access and try again.'), findsOneWidget);
    await tester.tap(find.text('Check availability'));
    await settle(tester);
    expect(find.text('Plugin access has been removed.'), findsOneWidget);
    expect(asks, 1);
    allowed = true;
    await tester.tap(find.text('Check availability'));
    await settle(tester);
    expect(find.textContaining('Open your profile in Uplink'), findsOneWidget);
    await tester.tap(find.text('Reserve for 10 minutes'));
    await settle(tester);
    expect(find.text('Sign in to reserve a username.'), findsOneWidget);
    expect(asks, 2);
  });

  testWidgets('search reports directory refusals, protected names and expired holds without offering payment', (tester) async {
    var reply = <String, dynamic>{};
    Me.instance.asking = (request) async => {...request, ...reply};
    addTearDown(() => Me.instance.asking = null);
    await open(tester, CollectibleNamesPage(stillAllowed: () => true));
    Future<void> search(String name, String message) async {
      await tester.enterText(find.byType(EditableText), name);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await settle(tester);
      expect(find.textContaining(message), findsOneWidget);
      expect(find.text('Reserve for 10 minutes'), findsNothing);
    }
    await search('a..b', 'Start with a letter');
    await search('admin', 'can’t be reserved');
    for (final (error, text) in [
      ('conflict', 'hold on another name'),
      ('limit', 'Too many requests'),
      ('disabled', 'aren’t available on this relay'),
      ('down', 'Couldn’t reach the username directory'),
    ]) {
      reply = {'ok': false, 'err': error};
      await search('maya', text);
    }
    reply = {'ok': true, 'status': 'priority'};
    await search('maya', 'Reconnect to Uplink');
    reply = {'ok': true, 'status': 'held', 'expires': DateTime.now().millisecondsSinceEpoch + 300000};
    await search('maya', 'Reserved for you until');
    await tester.pump(const Duration(minutes: 6));
    await settle(tester);
    expect(find.textContaining('The hold expired'), findsOneWidget);
  });

  testWidgets('preview includes the MON network fee, requires confirmation and offers the other name', (tester) async {
    final local = _Local();
    await open(tester, CollectibleNamesPage(initialName: 'Matt', local: local));
    for (final label in ['Check availability', 'Reserve for 10 minutes', 'Mint username']) {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await settle(tester);
    }
    expect(local.minted, isEmpty);
    expect(find.text('USDC'), findsNothing);
    expect(find.text('Network fee'), findsOneWidget);
    expect(find.text('0.001 MON'), findsOneWidget);
    expect(find.text('1.001 MON'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(local.minted, isEmpty);
    await tester.tap(find.text('Mint username'));
    await settle(tester);
    await tester.tap(find.text('Sign and pay 1.001 MON'));
    await settle(tester);
    expect(local.minted, ['matt']);
    expect(find.text('LOCAL TEST WALLET'), findsOneWidget);
    await tester.tap(find.text('@mattmattmattmatt'));
    await settle(tester);
    expect(find.text('Reserve for 10 minutes'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
