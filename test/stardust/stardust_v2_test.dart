import 'dart:convert';
import 'dart:io' show File;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/chain_stardust.dart';
import 'package:ghost_messaging/stardust/stardust_bridge_api.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/net/official_relays.dart' show soulsKeptElsewhere;
import 'package:ghost_messaging/stardust/stardust_chain.dart';
import 'package:ghost_messaging/stardust/stardust_here.dart';
import 'package:ghost_messaging/stardust/stardust_v2.dart';
import 'package:ghost_messaging/ui/shop/shop_page.dart';
import 'package:ghost_messaging/ui/wallet/stardust_onchain.dart';
import 'package:ghost_messaging/ui/wallet/wallet_screen.dart';
import 'package:ghost_messaging/vpn/vpn.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:ghost_relay/eip712.dart';
import 'package:ghost_relay/secp256k1.dart';
import 'package:uplink_core/uplink_core.dart' show Turns, WebSaid, moneyContracts, stardustAfterFee, stardustKept, stardustOnChain;
import 'package:ghost_messaging/art/app_icon.dart';

import '../support/list_harness.dart';
import '../support/space_call_harness.dart';
import '../support/stardust_relay.dart';
import '../support/still_clock.dart';
import '../support/vpn_harness.dart' show MemoryVpnVault;
import '../support/wallet_harness.dart';

/// Stardust v2 in the app (lib/stardust/stardust_v2.dart): the souls message's `chain`, the Uplink wallet linking
/// itself, spends and sends asked of a stand-in relay that answers as the stardust-v2 protocol note says, checked,
/// signed and followed, and the pages.
const _words = 'test test test test test test test test test test test junk';
const _address = StardustRelay.holder, _token = StardustRelay.token, _bridge = StardustRelay.bridge, _friend = StardustRelay.treasury;
final _e18 = BigInt.from(10).pow(18);

Finder _key(String k) => find.byKey(ValueKey(k));

/// Scrolls the shop until [k] is built and on screen (as test/ui/shop/shop_test.dart does).
Future<void> _reveal(WidgetTester tester, String k) async {
  final page = find.descendant(of: _key('shop-page'), matching: find.byType(Scrollable)).first;
  if (_key(k).evaluate().isEmpty) await tester.scrollUntilVisible(_key(k), 300, scrollable: page, maxScrolls: 20);
  await tester.ensureVisible(_key(k));
  await tester.pump();
}

Map<String, Object?> _chain({String? wallet = _address, int balance = 900, int locked = 0, int coming = 0, int spending = 0, List<Map<String, int>> held = const []}) =>
    {'chain': 143, 'token': _token, 'wallet': wallet?.toLowerCase(), 'balance': balance, 'coming': coming, 'spending': spending, 'locked': locked, 'held': held};

/// A chain that answers every balance with nothing, so a page that reads one never dials out.
Future<WebSaid> _empty(Uri server, String body) async => chainSaid({'jsonrpc': '2.0', 'id': 1, 'result': '0x0'});

void main() {
  test('the contracts are those of the deployment record (tool/vectors/contracts-fixture.mjs)', () {
    final said = jsonDecode(File('test/fixtures/contracts/stardust-mainnet.json').readAsStringSync()) as Map, app = moneyContracts();
    final services = jsonDecode(File('test/fixtures/contracts/services-mainnet.json').readAsStringSync()) as Map;
    expect(services['chain'], 143);
    String at(Object? it) => (it! as Map)['address'] as String;
    expect(OwnChain.chain.id, said['chain']);
    expect([StardustChain.chain.id, StardustChain.token, StardustChain.bridge], [143, _token, _bridge]);
    expect([WalletAsset.stardust.contract, app.bridge, app.passes], [at(said['token']), at(said['bridge']), at(services['circlePass'])]);
  });

  late FakeWcRelay wc;
  late StillClock clock;
  final wallets = <Wallet>[];

  Wallet newWallet({bool words = true, AppCore? seat, FakeChain? chain}) {
    final w = Wallet(seat: seat ?? AppCore(), config: testConfig, vault: MemoryVault(), dial: wc.dial, open: (_) async => true, post: chain?.post ?? _empty, write: (_, _) async => true, words: () async => words ? _words.split(' ') : null);
    wallets.add(w);
    return w;
  }

  StardustV2 v2For(StardustRelay r, Wallet w) => StardustV2(wallet: w, api: r.api());

  /// Lets time go by until [it] is there.
  Future<T> soon<T>(Future<T> it) async {
    var isThere = false;
    it.whenComplete(() => isThere = true).ignore();
    while (!isThere) {
      await clock.pass(const Duration(seconds: 1));
    }
    return it;
  }

  // Both kinds of shop now review the wallet, the price and the relay's actual balance in the same core.
  Future<void> openShop(StardustV2 v, int balance, {bool chain = false}) async {
    final core = v.seat.running;
    await v.wallet.load();
    await core.signedIn(v.api.me);
    await core.shopBegin(store: false, spends: true, hub: v.api.hubUrl);
    await core.shopHeard(v.api.hubUrl, jsonEncode({'dir': 'souls', 'n': balance, 'owned': [], if (chain) 'chain': _chain()}));
    expect((await core.shopBalance().first).count, balance);
  }

  Matcher refused(String code) => throwsA(isA<StardustSpendError>().having((e) => e.code, 'code', code));

  setUp(() {
    wc = FakeWcRelay();
    clock = StillClock();
  });
  tearDown(() async {
    for (final w in wallets) {
      await w.shut();
    }
    wallets.clear();
    Me.instance.seedChain(null);
    Me.instance.seedLocked(null);
    Me.instance.seedSouls(0);
    Me.instance.asking = null;
    StardustHere.testAsIPhone(null);
  });

  group('the souls message', () {
    test('its chain map is read: the wallet, the balance, what is coming, being spent, locked and held', () {
      Me.instance.hear({
        'dir': 'souls',
        'n': 850,
        'chain': _chain(balance: 900, coming: 50, spending: 50, locked: 0, held: [{'n': 20, 'until': 1767225600000}, {'n': 5, 'until': 1767312000000}]),
      });
      final c = Me.instance.chain!;
      expect([c.chain, c.token, c.wallet, c.balance, c.coming, c.spending, c.locked, c.heldN], [143, _token, _address.toLowerCase(), 900, 50, 50, 0, 25]);
      expect(c.heldUntil!.isUtc, isTrue);
      expect(c.heldUntil, DateTime.utc(2026, 1, 1));
      expect(Me.instance.souls, 850);
      expect(stardustKept(stardustOnChain(stardustKept(c))!), stardustKept(c), reason: 'read back as it is kept');
    });

    test('with no wallet, all of it is locked; a souls message with no chain is v2 off', () {
      Me.instance.hear({'dir': 'souls', 'n': 0, 'chain': _chain(wallet: null, balance: 0, locked: 1200)});
      expect(Me.instance.chain!.wallet, isNull);
      expect(Me.instance.chain!.locked, 1200);
      expect(Me.instance.chain!.heldN, 0);
      expect(Me.instance.chain!.heldUntil, isNull);
      Me.instance.hear({'dir': 'souls', 'n': 40});
      expect(Me.instance.chain, isNull);
    });

    test('what isn\'t a chain map is not read as one', () {
      for (final it in [{'chain': 143}, {'chain': '143', 'token': _token}]) {
        Me.instance.seedChain(it);
        expect(Me.instance.chain, isNull);
      }
      Me.instance.seedChain({'chain': 143, 'token': _token, 'wallet': 'maya', 'balance': -4, 'held': [{'n': 'x'}]});
      final read = Me.instance.chain!;
      expect([read.chain, read.token, read.wallet, read.balance, read.held], [143, _token, null, 0, isEmpty]);
    });

    test('the websocket\'s stardust-spent is handed on', () async {
      final heard = <Map>[];
      final sub = Me.instance.stardustSpent.stream.listen(heard.add);
      Me.instance.hear({'dir': 'stardust-spent', 'ask': 'a' * 32, 'state': 'done', 'kind': 'shop', 'item': 'np:galaxy'});
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(heard.single['state'], 'done');
    });
  });

  group('on another of Uplink\'s relays', () {
    test('the box keeps the Stardust: the nearest relay\'s own count isn\'t taken', () {
      expect(soulsKeptElsewhere('wss://yto.deepspaceshipping.co/hub'), isTrue);
      expect(soulsKeptElsewhere('wss://deepspaceshipping.co/hub'), isFalse, reason: 'the box itself');
      expect(soulsKeptElsewhere('wss://relay.example.org/hub'), isFalse, reason: 'a relay of someone\'s own counts its own');
    });

    test('what the box says of the account is taken as its souls message is (POST /stardust/souls)', () async {
      const hub = 'wss://yto.deepspaceshipping.co/hub';
      final asked = <String>[];
      final api = StardustBridgeApi(
        hubUrl: 'wss://deepspaceshipping.co/hub',
        signer: const NamedSigner('u1234'),
        transport: (method, url, headers, body, {required most}) async {
          asked.add('$method ${url.path}');
          if (asked.length > 1) throw StardustSpendError.of('unreachable');
          final answer = {'ok': true, 'n': 62122, 'special': ['founder', 'alpha'], 'chain': _chain(balance: 62122)};
          return (status: 200, headers: const <String, String>{}, body: utf8.encode(jsonEncode(answer)));
        },
      );
      final v = StardustV2(wallet: newWallet(seat: clock.core()), api: api);
      final core = v.seat.running;
      await core.signedIn(api.me);
      await core.shopBegin(store: false, spends: true, hub: hub);
      for (var request = 1; request <= 2; request++) {
        await core.shopRefresh(hub);
        await clock.pass(const Duration(seconds: 61));
        expect(asked, List.filled(request, 'POST /stardust/souls'));
        // The second request failed. The last good balance and its badges must survive.
        final account = await core.shopBalance().first;
        expect(account.count, 62122);
        expect(account.chain?.balance, 62122);
        expect(account.special, ['founder', 'alpha']);
      }
    });
  });

  group('linking itself', () {
    test('v2 on and no wallet linked: the Uplink wallet links with one personal-sign, no prompt, once', () async {
      final r = StardustRelay()..wallet = null;
      Me.instance.seedChain(_chain(wallet: null, balance: 0, locked: 300));
      v2For(r, newWallet(seat: clock.core())).watch();
      await clock.pass(const Duration(seconds: 5));
      final b = r.asked.single.body;
      expect(r.asked.single.path, '/stardust/wallet');
      expect(b['address'], _address);
      final words = 'Uplink Stardust: link ${_address.toLowerCase()} to u1234 at ${b['at']}';
      expect(Secp256k1.signer(utf8.encode(words), Eip712.unhex(b['sig'] as String)), _address.toLowerCase());
      Me.instance.seedChain(_chain(wallet: null, balance: 0, locked: 400));
      await clock.pass(const Duration(minutes: 1));
      expect(r.asked, hasLength(1), reason: 'tried once in ten minutes');
    });

    test('not where the relay says no v2, a wallet is linked already, or the device has no recovery words', () async {
      for (final (words, chain, hasV2) in [(true, _chain(wallet: null), false), (false, _chain(wallet: null), true), (true, _chain(), true), (true, null, true)]) {
        final r = StardustRelay()..hasV2 = hasV2;
        Me.instance.seedChain(chain);
        final v = v2For(r, newWallet(words: words, seat: clock.core()))..watch();
        await v.wallet.load();
        await clock.pass(const Duration(seconds: 5));
        expect(r.asked, isEmpty);
        v.dispose();
      }
    });

    test('another wallet linked: nothing is spent from here, and one press links this one instead', () async {
      final r = StardustRelay()..wallet = _friend.toLowerCase();
      Me.instance.seedChain(_chain(wallet: _friend));
      final v = v2For(r, newWallet(seat: clock.core()))..watch();
      await v.wallet.load();
      await clock.pass(Duration.zero);
      expect([v.linkedHere, v.otherLinked], [false, true]);
      await expectLater(soon(v.buy('np:galaxy', 5000)), refused('other_wallet'));
      expect(r.asked, isEmpty);
      expect((await soon(v.link())).moved, 300);
      expect(r.wallet, _address.toLowerCase());
    });
  });

  group('spending', () {
    Future<(StardustV2, StardustRelay)> ready({StardustRelay? relay}) async {
      final r = relay ?? StardustRelay();
      Me.instance.seedChain(_chain());
      return (v2For(r, newWallet(seat: clock.core())), r);
    }

    test('the shop: asked, checked, signed as EIP-712 by the wallet, and followed until final', () async {
      final (v, r) = await ready();
      r.states = ['sent', 'done'];
      final done = await soon(v.buy('np:galaxy', 5000));
      expect(done.done, isTrue);
      expect(done.tx, '0x${'ab' * 32}');
      expect(r.asked.map((a) => a.path), ['/stardust/spend', '/stardust/sign', '/stardust/spent', '/stardust/spent']);
      expect(r.asked.first.body, {'kind': 'shop', 'item': 'np:galaxy'});
      expect(r.signed.single.what, 'shop:np:galaxy');
      expect(r.signed.single.amount, _e18 * BigInt.from(5000));
    });

    test('the websocket\'s word that it is final is enough', () async {
      final (v, r) = await ready();
      r.states = ['sent'];
      r.onSigned = (ask) => Me.instance.hear({'dir': 'stardust-spent', 'ask': ask, 'state': 'done', 'kind': 'shop'});
      expect((await soon(v.buy('np:galaxy', 5000))).done, isTrue);
      expect(r.asked.map((a) => a.path), isNot(contains('/stardust/spent')));
    });

    test('still on its way after a while: said as sent, not as a failure', () async {
      final (v, r) = await ready();
      r.states = ['sent'];
      final done = await soon(v.buy('np:galaxy', 5000));
      expect([done.done, done.tx], [false, '0x${'ab' * 32}']);
    });

    test('failed on the chain: said, and nothing is said to be bought', () async {
      final (v, r) = await ready();
      r.states = ['failed'];
      await expectLater(soon(v.buy('np:galaxy', 5000)), throwsA(isA<StardustSpendError>().having((e) => e.message, 'message', contains('didn\'t go through'))));
    });

    for (final (what, wrong) in [
      ('another price than shown', (StardustRelay r) => r.price = 4000),
      ('another wallet\'s', (StardustRelay r) => r.from = _friend),
      ('another chain', (StardustRelay r) => r.chain = 10143),
      ('another thing than the one bought', (StardustRelay r) => r.thing = 'shop:np:squiggle'),
    ]) {
      test('typed data for $what is never signed', () async {
        final (v, r) = await ready();
        wrong(r);
        await expectLater(soon(v.buy('np:galaxy', 5000)), refused('bad_ask'));
        expect(r.asked.map((a) => a.path), ['/stardust/spend']);
        expect(r.signed, isEmpty);
      });
    }

    test('each refusal in plain words; one already theirs is no refusal', () async {
      final (v, r) = await ready();
      for (final (code, words) in [
        ('not_enough', 'You don\'t have enough Stardust for that yet.'),
        ('item', 'That isn\'t sold in the shop.'),
        ('daily_limit', 'That\'s all the Stardust you can send today.'),
        ('paused', 'Stardust is paused while something is checked. Your Stardust is safe; try again later.'),
        ('no_wallet', 'Link your Uplink wallet first. It links itself on a device that has your recovery words.'),
      ]) {
        r.refuse.add(code);
        await expectLater(soon(v.buy('np:galaxy', 5000)), throwsA(isA<StardustSpendError>().having((e) => e.message, 'message', words)), reason: code);
      }
      r.refuse.add('owned');
      final owned = await soon(v.buy('np:galaxy', 5000));
      expect([owned.done, owned.owned], [true, true]);
      expect(r.signed, isEmpty);
      for (final code in ['no_wallet', 'not_enough', 'item', 'needs', 'pack', 'buy_cap', 'amount', 'yourself', 'no_receiver', 'daily_limit', 'id_used', 'paused', 'off', 'stale', 'bad_wallet', 'expired']) {
        expect(stardustSpendWords(code), isNot('The relay didn\'t do it.'), reason: code);
      }
      expect(stardustMoveWords('chain_only'), 'Your Stardust is in your wallet already.');
    });

    test('stale (another spend went first): asked again once, with the next nonce', () async {
      final (v, r) = await ready();
      r.refuseSign.add('stale');
      expect((await soon(v.buy('np:galaxy', 5000))).done, isTrue);
      expect(r.asked.where((a) => a.path == '/stardust/spend'), hasLength(2));
      expect(r.signed.single.nonce, 1);
    });

    test('a send to a friend with a wallet is a Transfer; to one without, a Spend kept for them under send:<id>', () async {
      final (v, r) = await ready();
      final id = 'cd' * 16;
      r.friendWallet = _friend;
      await soon(v.send('f' * 32, 20, id));
      expect(r.asked.first.body, {'kind': 'send', 'to': 'f' * 32, 'n': 20, 'id': id});
      expect(r.signed.last.to, _friend);
      r.friendWallet = null;
      await soon(v.send('f' * 32, 20, id));
      expect([r.signed.last.to, r.signed.last.what], [null, 'send:$id']);
    });

    test('a send to a friend who signed which wallet is theirs goes nowhere else, nor to the relay to keep', () async {
      final (v, r) = await ready();
      final id = 'ce' * 16;
      r.friendWallet = _bridge;
      await expectLater(soon(v.send('f' * 32, 20, id, wallet: _friend)), refused('friend_wallet'));
      r.friendWallet = null;
      await expectLater(soon(v.send('f' * 32, 20, id, wallet: _friend)), refused('friend_wallet'));
      expect(r.signed, isEmpty);
      r.friendWallet = _friend;
      await soon(v.send('f' * 32, 20, id, wallet: _friend));
      expect(r.signed.single.to, _friend);
    });

    test('a tip and a paid first message are a Transfer to the hold wallet GET /stardust names, and nowhere else', () async {
      final (v, r) = await ready();
      await soon(v.tip('f' * 32, 25, 'ab' * 16, '1' * 64));
      expect(r.asked.first.body, {'kind': 'tip', 'to': 'f' * 32, 'n': 25, 'id': 'ab' * 16, 'm': '1' * 64});
      expect(r.signed.last.to, r.hold);
      expect(stardustAfterFee((await soon(v.holdInfo()))!, 25), 24, reason: '5% kept: 1.25, so 24 reaches them');
      await soon(v.payToReach('f' * 32, 50, 'ac' * 16));
      expect(r.signed.last.to, r.hold);
      r.holdTo = _friend;
      await expectLater(soon(v.tip('f' * 32, 25, 'ad' * 16, '1' * 64)), refused('bad_ask'));
      expect(r.signed, hasLength(2), reason: 'a Transfer to any other wallet is never signed');
    });

    test('no tips where the relay names no hold wallet', () async {
      final (v, r) = await ready(relay: StardustRelay()..hold = null);
      await expectLater(soon(v.tip('f' * 32, 25, 'ab' * 16, '1' * 64)), refused('off'));
      expect(r.signed, isEmpty);
    });

    test('VPN data: a Spend at the price shown, then the usage asked again', () async {
      final (v, r) = await ready();
      final asked = <String>[];
      final vpn = Vpn(
        authority: Uri.parse('https://auth.test/vpn'),
        signer: () => const NamedSigner('u1234'),
        vault: MemoryVpnVault(),
        offered: false,
        stardust: v,
        onStardust: (_) {},
        askStardust: () {},
        transport: (method, url, headers, body, {required int most}) async {
          asked.add('$method ${url.path}');
          final j = url.path.endsWith('nodes') ? {'ok': true, 'nodes': [], 'stardustPerGb': 10, 'packs': [5, 20]} : {'ok': true, 'usage': null};
          return (status: 200, headers: const <String, String>{}, body: utf8.encode(jsonEncode(j)));
        },
      );
      await vpn.loadNodes();
      expect(await soon(vpn.buy(5)), isTrue);
      expect(r.asked.first.body['kind'], 'vpn');
      expect(r.asked.first.body['gb'], 5);
      expect(r.signed.single.amount, _e18 * BigInt.from(50));
      expect(asked, ['GET /vpn/nodes', 'POST /vpn/usage'], reason: 'never /vpn/buy');
      r.refuse.add('buy_cap');
      expect(await soon(vpn.buy(20)), isFalse);
      expect(vpnProblemWords(vpn.buyProblem!), 'That\'s more VPN data than a wallet can buy in 30 days.');
    });

    test('a relay without v2: the old way, and its word that the chain has it now asks again', () async {
      final r = StardustRelay();
      final v = v2For(r, newWallet(seat: clock.core()));
      await openShop(v, 5000);
      final asked = <Map>[];
      Me.instance.asking = (what) async {
        if (what['dir'] == 'state') return {'dir': 'state'};
        asked.add(what);
        return {'dir': 'shop-buy', 'ok': true, 'n': 0, 'owned': ['np:galaxy']};
      };
      expect((await buyWithStardust('np:galaxy', 5000, v2: v)).done, isTrue);
      expect(asked.single, {'dir': 'shop-buy', 'item': 'np:galaxy'});
      expect(r.asked, isEmpty);
      // Start another review before this relay announces that the chain has taken over.
      await openShop(v, 5000);
      Me.instance.asking = (what) async => what['dir'] == 'state' ? {'dir': 'state'} : {'dir': 'shop-buy', 'ok': false, 'err': 'chain'};
      await expectLater(buyWithStardust('np:galaxy', 5000, v2: v), refused('moving'));
      Me.instance.forgetOwned();
    });
  });

  group('the pages', () {
    final was = StardustV2.instance;
    tearDown(() {
      StardustV2.instance = was;
    });

    Future<void> pump(WidgetTester tester, Widget page, {TextDirection? direction, Size size = const Size(412, 892)}) async {
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, page, AppState(), direction: direction, size: size);
    }

    Widget card(ChainStardust c, StardustV2 v) => Center(child: Padding(padding: const EdgeInsets.all(16), child: ChainStardustCard(chain: c, v2: v)));

    testWidgets('a rejected link stays on its original card and the next wallet can still link', (t) async {
      final wallet = newWallet();
      await wallet.load();
      final rejected = StardustRelay()
        ..wallet = null
        ..refusesLink = true;
      final next = StardustRelay()..wallet = null;
      final first = v2For(rejected, wallet);
      final current = ValueNotifier(first);
      addTearDown(current.dispose);
      Me.instance.seedChain(_chain(wallet: null, locked: 400));
      await pump(
        t,
        ValueListenableBuilder(valueListenable: current, builder: (_, v, _) => card(Me.instance.chain!, v)),
      );
      await t.tap(_key('souls-chain-link'));
      await settle(t);
      expect(_key('souls-chain-said'), findsOneWidget);
      expect(rejected.wallet, isNull);
      current.value = v2For(next, wallet);
      await settle(t);
      expect(_key('souls-chain-said'), findsNothing);

      await t.tap(_key('souls-chain-link'));
      await settle(t);
      expect(next.asked.map((req) => req.path), ['/stardust/launch', '/stardust/wallet']);
      expect(_key('souls-chain-said'), findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('no wallet yet: locked, saying why, with linking at a press', (tester) async {
      final r = StardustRelay()..wallet = null;
      final w = newWallet();
      await w.load();
      final v = v2For(r, w);
      Me.instance.seedChain(_chain(wallet: null, balance: 0, locked: 1200, held: [{'n': 20, 'until': 1767225600000}]));
      await pump(tester, card(Me.instance.chain!, v));
      expect(find.text('1,200 stardust locked').evaluate().isNotEmpty || find.text('1200 stardust locked').evaluate().isNotEmpty, isTrue);
      expect(_key('souls-chain-why'), findsOneWidget);
      expect(_key('souls-chain-held'), findsOneWidget);
      expect(_key('souls-chain-balance'), findsNothing);
      expect(find.text('Link your Uplink wallet'), findsOneWidget);
      await tester.tap(_key('souls-chain-link'));
      await settle(tester);
      expect(r.asked.map((req) => req.path), ['/stardust/launch', '/stardust/wallet']);
    });

    testWidgets('another wallet linked: says spends can\'t be signed here, and offers this one instead', (tester) async {
      final w = newWallet();
      await w.load();
      final v = v2For(StardustRelay(), w)..watch();
      Me.instance.seedChain(_chain(wallet: _friend, balance: 400, coming: 30));
      await pump(tester, card(Me.instance.chain!, v));
      expect(_key('souls-chain-balance'), findsOneWidget);
      expect(_key('souls-chain-coming'), findsOneWidget);
      expect(_key('souls-chain-other'), findsOneWidget);
      expect(find.text('Link this wallet instead'), findsOneWidget);
    });

    testWidgets('right to left, each line\'s icon is at the right and its words to its left', (tester) async {
      final w = newWallet();
      await w.load();
      final v = v2For(StardustRelay(), w);
      Me.instance.seedChain(_chain(balance: 400, coming: 30, spending: 10));
      await pump(tester, card(Me.instance.chain!, v), direction: TextDirection.rtl);
      for (final k in ['souls-chain-balance', 'souls-chain-coming']) {
        final row = _key(k);
        final icon = tester.getRect(find.descendant(of: row, matching: find.byType(AppIcon)).first);
        final words = tester.getRect(find.descendant(of: row, matching: find.byType(Text)).first);
        expect(icon.left, greaterThan(words.right - 1), reason: k);
      }
    });

    // Drawn into build/shots/ with `--update-goldens`: light and dark, and mirrored.
    for (final dark in [false, true]) {
      for (final rtl in [false, true]) {
        testWidgets('the card drawn ${dark ? 'dark' : 'light'}${rtl ? ' rtl' : ''}', (tester) async {
          if (!autoUpdateGoldenFiles) return;
          final w = newWallet();
          await w.load();
          final v = v2For(StardustRelay(), w);
          Me.instance.seedChain(_chain(wallet: _friend, balance: 400, coming: 30, spending: 10, held: [{'n': 20, 'until': 1767225600000}]));
          final sheet = await loadSheet(tester);
          final state = AppState()..setTheme(dark ? 'dark' : 'light');
          await pumpScreen(tester, sheet, card(Me.instance.chain!, v), state, direction: rtl ? TextDirection.rtl : TextDirection.ltr);
          await expectLater(find.byType(WidgetsApp), matchesGoldenFile('shots/stardust-chain-card-${dark ? 'dark' : 'light'}${rtl ? '-rtl' : ''}.png'));
        });
      }
    }

    testWidgets('the shop on an iPhone: pieces shown, nothing to buy them with', (tester) async {
      Me.instance.seedSouls(700);
      final h = await SpaceHarness.load(tester);
      await h.shoot(tester, const ShopPage(), 'shop-v2-off-iphone', dir: '../build/shots');
      await _reveal(tester, 'shop-action-prism');
      expect(_key('shop-action-prism'), findsOneWidget, reason: 'Buy, off an iPhone');
      StardustHere.testAsIPhone(true);
      await h.shoot(tester, const ShopPage(), 'shop-v2-iphone', dir: '../build/shots');
      await _reveal(tester, 'shop-item-prism');
      expect(_key('shop-item-prism'), findsOneWidget);
      expect(_key('shop-action-prism'), findsNothing);
      await tester.tap(_key('shop-item-prism'));
      await settle(tester);
      expect(find.text('Buy for {price} Stardust'.replaceAll('{price}', '500')), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('the shop with v2 on: Buy asks the relay for a Spend and signs it', (tester) async {
      final r = StardustRelay()..price = 500;
      final w = newWallet();
      await w.load();
      StardustV2.instance = v2For(r, w);
      await openShop(StardustV2.instance, 900, chain: true);
      Me.instance.seedChain(_chain());
      Me.instance.seedSouls(900);
      final h = await SpaceHarness.load(tester);
      await h.shoot(tester, const ShopPage(), 'shop-v2', dir: '../build/shots');
      await _reveal(tester, 'shop-action-prism');
      await tester.tap(_key('shop-action-prism'));
      await settle(tester);
      await tester.tap(find.text('Buy').last);
      await settle(tester);
      expect(r.asked.first.body, {'kind': 'shop', 'item': 'ne:prism'});
      expect(r.signed, hasLength(1));
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('Settings › Wallet with v2 on: the chain\'s Stardust, no Withdraw or Deposit, links to v2\'s token', (tester) async {
      final holdings = {_address.toLowerCase(): BigInt.from(900) * _e18};
      final chain = FakeChain()..tokens[_token.toLowerCase()] = holdings;
      final w = newWallet(chain: chain);
      await w.load();
      StardustV2.instance = v2For(StardustRelay(), w);
      Me.instance.seedChain(_chain(balance: 900));
      final opened = <String>[];
      await pump(tester, SingleChildScrollView(child: WalletScreen(wallet: w, pane: true, open: (url) async {
        opened.add(url);
        return true;
      })), size: const Size(412, 3000));
      expect(find.text('900 SDUST'), findsOneWidget);
      // The row opens this wallet's Stardust on the explorer.
      await tester.tap(_key('wallet-own-stardust'));
      await tester.pump();
      expect(opened, ['https://monadscan.com/token/$_token?a=$_address']);
      // The relay's update invalidates the previous direct balance.
      expect(w.ownStardust, 900);
      holdings[_address.toLowerCase()] = BigInt.from(950) * _e18;
      Me.instance.seedChain(_chain(balance: 950));
      expect(w.ownStardust, isNull);
      await tester.pump();
      expect(find.text('950 SDUST'), findsOneWidget);
      await settle(tester);
      expect(w.ownStardust, 950);
      expect(_key('wallet-own-withdraw'), findsNothing);
      expect(_key('wallet-own-deposit'), findsNothing);
      expect(find.text('0x6Dea…93FD'), findsOneWidget, reason: 'v2\'s token, not v1\'s');
      expect(_key('stardust-move-go'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });

    testWidgets('Settings › Wallet, the Uplink wallet\'s page with another wallet linked: no Stardust of its own shown', (tester) async {
      final w = newWallet();
      await w.load();
      StardustV2.instance = v2For(StardustRelay(), w);
      // Linked to a WalletConnect wallet (MetaMask), not this one.
      Me.instance.seedChain(_chain(wallet: '0x3c44cdddb6a900fa2b585dd299e03d12fa4293bc', balance: 62122));
      await pump(tester, SingleChildScrollView(child: WalletScreen(wallet: w, pane: true, open: (url) async => true)), size: const Size(412, 3000));
      expect(_key('wallet-own-address'), findsOneWidget);
      expect(_key('wallet-own-stardust'), findsNothing);
      expect(_key('stardust-links'), findsNothing);
      expect(find.textContaining('SDUST'), findsNothing);
      Me.instance.seedChain(_chain(wallet: null, balance: 0, locked: 1200));
      await tester.pump();
      expect(find.text('No wallet is linked to your account yet.'), findsOneWidget);
      expect(find.textContaining('Another wallet is linked'), findsNothing);
      expect(_key('wallet-own-deposit'), findsNothing);
      expect(_key('wallet-own-withdraw'), findsNothing);
      // Once unlinked, the local wallet can still show its on-chain token balance.
      expect(_key('wallet-own-stardust'), findsOneWidget);
      expect(_key('wallet-own-held-stardust-v2'), findsNothing);
      expect(find.text('62122 SDUST'), findsNothing);

      // Linked to this one again: its Stardust shows.
      Me.instance.seedChain(_chain(balance: 62122));
      await tester.pump();
      expect(find.text('62122 SDUST'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });

    testWidgets('Settings › Wallet with another wallet connected: the linked wallet\'s Stardust, opening the explorer', (tester) async {
      final w = newWallet();
      await w.load();
      final theirs = FakeWallet(wc);
      await tester.runAsync(() async {
        await w.startConnecting();
        theirs.pair(w.connectUri!);
        for (var i = 0; i < 50 && w.session == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      expect(w.usingOwn, isFalse);
      StardustV2.instance = v2For(StardustRelay(), w);
      Me.instance.seedChain(_chain(balance: 900));
      final opened = <String>[];
      await pump(tester, SingleChildScrollView(child: WalletScreen(wallet: w, pane: true, open: (url) async {
        opened.add(url);
        return true;
      })), size: const Size(412, 3000));
      expect(find.text('CONNECTED WALLET'), findsOneWidget);
      expect(find.text('STARDUST ON MONAD'), findsOneWidget);
      expect(find.text('900 SDUST'), findsOneWidget);
      expect(find.text('0x7099…79C8'), findsOneWidget, reason: 'the wallet the Stardust is in, the one linked');
      for (final k in ['stardust-link-held', 'stardust-link-mine', 'stardust-link-token']) {
        await tester.tap(_key(k));
        await tester.pump();
      }
      final mine = 'https://monadscan.com/token/$_token?a=$_address';
      expect(opened, [mine, mine, 'https://monadscan.com/token/$_token']);

      // No wallet linked yet: no balance to say, the connected wallet's own Stardust on the explorer.
      Me.instance.seedChain(_chain(wallet: null, balance: 0, locked: 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(_key('stardust-link-held'), findsNothing);
      opened.clear();
      await tester.tap(_key('stardust-link-mine'));
      await tester.pump();
      expect(opened, ['https://monadscan.com/token/$_token?a=$myAddress']);

      // An iPhone shows none of it, as on the Uplink wallet's page.
      StardustHere.testAsIPhone(true);
      Me.instance.seedChain(_chain(balance: 900));
      await tester.pump();
      expect(_key('stardust-links'), findsNothing);
      expect(find.text('900 SDUST'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });
  });
}
