// The wallet page (lib/ui/wallet/wallet_home.dart): balances, deposit, sending and payment cards in a chat.
// The wallet is made up and no money moves. A page opened for one wallet must never act on the next.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/ui/motion/roll.dart' show RollFigure;
import 'package:ghost_messaging/ui/wallet/stardust_links.dart';
import 'package:ghost_messaging/stardust/stardust_chain.dart';
import 'package:ghost_messaging/ui/wallet/wallet_home.dart';
import 'package:ghost_messaging/ui/wallet/wallet_panel.dart';
import 'package:ghost_messaging/ui/wallet/wallet_send.dart';
import 'package:ghost_messaging/wallet/pay_card.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/money_host.dart' show Approve;
import 'package:ghost_messaging/wallet/wallet.dart';

import '../../support/list_harness.dart';
import '../../support/wallet_harness.dart';

const _first = '0x1111111111111111111111111111111111111111';
const _second = '0x2222222222222222222222222222222222222222';
const _recipient = '0x3333333333333333333333333333333333333333';

class _Wallet extends Wallet {
  _Wallet() : super(vault: MemoryVault());
  bool offline = false;
  bool local = false;
  @override
  bool get usingOwn => local;
  final delayed = <Completer<BigInt?>>[];

  void switchAccount() {
    current = _second;
    notifyListeners();
  }

  String current = _first;
  Object? failure;
  Completer<({String hash, bool written})>? pending;
  int opens = 0;
  @override
  int? get asking => pending == null ? null : 12;
  @override
  String? get walletLink => 'https://wallet.invalid/';
  @override
  Future<bool> openWallet() async {
    opens++;
    return true;
  }
  final requests = <(String, BigInt)>[];

  /// The chat that the last one's card goes to.
  String? chat;
  @override
  Future<void> load() async {}
  @override
  bool get loaded => true;
  @override
  bool get ready => true;
  @override
  List<WalletChain> get chains => [WalletChain.monad];
  @override
  String addressOn(WalletChain chain) => chain == WalletChain.monad ? current : _second;
  @override
  Future<BigInt?> balance(WalletChain chain, {WalletAsset? asset}) async {
    if (offline) throw StateError('unavailable');
    if (asset == null && chain == WalletChain.monad && delayed.isNotEmpty) {
      return delayed.removeAt(0).future;
    }
    return BigInt.from(7) * BigInt.from(10).pow(asset?.places ?? 18);
  }

  @override
  Future<({String hash, bool written})> send({
    WalletChain? chain,
    WalletAsset? asset,
    required String to,
    required BigInt value,
    required String address,
    String note = '',
    String? request,
    Approve? approve,
  }) async {
    requests.add((to, value));
    chat = address;
    if (pending != null) {
      notifyListeners();
      scheduleMicrotask(notifyListeners);
      return pending!.future;
    }
    throw failure ?? StateError('offline');
  }
}

void main() {
  late _Wallet wallet;
  late List<String> copied, opened;
  late Completer<String> clipboard;
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  setUp(() {
    wallet = _Wallet();

    copied = [];
    opened = [];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') copied.add(c.arguments['text'] as String);
      if (c.method == 'Clipboard.getData') return {'text': await clipboard.future};
      return null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    wallet.dispose();
  });

  Future<void> show(WidgetTester t, WalletPlace place, {bool phone = false}) async {
    clipboard = Completer();
    await pumpScreen(
      t,
      await loadSheet(t),
      WalletHome(
        wallet: wallet,
        place: place,
        open: (url) async {
          opened.add(url);
          return true;
        },
      ),
      AppState(),
      size: phone ? const Size(390, 840) : const Size(1280, 900),
    );
    await settle(t);
  }

  Finder control(String suffix) => find.byKey(ValueKey('wallet-home-$suffix'));
  Finder field(String suffix) => find.descendant(of: control('out-$suffix'), matching: find.byType(EditableText));
  Future<void> use(WidgetTester t, String suffix) async {
    final button = control(suffix);
    await t.ensureVisible(button);
    await settle(t);
    await t.tap(button);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 1));
  }

  testWidgets('a replacement wallet with the same address re-reads balances and owns the listener', (t) async {
    final replacement = _Wallet()..offline = true;
    final selected = ValueNotifier(wallet);
    addTearDown(() {
      selected.dispose();
      replacement.dispose();
    });
    final stale = Completer<BigInt?>();
    wallet.delayed.add(stale);
    await pumpScreen(
      t,
      await loadSheet(t),
      ValueListenableBuilder(
        valueListenable: selected,
        builder: (_, current, _) => WalletPanelScreen(
          friend: (id: 'maya', name: 'Maya', address: '@maya', write: (String _) async => false),
          wallet: current,
        ),
      ),
      AppState(),
      size: const Size(520, 1060),
    );
    await settle(t);
    expect(wallet.delayed, isEmpty);
    selected.value = replacement;
    await settle(t);
    stale.complete(parseCoins('42'));
    await settle(t);
    final held = find.byKey(const ValueKey('wallet-panel-held-143'));
    expect(t.widget<Text>(held).data, "Couldn't read");
    replacement.offline = false;
    replacement.switchAccount();
    await settle(t);
    expect(t.widget<Text>(held).data, '7');
    await close(t);
  });

  for (final switchAccounts in [false, true]) {
    testWidgets('the latest wallet balance wins after ${switchAccounts ? 'switching accounts' : 'refreshing'}', (
      t,
    ) async {
      final stale = Completer<BigInt?>();
      wallet.delayed.add(stale);
      await pumpScreen(
        t,
        await loadSheet(t),
        WalletPanelScreen(
          friend: (id: 'maya', name: 'Maya', address: '@maya', write: (String _) async => false),
          wallet: wallet,
        ),
        AppState(),
        size: const Size(520, 1060),
      );
      await settle(t);
      String? held() => switch (t.widget(find.byKey(const ValueKey('wallet-panel-held-143')))) {
        Text(:final data) => data,
        _ => null,
      };
      expect(held(), isNull);
      if (switchAccounts) {
        wallet.switchAccount();
      } else {
        final refresh = find.byKey(const ValueKey('wallet-panel-refresh'));
        await t.ensureVisible(refresh);
        await settle(t);
        await t.tap(refresh);
      }
      await settle(t);
      expect(held(), '7');
      stale.complete(parseCoins('42'));
      await settle(t);
      expect(held(), '7');
      await close(t);
    });
  }

  testWidgets('an unavailable balance leaves the other controls usable', (t) async {
    wallet.offline = true;
    await pumpScreen(
      t,
      await loadSheet(t),
      WalletPanelScreen(
        friend: (id: 'maya', name: 'Maya', address: '@maya', write: (String _) async => false),
        wallet: wallet,
      ),
      AppState(),
    );
    await settle(t);
    expect(find.text("Couldn't read"), findsWidgets);
    expect(find.byKey(const ValueKey('wallet-panel-request')), findsOneWidget);
    await close(t);
  });

  testWidgets('the selected deposit network supplies the QR address, clipboard and explorer', (t) async {
    await show(t, WalletPlace.overview, phone: true);
    await use(t, 'action-deposit');
    await use(t, 'place-balances');
    await use(t, 'place-deposit');
    expect(t.widget<Text>(control('address')).data, _first);
    expect(control('deposit-chains'), findsNothing);
    await use(t, 'deposit-copy');
    expect(copied, [_first]);
    // On a phone the copy confirmation covers the explorer until it fades.
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    await use(t, 'deposit-explorer');
    expect(opened, [WalletChain.monad.addressPage(_first)]);
    await close(t);
  });

  testWidgets('a failed balance read is distinct from zero and the address is still available', (t) async {
    wallet.offline = true;
    await show(t, WalletPlace.balances);
    expect(find.text("Couldn't read"), findsWidgets);
    await use(t, 'card-copy');
    expect(copied, [_first]);
    await close(t);
  });

  testWidgets('a late clipboard result does not replace an address typed after Paste', (t) async {
    await show(t, WalletPlace.withdraw);
    await use(t, 'out-paste');
    await t.enterText(field('to'), _recipient);
    await settle(t);
    clipboard.complete(_second);
    await settle(t);
    expect(t.widget<EditableText>(field('to')).controller.text, _recipient);
    expect(wallet.requests, isEmpty);
    await close(t);
  });

  testWidgets('a confirmation opened for an old wallet cannot use the new wallet', (t) async {
    await show(t, WalletPlace.withdraw);
    await t.enterText(field('to'), _recipient);
    await t.enterText(field('amount'), '2');
    await settle(t);
    await use(t, 'out-send');
    wallet.current = _second;
    await t.tap(find.text('Send 2 ${WalletAsset.mon.label}'));
    await settle(t);
    expect(wallet.requests, isEmpty);
    expect(find.text('The wallet or transfer changed. Review it again.'), findsOneWidget);
    expect(control('out-sent'), findsNothing);
    await close(t);
  });

  test('a negative amount groups whole coins independently of its sign', () {
    expect(groupedCoins(BigInt.from(-1234567), places: 2), '-12,345.67');
  });

  for (final switched in [true, false]) {
    testWidgets('a payment result stays in its original chat (switched $switched)', (t) async {
      wallet.local = true;
      final pending = wallet.pending = Completer();
      final maker = Wallet(vault: MemoryVault());
      addTearDown(maker.shut);
      final book = maker.book;
      await book.learn('maya', WalletAddress(address: _recipient, chains: [OwnChain.chain.id]), 1);
      final recipient = ValueNotifier('maya');
      addTearDown(recipient.dispose);
      await pumpScreen(
        t,
        await loadSheet(t),
        ValueListenableBuilder(
          valueListenable: recipient,
          builder: (_, name, _) => SendCoinsScreen(
            name: name,
            friend: name,
            address: '@$name',
            wallet: wallet,
            book: book,
            write: (_) async => fail('the wallet writes the card'),
          ),
        ),
        AppState(),
        size: const Size(520, 1550),
      );
      await settle(t);
      await t.enterText(find.byKey(const ValueKey('send-coins-amount')), '1');
      await settle(t);
      await t.tap(find.byKey(const ValueKey('send-coins-send')));
      await settle(t);
      expect(wallet.requests.single.$1, _recipient);
      for (final asset in WalletAsset.builtIn) {
        expect(find.byKey(ValueKey('send-coins-asset-${asset.id}')), findsOneWidget);
      }
      if (switched) {
        recipient.value = 'ben';
        await settle(t);
        pending.complete((hash: txHash(4), written: false));
        await settle(t);
        expect(wallet.chat, '@maya');
        expect(find.byType(SendCoinsScreen), findsOneWidget);
        expect(find.textContaining('ben'), findsWidgets);
      } else {
        pending.completeError(StateError('Provider unavailable'));
        await settle(t);
        expect(find.textContaining('Look in your wallet before sending again'), findsOneWidget);
      }
      await close(t);
    });
  }

  testWidgets('a local wallet opens the deposit page and returns to its balances without a transfer', (t) async {
    wallet.local = true;
    await show(t, WalletPlace.deposit);
    expect(control('deposit-stardust'), findsNothing);
    expect(control('faucet'), findsNothing);
    await use(t, 'place-balances');
    expect(control('balances-143'), findsOneWidget);
    expect(wallet.requests, isEmpty);
    await close(t);
  });

  testWidgets('a wallet with on-chain Stardust does not offer a second deposit', (t) async {
    Me.instance.seedChain({'chain': 143, 'token': StardustChain.token, 'balance': 50, 'locked': 7});
    addTearDown(() => Me.instance.seedChain(null));
    await show(t, WalletPlace.deposit);
    expect(control('stardust-here'), findsOneWidget);
    expect(control('deposit-stardust'), findsNothing);
    await close(t);
  });

  testWidgets('wallet totals follow the linked wallet, separate from pending spending and locks', (t) async {
    final me = Me.instance;
    void snapshot(int balance) => me.seedChain({
      'chain': 143, 'token': StardustChain.token, 'wallet': _first,
      'balance': balance, 'locked': 100, 'spending': balance, 'coming': 5,
    });
    me.seedChain(null);
    await me.seedSouls(0);
    snapshot(62122);
    addTearDown(() => me.seedChain(null));
    await show(t, WalletPlace.overview);
    expect(t.widget<RollFigure>(control('stardust-n')).value, 62122);
    await use(t, 'stardust');
    expect(find.descendant(of: control('place-stardust'), matching: find.text('62.1k')), findsOneWidget);
    expect(t.widget<RollFigure>(control('stardust-count')).parts.first.$1, '62,122');
    expect(find.text('62.1k in your wallet'), findsOneWidget);
    expect(find.text('0 available to spend'), findsOneWidget);
    expect(me.souls, 0);
    snapshot(0);
    await settle(t);
    expect(t.widget<RollFigure>(control('stardust-count')).value, 0);
    expect(find.text('0 available to spend'), findsNothing);
    await close(t);
  });

  testWidgets('overview shows locked Stardust and opens the account breakdown', (t) async {
    Me.instance.seedChain({'chain': 143, 'token': StardustChain.token, 'wallet': _recipient, 'balance': 50, 'locked': 7});
    addTearDown(() => Me.instance.seedChain(null));
    await show(t, WalletPlace.overview);
    expect(find.text('7 stardust locked'), findsOneWidget);
    await use(t, 'stardust');
    expect(control('stardust-card'), findsOneWidget);
    expect(t.widget<StardustChainLinks>(find.byType(StardustChainLinks)).address, _recipient);
    expect(control('stardust-withdraw'), findsNothing);
    await close(t);
  });

  testWidgets('a pending transfer brings the wallet forward only once unless asked again', (t) async {
    await show(t, WalletPlace.withdraw);
    await use(t, 'out-asset-${WalletAsset.usdcMonad.id}');
    await t.enterText(field('to'), _recipient);
    await settle(t);
    await use(t, 'out-all');
    await use(t, 'out-send');
    wallet.pending = Completer();
    await t.tap(find.text('Send 7 ${WalletAsset.usdcMonad.label}'));
    await settle(t);
    expect(wallet.opens, 1);
    expect(wallet.requests, hasLength(1));
    await use(t, 'out-open');
    expect(wallet.opens, 2);
    expect(wallet.requests, hasLength(1));
    wallet.pending!.completeError(const WalletError('Cancelled'));
    await settle(t);
    expect(control('out-open'), findsNothing);
    expect(find.textContaining('Cancelled'), findsWidgets);
    await close(t);
  });

  for (final unsure in [true, false]) {
    testWidgets('review submits once and keeps the form after a failed request (uncertain $unsure)', (t) async {
      if (unsure) wallet.failure = const WalletError('Waiting for confirmation', unsure: true);
      await show(t, WalletPlace.withdraw);
      await use(t, 'out-asset-${WalletAsset.usdcMonad.id}');
      clipboard.complete('  $_recipient ');
      await use(t, 'out-paste');
      expect(t.widget<EditableText>(field('to')).controller.text, _recipient);
      await t.enterText(field('amount'), '1.2.3');
      await settle(t);
      expect(find.text("That isn't an amount."), findsWidgets);
      await use(t, 'out-all');
      expect(t.widget<EditableText>(field('amount')).controller.text, '7');
      await use(t, 'out-send');
      expect(wallet.requests, isEmpty);
      final confirm = find.text('Send 7 ${WalletAsset.usdcMonad.label}');
      await t.tap(confirm);
      await settle(t);
      expect(wallet.requests, [(_recipient, BigInt.from(7000000))]);
      expect(t.widget<EditableText>(field('to')).controller.text, _recipient);
      expect(find.textContaining(unsure ? 'Waiting for confirmation' : 'Look in your wallet'), findsWidgets);
      expect(control('out-sent'), findsNothing);
      await close(t);
    });
  }
}
