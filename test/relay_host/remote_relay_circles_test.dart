// The first circle chosen for a relay on another device: kept, where adding it to the empty choice used to throw.

import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/relay_host/remote_relay.dart';
import 'package:ghost_messaging/ui/network/remote_relay_ui.dart';

import '../support/list_harness.dart';

void main() {
  testWidgets('stopping management of an unreachable relay forgets only that relay and its chosen circles', (tester) async {
    ListPhone(const []).install();
    final home = PairedRelay(relay: 'a' * 32, label: 'Home server');
    final studio = PairedRelay(relay: 'b' * 32, label: 'Studio server');
    final kept = {
      RemoteRelays.key: jsonEncode([home.toJson(), studio.toJson()]),
      '${RemoteRelay.circlesKey}_${home.relay}': '["alpha"]',
      '${RemoteRelay.circlesKey}_${studio.relay}': '["beta"]',
    };
    final relays = RemoteRelays(read: (key) => kept[key] ?? '', write: (key, value) => kept[key] = value)..link = null;
    addTearDown(relays.dispose);
    await pumpScreen(tester, await loadSheet(tester), RemoteRelaysSection(relays: relays, circles: () => []), AppState());
    await tester.tap(find.text('Home server'));
    await settle(tester);
    expect(find.byType(RemoteRelayPage), findsOneWidget);
    expect(find.text('It keeps running as it is.'), findsOneWidget);
    final stop = find.byKey(const ValueKey('host-remote-forget'));
    await tester.ensureVisible(stop);
    await tester.tap(stop);
    await settle(tester);
    expect(find.byType(RemoteRelayPage), findsNothing);
    expect(find.text('Home server'), findsNothing);
    expect(find.text('Studio server'), findsOneWidget);
    expect(relays.all.single.relay, studio.relay);
    expect(kept['${RemoteRelay.circlesKey}_${home.relay}'], isEmpty);
    expect(kept['${RemoteRelay.circlesKey}_${studio.relay}'], '["beta"]');
    await tester.pumpWidget(const SizedBox());
  });

  test('circles chosen for a relay on another device are kept, the first one too, and let go', () {
    final kept = <String, String>{};
    final relay = RemoteRelay(const PairedRelay(relay: '969fa76a9b0401793a7cae03452d3408', label: 'Relay 969fa7'), link: null, read: (k) => kept[k] ?? '', write: (k, v) => kept[k] = v);
    addTearDown(relay.dispose);
    final a = 'a' * 64, b = 'b' * 64;
    expect(relay.circlesChosen, isEmpty);
    relay.chooseCircle(a, true, name: 'Alpha Testers');
    expect(relay.circlesChosen, {a});
    relay.chooseCircle(b, true, name: 'Deep Space Shipping, co.');
    expect(relay.circlesChosen, {a, b});
    relay.chooseCircle(a, false, name: 'Alpha Testers');
    expect(relay.circlesChosen, {b});
  });

  test('the drives a relay on another device lists are offered, an 8 TB one plugged into it too', () async {
    final relay = RemoteRelay(const PairedRelay(relay: '969fa76a9b0401793a7cae03452d3408', label: 'Relay 969fa7'), link: null, read: (_) => '', write: (_, _) {});
    addTearDown(relay.dispose);
    const tb = 1000 * 1000 * 1000 * 1000;
    relay.readAnswer({
      'on': true,
      'state': 'up',
      'drives': [
        {'mount': '/', 'path': '/Users/me/.uplink-relay', 'total': tb ~/ 2, 'free': tb ~/ 10, 'own': true, 'kept': 0},
        {'mount': '/Volumes/Big', 'path': '/Volumes/Big/Uplink Relay', 'total': 8 * tb, 'free': 8 * tb - 1, 'own': false},
      ],
    });
    final drives = await relay.drives();
    expect([for (final d in drives) d.mount], ['/', '/Volumes/Big']);
    expect(drives.first.path, '', reason: 'its own folder, as limits name it');
    expect(drives.last.path, '/Volumes/Big/Uplink Relay');
    expect(drives.last.most, greaterThan(7 * tb));
  });
}
