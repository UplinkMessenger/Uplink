import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/net/p2p/p2p.dart';
import 'package:ghost_messaging/relay_host/relay_stats.dart' show DriveChoice;
import 'package:ghost_messaging/relay_host/hosting.dart';

import '../support/direct_world.dart';
import '../support/host_support.dart';

/// A relay hosted from the app, and Direct coming after it (the fourth review's probe, 2026-11-23): Direct's P2p is made
/// when Direct is switched on and dropped when it is switched off (Net.setDirect), and the routes tell the host
/// ([RelayHosting.directChanged]). Before, a host started with Direct off never opened channel 1 on the one made later,
/// and named no link helpers, so joiners over Direct had nothing to find it by until it was started again.

const helper = 'https://link.example';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => HttpOverrides.global = null);
  late World w;
  setUp(() => w = World(helpers: const [helper]));
  tearDown(() => w.stop());

  test('a quick phone relay waits for Wi-Fi before dialing and keeps Direct closed', () async {
    final phone = w.install(w.account('hana'), computer: false);
    await phone.start();
    // The simulated phone's storage is independent of free space on the build machine.
    const gb = 1000000000;
    var free = 5 * gb;
    var online = false;
    final host = makeHost(
      Kept(), phone: true, lan: true, p2p: () => phone.p2p,
      drives: () async => [DriveChoice(mount: '/', path: '/relay', total: 100 * gb, free: free, own: true)],
      addresses: () async => online ? ['192.168.1.2'] : [],
      viaDial: (_) async => throw const SocketException('test link'),
    );
    addTearDown(host.shutdown);
    expect(await host.prepareForCircles(), 'Free up space on this device or choose another drive in Host Relay.');
    expect(host.on, isFalse);
    free = 30 * gb;
    expect(await host.prepareForCircles(), isNull);
    await host.setOn(true);
    expect(host.on, isTrue);
    expect(host.state, HostState.off);
    expect(host.hub, isNull);
    online = true;
    host.appAway(false);
    await waitFor(() => host.state == HostState.up, 'start on Wi-Fi');
    expect(host.lan, isFalse);
    expect(host.directUrl, isNull);
    expect(host.limits!.wifiOnly, isTrue);
  });

  test('a host started with Direct off takes the P2p made when Direct is switched on, and names its link helpers from then on', () async {
    final hostDevice = w.install(w.account('hana'), computer: true);
    P2p? current;
    final host = makeHost(Kept(), timer: w.clock.timer, p2p: () => current);
    addTearDown(host.shutdown);
    await host.setOn(true);
    expect([host.state, host.directBuilt], [HostState.up, false]);
    expect(host.hub!.helpers, isEmpty, reason: 'no Direct, no helpers known');
    expect(host.directHelped, isFalse, reason: 'said on its screen: not findable from afar yet');
    // Direct switched on: the routes make its P2p, and tell the host.
    await hostDevice.start();
    current = hostDevice.p2p;
    host.directChanged();
    await w.until(() => host.directUrl != null, 'no address over Direct while Direct is on');
    expect(host.hub!.helpers, [helper], reason: 'those signing in from now on are told the helpers it is found by');
    expect(host.directHelped, isTrue);
    // Off: the routes drop it, and the host lets it go.
    current = null;
    host.directChanged();
    await w.until(() => host.directUrl == null, 'it kept the dropped one');
  });
}
