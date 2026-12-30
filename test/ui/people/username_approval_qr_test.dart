import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/desktop/ui/qr.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/me/username_approval_link.dart';
import 'package:ghost_messaging/ui/people/username_approval_qr.dart';
import 'package:ghost_messaging/wallet/wallet.dart';

import '../../support/list_harness.dart';
import '../../support/still_clock.dart';
import '../../support/wallet_harness.dart';

class _NeverUsed extends Fake implements Wallet {}

class _Account extends Fake with ChangeNotifier implements Account {
  @override
  String address = 'example-a';

  void change(String next) {
    address = next;
    notifyListeners();
  }
}

class _Pairing extends Wallet {
  _Pairing() : super(vault: MemoryVault(), config: testConfig);
  int holds = 0;
  bool fail = true;

  @override
  Future<void> load() async {}
  @override
  void hold() => holds++;
  @override
  void release() => holds--;
  @override
  Future<void> startConnecting() async {
    if (fail) throw StateError('offline');
  }
}

void main() {
  int expiry() => DateTime.now().millisecondsSinceEpoch + 300000;

  Future<void> open(WidgetTester tester, Widget page) async {
    ListPhone([]).install();
    await pumpScreen(
      tester,
      await loadSheet(tester),
      page,
      AppState()..setTheme('dark'),
      theme: 'dark',
      size: const Size(350, 690),
      platform: 'desktop',
    );
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 11));
  }

  Future<void> press(WidgetTester tester, String key) async {
    final button = find.byKey(ValueKey(key));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await settle(tester);
  }

  MemoryMeStore signIn() {
    final store = MemoryMeStore()..set('acct_address', '0x1234567890abcdef');
    Account.instance.store = store;
    addTearDown(() => Account.instance = null);
    return store;
  }

  Wallet makeWallet(FakeWcRelay relay, {List<String>? opened}) {
    final wallet = Wallet(
      seat: pumpedCore(),
      config: testConfig,
      vault: MemoryVault(),
      dial: relay.dial,
      phone: opened != null,
      open: (url) async {
        opened?.add(url);
        return false;
      },
      post: FakeChain().post,
      words: () async => null,
      write: (_, _) async => false,
    );
    addTearDown(() async {
      await wallet.shut();
      await wallet.seat.running.end();
    });
    return wallet;
  }

  test('only a canonical public name and a current expiry can prefill a reservation review', () {
    final expires = expiry();
    final link = UsernameApprovalLink.fromHold('maya.chen', expires)!;
    const host = 'https://uplinkmessenger.com/app/#';
    expect(link.url, '${host}hold=maya.chen&until=$expires');
    expect(UsernameApprovalLink.parse(link.url)?.url, link.url);
    expect(UsernameApprovalLink.fromFragment(Uri.parse(link.url).fragment)?.url, link.url);
    for (final url in [
      link.url.replaceFirst('https', 'http'),
      link.url.replaceFirst('.com', '.com.example.org'),
      link.url.replaceFirst('/#', '/?admin=true#'),
      '${host}reserve=maya',
      '${link.url}&operation=mint',
      '${link.url}&wallet=abc',
      '${link.url}&until=$expires',
      '${link.url}\n',
      '${host}hold=maya&until=${expires - 300000}',
      '${host}hold=maya&until=${expires + 600000}',
      '${host}hold=maya&until=${expires}99999999999',
      for (final name in ['Maya', 'admin', 'matt', '@maya', 'maya#1023', 'maya%231023', 'maya/../', 'maya&hold=maya'])
        '${host}hold=$name&until=$expires',
    ]) {
      expect(UsernameApprovalLink.parse(url), isNull, reason: url);
    }
    expect(UsernameApprovalLink.fromHold('maya#1023', expires), isNull);
    expect(UsernameApprovalLink.fromHold('Maya', expires), isNull);
  });

  testWidgets('the local simulator only shows a plain receipt and never touches a wallet', (tester) async {
    await open(
      tester,
      ListView(
        children: [UsernameApprovalQr(name: 'matt', expires: expiry(), local: true, wallet: _NeverUsed())],
      ),
    );
    expect(tester.widget<QrView>(find.byType(QrView)).data, 'Local simulation\n@matt\n1 MON plus simulated gas');
    expect(find.textContaining('requires a live network'), findsOneWidget);
    expect(find.byKey(const ValueKey('username-connect-wallet')), findsNothing);
    await close(tester);
  });

  testWidgets('public QR is only a hint, private WalletConnect is opt-in and makes no transaction request', (tester) async {
    signIn();
    final relay = FakeWcRelay();
    final theirs = FakeWallet(relay);
    final wallet = makeWallet(relay);
    final expires = expiry();
    await open(
      tester,
      ListView(
        children: [UsernameApprovalQr(name: 'maya', expires: expires, local: false, wallet: wallet)],
      ),
    );
    final url = 'https://uplinkmessenger.com/app/#hold=maya&until=$expires';
    expect(tester.widget<QrView>(find.byType(QrView)).data, url);
    expect(relay.dialled, isEmpty);
    await press(tester, 'username-connect-wallet');
    expect(wallet.connectUri, startsWith('wc:'));
    final privateQr = find.byKey(const ValueKey('username-private-wallet-qr'));
    expect(tester.widget<QrView>(privateQr).data, wallet.connectUri);
    expect(tester.widget<QrView>(find.byKey(const ValueKey('username-uplink-hold-qr'))).data, url);
    theirs.pair(wallet.connectUri!);
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(wallet.session, isNotNull, reason: wallet.connectProblem);
    expect(privateQr, findsNothing);
    expect(theirs.requests, isEmpty);
    expect(find.text('Wallet connected'), findsOneWidget);
    await close(tester);
  });

  testWidgets('another page’s WalletConnect code is never shown or cancelled here', (tester) async {
    signIn();
    final wallet = makeWallet(FakeWcRelay());
    await wallet.startConnecting();
    final old = wallet.connectUri!;
    await open(
      tester,
      ListView(
        children: [UsernameApprovalQr(name: 'maya', expires: expiry(), local: false, wallet: wallet)],
      ),
    );
    expect(tester.widget<QrView>(find.byType(QrView)).data, startsWith('https://uplinkmessenger.com/app/#hold='));
    await press(tester, 'username-connect-wallet');
    expect(find.byKey(const ValueKey('username-private-wallet-qr')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    expect(wallet.connectUri, old);
    wallet.cancelConnecting();
    await close(tester);
  });

  testWidgets('a different account immediately closes the public hold and returning cannot revive it', (tester) async {
    final account = _Account();
    Account.instance = account;
    addTearDown(() => Account.instance = null);
    await open(tester, ListView(children: [
      UsernameApprovalQr(name: 'maya', expires: expiry(), local: false, includeWallet: false),
    ]));
    expect(find.byType(QrView), findsOneWidget);
    account.change('example-b');
    await tester.pump();
    expect(find.byType(QrView), findsNothing);
    account.change('example-a');
    await tester.pump();
    expect(find.textContaining('account that made it'), findsOneWidget);
    await close(tester);
  });

  testWidgets('on a phone a failed wallet handoff keeps the private code until the wallet changes', (tester) async {
    final opened = <String>[];
    final wallet = makeWallet(FakeWcRelay(), opened: opened);
    final active = ValueNotifier(wallet);
    addTearDown(active.dispose);
    await open(tester, ValueListenableBuilder<Wallet>(
      valueListenable: active,
      builder: (_, current, _) => UsernameWalletConnect(wallet: current, allowed: () => true),
    ));
    await press(tester, 'username-connect-wallet');
    final uri = wallet.connectUri!;
    expect(opened, isEmpty);
    await tester.tap(find.text('Open MetaMask'));
    await settle(tester);
    expect(opened.single, contains(Uri.encodeComponent(uri)));
    expect(find.textContaining('scan the pairing code'), findsOneWidget);
    expect(tester.widget<QrView>(find.byType(QrView)).data, uri);
    active.value = makeWallet(FakeWcRelay());
    await settle(tester);
    expect(wallet.connectUri, isNull);
    expect(find.byType(QrView), findsNothing);
    await close(tester);
  });

  testWidgets('starting errors and closed attempts release their hold for another try', (tester) async {
    final wallet = _Pairing();
    await open(tester, UsernameWalletConnect(wallet: wallet, allowed: () => true));
    await press(tester, 'username-connect-wallet');
    expect(find.textContaining('Couldn’t start WalletConnect'), findsOneWidget);
    expect(wallet.holds, 0);
    wallet.fail = false;
    await press(tester, 'username-connect-wallet');
    expect(wallet.holds, 1);
    expect(find.text('No connection yet.'), findsOneWidget);
    await tester.tap(find.text('Close pairing'));
    await settle(tester);
    expect(wallet.holds, 0);
    expect(find.text('Connect a wallet'), findsOneWidget);
    await close(tester);
  });

  testWidgets('expiry removes both codes and stops this pairing', (tester) async {
    signIn();
    final wallet = makeWallet(FakeWcRelay());
    await open(
      tester,
      ListView(
        children: [UsernameApprovalQr(name: 'maya', expires: expiry(), local: false, wallet: wallet)],
      ),
    );
    await press(tester, 'username-connect-wallet');
    expect(find.byType(QrView), findsNWidgets(2));
    await tester.pump(const Duration(minutes: 6));
    await tester.pump();
    expect(find.byType(QrView), findsNothing);
    expect(wallet.connectUri, isNull);
    await close(tester);
  });

  for (final scenario in ['exact', 'unavailable', 'busy', 'offline', 'replaced', 'account changed', 'review withdrawn']) {
    testWidgets('scanned hold needs its signed-in account and a fresh review ($scenario)', (tester) async {
      final store = signIn();
      final me = Me.instance;
      await me.start(store, ValueNotifier(0), () => null);
      final link = UsernameApprovalLink.fromHold('maya', expiry())!;
      final requests = <String>[];
      final reviews = <(String, int)>[];
      final pending = Completer<void>();
      final available = ValueNotifier(scenario != 'unavailable');
      addTearDown(available.dispose);
      final waits = scenario == 'account changed' || scenario == 'review withdrawn';
      me.asking = (request) async {
        requests.add(request['op']! as String);
        expect(request['name'], link.name);
        if (waits && requests.length == 2) await pending.future;
        if (scenario == 'offline' && requests.length == 2) throw MeError('offline');
        if (scenario == 'busy' && requests.length == 2) return {...request, 'ok': true, 'status': 'busy'};
        return {
          ...request,
          'ok': true,
          'status': 'held',
          'expires': link.expires + (scenario == 'replaced' && requests.length == 2 ? 1 : 0),
        };
      };
      addTearDown(() => me.asking = null);
      await open(
        tester,
        ValueListenableBuilder<bool>(
          valueListenable: available,
          builder: (_, enabled, _) =>
              UsernameApprovalReview(link: link, onReviewPayment: enabled ? (name, expires) async => reviews.add((name, expires)) : null),
        ),
      );
      expect(requests, isEmpty);
      await press(tester, 'username-review-hold');
      expect(requests, ['lookup']);
      expect(reviews, isEmpty);
      expect(find.text('Review payment'), findsOneWidget);
      await press(tester, 'username-review-hold');
      if (waits) {
        if (scenario == 'account changed') store.set('acct_address', '0xdeadbeef');
        if (scenario == 'review withdrawn') available.value = false;
        await tester.pump();
        pending.complete();
        await settle(tester);
      }
      if (scenario == 'unavailable') {
        expect(find.textContaining('Minting isn’t available yet'), findsOneWidget);
        expect(requests, ['lookup']);
      } else {
        expect(requests, ['lookup', 'lookup']);
      }
      if (scenario == 'offline') expect(find.textContaining('Couldn’t verify this reservation'), findsOneWidget);
      if (scenario == 'exact') {
        expect(reviews, [(link.name, link.expires)]);
      } else {
        expect(reviews, isEmpty);
      }
      await close(tester);
    });
  }
}
