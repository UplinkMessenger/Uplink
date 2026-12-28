import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/circles.dart' as circles;
import 'package:ghost_messaging/circles/relay_offers.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/relay_host/hosting.dart';
import 'package:ghost_messaging/relay_host/limits.dart';
import 'package:ghost_messaging/relay_host/relay_stats.dart';
import 'package:ghost_messaging/kit/settings_kit.dart' show PaneBody;
import 'package:ghost_messaging/ui/common/common.dart' show GhostPage;
import 'package:ghost_messaging/ui/circles/circle_relays_ui.dart';
import 'package:ghost_messaging/ui/network/host_relay.dart';
import 'package:ghost_messaging/ui/shell/nav_bar.dart' show HoverTip;
import 'package:ghost_messaging/relay_host/remote_relay.dart';
import 'package:ghost_messaging/ui/network/remote_relay_ui.dart';
import 'package:ghost_messaging/ui/network/uplink_relay_section.dart';
import 'package:ghost_messaging/l10n/words.dart';
import 'package:glacier/glacier.dart' show GlacierSwitch;

import '../../../tool/l10n.dart' as l10n;
import '../../support/settings_actions.dart';
import '../../support/space_call_harness.dart';

/// Settings › Host Relay on the screen (lib/ui/network/host_relay.dart, docs/network/circle-relays.md section 1): the wizard's five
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
  String? get placeCity => 'New York';
  @override
  bool placeShown = true;
  @override
  Future<void> setPlaceShown(bool on) async {
    placeShown = on;
    notifyListeners();
  }
  @override
  bool get setUp => limits != null || on;
  @override
  String? get relayId => null;
  @override
  bool get circlesOnly => true;
  @override
  Future<String?> prepareForCircles() async => limits == null ? setLimits(HostLimits.quick) : null;
  String? savedPhrase;
  String? limitError;
  @override
  Future<void> setPass(String? phrase) async => savedPhrase = phrase;
  @override
  Future<void> setOn(bool value) async {
    on = value;
    notifyListeners();
  }
  @override
  Future<HostLimits?> loadLimits() async => limits;
  @override
  Future<String?> setLimits(HostLimits l) async {
    if (limitError != null) return limitError;
    limits = l;
    notifyListeners();
    return null;
  }

  @override
  Future<List<DriveChoice>> drives() async => driveList;
  @override
  void chooseCircle(String room, bool on, {required String name}) {
    on ? circlesChosen.add(room) : circlesChosen.remove(room);
    notifyListeners();
  }
  @override
  HostCircleState circleState(String room) => switch (room) {
        'b' => HostCircleState.accepted,
        'c' => HostCircleState.waiting,
        _ => HostCircleState.chosen,
      };

  @override
  bool get remote => false;
  Map<String, Set<String>> rooms = const {};
  @override
  void circleRooms(Map<String, Set<String>> byCircle) => rooms = byCircle;
  List<DriveChoice> driveList = const [
    DriveChoice(mount: '/', path: '/Users/me/Library/Uplink/relay', total: 994 * _gb, free: 412 * _gb, own: true),
    DriveChoice(mount: '/Volumes/Archive', path: '/Volumes/Archive/Uplink Relay', total: 4000 * _gb, free: 2710 * _gb),
  ];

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

/// The relay on this Mac, which Uplink Relay can run instead (lib/relay_host/handover.dart).
class _Shared extends _Host implements SharedWithUplinkRelay {
  _Shared() : super(on: true);
  final moves = <bool>[];
  @override
  bool get mayHandOver => true;
  @override
  bool handedAway = false;
  @override
  bool otherSideRuns = false;
  @override
  Future<void> runIn({required bool uplinkRelay}) async {
    moves.add(uplinkRelay);
    handedAway = uplinkRelay;
    notifyListeners();
  }

  @override
  void noteCircles(List<HostCircle> circles) {}
  @override
  List<HostCircle> notedCircles() => const [];
}

class _DelayedHandoff extends _Shared {
  final stopped = Completer<void>();

  @override
  Future<void> runIn({required bool uplinkRelay}) async {
    await stopped.future;
    await super.runIn(uplinkRelay: uplinkRelay);
  }
}

Widget _page(Widget body) => GhostPage(
      title: 'Host Relay',
      body: ListView(padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 48), children: [PaneBody(children: [body])]),
    );

class _TroubledHost extends _Host {
  _TroubledHost({super.limits, super.on});

  ViaKind connection = ViaKind.off;
  bool failPass = true;
  @override
  ViaLink get viaLink => ViaLink(connection);
  @override
  HostState get state => on && connection == ViaKind.linking ? HostState.starting : super.state;
  @override
  Future<List<DriveChoice>> drives() async => throw StateError('Volume offline');
  @override
  Future<HostLimits?> loadLimits() async => throw StateError('Cannot read settings');
  @override
  Future<void> setPass(String? phrase) async {
    if (failPass) throw StateError('Writing preferences failed');
    await super.setPass(phrase);
  }
}

class _SlowHost extends _Host {
  _SlowHost() : super(on: true, limits: HostLimits.quick);
  final ready = Completer<void>();
  int attempts = 0;

  @override
  Future<String?> setLimits(HostLimits limits) async {
    attempts++;
    await ready.future;
    return super.setLimits(limits);
  }
}

void _hostControls() {
  Finder key(String suffix) => keyed('host-$suffix');
  Future<void> show(WidgetTester tester, Widget child) => drawSettings(tester, _page(child), size: const Size(640, 1260));
  Future<void> select(WidgetTester tester, String suffix) => press(tester, key(suffix));

  testWidgets('the slower custom cap sets the upload estimate in hours', (tester) async {
    const limits = HostLimits(disk: 5 * _gb, up: 100000, down: 2 * _mb);
    await show(tester, HostTrafficBox(limits: limits, onChanged: (_) {}));
    expect(tester.widget<Text>(key('carries')).data, 'About 4 members chatting, or one 1 GB file in 3 hours.');
  });

  testWidgets('a failed first contact can be retried immediately without pairing again', (tester) async {
    final link = _Link()..unreachable = true;
    final relays = RemoteRelays(read: (_) => '', write: (_, _) {})..link = link;
    addTearDown(relays.dispose);
    final paired = PairedRelay(relay: 'f00dfeed' * 4, label: 'Home server');
    await drawSettings(tester, RemoteRelayPage(relays: relays, paired: paired, circles: () => _circles), size: const Size(640, 1260));
    expect(find.text('Waiting for home server'), findsOneWidget);
    expect(link.asked, ['stats']);
    link.unreachable = false;
    await select(tester, 'remote-reaching');
    expect(link.asked.where((op) => op == 'stats'), hasLength(2));
    expect(key('dashboard'), findsOneWidget);
    expect(key('remote-reaching'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  test('the summary distinguishes a dormant relay from one paused with a chosen circle', () {
    final host = _TroubledHost();
    expect(hostRelaySummary(host), 'Not set up');
    host.limits = HostLimits.quick;
    expect(hostRelaySummary(host), 'Off');
    host.circlesChosen.add('a');
    expect(hostRelaySummary(host), 'Paused');
    host.on = true;
    expect(hostRelaySummary(host), 'Running · 1 circle');
    host.circlesChosen.add('b');
    expect(hostRelaySummary(host), 'Running · 2 circles');
    host.circlesChosen.clear();
    expect(hostRelaySummary(host), 'Running');
    host.connection = ViaKind.linking;
    expect(hostRelaySummary(host), contains('Starting'));
  });

  testWidgets('circle candidates use the display name and include every room that contributes to usage', (tester) async {
    final signer = KeysSigner(NetKeys.generate());
    final clubs = circles.Circles.forTest(signer: signer);
    addTearDown(clubs.clear);
    final actual = circles.Circles.instance;
    final previous = actual.signerOverride;
    actual.signerOverride = signer;
    addTearDown(() async {
      actual.signerOverride = previous;
      await actual.clear();
    });
    final circle = (await tester.runAsync(() => clubs.make(name: 'Book group')))!;
    actual.all = [circle];
    // Only the core fills in a test circle's roster.
    await tester.runAsync(() => actual.settled);
    final candidate = hostCirclesNow().single;
    expect(candidate.name, circle.name);
    expect(candidate.members, greaterThan(0));
    expect(candidate.rooms, RelayOffers.roomsOf(circle));
    expect(candidate.mine, isTrue);
  });

  testWidgets('a standalone dashboard reports only the selected circle and can return to setup', (tester) async {
    final host = _Host(on: true, chosen: {'a'});
    await show(tester, HostRelayPane(host: host, circles: () => _circles, standalone: true));
    expect(host.rooms, {'a': {'a', 'a1'}});
    await select(tester, 'set-up');
    expect(key('wizard'), findsOneWidget);
    for (var i = 0; i < 5; i++) {
      await select(tester, 'next');
    }
    expect(host.limits, isNotNull);
    expect(key('dashboard'), findsOneWidget);
  });

  testWidgets('missing preferences and drives leave setup usable, and an unsaved phrase prevents starting', (tester) async {
    final host = _TroubledHost();
    await show(tester, HostRelayPane(host: host, circles: () => const []));
    expect(key('wizard'), findsOneWidget);
    for (var i = 0; i < 4; i++) {
      await select(tester, 'next');
    }
    await tester.enterText(find.byType(EditableText), 'test phrase');
    await select(tester, 'next');
    expect(host.on, isFalse);
    expect(host.savedPhrase, isNull);
    expect(find.textContaining('Could not save the relay pass phrase'), findsOneWidget);
    host.failPass = false;
    await select(tester, 'next');
    expect(host.on, isTrue);
    expect(host.savedPhrase, 'test phrase');
  });

  testWidgets('local usage rolls the rooms of a chosen circle into the same row', (tester) async {
    final host = _running();
    await show(tester, HostRelayPane(host: host, circles: () => _circles));
    expect(find.descendant(of: key('dash-circle-a'), matching: find.textContaining('this month')), findsOneWidget);
  });

  test('Uplink Relay checks both application folders without reading unrelated paths', () {
    final folder = Directory.systemTemp.createTempSync('relay-install-');
    addTearDown(() => folder.deleteSync());
    final missing = Directory('${folder.path}/missing');
    final paths = <String>[];
    bool installed(String? where) => IOOverrides.runZoned(
          UplinkRelaySection.installedOnMac,
          createDirectory: (path) {
            paths.add(path);
            return path == where ? folder : missing;
          },
        );

    const app = '/Applications/Uplink Relay.app';
    expect(installed(app), isTrue);
    expect(paths, [app]);
    paths.clear();
    expect(installed(null), isFalse);
    final home = Platform.environment['HOME'] ?? '';
    expect(paths, [app, if (home.isNotEmpty) '$home$app']);
    if (home.isNotEmpty) expect(installed('$home$app'), isTrue);
  });

  for (final status in [0, 1, null]) {
    testWidgets('a Uplink Relay launch reports unsuccessful opens (status $status)', (tester) async {
      await show(tester, const Text('Host'));
      final calls = <List<String>>[];
      Future<ProcessResult> run(String command, List<String> args) async {
        calls.add([command, ...args]);
        if (status == null) throw const ProcessException('open', []);
        return ProcessResult(1, status, '', '');
      }
      await UplinkRelaySection.launcher(tester.element(find.text('Host')), () => UplinkRelaySection.openApp(run: run))();
      await tester.pump();
      expect(calls, [
        ['open', '-a', 'Uplink Relay']
      ]);
      expect(find.text("Uplink Relay isn't open"), status == 0 ? findsNothing : findsOneWidget);
    });
  }

  testWidgets('a Uplink Relay launch failure offers retry without handing over twice', (tester) async {
    final host = _Shared();
    var attempts = 0;
    await show(tester, UplinkRelaySection(host: host, installed: () => true, open: () async {
      if (++attempts == 1) throw const ProcessException('open', []);
    }));
    if (!Platform.isMacOS) {
      expect(keyed('uplink-relay-move'), findsNothing);
      expect(keyed('uplink-relay-server'), findsOneWidget);
      expect(attempts, 0);
      return;
    }
    await press(tester, keyed('uplink-relay-move'));
    expect(find.text("Uplink Relay isn't open"), findsOneWidget);
    expect(host.handedAway, isTrue);
    await press(tester, keyed('uplink-relay-open'));
    expect(attempts, 2);
    expect(host.moves, [true]);
  });

  testWidgets('a Uplink Relay launch still completes when Settings closes during handover', (tester) async {
    final host = _DelayedHandoff();
    var attempts = 0;
    await show(tester, UplinkRelaySection(host: host, installed: () => true, open: () async {
      attempts++;
      throw const ProcessException('open', []);
    }));
    if (Platform.isMacOS) await press(tester, keyed('uplink-relay-move'));
    expect(attempts, 0);
    await tester.pumpWidget(const SizedBox());
    host.stopped.complete();
    await tester.pump();
    expect(host.moves, Platform.isMacOS ? [true] : isEmpty);
    expect(attempts, Platform.isMacOS ? 1 : 0);
    expect(tester.takeException(), isNull);
  });

  for (final running in [true, false]) {
    testWidgets('a handed-off relay opens the helper or resumes locally (running: $running)', (tester) async {
      final host = _Shared()..handedAway = true..otherSideRuns = running;
      var opened = 0;
      await show(tester, HostRelayDashboard(host: host, circles: _circles, openUplinkRelay: () async => opened++));
      expect(find.text(running ? 'Running in Uplink Relay' : "Uplink Relay isn't open"), findsOneWidget);
      expect(key('chart'), findsNothing);
      await select(tester, 'away-open');
      expect(opened, 1);
      await select(tester, 'away-back');
      expect(host.moves, [false]);
      expect(key('chart'), findsOneWidget);
    });
  }

  testWidgets('a declined offer is distinct from an unoffered circle, which can be added by name', (tester) async {
    final host = _Host(on: true, chosen: {'a'});
    await show(tester, HostRelayDashboard(host: host, circles: _circles, stateOf: (_) => HostCircleState.declined));
    expect(find.text('Declined'), findsOneWidget);
    await select(tester, 'offer-more');
    await selectText(tester, 'Night Owls');
    expect(host.circlesChosen, {'a', 'b'});
  });

  testWidgets('switching to daily traffic plots 96 quarter hours and expanding activity shows older events', (tester) async {
    final host = _running();
    await show(tester, HostRelayDashboard(host: host, circles: _circles, now: () => _at));
    await selectText(tester, 'Day');
    final chart = tester.widget<TrafficChart>(key('chart'));
    expect((chart.stepSecs, chart.slots), (900, 96));
    expect(chart.series, host.stats.value.day);
    expect(key('activity-4'), findsNothing);
    await select(tester, 'activity-more');
    expect(key('activity-4'), findsOneWidget);
    await select(tester, 'activity-more');
    expect(key('activity-4'), findsNothing);
    await select(tester, 'reach-more');
    expect(tester.takeException(), isNull);
  });

  testWidgets('keyboard steps respect a circle minimum and can change its share independently', (tester) async {
    final changes = <HostLimits>[];
    await show(tester, HostSharesBox(limits: HostLimits.quick, circles: _circles, onChanged: changes.add));
    final scope = find.descendant(of: key('share-a'), matching: find.byType(Focus)).last;
    Focus.of(tester.element(find.descendant(of: scope, matching: find.byType(MouseRegion)).first)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(changes, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(changes.single.weightOf('a'), 2);
    expect(changes.single.weightOf('b'), 1);
  });

  testWidgets('a drive read failure still allows editing speed and undoing it before saving', (tester) async {
    final host = _TroubledHost(on: true, limits: HostLimits.quick);
    await show(tester, HostRelayDashboard(host: host, circles: _circles));
    await select(tester, 'limits-edit');
    final choice = find.descendant(of: key('up'), matching: find.text('Unlimited'));
    await press(tester, choice);
    expect(key('limits-undo'), findsOneWidget);
    await select(tester, 'limits-undo');
    expect(host.limits, HostLimits.quick);
    expect(key('limits-save'), findsNothing);
    await press(tester, choice);
    await select(tester, 'limits-save');
    expect(host.limits!.up, 0);
    expect(key('limits-save'), findsNothing);
  });

  testWidgets('an in-flight limits update is sent once and does not erase later changes', (tester) async {
    final host = _SlowHost();
    await show(tester, HostRelayDashboard(host: host, circles: _circles));
    await select(tester, 'limits-edit');
    await press(tester, find.descendant(of: key('up'), matching: find.text('Unlimited')));
    await tester.ensureVisible(key('limits-save'));
    await tester.pump();
    await tester.tap(key('limits-save'));
    await tester.tap(key('limits-save'));
    await tester.pump();
    await press(tester, find.bySemanticsLabel('A day later'));
    host.ready.complete();
    await tester.pump();
    expect(host.attempts, 1);
    expect(host.limits!.up, 0);
    expect(key('limits-save'), findsOneWidget);
    await select(tester, 'limits-save');
    expect(host.attempts, 2);
    expect(host.limits!.resetDay, 2);
  });

  testWidgets('a rejected limits change keeps the draft for correction or retry', (tester) async {
    final host = _running()..limitError = 'Drive unavailable';
    await show(tester, HostRelayDashboard(host: host, circles: _circles));
    await select(tester, 'limits-edit');
    await press(tester, find.descendant(of: key('up'), matching: find.text('Unlimited')));
    await select(tester, 'limits-save');
    expect(host.limits!.up, 5 * _mb);
    expect(key('limits-save'), findsOneWidget);
    host.limitError = null;
    await select(tester, 'limits-save');
    expect(host.limits!.up, 0);
  });

  testWidgets('the health label reports the current link condition even when the drive list is unavailable', (tester) async {
    final host = _TroubledHost(on: true, limits: HostLimits.quick);
    for (final entry in {
      ViaKind.linkedOnly: 'Linked, not yet taken as a circle relay.',
      ViaKind.linking: 'Linking…',
      ViaKind.refused: 'Refused for now.',
      ViaKind.down: "Can't reach them just now.",
      ViaKind.off: 'While it runs.',
    }.entries) {
      host.connection = entry.key;
      await show(tester, HostRelayDashboard(host: host, circles: _circles));
      final hint = find.descendant(of: key('health-link'), matching: find.byType(HoverTip));
      expect(tester.widget<HoverTip>(hint).message, entry.value);
    }
  });
}

void main() {
  group('host controls', _hostControls);
  setUp(() => Words.instance.setForTest('en', const {}));
  tearDown(() => Words.instance.setForTest('en', const {}));

  testWidgets('first switch starts hosting, a second circle shares it, and the members switch stays in sync', (tester) async {
    final h = await SpaceHarness.load(tester);
    final clubs = circles.Circles.forTest(signer: KeysSigner(NetKeys.generate()));
    addTearDown(clubs.clear);
    final a = (await tester.runAsync(() => clubs.make(name: 'Book club')))!;
    final b = (await tester.runAsync(() => clubs.make(name: 'Night Owls')))!;
    final host = _Host();
    final offers = RelayOffers(clubs);
    addTearDown(offers.dispose);
    final choices = [
      for (final c in [a, b]) HostCircle(room: circles.roomHashOf(c), name: c.name, members: 4, owner: 'You', mine: true),
    ];
    final page = _page(HostRelayPane(host: host, offers: offers, circles: () => choices, now: () => host.runningSince ?? _at));
    await h.shoot(tester, page, 'host-quick', dir: _dir);
    expect(find.byKey(const ValueKey('host-custom-setup')), findsOneWidget);
    expect(find.textContaining('1 GB'), findsOneWidget);
    expect(host.on, isFalse);
    await tester.tap(find.byKey(const ValueKey('host-custom-setup')));
    await tester.pump();
    expect(find.byKey(const ValueKey('host-step-0')), findsOneWidget);
    await tester.ensureVisible(find.text('Cancel'));
    await tester.pump();
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    for (final c in choices) {
      final row = find.byKey(ValueKey('host-dash-circle-${c.room.substring(0, 8)}'));
      final toggle = find.descendant(of: row, matching: find.byType(GlacierSwitch));
      if (toggle.hitTestable().evaluate().isEmpty) await tester.ensureVisible(toggle);
      await tester.pump();
      await tester.tap(toggle);
      await h.again(tester, 'host-quick-${host.circlesChosen.length}', dir: _dir);
      expect(host.on, isTrue);
      expect(host.limits, HostLimits.quick);
      expect(find.text('No monthly cap'), findsNothing);
      expect(find.textContaining('100 GB'), findsWidgets);
      expect(tester.widget<GlacierSwitch>(toggle).checked, isTrue);
    }
    expect(host.circlesChosen, {circles.roomHashOf(a), circles.roomHashOf(b)});
    await h.shoot(tester, _page(CircleHostRow(circle: a, host: host, offers: offers)), 'host-quick-member', size: const Size(320, 600), dir: _dir);
    expect(tester.widget<GlacierSwitch>(find.byType(GlacierSwitch)).checked, isTrue);
    await tester.tap(find.byType(GlacierSwitch));
    await tester.pump();
    await tester.pump();
    expect(host.circlesChosen, {circles.roomHashOf(b)});
    expect(host.on, isTrue);
    expect(tester.widget<GlacierSwitch>(find.byType(GlacierSwitch)).checked, isFalse);
    await h.shoot(tester, page, 'host-quick-remaining', dir: _dir);
    final last = find.byKey(ValueKey('host-dash-circle-${choices.last.room.substring(0, 8)}'));
    await tester.tap(find.descendant(of: last, matching: find.byType(GlacierSwitch)));
    await h.again(tester, 'host-quick-off', dir: _dir);
    expect(host.on, isFalse);
    expect(host.circlesChosen, isEmpty);
    expect(find.text('Relay off'), findsOneWidget);
    expect(find.byKey(const ValueKey('host-pause')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  Future<void> wizard(WidgetTester tester, SpaceHarness h, String name, {required int step, Size size = SpaceHarness.phone, bool dark = false, Set<String> chosen = const {}}) async {
    final host = _Host(chosen: chosen);
    await h.shoot(tester, _page(HostRelayWizard(host: host, circles: _circles, step: step)), name, size: size, dark: dark, dir: _dir);
    expect(find.byKey(const ValueKey('host-step-count')), findsOneWidget);
  }

  testWidgets('host wizard keeps configuration local until accepted and applies changes once', (tester) async {
    final h = await SpaceHarness.load(tester);
    final host = _Host(chosen: {'b'}, limits: const HostLimits(disk: 40 * _gb, up: 5 * _mb, down: 0, month: 500 * _gb, resetDay: 1));
    final initial = host.limits;
    var completed = 0;
    await h.shoot(tester, _page(HostRelayWizard(host: host, circles: _circles, start: initial, onDone: () => completed++)), 'wizard-finish', size: const Size(560, 1400), dir: _dir);
    Finder key(String name) => find.byKey(ValueKey('host-$name'));
    Future<void> press(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pump();
      await tester.tap(f);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
    }
    Future<void> toggle(String name) => press(find.descendant(of: key(name), matching: find.byType(GlacierSwitch)));
    await press(key('next'));
    await press(find.bySemanticsLabel('/Volumes/Archive'));
    final track = tester.getRect(key('disk'));
    await tester.tapAt(Offset(track.right - 5, track.center.dy));
    await tester.pump();
    await press(key('next'));
    await press(find.bySemanticsLabel('A day later'));
    expect(find.text('Day 2'), findsOneWidget);
    await toggle('wifi');
    await press(key('next'));
    await toggle('circle-a');
    await toggle('circle-b');
    await toggle('direct-when-down');
    await press(key('next'));
    await press(key('back'));
    expect(tester.widget<GlacierSwitch>(find.descendant(of: key('circle-a'), matching: find.byType(GlacierSwitch))).checked, isTrue);
    await press(key('next'));
    await tester.enterText(find.byType(EditableText), '   example for fixture only   ');
    expect(host.limits, same(initial));
    expect(host.circlesChosen, {'b'});
    host.limitError = 'Storage unavailable';
    await press(key('next'));
    expect(find.text('Storage unavailable'), findsOneWidget);
    expect(host.savedPhrase, isNull);
    expect(host.circlesChosen, {'b'});
    expect(host.on, isFalse);
    expect(completed, 0);
    await press(find.text('Storage unavailable'));
    host.limitError = null;
    await press(key('next'));
    expect(host.limits!.drive, host.driveList.last.path);
    expect(host.limits!.disk, greaterThan(initial!.disk));
    expect(host.limits!.resetDay, 2);
    expect(host.limits!.wifiOnly, !initial.wifiOnly);
    expect(host.limits!.directWhenDown, !initial.directWhenDown);
    expect(host.circlesChosen, {'a'});
    expect(host.savedPhrase, 'example for fixture only');
    expect(host.on, isTrue);
    expect(completed, 1);
    await tester.pumpWidget(const SizedBox());
  });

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
    expect(find.textContaining('CGNAT'), findsOneWidget, reason: 'it says it can\'t work behind CGNAT');
    expect(find.byKey(const ValueKey('host-shares')), findsNothing, reason: 'no circle chosen, not shared with everyone: nothing to divide');
    // Two circles chosen: the disk divided between them, evenly unless the host chooses.
    for (final dark in [false, true]) {
      await wizard(tester, h, 'host-wizard-3-shares', step: 3, chosen: {'a', 'b'}, dark: dark, size: const Size(412, 1400));
    }
    String sizeOf(String key) => tester.widget<Text>(find.byKey(ValueKey('host-share-size-$key'))).data!;
    expect([sizeOf('a'), sizeOf('b')], ['10 GB', '10 GB']);
    expect(find.byKey(const ValueKey('host-share-c')), findsNothing);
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

  testWidgets('a home server with an 8 TB drive, shared with everyone: no ceiling below the drive, the disk divided', (tester) async {
    final h = await SpaceHarness.load(tester);
    final host = _running()
      ..limits = const HostLimits(disk: 6000 * _gb, public: true, shares: {'public': 2})
      ..driveList = const [DriveChoice(mount: '/srv', path: '/srv/uplink-relay', total: 8000 * _gb, free: 7900 * _gb, own: true)];
    await h.shoot(tester, _page(HostRelayDashboard(host: host, circles: _circles, now: () => _at, reach: false)), 'host-dashboard-8tb-mac', size: const Size(1280, 3000), dir: _dir);
    // The limits as a line until Edit opens them.
    expect(find.byKey(const ValueKey('host-shares')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('host-limits-edit')));
    await h.again(tester, 'host-dashboard-8tb-mac-limits', dir: _dir);
    expect(find.text('of 7.9 TB'), findsOneWidget, reason: 'all that is free and what it keeps there, the 20 GB it keeps');
    String sizeOf(String key) => tester.widget<Text>(find.byKey(ValueKey('host-share-size-$key'))).data!;
    // Everyone 2, three circles 1 each: 6 TB in fifths.
    expect(sizeOf('public'), '{used} of {share}'.tf({'used': '0 B', 'share': '2.4 TB'}));
    expect(sizeOf('b'), contains('1.2 TB'));
    expect(host.rooms, isEmpty, reason: 'a dashboard alone: the pane gives the circles\' rooms');
    // Done keeps what was changed.
    tester.widget<StepSlider>(find.byKey(const ValueKey('host-disk'))).onChanged(0);
    await tester.pump();
    expect(host.limits!.disk, 6000 * _gb);
    await tester.tap(find.byKey(const ValueKey('host-limits-edit')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(host.limits!.disk, lessThan(6000 * _gb));
    expect(find.byKey(const ValueKey('host-shares')), findsNothing);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a relay on another device: paired by its code, then the same dashboard over the link', (tester) async {
    final h = await SpaceHarness.load(tester);
    final kept = <String, String>{};
    final relays = RemoteRelays(read: (k) => kept[k] ?? '', write: (k, v) => kept[k] = v)..link = null;
    expect(await tester.runAsync(() => relays.pair('ABCD-1234')), 'This build can\'t pair with a relay on another device yet.');
    final link = _Link();
    relays.link = link;
    await h.shoot(tester, _page(RemoteRelaysSection(relays: relays, circles: () => _circles)), 'host-other-devices', size: const Size(412, 600), dir: _dir);
    await tester.tap(find.byKey(const ValueKey('host-manage-other')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await h.again(tester, 'host-remote-pair', dir: _dir);
    await tester.enterText(find.byKey(const ValueKey('host-pair-code')), 'WRONG');
    await tester.tap(find.byKey(const ValueKey('host-pair')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    expect(find.text('That code isn\'t one your relay printed.'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('host-pair-code')), 'ABCD-1234');
    await tester.tap(find.byKey(const ValueKey('host-pair')));
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(relays.all.single.label, 'Home server');
    expect(find.byKey(const ValueKey('host-dashboard')), findsOneWidget);
    expect(link.asked, containsAll(['stats', 'get-limits']));
    expect(find.byKey(const ValueKey('host-wizard-pass')), findsNothing);
    await h.again(tester, 'host-remote-dashboard', dir: _dir);
    // Paused from here: asked of the relay.
    await tester.tap(find.byKey(const ValueKey('host-pause')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    expect(link.asked, contains('pause'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Uplink Relay from Settings › Host Relay: downloaded where it isn\'t installed, then the relay moved to it and back', (tester) async {
    final h = await SpaceHarness.load(tester);
    final host = _Shared();
    var installed = false, opened = 0;
    final links = <String>[];
    Widget section() => _page(UplinkRelaySection(host: host, installed: () => installed, open: () async => opened++, openLink: (u) async {
      links.add(u);
      return true;
    }));
    await h.shoot(tester, section(), 'host-uplink-relay-download', size: const Size(412, 420), dir: _dir);
    // Uplink Relay is a Mac's app: anywhere else, Linux in CI (tool/ci/messaging-tests.yml), the section says it isn't
    // out there yet and offers a server alone, whatever is installed.
    if (!Platform.isMacOS) {
      expect(find.text('Uplink Relay isn\'t out for this computer yet. On a computer that stays on, run the server program instead.'), findsOneWidget);
      for (final mac in ['uplink-relay-download', 'uplink-relay-move', 'uplink-relay-runs']) {
        expect(find.byKey(ValueKey(mac)), findsNothing, reason: mac);
      }
      await tester.tap(find.byKey(const ValueKey('uplink-relay-server')));
      expect(links, [uplinkRelayServerDocs]);
      await tester.pumpWidget(const SizedBox());
      return;
    }
    await tester.tap(find.byKey(const ValueKey('uplink-relay-download')));
    await tester.tap(find.byKey(const ValueKey('uplink-relay-server')));
    expect(links, [uplinkRelayDownload, uplinkRelayServerDocs]);
    expect(find.byKey(const ValueKey('uplink-relay-move')), findsNothing);

    installed = true;
    await tester.pumpWidget(const SizedBox());
    await h.shoot(tester, section(), 'host-uplink-relay-move', size: const Size(412, 420), dir: _dir);
    await tester.tap(find.byKey(const ValueKey('uplink-relay-move')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    expect([host.moves, opened], [[true], 1], reason: 'handed over, then Uplink Relay opened to take it');
    await h.again(tester, 'host-uplink-relay-runs', dir: _dir);
    expect(find.byKey(const ValueKey('uplink-relay-runs')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('uplink-relay-open')));
    await tester.pump();
    expect(opened, 2);
    await tester.tap(find.byKey(const ValueKey('uplink-relay-back')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    expect(host.moves, [true, false]);
    expect(find.byKey(const ValueKey('uplink-relay-move')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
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

/// Stage 6's link as a test has it: a relay on a home server, paired by ABCD-1234.
class _Link implements RelayManageLink {
  bool unreachable = false;
  final asked = <String>[];
  var limits = const HostLimits(disk: 6000 * _gb, month: 0, public: true);
  bool on = true;

  @override
  Future<({String relay, String label})> pair(String code) async {
    if (code != 'ABCD-1234') throw const RelayManageError('That code isn\'t one your relay printed.');
    return (relay: 'f00dfeed' * 4, label: 'Home server');
  }

  @override
  Future<Map<String, Object?>> manage(String relay, String op, [Map<String, Object?> body = const {}, String via = '']) async {
    asked.add(op);
    if (unreachable) throw const RelayManageError('Waiting for home server');
    switch (op) {
      case 'get-limits':
        return {'limits': limits.toJson()};
      case 'set-limits':
        limits = HostLimits.fromJson(body['limits'])!;
        return {};
      case 'pause' || 'resume':
        on = op == 'resume';
        return {};
      default:
        return {
          'on': on,
          'state': on ? 'up' : 'off',
          'since': _at.subtract(const Duration(days: 12)).millisecondsSinceEpoch,
          'via': 'stays',
          'stats': _stats().toJson(),
          'activity': [RelayActivity(_at.subtract(const Duration(days: 12)), RelayEvent.started).toJson()],
          'drive': {'mount': '/srv', 'total': 8000 * _gb, 'free': 7900 * _gb},
        };
    }
  }
}
