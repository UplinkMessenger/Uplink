// The controls that choose how messages travel: the route tests, LoRa board, relay address and title bar switch in
// lib/ui/network/network.dart and lib/ui/network/relay_pill.dart. The network is a fake, so each press is checked by what it asks for.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/net/official_relays.dart';
import 'package:uplink_routes/carrier.dart';
import 'package:ghost_messaging/net/circle_fallback.dart';
import 'package:ghost_messaging/net/homes.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/net/ledger.dart' hide RelayRecord;
import '../../support/release/ledger.dart' show RelayRecord;
import 'package:ghost_messaging/net/nearby.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/net/switchboard.dart';
import 'package:ghost_messaging/ui/network/community_relays.dart';
import 'package:ghost_messaging/ui/chat/compose.dart';
import 'package:ghost_messaging/ui/network/network.dart';
import 'package:ghost_messaging/ui/network/relay_pill.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/shell/window_chrome.dart';
import 'package:glacier/glacier.dart' show GlacierSwitch;

import '../../support/direct_world.dart';
import 'package:uplink_core/uplink_core.dart' show OnCircle;
import '../../support/list_harness.dart';
import '../../support/profile_actions.dart';
import '../../support/relay_actions.dart';
import '../../support/settings_actions.dart';

class _Hub extends Fake implements HubCarrier {
  @override
  bool get hosted => false;
  @override
  String? get passRefused => null;
  @override
  final state = ValueNotifier(CarrierState.off);
}

class _Network extends RelayChoices {
  @override
  final people = [const Peer(id: 'abcdef0123456789', name: 'Robin')];
  @override
  Peer? byId(String id) => null;
  @override
  List<Peer> loraFriends = [const Peer(id: 'abcdef0123456789')];
  @override
  LoraCarrier? get lora => null;
  @override
  String loraBoard = 'usb';
  @override
  bool get lanOn => true;
  @override
  String? get id => null;
  @override
  bool get onDefaultHub => hubUrl == Net.defaultHub;
  @override
  final hub = _Hub();
  @override
  Homes? get homes => null;
  @override
  late final board = Switchboard(
    me: 'device',
    peers: this,
    carriers: [
      for (final id in ['hub', 'p2p', 'lan', 'sms']) PlainCarrier(id),
    ],
  );
  final requestedBoards = <String>[];
  Completer<bool>? checking;
  @override
  Future<bool> setLoraBoard(String where) async {
    requestedBoards.add(where);
    final ok = await (checking?.future ?? Future.value(where != 'missing'));
    if (ok) loraBoard = where;
    return ok;
  }

  final sent = <(String, String?)>[];
  @override
  Future<({Delivery delivery, Duration took})> test(Peer peer, {String? only}) async {
    sent.add((peer.id, only));
    final delivery = switch (only) {
      'hub' => const Delivery('test', via: 'hub', handed: Handed.held),
      'p2p' => const Delivery('test', tried: ['direct offline']),
      'sms' => const Delivery('test', via: 'sms'),
      _ => Delivery('test', via: only ?? 'hub', acked: true),
    };
    return (delivery: delivery, took: const Duration(milliseconds: 27));
  }
}

class _Fallback extends Fake with ChangeNotifier implements CircleFallback {
  @override
  OnCircle? on;
  void update(OnCircle? value) {
    on = value;
    notifyListeners();
  }
}

class _Checks extends Fake implements LedgerCheck {
  @override
  bool get canCheckNow => false;
}

class _Ledger extends Fake implements Ledger {
  @override
  final relays = <String, RelayRecord>{};
}

void main() {
  late _Network net;
  late SettingsModel model;
  setUp(() {
    ListPhone([]).install();
    model = SettingsModel(AppState());
    net = _Network();
  });
  tearDown(() {
    net.dispose();
    model.dispose();
  });
  Future<void> show(WidgetTester tester, List<Widget> Function(BuildContext) build) async {
    await drawSettings(
      tester,
      Builder(
        builder: (context) => SingleChildScrollView(child: Column(children: build(context))),
      ),
      app: model.app,
      size: const Size(560, 1330),
    );
  }

  Future<void> people(WidgetTester tester) => show(tester, (context) => routesPeoplePage(context, model, network: net));
  for (final (label, route, outcome) in [
    ('Send a test', null, 'Reached them by hub in 27 ms'),
    ('By the relay server only', 'hub', 'the relay server is keeping it'),
    ('By a direct link only', 'p2p', 'direct offline'),
    ('By the local network only', 'lan', 'Reached them by lan in 27 ms'),
    ('By SMS only (one text on your plan)', 'sms', 'Sent by sms.'),
  ]) {
    testWidgets('a test requested through $label reports delivery from the selected route only', (tester) async {
      await people(tester);
      await selectText(tester, 'Robin');
      expect(net.sent, isEmpty);
      await selectText(tester, label);
      expect(net.sent, [('abcdef0123456789', route)]);
      expect(find.textContaining(outcome), findsOneWidget);
    });
  }

  testWidgets('an invitation opens the composer with a draft and sends nothing', (tester) async {
    await people(tester);
    await press(tester, keyed('routes-invite'));
    expect(tester.widget<ComposeScreen>(find.byType(ComposeScreen)).body, inviteText);
    expect(net.sent, isEmpty);
  });

  testWidgets('a detected board is prefilled for review, and submitting the field can reconnect', (tester) async {
    await show(
      tester,
      (_) => [
        LoraBoardBox(net: net, places: () async => ['usb', '/dev/tools']),
      ],
    );
    expect(keyed('lora-found-usb'), findsNothing);
    expect(find.text('abcdef'), findsOneWidget);
    await press(tester, keyed('lora-found-/dev/tools'));
    expect(net.requestedBoards, isEmpty);
    final field = find.byType(EditableText);
    expect(tester.widget<EditableText>(field).controller.text, '/dev/tools');
    await tester.enterText(field, 'missing');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(keyed('lora-board-refused'), findsOneWidget);
    await tester.enterText(field, 'manual');
    await tester.pump();
    expect(keyed('lora-board-refused'), findsNothing);
    await press(tester, keyed('lora-found-/dev/tools'));
    await press(tester, keyed('lora-board-use'));
    expect(net.requestedBoards, ['missing', '/dev/tools']);
    expect(keyed('lora-board-refused'), findsNothing);
    expect(net.loraBoard, '/dev/tools');
  });
  testWidgets('a failed board scan allows manual entry and a late error does not apply to another address', (tester) async {
    net.checking = Completer();
    await show(tester, (_) => [LoraBoardBox(net: net, places: () async => throw StateError('hardware unavailable'))]);
    final field = find.byType(EditableText);
    await tester.enterText(field, 'old');
    await press(tester, keyed('lora-board-use'));
    await tester.enterText(field, 'new');
    net.checking!.complete(false);
    await settle(tester);
    expect(net.requestedBoards, ['old']);
    expect(keyed('lora-board-refused'), findsNothing);
  });
  testWidgets('a relay entered on the keyboard goes through the same checks as the button', (tester) async {
    net.problem = 'Not reachable';
    await show(tester, (context) => [RelayAddressField(net: net)]);
    await tester.enterText(find.byType(EditableText), 'wss://relay.invalid/hub');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(net.requested, ['wss://relay.invalid/hub']);
  });
  testWidgets('automatic routing and the title bar indicator persist their choices', (tester) async {
    final previous = MacChrome.stripEnabled;
    addTearDown(() => MacChrome.stripEnabled = previous);
    MacChrome.stripEnabled = true;
    await show(tester, (context) => routesRelayPage(context, model));
    Future<void> toggle(String key) => press(tester, find.descendant(of: keyed(key), matching: find.byType(GlacierSwitch)));
    final before = relayPillShown(model.app);
    await toggle('relay-pill-shown');
    expect(relayPillShown(model.app), !before);
    await toggle('relay-auto');
    expect(OfficialRelays.picksIn(model.app), isFalse);
    await drawSettings(
      tester,
      Builder(
        builder: (context) => SingleChildScrollView(child: Column(children: routesRelayPage(context, model))),
      ),
      app: model.app,
    );
    await toggle('relay-auto');
    expect(OfficialRelays.picksIn(model.app), isTrue);
  });
  testWidgets('the relay dashboard opens the community earnings page', (tester) async {
    await show(tester, (context) => [relaySection(context, net)]);
    await press(tester, keyed('relay-earn'));
    expect(find.byType(CommunityRelaysScreen), findsOneWidget);
  });
  testWidgets('an earlier relay check stays separate from the current server', (tester) async {
    final ledger = _Ledger();
    const before = 'wss://before.invalid/hub';
    ledger.relays[before] = RelayRecord(before);
    const friend = Buddy(id: 'abc123456789', key: '', username: 'rob', name: 'Robin Smith');
    final friends = ProfileFriends()..all = [friend];
    Buddies.instance = friends;
    addTearDown(() {
      Buddies.instance = null;
      friends.dispose();
    });
    final now = DateTime.now().millisecondsSinceEpoch;
    ledger.relays[Net.defaultHub] = RelayRecord(Net.defaultHub)
      ..checks.add((at: now, friend: friend.id, device: 'local'))
      ..wrong.add(LedgerWrong(LedgerWrongKind.gone, now, friend.id));
    await show(tester, (context) => [relayCheckSection(context, ledger: ledger, check: _Checks(), watch: null, relay: Net.defaultHub)]);
    expect(find.textContaining('Robin Smith'), findsOneWidget);
    expect(keyed('relay-before-$before'), findsOneWidget);
    expect(find.textContaining('Before:'), findsOneWidget);
    expect(find.textContaining('0 things wrong'), findsOneWidget);
  });
  testWidgets('a temporary fallback displays the circle name and disappears once service returns', (tester) async {
    final fallback = _Fallback();
    addTearDown(fallback.dispose);
    await show(tester, (_) => [CircleRelaysSection(fallback: fallback)]);
    expect(keyed('relay-circle-fallback'), findsNothing);
    fallback.update((circle: 'room', name: 'Book club', from: Net.defaultHub, to: 'wss://temporary.invalid/hub', via: ''));
    await settle(tester);
    expect(find.textContaining('Book club'), findsOneWidget);
    fallback.update(null);
    await settle(tester);
    expect(keyed('relay-circle-fallback'), findsNothing);
  });
  test('the route overview and each chip agree about an unconfigured device', () {
    expect(routePageOf(LoraCarrier.routeId), 'routes-lora');
    expect(routeMarks(), isEmpty);
    expect(routesStateWords(), isNot('Connected'));
  });
}
