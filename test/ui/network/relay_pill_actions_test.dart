// The relay shown in the title bar and the card it opens (lib/ui/network/relay_pill.dart): choosing a relay from the map or the
// saved list, going back to the home relay, and turning Tor on and off.
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glacier/glacier.dart' show GlacierSwitch;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/net/added_relays.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/net/official_relays.dart';
import 'package:ghost_messaging/net/relay_choice.dart';
import 'package:ghost_messaging/net/tunnel/tunnel.dart';
import 'package:ghost_messaging/ui/network/relay_pill.dart';
import 'package:ghost_messaging/ui/network/relay_web.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';

import '../../support/hover.dart';
import '../../support/list_harness.dart';
import '../../support/relay_actions.dart';
import '../../support/settings_actions.dart';

const _ice = 'wss://ice.example.com/hub';

class _RelaySession extends RelayChoices {
  @override
  Future<void> setMasked(bool on) async {
    masked = on;
    notifyListeners();
  }
}

class _Tunnel extends Fake with ChangeNotifier implements Tunnel {
  @override
  TunnelWay way = TunnelWay.off;
  @override
  bool get torOffered => true;
  @override
  bool get on => way != TunnelWay.off;
  @override
  bool get ready => false;
  @override
  String? get trouble => on ? 'Connection unavailable' : null;
  final choices = <TunnelWay>[];
  @override
  Future<String?> choose(TunnelWay way, {String? hop}) async {
    this.way = way;
    choices.add(way);
    notifyListeners();
    return trouble;
  }
}

List<SettingsSection> _sections() => [
  SettingsSection(
    id: 'routes-relay',
    label: 'Relay server',
    icon: const SizedBox(),
    hue: 'blue',
    group: 'app',
    page: (_, _) => const [],
    screen: (_, _) => const Text('Relay destination'),
  ),
];

void main() {
  late RelayChoices net;
  late _Tunnel tunnel;
  late AppState app;
  late OfficialRelays official;
  late AddedRelays added;
  setUp(() {
    ListPhone([]).install();
    net = _RelaySession();
    tunnel = _Tunnel();
    app = AppState();
    official = OfficialRelays(ask: (r) async => (ms: 30, mesh: null));
    var store = '';
    added = AddedRelays(
      read: () => store,
      write: (v) => store = v,
      check: (u) async => RelayCheck.answered(
        const Duration(milliseconds: 64),
        relay: HubRelay(id: 'r', key: 'k', url: u, fed: true),
        place: const RelayPlace(city: 'Reykjavík', lat: 64.15, lon: -21.94),
      ),
    );
  });
  tearDown(() {
    added.dispose();
    official.dispose();
    net.dispose();
    tunnel.dispose();
    SettingsSources.remove(_sections);
  });
  Future<void> prepare(WidgetTester tester) async {
    await tester.runAsync(() async {
      await official.refresh();
      await added.add(_ice);
    });
  }

  Future<void> draw(WidgetTester tester, {Size size = const Size(730, 1020), bool rtl = false}) async {
    await prepare(tester);
    final strip = Align(
      alignment: AlignmentDirectional.topEnd,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: RelayPill(under: () => null, app: app, net: net, tunnel: tunnel, relays: official, added: added),
      ),
    );
    await pumpScreen(
      tester,
      await loadSheet(tester),
      strip,
      app,
      size: size,
      direction: rtl ? TextDirection.rtl : TextDirection.ltr,
      platform: 'desktop',
    );
    await press(tester, keyed('relay-pill'));
    expect(keyed('relay-card'), findsOneWidget);
  }

  testWidgets('the pill re-closes on a second press without changing relays', (tester) async {
    await draw(tester);
    expect(find.text('Seattle · 30 ms'), findsOneWidget);
    await press(tester, keyed('relay-pill'));
    expect(keyed('relay-card'), findsNothing);
    expect(net.requested, isEmpty);
  });
  testWidgets('a map choice closes the card and the pill reports the newly selected official relay', (tester) async {
    await draw(tester);
    final target = officialRelays.firstWhere((r) => r.code == 'jnb');
    await press(tester, keyed('relay-web-jnb'));
    expect(net.requested, [target.hub]);
    expect(keyed('relay-card'), findsNothing);
    expect(find.textContaining('Using Uplink'), findsOneWidget);
    await press(tester, keyed('relay-pill'));
    expect(find.text('Johannesburg · 30 ms'), findsOneWidget);
  });
  testWidgets('a saved relay row changes the route, reports its own ping, then disables reselection', (tester) async {
    await draw(tester, rtl: true);
    expect(find.text('Your relays'), findsOneWidget);
    await press(tester, keyed('relay-row-added-$_ice'));
    expect(net.requested, [_ice]);
    expect(keyed('relay-card'), findsNothing);
    await press(tester, keyed('relay-pill'));
    expect(find.text('ice.example.com · 64 ms'), findsOneWidget);
    await press(tester, keyed('relay-row-added-$_ice'));
    expect(net.requested, [_ice]);
    expect(keyed('relay-card'), findsOneWidget);
  });
  testWidgets('the IP switch changes the same network shown in the relay card', (tester) async {
    final original = Net.instance.masked;
    await draw(tester);
    GlacierSwitch mask() => tester.widget(keyed('privacy-mask-switch'));
    expect(mask().checked, isFalse);
    await press(tester, keyed('privacy-mask-switch'));
    expect(net.masked, isTrue);
    expect(mask().checked, isTrue);
    expect(Net.instance.masked, original);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a routing failure dismisses the card and displays a warning shield until Tor is switched back off', (tester) async {
    await draw(tester);
    await press(tester, keyed('privacy-tor-switch'));
    expect(tunnel.choices, [TunnelWay.tor]);
    expect(keyed('relay-card'), findsNothing);
    expect(find.text('Connection unavailable'), findsOneWidget);
    expect(keyed('relay-pill-shield-stuck'), findsOneWidget);
    await press(tester, keyed('relay-pill'));
    await press(tester, keyed('privacy-tor-switch'));
    expect(tunnel.choices, [TunnelWay.tor, TunnelWay.off]);
    expect(keyed('relay-pill-shield-off'), findsOneWidget);
  });
  testWidgets('open relay settings from a title bar without an app shell', (tester) async {
    SettingsSources.add(_sections);
    await draw(tester);
    await press(tester, keyed('relay-card-settings'));
    expect(keyed('relay-card'), findsNothing);
    expect(find.text('Relay destination'), findsOneWidget);
  });
  testWidgets('relay settings remain reachable in a short desktop window', (tester) async {
    SettingsSources.add(_sections);
    const size = Size(660, 440);
    await draw(tester, size: size);
    await tester.ensureVisible(keyed('relay-card-settings'));
    await settle(tester);
    expect(tester.getRect(keyed('relay-card-settings')).bottom, lessThanOrEqualTo(size.height));
    await press(tester, keyed('relay-card-settings'));
    expect(find.text('Relay destination'), findsOneWidget);
  });
  testWidgets('a narrow right-to-left title bar keeps the relay controls inside the screen', (tester) async {
    const size = Size(320, 880);
    await draw(tester, size: size, rtl: true);
    final bounds = tester.getRect(keyed('relay-card'));
    expect(bounds.left, greaterThanOrEqualTo(0));
    expect(bounds.right, lessThanOrEqualTo(size.width));
  });
  testWidgets('choosing home resets the override, while a failed choice leaves it untouched', (tester) async {
    net.hubUrl = _ice;
    await draw(tester);
    final home = officialRelays.firstWhere((r) => r.home);
    final context = tester.element(keyed('relay-pill'));
    net.problem = 'No response from that relay';
    await pickRelay(context, home, net: net);
    await settle(tester);
    expect(find.text(net.problem!), findsOneWidget);
    expect(net.hubUrl, _ice);
    net.problem = null;
    await pickRelay(context, home, net: net);
    await settle(tester);
    expect(net.hubUrl, Net.defaultHub);
    await pickRelay(context, home, net: net);
    expect(net.requested, ['', '']);
  });
  testWidgets('map buttons select their official relay with side labels, vertical labels and crowded dots', (tester) async {
    await prepare(tester);
    final picked = <OfficialRelay>[];
    await drawSettings(
      tester,
      Align(
        alignment: Alignment.topCenter,
        child: RelayWeb(relays: official, net: net, added: added, onPick: picked.add),
      ),
      size: const Size(960, 800),
    );
    for (final code in ['scl', 'jnb', 'cdg']) {
      final button = keyed('relay-web-$code');
      expect(button, findsOneWidget);
      await press(tester, button);
      expect(picked.last.code, code);
    }
    expect(picked, hasLength(3));
    expect(net.requested, isEmpty);
  });
  testWidgets('hover a saved relay diamond and press it to use the saved address', (tester) async {
    await prepare(tester);
    await drawSettings(
      tester,
      Align(
        alignment: Alignment.topCenter,
        child: RelayWeb(relays: official, net: net, added: added),
      ),
      size: const Size(720, 800),
    );
    final mark = keyed('relay-web-added-mark-$_ice');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(mark));
    await settle(tester);
    expect(hoverGround(keyed('relay-web-added-$_ice'))!.contains(tester.getCenter(mark)), isTrue);
    await press(tester, keyed('relay-web-added-$_ice'));
    expect(net.requested, [_ice]);
  });
  testWidgets('the small Routes background shows saved locations without a selectable target', (tester) async {
    await prepare(tester);
    await drawSettings(
      tester,
      RelayWeb.behind(relays: official, net: net, added: added),
      size: const Size(500, 300),
    );
    expect(keyed('relay-web-added-mark-$_ice'), findsOneWidget);
    expect(find.text('Reykjavík'), findsNothing);
    await tester.tapAt(tester.getCenter(keyed('relay-web-added-mark-$_ice')));
    await settle(tester);
    expect(net.requested, isEmpty);
  });
}
