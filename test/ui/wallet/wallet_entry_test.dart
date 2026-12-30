import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/plugins/username_registrations.dart';
import 'package:ghost_messaging/stardust/stardust_v2.dart';
import 'package:ghost_messaging/ui/wallet/wallet_entry.dart';
import 'package:ghost_messaging/ui/wallet/wallet_history_chart.dart';
import 'package:ghost_messaging/ui/wallet/wallet_home.dart';
import 'package:ghost_messaging/ui/wallet/wallet_usernames.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/ledger_wallet.dart';
import 'package:ghost_messaging/wallet/own_wallet.dart';
import 'package:ghost_messaging/wallet/rpc.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:glacier/glacier.dart' show GlacierSwitch;
import 'package:uplink_core/uplink_core.dart' as core;

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';
import '../../support/stardust_relay.dart';
import '../../support/still_clock.dart';
import '../../support/wallet_harness.dart';

const _address = '0x3535353535353535353535353535353535353535';

class _Account extends Fake with ChangeNotifier implements Account {
  @override
  String? address = _address;
  void leaveAccount() {
    address = null;
    notifyListeners();
  }
}

class _SwitchingWallet extends Wallet {
  _SwitchingWallet(this.own) : super(vault: MemoryVault(), config: testConfig);
  final pairing = Completer<void>();
  @override
  Future<void> startConnecting() => pairing.future;
  @override
  OwnWallet? own;
  @override
  bool get loaded => true;
  @override
  Future<void> wake() async {}
  @override
  bool get usingOwn => false;
  @override
  Future<void> useOwn(bool yes) async {
    own = null;
  }
}

class _Device extends LedgerDevice {
  @override
  bool available = true;
  final previews = <int>[], logins = <int>[];
  core.LedgerAccount response = (address: _address, issue: null);
  Completer<core.LedgerAccount>? wait;
  final sent = <core.LedgerTransfer>[];
  @override
  Future<core.LedgerSigned> send(int account, core.LedgerTransfer order, core.PaymentAsked review) async {
    sent.add(order);
    return (issue: core.LedgerIssue.rejected, sent: null);
  }

  @override
  Future<core.LedgerAccount> preview(int number) async {
    previews.add(number);
    return (address: _address, issue: null);
  }

  @override
  Future<core.LedgerAccount> login(int number, String address) async {
    expect(address, _address);
    logins.add(number);
    if (wait != null) return wait!.future;
    return response;
  }
}

void main() {
  late Wallet wallet;
  late FakeWcRelay relay;
  late _Device device;
  late AppState state;
  bool priced = false;
  final reads = <String>[];
  final heights = <int>[];
  String hex(int n) => '0x${n.toRadixString(16)}';
  setUp(() {
    device = _Device();
    state = AppState()..setTheme('dark');
    relay = FakeWcRelay();
    priced = false;
    reads.clear();
    heights.clear();
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final post = ChainRpc.post;
    addTearDown(() => ChainRpc.post = post);
    ChainRpc.post = (url, body) async {
      final request = jsonDecode(body) as Map;
      final params = request['params'] as List;
      int height() => int.parse(params.first as String);
      Object balance() {
        reads.add(params.first as String);
        final block = params.last == 'latest' ? 4000000 : int.parse(params.last as String);
        if (params.last != 'latest') heights.add(block);
        final n = (4000000 - block) ~/ 27000;
        return hex([785, 746, 712, 739, 632, 631, 502, 523, 498][n.clamp(0, 8)] * 10000000000000000);
      }

      String call() {
        final query = params.first as Map;
        final data = query['data'] as String;
        String word(int value) => value.toRadixString(16).padLeft(64, '0');
        if (query['to'] != core.portfolioReader()) {
          expect(data, startsWith('0x70a08231'));
          reads.add('0x${data.substring(data.length - 40)}');
          return '0x${word(0)}';
        }
        // Each multicall reads the same verified Ledger address. The first
        // two blocks calibrate the clock. The newest is also the last point.
        expect(data, core.portfolioQuery(_address));
        reads.add(_address);
        final block = int.parse(params.last as String);
        heights.add(block);
        final age = 4000000 - block;
        final amount = [785, 746, 712, 739, 632, 631, 502, 523, 498][(age ~/ 27000).clamp(0, 8)];
        final at = now - age * 2 ~/ 5;
        // A one-dollar quote with exponent -8 at this block. Without a
        // valid price the same chart must fall back to showing MON.
        final price = priced ? '${word(100000000)}${word(0)}${'f' * 63}8${word(at)}' : word(0);
        final rows = [word(at), word(amount * 10000000000000000), word(0), word(0), word(0), price, price];
        var offset = rows.length * 32;
        final offsets = StringBuffer();
        final body = StringBuffer();
        for (final row in rows) {
          offsets.write(word(offset));
          body.write(word(1) + word(64) + word(row.length ~/ 2) + row);
          offset += 96 + row.length ~/ 2;
        }
        return '0x${word(32)}${word(rows.length)}$offsets$body';
      }

      final value = switch (request['method']) {
        'eth_call' => call(),
        'eth_blockNumber' => hex(4000000),
        'eth_gasPrice' => hex(2000000000),
        'eth_getTransactionCount' => '0x1',
        'eth_getCode' => '0x',
        'eth_getBlockByNumber' => {'number': params.first, 'timestamp': hex(height() * 2 ~/ 5)},
        'eth_getBalance' => balance(),
        _ => throw StateError('Unexpected request ${request["method"]}'),
      };
      return (status: 200, body: utf8.encode(jsonEncode({'jsonrpc': '2.0', 'id': 1, 'result': value})), passed: null);
    };
    wallet = Wallet(
      seat: pumpedCore(),
      config: testConfig,
      vault: MemoryVault(),
      dial: relay.dial,
      open: (_) async => true,
      post: FakeChain().post,
      write: (_, _) async => true,
      words: () async => 'test test test test test test test test test test test junk'.split(' '),
    );
  });
  tearDown(() async {
    await wallet.shut();
    await wallet.seat.running.end();
  });

  Future<void> open(WidgetTester t, {bool phone = false}) async {
    if (!wallet.loaded) await wallet.load();
    final h = await SpaceHarness.load(t);
    await pumpScreen(
      t,
      h.sheet,
      WalletEntry(wallet: wallet, device: device),
      state,
      size: phone ? const Size(375, 812) : const Size(1152, 816),
      platform: phone ? 'android' : 'desktop',
    );
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 1));
  }

  Finder key(String name) => find.byKey(ValueKey(name));
  Future<void> press(WidgetTester t, String name) async {
    await t.ensureVisible(key(name));
    await settle(t);
    await t.tap(key(name));
    await settle(t);
  }

  void useIdentity(String owner) {
    final previous = StardustV2.instance;
    final service = StardustV2.instance = StardustV2(api: StardustRelay().api(NamedSigner(owner)));
    addTearDown(() {
      StardustV2.instance = previous;
      service.dispose();
    });
  }

  testWidgets('Ledger portfolio, balances and digest use only the verified wallet and cache the active range', (t) async {
    useIdentity('hardware');
    priced = true;
    final stored = <String, String>{};
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'secretKeep') stored[call.arguments['name'] as String] = call.arguments['value'] as String;
      if (call.method == 'secretRead') return stored[call.arguments['name']];
      return null;
    });
    final opened = <String>[];
    await wallet.load();
    await pumpScreen(
      t,
      await loadSheet(t),
      WalletHome(
        wallet: wallet,
        ledger: LedgerSession(device: device, account: 1, address: _address, active: () => true),
        open: (url) async {
          opened.add(url);
          return true;
        },
      ),
      state,
      size: const Size(1200, 1200),
      platform: 'desktop',
    );
    expect(find.text('Portfolio value'), findsOneWidget);
    expect(find.text(r'$7.85'), findsOneWidget);
    expect(find.textContaining('Excludes Stardust'), findsOneWidget);
    final cache = jsonDecode(stored.values.single) as Map;
    expect(cache['account'], 'hardware');
    expect(cache['wallet'], _address);
    expect(cache['period'], 604800);
    expect(cache['points'], hasLength(9));
    expect(cache['points'].last.last, '785');
    final before = heights.length;
    await press(t, 'wallet-overview-refresh');
    expect(heights.length, before + 10);
    final balanceReads = reads.length;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(t);
    expect(reads.length, greaterThan(balanceReads));
    await press(t, 'wallet-home-coin-143');
    expect(find.text('Change · 1W'), findsOneWidget);
    expect(find.textContaining('As of '), findsOneWidget);
    t.view.physicalSize = const Size(760, 1900);
    await settle(t);
    expect(find.textContaining('% · 1W'), findsWidgets);
    await press(t, 'wallet-home-place-overview');
    await press(t, 'wallet-home-action-activity');
    expect(find.text('+2.87'), findsOneWidget);
    expect(find.text('No change in sampled balances'), findsNWidgets(6));
    await press(t, 'wallet-mainnet-history');
    expect(opened, [WalletChain.monad.addressPage(_address)]);
    expect(reads.toSet(), {_address});
    expect(device.sent, isEmpty);
    await close(t);
  });

  testWidgets('leaving the account or replacing the device invalidates a verified session', (t) async {
    useIdentity('switching');
    final account = _Account();
    final old = Account.instance;
    Account.instance = account;
    addTearDown(() {
      Account.instance = old;
      account.dispose();
    });
    final selected = ValueNotifier(device);
    addTearDown(selected.dispose);
    await wallet.load();
    await pumpScreen(
      t,
      await loadSheet(t),
      ValueListenableBuilder(
        valueListenable: selected,
        builder: (_, current, _) => WalletEntry(wallet: wallet, device: current),
      ),
      state,
    );
    await press(t, 'wallet-enter-ledger');
    await press(t, 'ledger-verify');
    await press(t, 'ledger-verify');
    final session = t.widget<WalletHome>(find.byType(WalletHome)).ledger!;
    account.leaveAccount();
    await settle(t);
    expect(session.active(), isFalse);
    expect(key('wallet-enter-own'), findsOneWidget);
    await press(t, 'wallet-enter-ledger');
    await press(t, 'ledger-verify');
    selected.value = _Device();
    await settle(t);
    expect(key('ledger-preview-address'), findsNothing);
    expect(key('wallet-enter-ledger'), findsOneWidget);
    await close(t);
  });

  for (final removedBeforeTap in [true, false]) {
    testWidgets('a built-in wallet removed ${removedBeforeTap ? 'before a tap' : 'while switching'} cannot open', (t) async {
      await wallet.load();
      final switching = _SwitchingWallet(wallet.own);
      addTearDown(switching.dispose);
      await pumpScreen(t, await loadSheet(t), WalletEntry(wallet: switching), state);
      if (removedBeforeTap) switching.own = null;
      await t.tap(key('wallet-enter-own'));
      await settle(t);
      expect(find.byType(WalletHome), findsNothing);
      expect(find.text('Set up your Uplink wallet'), removedBeforeTap ? findsNWidgets(2) : findsOneWidget);
      if (!removedBeforeTap) expect(find.text('Check the wallet address.'), findsOneWidget);
      await close(t);
    });
  }

  testWidgets('a plugin registration is passed to the selected wallet only after verification', (t) async {
    late UsernameRegistrationReview review;
    final done = Completer<void>();
    final host = UsernameRegistrationHost(
      bind: () =>
          () => true,
      present: (request) {
        review = request;
        return done.future;
      },
    );
    addTearDown(done.complete);
    expect(await host.register(['maya.chen']), isNotNull);
    await wallet.load();
    await pumpScreen(t, await loadSheet(t), WalletEntry(wallet: wallet, device: device, registration: review), state);
    await press(t, 'wallet-enter-ledger');
    await press(t, 'ledger-verify');
    expect(find.byType(WalletUsernames), findsNothing);
    await press(t, 'ledger-verify');
    final page = t.widget<WalletUsernames>(find.byType(WalletUsernames));
    expect(page.bulk, isTrue);
    expect(page.registration, same(review));
    expect(page.ledger!.address, _address);
    expect(device.sent, isEmpty);
    await close(t);
  });

  testWidgets('back while connecting ignores a late pairing response', (t) async {
    final switching = _SwitchingWallet(null);
    addTearDown(switching.dispose);
    await pumpScreen(t, await loadSheet(t), WalletEntry(wallet: switching), state);
    await press(t, 'wallet-enter-connect');
    expect(find.text('Connecting…'), findsOneWidget);
    await t.tap(find.text('Back'));
    await settle(t);
    switching.pairing.complete();
    await settle(t);
    expect(key('wallet-enter-own'), findsOneWidget);
    expect(find.byType(WalletHome), findsNothing);
    await close(t);
  });

  testWidgets('a rejected WalletConnect pairing can retry without reusing the old QR link', (t) async {
    final peer = FakeWallet(relay)..approve = false;
    await open(t);
    await t.tap(find.byType(GlacierSwitch));
    await settle(t);
    expect(t.widget<GlacierSwitch>(find.byType(GlacierSwitch)).checked, isTrue);
    await press(t, 'wallet-enter-connect');
    final link = wallet.connectUri!;
    peer.pair(link);
    await t.pump();
    await t.pump(const Duration(seconds: 4));
    await settle(t);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.byType(WalletHome), findsNothing);
    await t.tap(find.text('Try again'));
    await settle(t);
    expect(wallet.connectUri, startsWith('wc:'));
    expect(wallet.connectUri, isNot(link));
    expect(peer.requests, isEmpty);
    await close(t);
  });

  testWidgets('only explicit remember skips a later visit, and switching forgets it', (t) async {
    device.available = false;
    await open(t, phone: true);
    expect(key('wallet-enter-ledger'), findsNothing);
    await press(t, 'wallet-enter-own');
    expect(find.byType(WalletHome), findsOneWidget);
    await close(t);
    await open(t);
    expect(find.text('Choose a wallet'), findsOneWidget);
    await press(t, 'wallet-remember');
    await press(t, 'wallet-enter-own');
    expect(state.choice('wallet_entry', ''), 'own');
    await close(t);
    await open(t);
    expect(find.byType(WalletHome), findsOneWidget);
    await press(t, 'wallet-home-place-balances');
    await press(t, 'wallet-switch');
    expect(key('wallet-enter-own'), findsOneWidget);
    expect(state.choice('wallet_entry', ''), '');
    expect(device.previews, isEmpty);
    await close(t);
  });

  testWidgets('Ledger verifies the selected account every visit, without touching the built-in address', (t) async {
    useIdentity('remembered');
    await open(t);
    final own = wallet.own!.address;
    expect(device.previews, isEmpty);
    await press(t, 'wallet-remember');
    await press(t, 'wallet-enter-ledger');
    await press(t, 'ledger-next-account');
    await press(t, 'ledger-verify');
    expect(find.text(_address), findsOneWidget);
    expect(device.previews, [2]);
    expect(device.logins, isEmpty);
    expect(reads, isEmpty);
    await press(t, 'ledger-verify');
    expect(device.logins, [2]);
    expect(wallet.own!.address, own);
    expect(wallet.usingOwn, isTrue);
    expect(state.choice('wallet_entry', ''), 'ledger:2');
    final session = t.widget<WalletHome>(find.byType(WalletHome)).ledger!;
    expect(session.address, _address);
    expect(session.active(), isTrue);
    expect(key('wallet-network-selector'), findsNothing);
    expect(reads.toSet(), {_address});
    void checkRange(int offset, int blocks) {
      expect(heights.length, offset + 10);
      expect(heights.skip(offset).toList(), [
        4000000, 4000000 - 9000,
        for (var i = 8; i > 0; i--) 4000000 - i * blocks ~/ 8,
      ]);
      expect(t.widget<WalletHistoryChart>(find.byType(WalletHistoryChart)).points, hasLength(9));
    }
    checkRange(0, 7 * 216000);
    await t.tap(find.text('1D'));
    await settle(t);
    checkRange(10, 216000);
    await t.tap(find.text('1H'));
    await settle(t);
    checkRange(20, 9000);
    await t.tap(find.text('1D'));
    await settle(t);
    expect(heights, hasLength(30), reason: 'the warm chart requires no additional RPCs');
    expect(t.widget<WalletHistoryChart>(find.byType(WalletHistoryChart)).points, hasLength(9));
    expect(reads.toSet(), {_address});
    await press(t, 'wallet-overview-eye');
    expect(find.byType(WalletHistoryChart), findsNothing);
    await close(t);
    expect(session.active(), isFalse);
    await open(t);
    expect(key('ledger-verify'), findsOneWidget);
    expect(device.previews, [2]);
    expect(device.logins, [2]);
    await press(t, 'ledger-verify');
    expect(device.previews, [2, 2]);
    await close(t);
  });

  testWidgets('cancel, different account and a late response never select a wallet', (t) async {
    await open(t);
    await press(t, 'wallet-enter-ledger');
    for (final reply in <core.LedgerAccount>[(issue: core.LedgerIssue.rejected, address: null), (issue: null, address: wallet.own!.address)]) {
      device.response = reply;
      await press(t, 'ledger-verify');
      await press(t, 'ledger-verify');
      expect(key('ledger-preview-address'), findsNothing);
      expect(find.byType(WalletHome), findsNothing);
    }
    device.wait = Completer();
    await press(t, 'ledger-verify');
    await press(t, 'ledger-verify');
    await t.tap(find.text('Back'));
    await settle(t);
    device.wait!.complete((issue: null, address: _address));
    await settle(t);
    expect(key('wallet-enter-own'), findsOneWidget);
    expect(reads, isEmpty);
    await close(t);
  });

  testWidgets('an active pairing belonging to another page stays private and active', (t) async {
    await wallet.startConnecting();
    final original = wallet.connectUri;
    expect(original, startsWith('wc:'));
    await open(t);
    await press(t, 'wallet-enter-connect');
    expect(key('wallet-qr'), findsNothing);
    expect(find.text('Finish the existing wallet connection first.'), findsOneWidget);
    expect(wallet.connectUri, original);
    await t.pumpWidget(const SizedBox());
    expect(wallet.connectUri, original);
    wallet.cancelConnecting();
    await close(t);
  });

  testWidgets('a Ledger send reviews its own fee and never asks a previously paired peer', (t) async {
    final peer = FakeWallet(relay);
    await open(t);
    await press(t, 'wallet-enter-connect');
    peer.pair(wallet.connectUri!);
    await t.pump();
    await t.pump(const Duration(seconds: 4));
    await settle(t);
    await press(t, 'wallet-enter-peer');
    expect(wallet.usingOwn, isFalse);
    await press(t, 'wallet-switch');
    await press(t, 'wallet-enter-ledger');
    await press(t, 'ledger-verify');
    await press(t, 'ledger-verify');
    await press(t, 'wallet-home-action-send');
    const to = '0x1212121212121212121212121212121212121212';
    for (final (field, value) in [('to', to), ('amount', '1')]) {
      await t.enterText(find.descendant(of: key('wallet-home-out-$field'), matching: find.byType(EditableText)), value);
      await settle(t);
    }
    await press(t, 'wallet-home-out-send');
    expect(find.text(_address), findsWidgets);
    expect(find.text(to), findsWidgets);
    expect(find.text('1.0000462 MON'), findsOneWidget);
    expect(device.sent, isEmpty);
    await t.tap(find.text('Continue in wallet').last);
    await settle(t);
    expect(device.sent.single.from, _address);
    expect(device.sent.single.to, to);
    expect(peer.requests, isEmpty);
    expect(find.text('Nothing was sent.'), findsWidgets);
    await close(t);
  });

  testWidgets('WalletConnect pairs on request and opens only the chosen peer', (t) async {
    final peer = FakeWallet(relay);
    await open(t);
    expect(wallet.connectUri, isNull);
    await press(t, 'wallet-enter-connect');
    expect(wallet.connectUri, startsWith('wc:'));
    peer.pair(wallet.connectUri!);
    await t.pump();
    await t.pump(const Duration(seconds: 4));
    await settle(t);
    await press(t, 'wallet-enter-peer');
    expect(wallet.usingOwn, isFalse);
    expect(t.widget<WalletHome>(find.byType(WalletHome)).ledger, isNull);
    await wallet.useOwn(true);
    await settle(t);
    expect(key('wallet-enter-own'), findsOneWidget);
    expect(find.byType(WalletHome), findsNothing);
    expect(device.previews, isEmpty);
    await close(t);
  });
}
