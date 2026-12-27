import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/net/circle_fallback.dart';
import 'package:ghost_messaging/net/homes.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/net/hub_link.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/relay_host/address.dart';
import 'package:ghost_messaging/ui/network/circle_fallback_ui.dart';
import 'package:ghost_messaging/ui/network/relay_pill.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_relay/federation.dart';
import 'package:ghost_relay/hub.dart';
import 'package:uplink_core/uplink_core.dart' show RelayOfCircle, CirclesReach, MayMove, RelayUse;
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_routes/carrier.dart';

import '../support/hub_pair.dart';
import '../support/relays.dart';
import '../support/space_call_harness.dart';

/// Falling back to a circle's relays when none of Uplink's can be reached (native/core/src/net/fallback.rs, whose rules its
/// own tests hold; docs/network/circle-relays.md, section 6): a chat that is open goes along there and back, and what the
/// screens say of it.
void main() {
  const book = 'c1';

  test('a circle chat open before the move is heard, and heard from, after it, and again once it is back', () async {
    // Uplink's relay, and Ana's, which is in her app and is reached at her device.
    final node = 'd' * 64, uplinks = MemoryHub(), keeper = Federation(config: const FedConfig(mode: FedMode.list, via: Net.defaultHub), dial: (_) => Future.error('no relay'));
    final anas = Hub(federation: keeper);
    final ana = GhostRelayAddress(relay: keeper.id, via: Net.defaultHub);
    Future<HubLink> dial(String url) async {
      if (url == Net.homeHub) return uplinks.dial(url);
      final pair = HubPair();
      anas.attach(pair.socket, reachedAs: node);
      return pair.link;
    }

    final (annKeys, bobKeys) = (NetKeys.generate(), NetKeys.generate());
    final channel = VoiceChannel.make('General', owner: NetCrypto.hex(annKeys.public));

    HubCarrier hubOf(NetKeys keys, String url, [AppCore? core]) => HubCarrier(url: url, signer: KeysSigner(keys), dial: dial, core: core);
    HangoutRoom chatOf(NetKeys keys, HubCarrier hub, String name) => HangoutRoom(channel: channel, route: HubVoiceRoute(hub), name: name, signer: KeysSigner(keys));

    // Half a minute goes by in each second.
    final began = DateTime.now();
    final app = _App(now: () => began.add(DateTime.now().difference(began) * 30), timer: (within, then) => Timer(within ~/ 30, then))
      ..circle = (circle: book, name: 'Book club', relays: [(name: ana.relay, address: '$ana', host: 'ana', direct: node)]);
    final homes = Homes(signer: KeysSigner(annKeys), read: (_) => '', write: (_, _) {}, core: app);
    final fallback = CircleFallback(app);
    final asked = <String>[];
    fallback.confirm = (circle) async {
      asked.add(circle);
      return true;
    };
    late HubCarrier annHub;
    late HangoutRoom annRoom;
    // What Net.setHub and Channels do as the app moves: a connection to the new relay, and every chat handed it.
    app.uses = (url) async {
      await annHub.stop();
      homes.attach(annHub = hubOf(annKeys, url, app));
      await annHub.start();
      await annRoom.useRoute(HubVoiceRoute(annHub));
    };
    app.askRelay = (_) async => uplinks.down ? null : (ms: 20, mesh: '');
    homes.attach(annHub = hubOf(annKeys, Net.homeHub, app));
    await annHub.start();
    annRoom = chatOf(annKeys, annHub, 'Ann');
    await annRoom.open();
    app
      ..beginRelays()
      ..beginFallback();

    /// Bob comes into the chat at [url], and they hear each other.
    Future<void> meetAt(String url, String said) async {
      final hub = hubOf(bobKeys, url), room = chatOf(bobKeys, hub, 'Bob');
      await hub.start();
      await room.open();
      await _until(() => annRoom.present.containsKey(bobKeys.id));
      expect(await room.send('Anyone here $said?'), isTrue);
      await _until(() => annRoom.messages.any((m) => m.text == 'Anyone here $said?'));
      expect(await annRoom.send('Here $said'), isTrue);
      await _until(() => room.messages.any((m) => m.text == 'Here $said'));
      await room.close();
      await hub.stop();
    }

    uplinks.down = true;
    uplinks.pairs.last.cut();
    await _until(() => fallback.on != null);
    expect([fallback.on!.name, fallback.on!.from, annHub.url, annRoom.opened], ['Book club', Net.homeHub, fallback.on!.to, true]);
    expect(asked, ['Book club']);
    await _until(() => annHub.state.value == CarrierState.up);
    await meetAt(annHub.url, 'on Book club\'s relays');

    uplinks.down = false;
    await _until(() => fallback.on == null);
    expect([annHub.url, annRoom.opened], [Net.homeHub, true]);
    await _until(() => annHub.state.value == CarrierState.up);
    await meetAt(Net.homeHub, 'back on Uplink\'s');

    await annRoom.close();
    homes.dispose();
    await annHub.stop();
    await app.running.end();
  });

  group('screens', () {
    testWidgets('the title bar\'s pill on Book club\'s relays, and its popunder saying what doesn\'t work', (tester) async {
      final h = await SpaceHarness.load(tester);
      final ana = 'ghost-relay://${'ab' * 16}?via=wss%3A%2F%2Fgogho.st%2Fhub';
      final core = AppCore(now: tester.binding.clock.now)..beginFallback(kept: '{"circle":"$book","name":"Book club","from":"${Net.homeHub}","to":"$ana"}');
      final f = CircleFallback(core);
      await core.running.settled;
      expect(f.on?.name, 'Book club');
      final strip = Align(
        alignment: Alignment.topRight,
        child: Padding(padding: const EdgeInsets.all(12), child: RelayPill(under: () => null, relays: StandingRelays((_) => null), app: AppState(), fallback: f)),
      );
      await h.shoot(tester, strip, 'relay-pill-circle', size: const Size(700, 620), dir: '../build/relays');
      // Closed, the shield alone, ringed in the warning colour; open, the pill and the card say where it is.
      expect(find.text('On Book club\'s relays'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('relay-pill')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('On Book club\'s relays'), findsNWidgets(2));
      await h.again(tester, 'relay-pill-circle-card', dir: '../build/relays');
      expect(find.byKey(const ValueKey('relay-card-circle')), findsOneWidget);
      expect(find.textContaining('signing up, usernames, notifications'), findsOneWidget);
      await core.running.end();
    });

    testWidgets('asked first before a circle\'s only relay is reached straight', (tester) async {
      final h = await SpaceHarness.load(tester);
      bool? said;
      await h.shoot(tester, const Center(key: ValueKey('ask'), child: SizedBox(width: 80, height: 40)), 'circle-relay-ask-under', size: const Size(420, 520), dir: '../build/relays');
      askCircleRelayDirect(tester.element(find.byKey(const ValueKey('ask'))), 'Book club').then((v) => said = v);
      await h.again(tester, 'circle-relay-ask', dir: '../build/relays');
      expect(find.text('Book club\'s relay will see your IP address. Go on?'), findsOneWidget);
      await tester.tap(find.text('Go on'));
      await tester.pumpAndSettle();
      expect(said, isTrue);
    });
  });
}

/// Waits, a little at a time, for [ok].
Future<void> _until(bool Function() ok) async {
  for (var i = 0; i < 1000 && !ok(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(ok(), isTrue, reason: '${StackTrace.current}');
}

/// An app in one circle, whose relays it goes to and back from as [uses] says.
class _App extends AppCore {
  _App({super.now, super.timer});
  late final ({String circle, String name, List<RelayOfCircle> relays}) circle;
  late final Future<void> Function(String url) uses;

  @override
  Future<CirclesReach> circleRelays() async => (direct: true, circles: [circle]);

  @override
  Future<MayMove> mayMove() async => (picks: false, inCall: false);

  @override
  Future<bool> relayUse({required String hub, required RelayUse why, required String circle}) async {
    await uses(hub);
    return true;
  }
}
