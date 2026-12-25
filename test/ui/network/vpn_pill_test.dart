import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/net/official_relays.dart';
import 'package:ghost_messaging/ui/common/boned.dart';
import 'package:ghost_messaging/ui/settings/settings.dart' show SettingsSectionScreen;
import 'package:ghost_messaging/ui/network/vpn_pill.dart';
import 'package:ghost_messaging/vpn/tunnel.dart';
import 'package:ghost_messaging/vpn/vpn.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:glacier/glacier.dart';

import '../../support/list_harness.dart';
import '../../support/vpn_harness.dart';
import '../../support/wallet_harness.dart';

/// The VPN on the title strip (lib/ui/network/vpn_pill.dart): the globe, with the flag of where this computer appears while
/// on; its popunder with the switch, the map with the place chosen and "You appear in" while on, every place with its
/// flag and ping to choose (a full one not), this month's data; and "coming soon" where there is no tunnel.
void main() {
  late FakeWcRelay relay;
  late FakeWallet theirs;
  late FakeAuthority authority;
  late FakeVpnTunnel tunnel;
  late OfficialRelays relays;
  final wallets = <Wallet>[];

  setUp(() {
    relay = FakeWcRelay();
    theirs = FakeWallet(relay)..onRequest = (chain, method, params) => '0x${'ab' * 65}';
    authority = FakeAuthority();
    authority.nodes.last['full'] = true;
    tunnel = FakeVpnTunnel();
    Future<({int ms, Map<String, Object?>? mesh})?> ask(OfficialRelay r) async => (ms: r.code == 'ewr' ? 42 : 120, mesh: null);
    relays = OfficialRelays(ask: ask);
  });

  tearDown(() async {
    for (final w in wallets) {
      await w.shut();
    }
    wallets.clear();
  });

  Future<Vpn> vpn(WidgetTester tester, {bool connect = false, bool offered = true, bool discover = true}) async {
    final w = Wallet(config: testConfig, vault: MemoryVault(), dial: relay.dial, open: (_) async => true, rpc: (c) => FakeChain(c).rpc, write: (_, _) async => true);
    wallets.add(w);
    final signer = KeysSigner(NetKeys.generate());
    final v = Vpn(authority: Uri.parse('https://auth.test/vpn'), tunnel: tunnel, wallet: w, signer: () => signer, vault: MemoryVpnVault(), transport: authority.transport, offered: offered, usageEvery: const Duration(hours: 1));
    addTearDown(v.dispose);
    await tester.runAsync(() async {
      await w.load();
      if (connect) {
        await w.startConnecting();
        theirs.pair(w.connectUri!);
        for (var i = 0; i < 12; i++) {
          await Future<void>.delayed(Duration.zero);
        }
      }
      if (offered && discover) {
        await v.load();
        await v.loadNodes();
        await v.refreshUsage();
      }
    });
    return v;
  }

  Future<void> run(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> card(WidgetTester tester, Vpn v, {TextDirection? direction}) async {
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, SingleChildScrollView(child: Center(child: VpnCard(vpn: v, relays: relays))), AppState(), size: const Size(600, 900), direction: direction);
    await run(tester);
  }

  test('every official relay has its country, and a country its flag', () {
    expect(countryFlag('FR'), '🇫🇷');
    expect(countryFlag('gb'), '🇬🇧');
    expect(countryFlag(''), '');
    expect(countryFlag('USA'), '');
    for (final r in officialRelays) {
      expect(countryFlag(r.country), isNotEmpty, reason: r.code);
    }
    expect(officialRelayByCode('cdg')?.country, 'FR');
    expect(officialRelayByCode('nope'), isNull);
  });

  testWidgets('off: every place with its flag and ping, the chosen one ringed on the map, a full one not to be chosen', (tester) async {
    final v = await vpn(tester);
    await card(tester, v);
    expect(find.byKey(const ValueKey('vpn-card')), findsOneWidget);
    expect(find.text('VPN off'), findsOneWidget);
    expect(find.byKey(const ValueKey('vpn-card-switch')), findsOneWidget);
    expect(find.byKey(const ValueKey('vpn-place-ewr')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('vpn-place-ewr')), matching: find.text('🇺🇸')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('vpn-place-lhr')), matching: find.text('🇬🇧')), findsOneWidget);
    expect(find.text('42 ms'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('vpn-place-lhr')), matching: find.text('Full')), findsOneWidget);
    expect(find.byKey(const ValueKey('vpn-map')), findsOneWidget);
    expect(find.byKey(const ValueKey('vpn-map-ring')), findsOneWidget, reason: 'New Jersey, the first not full');
    expect(find.byKey(const ValueKey('vpn-map-lhr')), findsOneWidget);
    expect(find.byKey(const ValueKey('vpn-map-here')), findsNothing, reason: 'only while on');
    expect(find.text('0 KB of 5 GB used'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('vpn-place-lhr')));
    await run(tester);
    expect(v.chosen, isNull, reason: 'London is full');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('on: where this computer appears on the map, and choosing another place moves there', (tester) async {
    final v = await vpn(tester, connect: true);
    authority.nodes.last['full'] = false;
    await tester.runAsync(v.loadNodes);
    await card(tester, v);
    await tester.tap(find.byKey(const ValueKey('vpn-card-switch')));
    await run(tester);
    expect(v.phase, VpnPhase.on, reason: '${v.problem}');
    expect(find.text('On · New Jersey'), findsOneWidget);
    expect(find.text('You appear in New Jersey'), findsOneWidget);
    expect(find.text('Uplink\'s connections leave through New Jersey'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('vpn-place-lhr')));
    await run(tester);
    expect(v.chosen, 'lhr');
    expect(v.phase, VpnPhase.on, reason: '${v.problem}');
    expect(find.text('You appear in London'), findsOneWidget);
    expect(tunnel.ups, hasLength(2), reason: 'the connection moved');

    await tester.tap(find.byKey(const ValueKey('vpn-card-switch')));
    await run(tester);
    expect(v.phase, VpnPhase.off);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('right to left: the flag first, on the right', (tester) async {
    final v = await vpn(tester);
    await card(tester, v, direction: TextDirection.rtl);
    final row = find.byKey(const ValueKey('vpn-place-ewr'));
    final flag = tester.getCenter(find.descendant(of: row, matching: find.text('🇺🇸')));
    final city = tester.getCenter(find.descendant(of: row, matching: find.text('New Jersey')));
    expect(flag.dx, greaterThan(city.dx));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a device without the tunnel: coming soon, no switch and no places', (tester) async {
    final v = await vpn(tester, offered: false);
    await card(tester, v);
    expect(find.text('The VPN is coming soon on this device.'), findsWidgets);
    expect(find.byType(GlacierSwitch), findsNothing);
    expect(find.byKey(const ValueKey('vpn-map')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('finding locations, an empty result and a custom location are distinct', (t) async {
    final v = await vpn(t, discover: false);
    final custom = {...authority.nodes.first, 'code': 'lab', 'city': 'Test location'};
    authority.nodes.clear();
    await card(t, v);
    expect(find.byType(Boned), findsWidgets);
    expect(find.text('No relays offer the VPN yet'), findsNothing);
    await t.runAsync(v.loadNodes);
    await t.pump();
    expect(find.text('No relays offer the VPN yet'), findsOneWidget);
    authority.nodes.add(custom);
    await t.runAsync(v.loadNodes);
    await t.pump();
    expect(find.text('Test location'), findsOneWidget);
    expect(find.text('No relays offer the VPN yet'), findsNothing);
    await v.turnOff(problem: const VpnError('permission'));
    await t.pump();
    expect(find.byKey(const ValueKey('vpn-card-problem')), findsOneWidget);
    await v.turnOff();
    await t.pump();
    expect(find.byKey(const ValueKey('vpn-card-problem')), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the right-to-left popover dismisses on toggle, Escape and outside press, and opens Settings', (t) async {
    final v = await vpn(t);
    final previous = Vpn.instance;
    Vpn.instance = v;
    addTearDown(() => Vpn.instance = previous);
    final sheet = await loadSheet(t);
    await pumpScreen(
      t,
      sheet,
      Align(
        alignment: Alignment.topLeft,
        child: VpnPill(vpn: v, relays: relays, under: () => null),
      ),
      AppState(),
      size: const Size(900, 800),
      direction: TextDirection.rtl,
    );
    final pill = find.byKey(const ValueKey('vpn-pill'));
    final panel = find.byKey(const ValueKey('vpn-card'));
    Future<void> toggle() async {
      await t.tap(pill);
      await settle(t);
    }

    await toggle();
    expect(panel, findsOneWidget);
    expect(t.getTopLeft(panel).dx, greaterThanOrEqualTo(0));
    await toggle();
    expect(panel, findsNothing);
    await toggle();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    expect(panel, findsNothing);
    await toggle();
    await t.tapAt(const Offset(850, 750));
    await settle(t);
    expect(panel, findsNothing);
    await toggle();
    await t.tap(find.byKey(const ValueKey('vpn-card-settings')));
    await settle(t);
    expect(panel, findsNothing);
    expect(find.byType(SettingsSectionScreen), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('the globe: pressed, the popunder; while on, the flag of where this computer appears', (tester) async {
    final v = await vpn(tester, connect: true);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, Align(alignment: Alignment.topRight, child: VpnPill(vpn: v, relays: relays, under: () => null)), AppState(), size: const Size(900, 700));
    await run(tester);
    expect(find.byKey(const ValueKey('vpn-pill')), findsOneWidget);
    expect(find.byKey(const ValueKey('vpn-pill-flag')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('vpn-pill')));
    await run(tester);
    expect(find.byKey(const ValueKey('vpn-card')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('vpn-card-switch')));
    await run(tester);
    expect(v.phase, VpnPhase.on, reason: '${v.problem}');
    expect(find.descendant(of: find.byKey(const ValueKey('vpn-pill')), matching: find.text('🇺🇸')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('vpn-card-switch')));
    await run(tester);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
