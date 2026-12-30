import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/wallet/wallet_entry.dart';
import 'package:ghost_messaging/ui/wallet/wallet_history_chart.dart';
import 'package:ghost_messaging/ui/wallet/wallet_home.dart';
import 'package:ghost_messaging/wallet/ledger_wallet.dart';
import 'package:ghost_messaging/wallet/rpc.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';
import '../../support/still_clock.dart';
import '../../support/wallet_harness.dart';

const _address = '0x3535353535353535353535353535353535353535';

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
  final reads = <String>[];
  final heights = <int>[];
  String hex(int n) => '0x${n.toRadixString(16)}';
  setUp(() {
    device = _Device();
    state = AppState()..setTheme('dark');
    relay = FakeWcRelay();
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
        final values = [now - age * 2 ~/ 5, amount * 10000000000000000, 0, 0, 0, 0, 0];
        return '0x${word(32)}${word(values.length)}'
            '${[for (var i = 0; i < values.length; i++) word(32 * values.length + i * 128)].join()}'
            '${[for (final n in values) word(1) + word(64) + word(32) + word(n)].join()}';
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
    await press(t, 'wallet-switch');
    expect(key('wallet-enter-own'), findsOneWidget);
    expect(state.choice('wallet_entry', ''), '');
    expect(device.previews, isEmpty);
    await close(t);
  });

  testWidgets('Ledger verifies the selected account every visit, without touching the built-in address', (t) async {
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
    expect(device.previews, isEmpty);
    await close(t);
  });
}
