import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/relay_host/hosting.dart';
import 'package:ghost_messaging/relay_host/limits.dart' show HostLimits;
import 'package:ghost_messaging/relay_host/relay_stats.dart';
import 'package:ghost_messaging/ui/circles/circle_relays_ui.dart';
import 'package:ghost_messaging/ui/circles/local_relay_switch.dart';
import 'package:ghost_messaging/ui/circles/members_drawer.dart';

import 'support/list_harness.dart';

/// Circle relays in the circle's members list (lib/ui/circles/circle_relays_ui.dart): the owner sees an offer waiting
/// with Accept and Decline above the people, and everyone sees the relays serving the circle below them, by host.
/// Every record shown is signed and believed as one heard in the room would be (CircleRelays.hear).
Future<void> _fonts() async {
  final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
  await loader.load();
}

String _relayName(int n) => n.toRadixString(16).padLeft(32, 'a');
const _gb = 1000 * 1000 * 1000, _mb = 1000 * 1000;

class _OfflineHost extends Fake with ChangeNotifier implements RelayHosting, SharedWithUplinkRelay {
  @override
  String get relayId => _relayName(1);
  @override
  String get via => 'wss://box.test/hub';
  @override
  bool on = true;
  @override
  bool get phone => true;
  @override
  HostState get state => on ? HostState.up : HostState.off;
  @override
  bool get circlesOnly => true;
  @override
  bool get setUp => false;
  @override
  bool handedAway = false;
  @override
  bool otherSideRuns = false;
  @override
  ViaLink viaLink = const ViaLink(ViaKind.off);
  @override
  final Set<String> circlesChosen = {};
  @override
  Future<String?> prepareForCircles() async => 'No folder available';
  @override
  HostLimits? get limits => null;
  @override
  Future<HostLimits?> loadLimits() async => null;
  @override
  void chooseCircle(String room, bool on, {required String name}) {
    if (on) {
      circlesChosen.add(room);
    } else {
      circlesChosen.remove(room);
    }
    notifyListeners();
  }

  @override
  Future<void> setOn(bool value) async {
    on = value;
    notifyListeners();
  }

  @override
  void circleRooms(Map<String, Set<String>> byCircle) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_fonts);
  setUp(() => ListPhone(const []).install());
  tearDown(() async {
    Circles.instance.signerOverride = null;
    await Circles.instance.clear();
  });

  final ana = NetKeys.generate(), hal = NetKeys.generate(), maya = NetKeys.generate(), sam = NetKeys.generate();

  /// Book club, owned by Ana, as [me] sees it: Hal's relay serving it, and Maya's offered and waiting.
  Future<Circle> bookClub(WidgetTester tester, NetKeys me) async {
    final made = (await tester.runAsync(() => Circles.forTest(signer: KeysSigner(ana)).make(name: 'Book club', hue: 'green')))!;
    final circles = Circles.instance
      ..signerOverride = KeysSigner(me)
      ..join(made);
    final c = circles.bySeed(made.seed)!;
    circles.noteSeen(c, {ana.id: 'Ana Ruiz', hal.id: 'Hal Moreno', maya.id: 'Maya Chen', sam.id: 'Sam Rivera'});
    final relays = circles.relays;
    final hosted = _relayName(1), offered = _relayName(2);
    final now = DateTime.now().millisecondsSinceEpoch;
    await tester.runAsync(() async {
      Map<String, Object?> offer(String relay, int disk, int up, int at) => {'t': 'relay-offer', 'v': 1, 'relay': relay, 'addr': 'ghost-relay://$relay?via=wss%3A%2F%2Fbox.test%2Fhub', 'room': roomHashOf(c), 'disk': disk, 'up': up, 'down': 0, 'at': at};
      expect(relays.hear(c, await RelayCanon.sign(offer(hosted, 40 * _gb, 10 * _mb, now - 5000), KeysSigner(hal))), isTrue);
      final grant = {'t': 'relay-grant', 'v': 1, 'relay': hosted, 'addr': 'ghost-relay://$hosted?via=wss%3A%2F%2Fbox.test%2Fhub', 'room': roomHashOf(c), 'owner': ana.id, 'disk': 40 * _gb, 'up': 10 * _mb, 'down': 0, 'until': now + const Duration(days: 90).inMilliseconds, 'roster': ''};
      expect(relays.hear(c, await RelayCanon.sign(grant, KeysSigner(ana))), isTrue);
      expect(relays.hear(c, await RelayCanon.sign(offer(offered, 20 * _gb, 5 * _mb, now), KeysSigner(maya))), isTrue);
    });
    return c;
  }

  Future<void> draw(WidgetTester tester, Circle c, {required Size size, String theme = 'light', String platform = 'desktop'}) async {
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, CircleMembersAside(seed: c.seed, onClose: () {}), AppState()..setTheme(theme), size: size, platform: platform);
  }

  for (final theme in ['light', 'dark']) {
    testWidgets('the owner, in $theme: Maya\'s offer waits above the people with Accept and Decline; Hal\'s relay is listed below them', (tester) async {
      final c = await bookClub(tester, ana);
      await draw(tester, c, size: const Size(340, 720), theme: theme);
      expect(find.text('Maya Chen offered a circle relay: 20 GB, up to 5 MB/s'), findsOneWidget);
      expect(find.byKey(const ValueKey('circle-relay-accept')), findsOneWidget);
      expect(find.byKey(const ValueKey('circle-relay-decline')), findsOneWidget);
      expect(find.text('CIRCLE RELAYS — 1'), findsOneWidget);
      expect(find.text('Hal Moreno\'s relay'), findsOneWidget);
      expect(find.text('40 GB, up to 10 MB/s'), findsOneWidget);
      expect(find.textContaining('ghost-relay'), findsNothing, reason: 'never an address');
      // The offer sits above the people, the relays below them.
      final offerY = tester.getTopLeft(find.byKey(ValueKey('circle-relay-offer-${_relayName(2)}'))).dy;
      final relayY = tester.getTopLeft(find.byKey(ValueKey('circle-relay-${_relayName(1)}'))).dy;
      final personY = tester.getTopLeft(find.byType(CircleMemberRow).first).dy;
      expect([offerY < personY, personY < relayY], [true, true]);
      if (autoUpdateGoldenFiles) await expectLater(find.byType(CircleMembersAside), matchesGoldenFile('shots/circle-relays-owner-$theme.png'));

      // Accepting needs the circle's room, which a test's screen has none of: the press says nothing went.
      await tester.tap(find.byKey(const ValueKey('circle-relay-accept')));
      await settle(tester);
    });
  }

  testWidgets('a member on a phone: no offers to answer, the circle\'s relays by host, and nothing to withdraw', (tester) async {
    final c = await bookClub(tester, sam);
    await draw(tester, c, size: const Size(412, 892), platform: 'mobile');
    expect(find.textContaining('offered a circle relay'), findsNothing);
    expect(find.text('Hal Moreno\'s relay'), findsOneWidget);
    await tester.tap(find.text('Hal Moreno\'s relay'));
    await settle(tester);
    expect(find.text('Withdraw relay'), findsNothing, reason: 'a member can\'t take a relay back');
    if (autoUpdateGoldenFiles) await expectLater(find.byType(CircleMembersAside), matchesGoldenFile('shots/circle-relays-member-phone.png'));
  });

  testWidgets('the host sees their own relay as theirs, and may withdraw it', (tester) async {
    final c = await bookClub(tester, hal);
    await draw(tester, c, size: const Size(340, 720));
    expect(find.text('Your relay'), findsOneWidget);
    await tester.tap(find.text('Your relay'));
    await settle(tester);
    expect(find.text('Withdraw relay'), findsOneWidget);
  });

  group('relay state in circle members', () {
    test('approval and the link status are independent of the host switch', () {
      final host = _OfflineHost();
      addTearDown(host.dispose);
      expect(localRelayStatus(host, HostCircleState.waiting), 'Waiting for approval');
      for (final kind in ViaKind.values) {
        host.viaLink = ViaLink(kind);
        final status = switch (kind) {
          ViaKind.stays => 'Linked',
          ViaKind.linking || ViaKind.off => 'Connecting…',
          ViaKind.down => 'Reconnecting…',
          ViaKind.refused || ViaKind.linkedOnly => 'Link unavailable',
        };
        expect(localRelayStatus(host, HostCircleState.accepted), 'Accepted · $status');
      }
      host.handedAway = true;
      expect(localRelayStatus(host, HostCircleState.accepted), "Uplink Relay isn't open");
      host.otherSideRuns = true;
      expect(localRelayStatus(host, HostCircleState.accepted), 'Running in Uplink Relay');
      expect(localRelayStatus(host, HostCircleState.declined), 'Declined');
    });

    Future<void> local(WidgetTester tester, Circle c, _OfflineHost host) async {
      addTearDown(host.dispose);
      final child = Builder(
        builder: (context) => ListView(children: circleRelayRows(context, c, localHost: host)),
      );
      await pumpScreen(tester, await loadSheet(tester), child, AppState(), size: const Size(410, 810));
    }

    testWidgets('offline withdrawal and a failed restart show the actual hosting state', (tester) async {
      final c = await bookClub(tester, hal);
      final host = _OfflineHost()..circlesChosen.add(roomHashOf(c));
      await local(tester, c, host);
      await tester.tap(find.text('Your relay'));
      await settle(tester);
      await tester.tap(find.text('Withdraw relay'));
      await settle(tester);
      expect(host.circlesChosen, isEmpty);
      expect(host.on, isFalse);
      expect(Circles.instance.relaysOf(c), hasLength(1));
      expect(find.text('Relay withdrawn'), findsNothing);
      expect(find.textContaining('Hosting switched off'), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
      expect(find.textContaining('Wi-Fi or Ethernet'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('circle-host-switch')));
      await settle(tester);
      expect(find.text('No folder available'), findsOneWidget);
      expect(host.circlesChosen, isEmpty);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('a disconnected admin is told that the withdrawal failed', (tester) async {
      final c = await bookClub(tester, ana);
      await draw(tester, c, size: const Size(360, 770));
      await tester.tap(find.text("Hal Moreno's relay"));
      await settle(tester);
      await tester.tap(find.text('Withdraw relay'));
      await settle(tester);
      expect(Circles.instance.relaysOf(c), hasLength(1));
      expect(find.textContaining("Couldn't withdraw"), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
    });
  });

  test('sizes in words', () {
    expect([relaySize(20 * _gb), relaySize(1500 * _mb), relaySize(5 * _mb), relaySize(512)], ['20 GB', '1.5 GB', '5 MB', '512 B']);
    expect(relayLimitsLine(20 * _gb, 0, 0), '20 GB');
    expect(relayLimitsLine(20 * _gb, 2 * _mb, 5 * _mb), '20 GB, up to 5 MB/s');
  });
}
