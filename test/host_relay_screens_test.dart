import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/relay_host/hosting.dart';
import 'package:ghost_messaging/relay_host/limits.dart';
import 'package:ghost_messaging/relay_host/relay_stats.dart';
import 'package:ghost_messaging/kit/settings_kit.dart' show PaneBody;
import 'package:ghost_messaging/ui/common.dart' show GhostPage;
import 'package:ghost_messaging/ui/host_relay.dart';
import 'package:ghost_messaging/l10n/words.dart';
import 'package:glacier/glacier.dart' show GlacierSwitch;

import '../tool/l10n.dart' as l10n;
import 'support/space_call_harness.dart';

/// Settings › Host Relay on the screen (lib/ui/host_relay.dart, docs/CIRCLE_RELAYS.md section 1): the wizard's five
/// steps and the dashboard of a relay that has run a while, light and dark, on a phone and a Mac, and in Arabic, drawn
/// right to left (the test's fonts have no Arabic letters: the picture is of where things go). What a host sees never names a member or an address. Pictures, with --update-goldens:
/// build/host_relay/*.png.

const _gb = 1000000000, _mb = 1000000;
const _dir = '../build/host_relay';
final _at = DateTime(2026, 12, 6, 15, 30);

class _Host extends ChangeNotifier implements RelayHosting {
  _Host({this.limits, this.on = false, RelayStats stats = RelayStats.none, this.activity = const [], Set<String> chosen = const {}})
      : stats = ValueNotifier(stats),
        circlesChosen = {...chosen};

  @override
  HostLimits? limits;
  @override
  bool on;
  @override
  final ValueNotifier<RelayStats> stats;
  @override
  final List<RelayActivity> activity;
  @override
  final Set<String> circlesChosen;

  @override
  HostState get state => on ? HostState.up : HostState.off;
  @override
  String? get problem => null;
  @override
  int get connections => stats.value.connections;
  @override
  bool get phone => false;
  @override
  DateTime? get runningSince => on ? _at.subtract(const Duration(days: 3, hours: 4)) : null;
  @override
  ViaLink get viaLink => const ViaLink(ViaKind.stays);
  @override
  String get via => 'wss://satellite.im/hub';
  @override
  bool get setUp => limits != null || on;
  @override
  Future<HostLimits?> loadLimits() async => limits;
  @override
  Future<String?> setLimits(HostLimits l) async {
    limits = l;
    notifyListeners();
    return null;
  }

  @override
  Future<List<DriveChoice>> drives() async => const [
        DriveChoice(mount: '/', path: '/Users/me/Library/Uplink/relay', total: 994 * _gb, free: 412 * _gb, own: true),
        DriveChoice(mount: '/Volumes/Archive', path: '/Volumes/Archive/Uplink Relay', total: 4000 * _gb, free: 2710 * _gb),
      ];
  @override
  void chooseCircle(String room, bool on, {required String name}) => on ? circlesChosen.add(room) : circlesChosen.remove(room);
  @override
  HostCircleState circleState(String room) => switch (room) {
        'b' => HostCircleState.accepted,
        'c' => HostCircleState.waiting,
        _ => HostCircleState.chosen,
      };

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

final _circles = [
  const HostCircle(room: 'a', name: 'Book club', members: 9, owner: 'You', rooms: {'a', 'a1'}, mine: true),
  const HostCircle(room: 'b', name: 'Night Owls', members: 24, owner: 'Maya Chen', rooms: {'b', 'b1', 'b2'}),
  const HostCircle(room: 'c', name: 'Climbing crew', members: 6, owner: 'Riley', rooms: {'c'}),
];

/// A relay that has run three days: traffic each step with a busy evening, a third of the month's cap, storage by kind
/// and by circle, two hops now.
RelayStats _stats() {
  List<(int, int)> wave(int n, int base, int seed) => [
        for (var i = 0; i < n; i++) (base + ((i * 37 + seed) % 11) * base ~/ 6 + (i > n * 2 ~/ 3 ? base : 0), base ~/ 2 + ((i * 53 + seed) % 7) * base ~/ 9),
      ];
  return RelayStats(
    up: 412000,
    down: 168000,
    minute: wave(60, 300000, 3),
    hour: wave(60, 18 * _mb, 5),
    day: wave(96, 270 * _mb, 7),
    month: '2026-12',
    monthUp: 118 * _gb,
    monthDown: 49 * _gb,
    monthCap: 500 * _gb,
    resets: DateTime(2027, 1, 1),
    messages: 31 * _gb,
    files: 104 * _gb,
    hops: 21 * _gb,
    history: 11 * _gb,
    given: 40 * _gb,
    historyBytes: 2600 * _mb,
    filesBytes: 17400 * _mb,
    heldBytes: 310 * _mb,
    oldestKept: DateTime(2026, 11, 8),
    diskByRoom: {'a': 1200 * _mb, 'a1': 3400 * _mb, 'b': 4100 * _mb, 'b1': 9800 * _mb, 'b2': 700 * _mb, 'c': 900 * _mb},
    trafficByRoom: {'a': 9 * _gb, 'a1': 22 * _gb, 'b': 31 * _gb, 'b1': 70 * _gb, 'b2': 4 * _gb, 'c': 12 * _gb},
    hopsNow: 2,
    hopsAll: 318,
    driveFree: 412 * _gb,
    driveTotal: 994 * _gb,
    connections: 27,
  );
}

_Host _running() => _Host(
      limits: const HostLimits(disk: 40 * _gb, up: 5 * _mb, down: 0, month: 500 * _gb, resetDay: 1),
      on: true,
      stats: _stats(),
      chosen: {'a', 'b', 'c'},
      activity: [
        RelayActivity(_at.subtract(const Duration(minutes: 40)), RelayEvent.circleOn, 'Climbing crew'),
        RelayActivity(_at.subtract(const Duration(hours: 6)), RelayEvent.limitsChanged),
        RelayActivity(_at.subtract(const Duration(days: 1, hours: 2)), RelayEvent.backOnNetwork),
        RelayActivity(_at.subtract(const Duration(days: 1, hours: 3)), RelayEvent.offNetwork),
        RelayActivity(_at.subtract(const Duration(days: 3, hours: 4)), RelayEvent.started),
      ],
    );

Widget _page(Widget body) => GhostPage(
      title: 'Host Relay',
      body: ListView(padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 48), children: [PaneBody(children: [body])]),
    );

void main() {
  setUp(() => Words.instance.setForTest('en', const {}));
  tearDown(() => Words.instance.setForTest('en', const {}));

  Future<void> wizard(WidgetTester tester, SpaceHarness h, String name, {required int step, Size size = SpaceHarness.phone, bool dark = false}) async {
    final host = _Host();
    await h.shoot(tester, _page(HostRelayWizard(host: host, circles: _circles, step: step)), name, size: size, dark: dark, dir: _dir);
    expect(find.byKey(const ValueKey('host-step-count')), findsOneWidget);
  }

  testWidgets('the wizard, step by step, on a phone, light and dark', (tester) async {
    final h = await SpaceHarness.load(tester);
    for (final dark in [false, true]) {
      for (var step = 0; step < 5; step++) {
        await wizard(tester, h, 'host-wizard-$step', step: step, dark: dark);
      }
    }
    // Storage offers each drive and what the disk given holds; traffic, each cap; circles, a switch for each.
    await wizard(tester, h, 'host-wizard-1', step: 1);
    expect(find.byKey(const ValueKey('host-drive-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('host-disk-holds')), findsOneWidget);
    await wizard(tester, h, 'host-wizard-3', step: 3);
    expect(find.text('Maya Chen'), findsNothing, reason: 'a circle\'s owner is named only where it is listed, never a member');
    // Reaching this device directly while Uplink's relays are down: off unless chosen.
    expect(find.byKey(const ValueKey('host-direct-when-down')), findsOneWidget);
    expect(tester.widget<GlacierSwitch>(find.descendant(of: find.byKey(const ValueKey('host-direct-when-down')), matching: find.byType(GlacierSwitch))).checked, isFalse);
  });

  testWidgets('the wizard on a Mac', (tester) async {
    final h = await SpaceHarness.load(tester);
    for (final step in [1, 2]) {
      await wizard(tester, h, 'host-wizard-$step-mac', step: step, size: SpaceHarness.computer);
    }
  });

  testWidgets('the dashboard of a relay that has run three days: phone and Mac, light and dark', (tester) async {
    final h = await SpaceHarness.load(tester);
    for (final dark in [false, true]) {
      await h.shoot(tester, _page(HostRelayDashboard(host: _running(), circles: _circles, now: () => _at, reach: false)), 'host-dashboard', size: const Size(412, 2600), dark: dark, dir: _dir);
      await h.shoot(tester, _page(HostRelayDashboard(host: _running(), circles: _circles, now: () => _at, reach: false)), 'host-dashboard-mac', size: const Size(1280, 2200), dark: dark, dir: _dir);
    }
    expect(find.byKey(const ValueKey('host-chart')), findsOneWidget);
    expect(find.byKey(const ValueKey('host-month-used')), findsOneWidget);
    expect(find.byKey(const ValueKey('host-hops-now')), findsOneWidget);
    // Reaching this device directly while Uplink's relays are down, turned on from the dashboard: kept in its limits.
    final host = _running();
    await h.shoot(tester, _page(HostRelayDashboard(host: host, circles: _circles, now: () => _at, reach: false)), 'host-dashboard-mac', size: const Size(1280, 2200), dir: _dir);
    final direct = find.descendant(of: find.byKey(const ValueKey('host-direct-when-down')), matching: find.byType(GlacierSwitch));
    await tester.ensureVisible(direct);
    await tester.tap(direct);
    await tester.pump();
    expect(host.limits!.directWhenDown, isTrue);
    // The hour's traffic, as the segmented control shows it.
    await tester.tap(find.text('Hour'));
    await h.again(tester, 'host-dashboard-mac-hour', dir: _dir);
  });

  testWidgets('in Arabic, drawn right to left: the wizard\'s storage and the dashboard', (tester) async {
    final h = await SpaceHarness.load(tester);
    final en = l10n.readArb(File('assets/l10n/app_en.arb')), ar = l10n.readArb(File('assets/l10n/app_ar.arb'));
    Words.instance.setForTest('ar', {for (final e in en.entries) e.value: ar[e.key] ?? e.value});
    Widget rtl(Widget w) => Directionality(textDirection: TextDirection.rtl, child: w);
    await h.shoot(tester, rtl(_page(HostRelayWizard(host: _Host(), circles: _circles, step: 1))), 'host-wizard-1-ar', dir: _dir);
    await h.shoot(tester, rtl(_page(HostRelayDashboard(host: _running(), circles: _circles, now: () => _at, reach: false))), 'host-dashboard-ar', size: const Size(412, 2600), dir: _dir);
    expect(find.text('Storage'), findsNothing, reason: 'its words are Arabic');
  });
}
