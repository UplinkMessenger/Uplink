// Settings' Routes page (lib/ui/network/network.dart): a summary and a switch for each way to send, all on one screen of a
// phone and of a Mac, and mirrored for languages read right to left.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:uplink_routes/carrier.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/ledger.dart' show Ledger;
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/net/switchboard.dart';
import 'package:ghost_messaging/ui/network/network.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/settings/settings_panes.dart';
import 'package:glacier/glacier.dart';

import '../../support/direct_world.dart';
import '../../support/fake_p2p.dart';
import '../../support/settings_actions.dart';
import '../../support/space_call_harness.dart';

/// Even if the route plan refreshes while history loads, this carrier has
/// no live connection. The route switch itself is still on.
class _IdleCarrier extends PlainCarrier {
  _IdleCarrier() : super('hub');

  @override
  Future<void> start() async => state.value = CarrierState.off;
}

class _Recent extends NetEvent {
  _Recent(super.words, this.age) : super(via: 'hub');
  final Duration age;
  @override
  DateTime get at => DateTime.now().subtract(age);
}

/// Settings › Routes as one short page: a summary with the routes' own
/// switch, a row with a switch for each route, and rows to the rest, each opening its own page.
void main() {
  final me = NetKeys.generate(), sam = NetKeys.generate();
  final secrets = <String, String>{};
  void mockNet() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      final a = call.arguments is Map ? call.arguments as Map : const {};
      switch (call.method) {
        case 'netIdentity':
          return {'id': me.id, 'key': base64Encode(me.public)};
        case 'netSign':
          return NetCrypto.sign(me, (a['message'] as List).cast<int>());
        case 'netPeers':
          return [
            {'id': sam.id, 'address': '@sam', 'key': NetCrypto.netKey(NetCrypto.conversationKey(me, sam.public)!)},
          ];
        case 'netSmsDrain':
          return const <Object>[];
        case 'secretKeep':
          final value = '${a['value'] ?? ''}';
          value.isEmpty ? secrets.remove('${a['name']}') : secrets['${a['name']}'] = value;
          return null;
        case 'secretRead':
          return secrets['${a['name']}'];
      }
      return null;
    });
  }

  testWidgets('Diagnostics summarizes the current relay comparison, ignoring other relay records', (tester) async {
    mockNet();
    final net = Net.instance;
    final previous = Net.p2pNode;
    final node = FakeP2pMesh().node();
    Net.p2pNode = () => node;
    try {
      final app = AppState()..set(Net.directName, 'on');
      await tester.runAsync(() async {
        await net.start(app, carriers: [PlainCarrier('hub')]);
        final ledger = net.ledger!;
        await ledger.host.running.settled;
        final now = DateTime.now().millisecondsSinceEpoch;
        await ledger.store.write(Ledger.indexName, jsonEncode({'d': ledger.device}));
        await ledger.store.write(Ledger.relayName, jsonEncode({
          'r': {
            net.hubUrl: {
              'c': [[now, sam.id, 'phone'], [now, sam.id, 'laptop']],
            },
            'wss://before.invalid/hub': {
              'c': [[now, sam.id, 'desktop']],
            },
          },
        }));
        await ledger.load();
      });
      expect(net.ledger!.relays[net.hubUrl]?.devices, 2);
      await drawSettings(tester, const SettingsSectionScreen('network'), app: app);
      expect(find.descendant(of: keyed('routes-check'), matching: find.textContaining('with 2 devices')), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => net.shutdown());
      Net.p2pNode = previous;
    }
  });

  testWidgets('an idle route is off while Lately retains anonymous route history and event times', (tester) async {
    mockNet();
    final net = Net.instance;
    final unknown = NetKeys.generate().id;
    final carrier = _IdleCarrier();
    await tester.runAsync(() => net.start(AppState(), carriers: [carrier]));
    try {
      net.recent.insertAll(0, [_Recent('Sent', const Duration(minutes: 8)), _Recent('Received', const Duration(hours: 4))]);
      await tester.runAsync(() => net.board!.seedUsed({unknown: RouteUse(sentBy: 'hub', sentAt: DateTime.now())}));
      expect(net.board!.off, isNot(contains('hub')));
      expect(carrier.state.value, CarrierState.off);
      expect(routeMarks().firstWhere((mark) => mark.id == 'hub').state, RouteMarkState.off);
      await drawSettings(tester, const SettingsSectionScreen('network'));
      expect(find.descendant(of: keyed('route-hub'), matching: find.text('Off')), findsOneWidget);
      await press(tester, keyed('routes-lately'));
      expect(find.textContaining('8 min ago'), findsOneWidget);
      expect(find.textContaining('4 h ago'), findsOneWidget);
      expect(find.text(unknown.substring(0, 8)), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => net.shutdown());
    }
  });

  testWidgets('a summary with its switch, a row and a switch for each route, all on one screen of a phone and of a Mac, and drawn mirrored right to left', (tester) async {
    final h = await SpaceHarness.load(tester);
    mockNet();
    await tester.runAsync(() => Net.instance.start(AppState(), carriers: [PlainCarrier('hub'), PlainCarrier('sms')]));
    double x(Finder f) => tester.getCenter(f).dx;
    Finder inRow(String key, Type type) => find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(type)).first;
    for (final (where, size) in [('phone', SpaceHarness.phone), ('mac', const Size(720, 820))]) {
      for (final way in TextDirection.values) {
        await h.shoot(tester, Directionality(textDirection: way, child: const SettingsSectionScreen('network')), 'settings-routes-$where-${way.name}', size: size, dir: '../build/settings');
        expect(find.byKey(const ValueKey('routes-summary')), findsOneWidget);
        // Uplink's relays on the world: under the summary's words on a phone, behind its end on a Mac.
        expect(find.descendant(of: find.byKey(const ValueKey('routes-summary')), matching: find.byKey(const ValueKey('routes-relay-map'))), findsOneWidget);
        expect(find.text('Connected'), findsOneWidget);
        expect(find.text('2 of 2 routes ready'), findsOneWidget);
        for (final key in ['route-hub', 'route-sms', 'route-lora', 'routes-check', 'routes-people']) {
          expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
        }
        // Everything on it is on the first screen: no scrolling.
        expect(tester.getBottomLeft(find.byKey(const ValueKey('routes-people'))).dy, lessThanOrEqualTo(size.height), reason: '$where ${way.name}');
        // The switches at the end of their rows, which is the left right to left.
        final mid = x(find.byKey(const ValueKey('routes-summary')));
        final on = x(find.byKey(const ValueKey('routes-on')));
        final hubSwitch = x(inRow('route-hub', GlacierSwitch)), hubIcon = x(inRow('route-hub', AppIcon));
        if (way == TextDirection.ltr) {
          expect([on > mid, hubSwitch > hubIcon], [true, true]);
        } else {
          expect([on < mid, hubSwitch < hubIcon], [true, true], reason: 'mirrored');
        }
      }
    }
    // The routes' own switch, in the summary, switches them all off and on.
    await tester.tap(find.byKey(const ValueKey('routes-on')));
    await tester.pump(const Duration(milliseconds: 50));
    expect(Net.instance.on, isFalse);
    expect(find.text('Off'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('routes-on')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 50));
    expect(Net.instance.on, isTrue);
    // Settings' search finds what the summary holds and what the routes' own pages hold.
    final model = SettingsModel(AppState());
    addTearDown(model.dispose);
    final context = tester.element(find.byKey(const ValueKey('routes-summary')));
    final here = [for (final s in settingsSections) if (settingsHere(s, model)) s];
    List<String> found(String query) => [for (final hit in searchSettings(context, model, here, query)) hit.section.id];
    expect(found('reach other phones'), contains('routes-switches'));
    expect(found('invite someone'), contains('routes-people'));
    expect(found('checking the relay'), contains('routes-check'));
    expect(found('LoRa'), contains('routes-lora'));
    await tester.runAsync(() => Net.instance.shutdown());
    await tester.pumpWidget(const SizedBox());
  });
}
