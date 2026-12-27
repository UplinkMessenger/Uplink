import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/net/tunnel/tor_core.dart';
import 'package:ghost_messaging/net/tunnel/tunnel.dart';
import 'package:ghost_messaging/ui/account/app_lock_ui.dart' show PinSetScreen;
import 'package:ghost_messaging/ui/network/hide_from_relay.dart';
import 'package:ghost_messaging/ui/network/ip_mask.dart';
import 'package:ghost_messaging/ui/motion/motion.dart' show RollText;
import 'package:ghost_messaging/ui/account/security_page.dart';
import 'package:ghost_messaging/ui/network/tor_chip.dart';
import 'package:glacier/glacier.dart';

import '../../support/direct_world.dart' show PlainCarrier;
import '../../support/list_harness.dart';

/// Settings' "Hide it from your relay too" (lib/ui/network/hide_from_relay.dart) and the Mac's bubble while it is on.
class _Core extends Fake implements TorCore {
  @override
  TorState state = TorState.starting;
  @override
  int get progress => 35;
  @override
  String get problem => '';
  @override
  void stop() => state = TorState.off;
}

class _AccountStatus extends Fake with ChangeNotifier implements Net {
  @override
  bool postQuantumElsewhere = true;
  @override
  bool postQuantum = false;
  @override
  bool masked = false;

  void siblingDisconnected() {
    postQuantumElsewhere = false;
    notifyListeners();
  }

  @override
  void setPostQuantum(bool on) {
    postQuantum = on;
    notifyListeners();
  }

  @override
  Future<void> setMasked(bool on) async {
    masked = on;
    notifyListeners();
  }
}

void main() {
  late ServerSocket proxy;

  setUp(() async {
    // Stands in for Tor's proxy: only its port is needed here.
    proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    Tunnel.torStarter = () async => (port: proxy.port, core: null);
    Tunnel.relayHostForTest = () => 'gogho.st';
  });

  tearDown(() async {
    await Tunnel.instance.resetForTest();
    Tunnel.torStarter = null;
    Tunnel.relayHostForTest = null;
    Tunnel.torLoaderForTest = null;
    await proxy.close();
  });

  Future<void> show(WidgetTester tester, Widget what) async {
    final app = AppState();
    await tester.runAsync(() => Tunnel.instance.useForApp(app, install: false));
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, SingleChildScrollView(child: what), app);
  }

  Future<void> press(WidgetTester tester, Finder f) async {
    await tester.runAsync(() async {
      await tester.tap(f);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    // A row that opens under the one pressed has come to its place, and one that closes is gone.
    await tester.pump(const Duration(milliseconds: 400));
  }

  test('shutdown cannot clear the next session’s route callback', () async {
    final net = Net.instance;
    await net.start(AppState(), carriers: [PlainCarrier('hub')]);
    expect(Tunnel.onChanged, net.tunnelChanged);
    Future<void> next() async {}
    Tunnel.onChanged = next;
    addTearDown(() => Tunnel.onChanged = null);
    await net.shutdown();
    expect(Tunnel.onChanged, next);
  });


  testWidgets('the security shield distinguishes a local choice from another device’s protection', (t) async {
    final account = _AccountStatus();
    final globalMask = Net.instance.masked;
    addTearDown(account.dispose);
    await show(t, Builder(builder: (context) => Column(
      children: securityPage(context, net: account, open: (id, {seek}) => fail('unexpected route $id')),
    )));
    Finder toggle(String name) => find.descendant(of: find.byKey(ValueKey('security-$name')), matching: find.byType(GlacierSwitch));
    int enabled() => int.parse(t.widget<RollText>(find.byKey(const ValueKey('security-count'))).text.split(' ').first);
    final before = enabled();
    expect(find.text('On, from another of your devices'), findsOneWidget);
    expect(account.postQuantum, isFalse);
    account.siblingDisconnected();
    await settle(t);
    expect(find.textContaining('a future quantum computer could open them'), findsOneWidget);
    expect(enabled(), before - 1);
    await t.tap(toggle('pq'));
    await settle(t);
    expect(account.postQuantum, isTrue);
    expect(enabled(), before);
    await t.ensureVisible(toggle('ip-mask'));
    await settle(t);
    await t.tap(toggle('ip-mask'));
    await settle(t);
    expect(account.masked, isTrue);
    expect(enabled(), before + 1);
    expect(Net.instance.masked, globalMask);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('the security overview reflects local settings and explains a refused saved route', (t) async {
    final app = AppState()
      ..set(Tunnel.wayName, 'hop')
      ..set(Tunnel.hopName, 'not a host')
      ..keep(Net.postQuantumName, 'off');
    final net = Net.instance;
    await t.runAsync(() async {
      await net.start(app, carriers: [PlainCarrier('hub')]);
      await net.setMasked(true);
      await Tunnel.instance.useForApp(app, install: false);
    });
    addTearDown(() async {
      await t.runAsync(() async {
        await net.setMasked(false);
        await net.shutdown();
      });
      expect(Tunnel.onChanged, isNull);
    });
    await pumpScreen(
      t,
      await loadSheet(t),
      Builder(
        builder: (context) => Column(children: securityPage(context, open: (id, {seek}) {})),
      ),
      app,
      size: const Size(620, 1900),
    );
    expect(find.textContaining('a future quantum computer could open them'), findsOneWidget);
    expect(find.textContaining("Friends see only the relay's address"), findsOneWidget);
    Finder control(String name) =>
        find.descendant(of: find.byKey(ValueKey('security-$name')), matching: find.byType(GlacierSwitch));
    await press(t, control('pq'));
    await settle(t);
    expect(net.postQuantum, isTrue);
    expect(find.textContaining('recorded today from future quantum computers'), findsOneWidget);
    await press(t, control('hop'));
    await settle(t);
    expect(Tunnel.instance.way, TunnelWay.off);
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    await press(t, control('hop'));
    await settle(t);
    expect(find.textContaining("Type a relay's address"), findsWidgets);
    expect(Tunnel.instance.way, TunnelWay.off);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('the security overview routes each row to its own detail page without changing settings', (t) async {
    final visits = <(String, String?)>[];
    await show(
      t,
      Builder(
        builder: (context) => Column(children: securityPage(context, open: (id, {seek}) => visits.add((id, seek)))),
      ),
    );
    for (final (row, page, anchor) in <(String, String, String?)>[
      ('lock', 'app-lock', null),
      ('pq', 'encryption-method', null),
      ('ip-mask', 'ip-mask', null),
      ('tor', 'ip-mask', 'Through Tor'),
      ('hop', 'ip-mask', 'Through another relay'),
    ]) {
      final setting = find.byKey(ValueKey('security-$row'));
      await t.ensureVisible(setting);
      await settle(t);
      await t.tap(setting);
      await settle(t);
      expect(visits.last, (page, anchor));
    }
    expect(visits, hasLength(5));
    expect(Tunnel.instance.on, isFalse);
    final control = find.descendant(
      of: find.byKey(const ValueKey('security-hop')),
      matching: find.byType(GlacierSwitch),
    );
    await t.tap(control);
    await settle(t);
    expect(visits, hasLength(6));
    expect(visits.last, ('ip-mask', 'Through another relay'));
    expect(Tunnel.instance.on, isFalse);
  });

  testWidgets('the lock switch opens setup and remains off when dismissed', (t) async {
    await show(
      t,
      Builder(
        builder: (context) =>
            Column(children: securityPage(context, open: (id, {seek}) => fail('unexpected route: $id'))),
      ),
    );
    final control = find.descendant(
      of: find.byKey(const ValueKey('security-lock')),
      matching: find.byType(GlacierSwitch),
    );
    expect(t.widget<GlacierSwitch>(control).checked, isFalse);
    await t.tap(control);
    await settle(t);
    expect(find.byType(PinSetScreen), findsOneWidget);
    Navigator.of(t.element(find.byType(PinSetScreen))).pop();
    await settle(t);
    expect(t.widget<GlacierSwitch>(control).checked, isFalse);
  });

  testWidgets('off at first; Through Tor pressed, it is chosen and says it is through', (tester) async {
    await show(tester, const HideFromRelaySection());
    expect(find.text('Don\'t hide it'), findsOneWidget);
    expect(find.text('Through another relay'), findsOneWidget);
    expect(find.text('Through Tor'), findsOneWidget);
    expect(Tunnel.instance.on, isFalse);
    await press(tester, find.byKey(const ValueKey('tunnel-tor')));
    expect(Tunnel.instance.way, TunnelWay.tor);
    expect(find.byKey(const ValueKey('tunnel-tor-status')), findsOneWidget);
    expect(find.text('Connected through Tor'), findsOneWidget);
    await press(tester, find.byKey(const ValueKey('tunnel-off')));
    expect(Tunnel.instance.on, isFalse);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Through another relay opens a field first; an address that isn\'t a relay\'s is said so, and nothing changes', (tester) async {
    await show(tester, const HideFromRelaySection());
    expect(find.byKey(const ValueKey('tunnel-hop-address')), findsNothing);
    await press(tester, find.byKey(const ValueKey('tunnel-hop')));
    expect(find.byKey(const ValueKey('tunnel-hop-address')), findsOneWidget);
    expect(Tunnel.instance.on, isFalse, reason: 'nothing is chosen until a relay is checked');
    await tester.enterText(find.byKey(const ValueKey('tunnel-hop-address')), 'gogho.st');
    await press(tester, find.byKey(const ValueKey('tunnel-hop-use')));
    expect(find.text('That\'s the relay you already use. A hop has to be another one.'), findsOneWidget);
    expect(Tunnel.instance.on, isFalse);
  });

  testWidgets('Tor that can\'t start: still chosen, so nothing goes around it, and why is said once', (tester) async {
    Tunnel.torStarter = () async => throw StateError('Tor couldn\'t be set up');
    await show(tester, const HideFromRelaySection());
    await press(tester, find.byKey(const ValueKey('tunnel-tor')));
    expect(Tunnel.instance.way, TunnelWay.tor);
    expect(Tunnel.instance.ready, isFalse);
    expect(find.text('Tor couldn\'t be set up'), findsOneWidget);
    await press(tester, find.byKey(const ValueKey('tunnel-off')));
    expect(Tunnel.instance.on, isFalse);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a relay address submitted from the keyboard is validated before changing routes', (tester) async {
    await show(tester, const HideFromRelaySection());
    await press(tester, find.byKey(const ValueKey('tunnel-hop')));
    await tester.enterText(find.byKey(const ValueKey('tunnel-hop-address')), 'not a host');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.textContaining("Type a relay's address"), findsWidgets);
    expect(Tunnel.instance.way, TunnelWay.off);
    expect(tunnelWayWords(Tunnel.instance.way), "Don't hide it");
  });

  testWidgets('a saved hop pointing at this relay cannot be selected again', (tester) async {
    final app = AppState()..set(Tunnel.hopName, 'gogho.st');
    await tester.runAsync(() => Tunnel.instance.useForApp(app, install: false));
    await pumpScreen(tester, await loadSheet(tester), const HideFromRelaySection(), app, size: const Size(640, 1600));
    await press(tester, find.byKey(const ValueKey('tunnel-hop')));
    await settle(tester);
    expect(find.textContaining("That's the relay you already use"), findsWidgets);
    expect(Tunnel.instance.on, isFalse);
  });

  testWidgets('a broken saved hop can still be adjusted and switched off from the IP chip', (tester) async {
    final app = AppState()..set(Tunnel.wayName, 'hop')..set(Tunnel.hopName, 'not a host');
    await tester.runAsync(() => Tunnel.instance.useForApp(app, install: false));
    await pumpScreen(tester, await loadSheet(tester), Column(children: [
      IpMaskChip(under: () => null),
      const HideFromRelaySection(),
    ]), app, size: const Size(680, 1860));
    expect(tunnelWayWords(Tunnel.instance.way), 'Through another relay');
    expect(Tunnel.instance.ready, isFalse);
    final toggle = find.descendant(of: find.byKey(const ValueKey('tunnel-two-hops')), matching: find.byType(GlacierSwitch));
    await tester.tap(toggle);
    await settle(tester);
    expect(Tunnel.instance.twoHops, isTrue);
    expect(app.choice(Tunnel.hopsName, ''), '2');
    await tester.tap(find.byKey(const ValueKey('ip-mask-chip')));
    await settle(tester);
    expect(find.text(tunnelChipHint(TunnelWay.hop)), findsOneWidget);
    await press(tester, find.text('Stop hiding it from your relay'));
    await settle(tester);
    expect(Tunnel.instance.on, isFalse);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('the Tor chip explains a failed start and lets the user leave the route', (tester) async {
    Tunnel.torStarter = () async => throw StateError("Tor couldn't be set up");
    await show(tester, Center(child: TorChip(under: () => null)));
    final chip = find.byKey(const ValueKey('tor-chip'));
    await tester.tap(chip);
    await settle(tester);
    expect(find.text("Tor couldn't be set up"), findsWidgets);
    expect(tunnelWayWords(Tunnel.instance.way), 'Through Tor');
    expect(Tunnel.instance.ready, isFalse);
    await tester.pump(const Duration(seconds: 6));
    await settle(tester);
    await tester.tap(chip);
    await settle(tester);
    expect(find.text(tunnelChipHint(TunnelWay.tor)), findsOneWidget);
    await tester.tap(find.text('Stop hiding it from your relay'));
    await settle(tester);
    expect(Tunnel.instance.on, isFalse);
    expect(find.byKey(const ValueKey('tor-chip-off')), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('Tor progress and an early failure do not appear as connected', (tester) async {
    final core = _Core();
    Tunnel.torStarter = () async => (port: proxy.port, core: core);
    await show(tester, const HideFromRelaySection());
    await tester.runAsync(() => Tunnel.instance.choose(TunnelWay.tor));
    await tester.pump();
    expect(find.textContaining('Finding a way into Tor… 35%'), findsWidgets);
    core.state = TorState.failed;
    expect(tunnelStatusWords(Tunnel.instance), "Tor couldn't find its way into the network.");
    expect(Tunnel.instance.ready, isFalse);
    // show starts the core on the real clock. Let its sample run there
    // before pumping the frame. The Rust test checks 499 ms and 500 ms.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
    await tester.pump();
    expect(find.textContaining("Tor couldn't find its way"), findsWidgets);
    await tester.runAsync(() => Tunnel.instance.choose(TunnelWay.off));
    await tester.pump();
    expect(core.state, TorState.off);
  });

  testWidgets('a build with no Tor offers none', (tester) async {
    Tunnel.torStarter = null;
    Tunnel.torLoaderForTest = () => null;
    await show(tester, const HideFromRelaySection());
    expect(Tunnel.instance.torOffered, isFalse);
    expect(find.text('Not in Uplink on this device yet.'), findsOneWidget);
    await press(tester, find.byKey(const ValueKey('tunnel-tor')));
    expect(Tunnel.instance.on, isFalse);
  });

  testWidgets('the Mac\'s bubble: masked once Tor is through, Not connected where it couldn\'t start', (tester) async {
    await show(tester, Center(child: IpMaskChip(under: () => null)));
    expect(find.text('Not masked'), findsOneWidget);
    await tester.runAsync(() => Tunnel.instance.choose(TunnelWay.tor));
    await tester.pump();
    expect(find.text('Masked'), findsOneWidget);

    Tunnel.torStarter = () async => throw StateError('no Tor here');
    await tester.runAsync(() => Tunnel.instance.choose(TunnelWay.tor));
    await tester.pump();
    expect(Tunnel.instance.on, isTrue);
    expect(find.text('Not connected'), findsOneWidget, reason: 'chosen but not through: nothing goes, and it says so');
    await tester.runAsync(() => Tunnel.instance.choose(TunnelWay.off));
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the Mac\'s Tor bubble: the onion faint while off, pressed it goes through Tor, stuck where it can\'t', (tester) async {
    await show(tester, Center(child: TorChip(under: () => null)));
    expect(find.byKey(const ValueKey('tor-chip-off')), findsOneWidget);
    await press(tester, find.byKey(const ValueKey('tor-chip')));
    expect(Tunnel.instance.way, TunnelWay.tor, reason: 'pressed while off, it goes through Tor');
    expect(find.byKey(const ValueKey('tor-chip-through')), findsOneWidget);

    Tunnel.torStarter = () async => throw StateError('no Tor here');
    await tester.runAsync(() => Tunnel.instance.choose(TunnelWay.tor));
    await tester.pump();
    expect(find.byKey(const ValueKey('tor-chip-stuck')), findsOneWidget);
    await tester.runAsync(() => Tunnel.instance.choose(TunnelWay.off));
    await tester.pump();
    expect(find.byKey(const ValueKey('tor-chip-off')), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the Tor bubble is drawn as the IP bubble beside it: the same fill and quiet ring once through, the same warning ring while stuck', (tester) async {
    await show(tester, Center(child: Row(mainAxisSize: MainAxisSize.min, children: [TorChip(under: () => null), IpMaskChip(under: () => null)])));
    BoxDecoration ring(Finder chip) => tester
        .widgetList<Container>(find.descendant(of: chip, matching: find.byType(Container)))
        .map((c) => c.decoration)
        .whereType<BoxDecoration>()
        .firstWhere((d) => d.border != null);
    final tor = find.byKey(const ValueKey('tor-chip'));
    final ip = find.byKey(const ValueKey('ip-mask-chip'));
    final rest = ring(tor);

    await tester.runAsync(() => Tunnel.instance.choose(TunnelWay.tor));
    await tester.pump();
    expect(find.text('Masked'), findsOneWidget);
    expect(find.byKey(const ValueKey('tor-chip-through')), findsOneWidget);
    expect(ring(tor).color, ring(ip).color, reason: 'the same fill as "Masked", not a green tint');
    expect((ring(tor).border! as Border).top.color, (ring(ip).border! as Border).top.color, reason: 'the same quiet ring as "Masked"');
    expect((ring(tor).border! as Border).top.color, (rest.border! as Border).top.color, reason: 'through, the ring is the one it has at rest');

    Tunnel.torStarter = () async => throw StateError('no Tor here');
    await tester.runAsync(() => Tunnel.instance.choose(TunnelWay.tor));
    await tester.pump();
    expect(find.text('Not connected'), findsOneWidget);
    expect(find.byKey(const ValueKey('tor-chip-stuck')), findsOneWidget);
    expect((ring(tor).border! as Border).top.color, (ring(ip).border! as Border).top.color, reason: 'stuck, both ringed in the warning colour');
    expect((ring(tor).border! as Border).top.color, isNot((rest.border! as Border).top.color));
    await tester.runAsync(() => Tunnel.instance.choose(TunnelWay.off));
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('no Tor in the build, no bubble', (tester) async {
    Tunnel.torStarter = null;
    Tunnel.torLoaderForTest = () => null;
    await show(tester, Center(child: TorChip(under: () => null)));
    expect(Tunnel.instance.torOffered, isFalse);
    expect(find.byKey(const ValueKey('tor-chip')), findsNothing);
  });

  testWidgets('Security\'s Tor switch goes through Tor and back, and the shield counts it', (tester) async {
    await show(tester, Builder(builder: (context) => Column(children: securityPage(context, open: (id, {seek}) {}))));
    expect(find.byKey(const ValueKey('security-count')), findsOneWidget);
    final before = (tester.widget<RollText>(find.byKey(const ValueKey('security-count')))).text;
    await press(tester, find.descendant(of: find.byKey(const ValueKey('security-tor')), matching: find.byType(GlacierSwitch)));
    expect(Tunnel.instance.way, TunnelWay.tor);
    expect(find.text('Connected through Tor'), findsOneWidget, reason: 'the row says how it stands');
    expect(tester.widget<RollText>(find.byKey(const ValueKey('security-count'))).text, isNot(before), reason: 'one more on: hidden from the relay, and so masked');
    await press(tester, find.descendant(of: find.byKey(const ValueKey('security-tor')), matching: find.byType(GlacierSwitch)));
    expect(Tunnel.instance.on, isFalse);
    await tester.pump(const Duration(seconds: 5));
  });
}
