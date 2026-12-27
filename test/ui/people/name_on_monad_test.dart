import 'dart:convert';
import 'dart:io' show SocketException;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/kit/settings_kit.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/me/name_chain.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/ui/people/name_on_monad.dart';
import 'package:ghost_messaging/ui/wallet/coin_icon.dart';
import 'package:ghost_messaging/wallet/rpc.dart';
import 'package:ghost_relay/eip712.dart' show Eip712;
import 'package:ghost_relay/keccak.dart';
import 'package:uplink_core/uplink_core.dart' show moneyContracts;

import '../../support/list_harness.dart';
import '../../support/wallet_harness.dart' show chainSaid;

/// A username backed on Monad, shown (lib/ui/people/name_on_monad.dart, lib/me/name_chain.dart NameChain.proof): the
/// transaction that claimed a name is found from the record's time alone, on a chain whose pace is uneven and whose
/// blocks hold other calls; a profile's pill only where the chain gives the name to that account, opening the
/// transaction; Settings › Profile's line with Monad's mark, opening it too.
void main() {
  final contract = moneyContracts().names;
  final claimed = Eip712.hex0x(keccak256(utf8.encode('Claimed(bytes32,bytes16,bytes)')));
  final key = [0x03, ...List.filled(32, 7)];
  final id = NetCrypto.hex(NetCrypto.sha256(key).sublist(0, 16));
  final nameKey = Me.nameKeyOf('matt');
  const claimBlock = 41234;
  const claimTx = '0x54dede6d779b4e9b9ae03a57da66ab2dd4a31623c1df9b0eedd11e141046ceb3';

  /// A block's time: three a second for a while, then two, then one, so no single pace guesses it.
  int timeOf(int n) => 1700000000 + (n < 20000 ? n ~/ 3 : n < 40000 ? 6666 + (n - 20000) ~/ 2 : 16666 + (n - 40000));
  const head = 90000;
  final since = timeOf(claimBlock);

  /// The fake chain: `holderOf` gives [holderKey] at [since]; the claim's block holds a decoy call for another name
  /// first; [failed] makes the claim's receipt one that didn't go through.
  late List<String> asked;
  late List<int>? holderKey;
  var failed = false;
  RpcPost chain() => (url, body) async {
        final j = jsonDecode(body) as Map;
        final method = j['method'] as String, params = j['params'] as List;
        asked.add(method);
        String w(int v) => v.toRadixString(16).padLeft(64, '0');
        String hex(int v) => '0x${v.toRadixString(16)}';
        Object? result;
        switch (method) {
          case 'eth_call':
            final k = holderKey;
            result = k == null
                ? '0x${w(96)}${w(0)}${w(0)}${w(0)}'
                : '0x${w(96)}${NetCrypto.hex(NetCrypto.sha256(k).sublist(0, 16)).padRight(64, '0')}${w(since)}${w(33)}${NetCrypto.hex(k).padRight(128, '0')}';
          case 'eth_getBlockByNumber':
            final n = params[0] == 'latest' ? head : int.parse((params[0] as String).substring(2), radix: 16);
            final full = params[1] == true;
            result = {
              'number': hex(n),
              'timestamp': hex(timeOf(n)),
              'transactions': [
                if (full && n == claimBlock) ...[
                  {'hash': '0x${'11' * 32}', 'to': contract, 'input': '0xf2ccd9e0${Me.nameKeyOf('someone')}'},
                  {'hash': claimTx, 'to': contract, 'input': '0xf2ccd9e0$nameKey${'00' * 40}'},
                ],
              ],
            };
          case 'eth_getTransactionReceipt':
            result = {
              'status': params[0] == claimTx && !failed ? '0x1' : '0x0',
              'blockNumber': hex(claimBlock),
              'logs': [
                {'address': contract, 'topics': [claimed, '0x$nameKey', '0x${id.padRight(64, '0')}'], 'data': '0x'},
              ],
            };
        }
        return chainSaid({'jsonrpc': '2.0', 'id': 1, 'result': result});
      };

  final straight = ChainRpc.straight;
  setUp(() {
    NameChain.isOn = true;
    ChainRpc.straight = chain();
    asked = [];
    holderKey = key;
    failed = false;
    NameChain.forgetProofs();
  });
  tearDown(() {
    NameChain.isOn = false;
    ChainRpc.straight = straight;
    NameChain.forgetProofs();
  });

  test('a proof: the holder and the transaction of their claim, found in few reads; nobody is nothing', () async {
    final it = (await NameChain.proof(nameKey))!;
    expect((it.holder.id, it.holder.since, it.tx, it.page), (id, since, claimTx, 'https://testnet.monadscan.com/tx/$claimTx'));
    expect(asked.length, lessThan(50));
    holderKey = null;
    expect(await NameChain.proof(nameKey), isNull);
    expect(NameChain.explorerPage(), 'https://testnet.monadscan.com/address/$contract');
  });

  group('shown', () {
    Future<void> show(WidgetTester tester, Widget w, {TextDirection? direction}) async {
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, Center(child: w), AppState(), size: const Size(500, 400), direction: direction);
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
    }

    for (final direction in TextDirection.values) {
      testWidgets('a profile\'s pill where Monad gives the name to that account, opening the transaction (${direction.name})', (tester) async {
        final opened = <String>[];
        await show(tester, NameOnMonadPill(username: 'matt', id: id, open: (u) async => opened.add(u)), direction: direction);
        expect(find.byKey(const ValueKey('profile-monad-pill')), findsOneWidget);
        expect(find.text('Verified on Monad'), findsOneWidget);
        expect(find.byType(NetworkIcon), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('profile-monad-pill')));
        await tester.pump();
        expect(opened, ['https://testnet.monadscan.com/tx/$claimTx']);
      });
    }

    testWidgets('a profile with no valid username cannot inherit another profile’s verification', (t) async {
      final user = ValueNotifier('matt');
      addTearDown(user.dispose);
      await show(
        t,
        ValueListenableBuilder(
          valueListenable: user,
          builder: (_, name, _) => NameOnMonadPill(username: name),
        ),
      );
      expect(find.text('Verified on Monad'), findsOneWidget);
      user.value = '';
      await t.pump();
      expect(find.text('Verified on Monad'), findsNothing);
      ChainRpc.straight = (_, _) async => throw const SocketException('test offline');
      user.value = 'maya';
      await settle(t);
      expect(find.text('Verified on Monad'), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('a cached proof without an explorer link announces no unavailable action', (t) async {
      failed = true;
      final opened = <String>[];
      final pill = NameOnMonadPill(username: 'matt', id: id, open: (url) async => opened.add(url));
      await show(t, pill);
      expect(find.text('Verified on Monad'), findsOneWidget);
      NameChain.isOn = false;
      await pumpScreen(
        t,
        await loadSheet(t),
        Center(child: pill),
        AppState(),
        size: const Size(500, 400),
        theme: 'dark',
      );
      expect(find.bySemanticsLabel(RegExp('^@matt is held by this account on Monad[.]')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Open it on')), findsNothing);
      expect(opened, isEmpty);
    });

    testWidgets('a profile with a known owner but no confirmed claim opens the contract page', (t) async {
      failed = true;
      final opened = <String>[];
      await show(t, NameOnMonadPill(username: 'matt', id: id, open: (url) async => opened.add(url)));
      final pill = find.byKey(const ValueKey('profile-monad-pill'));
      await t.tap(pill);
      await settle(t);
      expect(opened, [NameChain.explorerPage()]);
    });

    testWidgets('no pill where Monad gives the name to another account, nor where nobody holds it there', (tester) async {
      await show(tester, NameOnMonadPill(username: 'matt', id: 'ab' * 16));
      expect(find.byKey(const ValueKey('profile-monad-pill')), findsNothing);
      NameChain.forgetProofs();
      holderKey = null;
      await show(tester, const NameOnMonadPill(key: ValueKey('again'), username: 'matt'));
      expect(find.byKey(const ValueKey('profile-monad-pill')), findsNothing);
    });

    testWidgets('Settings › Profile: Monad\'s mark, and once on, the transaction', (tester) async {
      final opened = <String>[];
      await show(tester, SettingsPaneScope(finder: SettingsFinder(), child: OwnNameOnMonadRow(state: 'on', username: 'matt', open: (u) async => opened.add(u))));
      expect(find.byType(NetworkIcon), findsOneWidget);
      expect(find.text('See the transaction on Monadscan'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('profile-name-chain')));
      await tester.pump();
      expect(opened, ['https://testnet.monadscan.com/tx/$claimTx']);
      asked.clear();
      await show(tester, SettingsPaneScope(finder: SettingsFinder(), child: OwnNameOnMonadRow(state: 'waiting', username: 'matt', open: (u) async => opened.add(u))));
      expect(find.byType(NetworkIcon), findsOneWidget);
      expect(find.textContaining('once you\'ve held it for a week'), findsOneWidget);
      expect(asked, isEmpty, reason: 'nothing to look up before it is on Monad');
    });
  });
}
