import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/net/added_relays.dart';
import 'package:ghost_messaging/net/circle_relay_places.dart';
import 'package:ghost_messaging/net/hub_link.dart';
import 'package:ghost_messaging/net/net.dart' show Net;
import 'package:ghost_messaging/net/relay_choice.dart';
import 'package:ghost_messaging/net/official_relays.dart';
import 'package:ghost_messaging/ui/network/added_relays_section.dart';
import 'package:ghost_messaging/ui/network/relay_web.dart';
import 'package:uplink_core/uplink_core.dart' show RelayAt;

import '../support/relay_app.dart' show until;
import '../support/relays.dart';
import '../support/space_call_harness.dart';

/// Relays added by hand (lib/net/added_relays.dart) and "Your relays" on Settings › Routes › Relay server
/// (lib/ui/network/added_relays_section.dart).
/// How many of them are kept.
const _most = 20;

class Unreachable implements Exception {
  const Unreachable();
  @override
  String toString() => 'Nobody is there.';
}

void main() {
  /// A relay answers at any address but relay-down.example.com; linked with others where its name says so.
  Future<HubLink> dial(String url) async => url.contains('relay-down') ? throw const Unreachable() : greets(url, talks: url.contains('linked'));

  late RelaysApp app;
  AddedRelays make({HubDial? at, String kept = '', DateTime Function()? now}) {
    app = RelaysApp(dial: at ?? dial, kept: kept, now: now);
    addTearDown(app.stop);
    return app.added;
  }

  test('a relay is kept once one answers, tidied; official ones, unanswering ones and nonsense refused', () async {
    var now = DateTime(2026, 12, 6);
    final r = make(
      now: () => now,
      at: (url) {
        now = now.add(const Duration(milliseconds: 42));
        return dial(url);
      },
    );
    expect(await r.add('linked.example.com'), isNull);
    expect(r.urls, ['wss://linked.example.com/hub']);
    expect(app.kept, '["wss://linked.example.com/hub"]', reason: 'kept with the app\'s choices as a JSON list');
    expect([r.statusOf(r.urls.first)!.ms, r.statusOf(r.urls.first)!.talks], [42, true]);
    expect(await r.add('wss://linked.example.com/hub'), isNull, reason: 'already there: not twice');
    expect(r.urls, hasLength(1));
    expect(await r.add('relay-down.example.com'), 'Couldn\'t connect: Nobody is there.');
    expect(await r.add('fra.deepspaceshipping.co'), contains('Uplink\'s own relays'));
    expect(await r.add('satellite.im'), contains('Uplink\'s own relays'));
    expect(await r.add('   '), contains('isn\'t a relay server\'s address'));
    expect(r.urls, ['wss://linked.example.com/hub']);
    await r.remove('wss://linked.example.com/hub');
    expect([r.urls, app.kept], [<String>[], '[]']);
  });

  test('no more than the most; what is kept read back as it was, broken choices as none', () async {
    final r = make();
    for (var i = 0; i < _most; i++) {
      expect(await r.add('r$i.example.com'), isNull);
    }
    expect(await r.add('one-more.example.com'), contains('Remove one'));
    Future<List<String>> keptAs(String kept) async {
      final r = make(kept: kept);
      await app.core.running.settled;
      return r.urls;
    }

    expect(await keptAs('not json'), isEmpty);
    expect(await keptAs('{"a":1}'), isEmpty);
    expect(await keptAs('["relay.example.com", "relay.example.com", 4]'), ['wss://relay.example.com/hub']);
    expect(AddedRelays.hostOf('wss://relay.example.com/hub'), 'relay.example.com');
    expect(AddedRelays.hostOf('wss://relay.example.com:8443/hub'), 'relay.example.com:8443');
  });

  test('asked again while shown: one that stopped answering says so', () async {
    var down = false;
    final r = make(at: (url) => down ? throw const Unreachable() : dial(url));
    await r.add('relay.example.com');
    down = true;
    await app.look();
    final s = r.statusOf('wss://relay.example.com/hub')!;
    expect([s.up, s.ms], [false, null]);
    expect(addedRelayWords(s, inUse: false), 'Not answering');
    expect(addedRelayWords(null, inUse: true), 'In use · Asking…');
    expect(addedRelayWords(const RelayStatus(up: true, ms: 42), inUse: false), 'Answers in 42 ms · Not linked with other relays');
  });

  test('a relay checked in the background cannot undo concurrent additions or removals', () async {
    final gate = Completer<HubLink>();
    final relays = make(at: (url) => url.contains('slow.') ? gate.future : dial(url));
    const old = 'wss://old.example.com/hub';
    unawaited(relays.remove(old));
    await relays.add(old);
    final pending = relays.add('slow.example.com');
    unawaited(relays.remove(old));
    await relays.add('fast.example.com');
    gate.complete(greets('wss://slow.example.com/hub'));
    expect(await pending, isNull);
    expect(relays.urls, ['wss://fast.example.com/hub', 'wss://slow.example.com/hub']);
    expect(relays.statusOf(old), isNull);
  });

  test('two checks contending for the last relay slot cannot exceed the limit', () async {
    final gate = Completer<HubLink>();
    final relays = make(kept: jsonEncode(List.generate(_most - 1, (i) => 'wss://r$i.example.com/hub')), at: (url) => url.contains('slow.') ? gate.future : dial(url));
    final pending = relays.add('slow.example.com');
    await relays.add('fast.example.com');
    gate.complete(greets('wss://slow.example.com/hub'));
    expect(await pending, contains('Remove one'));
    expect(relays.urls, hasLength(_most));
    expect(relays.urls.last, 'wss://fast.example.com/hub');
    expect(relays.statusOf('wss://slow.example.com/hub'), isNull);
  });

  test('refresh ignores a relay removed or replaced while the reply was pending', () async {
    final gate = Completer<HubLink>();
    var hold = false, held = 0;
    final relays = make(at: (url) {
      if (!hold) return dial(url);
      held++;
      return gate.future;
    });
    const first = 'wss://first.example.com/hub', other = 'wss://other.example.com/hub';
    await relays.add(first);
    await relays.add(other);
    hold = true;
    relays.closely.addListener(() {});
    await until(() => held == 2, 'the two were not asked again');
    unawaited(relays.remove(first));
    unawaited(relays.remove(other));
    hold = false;
    await relays.add(other);
    gate.completeError(const Unreachable());
    await Future<void>.delayed(Duration.zero);
    await app.core.running.settled;
    expect(relays.statusOf(first), isNull);
    expect(relays.statusOf(other)?.up, isTrue);
  });

  for (final success in [true, false]) {
    testWidgets('keyboard submission preserves the next relay address (first answered $success)', (tester) async {
      final gate = Completer<HubLink>();
      final asked = <String>[];
      final relays = make(at: (url) {
        asked.add(url);
        return gate.future;
      });
      final h = await SpaceHarness.load(tester);
      await h.shoot(tester, AddedRelaysBox(relays: relays), 'relay-keyboard-$success', dir: '../build/relays');
      final field = find.byKey(const ValueKey('added-relay-address'));
      await tester.enterText(field, 'first.example.com');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.enterText(field, 'second.example.com');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(asked, ['wss://first.example.com/hub']);
      success ? gate.complete(greets(asked.single)) : gate.completeError(const Unreachable());
      await tester.pump();
      expect(relays.urls, success ? asked : isEmpty);
      expect(find.text('second.example.com'), findsOneWidget);
      expect(find.textContaining('Nobody is there'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    });
  }

  testWidgets('an interrupted relay check leaves the address available for a retry', (tester) async {
    var attempts = 0;
    final relays = make(at: (url) => ++attempts == 1 ? throw const Unreachable() : dial(url));
    final h = await SpaceHarness.load(tester);
    await h.shoot(tester, AddedRelaysBox(relays: relays), 'relay-check-retry', dir: '../build/relays');
    final field = find.byKey(const ValueKey('added-relay-address'));
    await tester.enterText(field, 'retry.example.com');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text('Couldn\'t connect: Nobody is there.'), findsOneWidget);
    expect(find.text('retry.example.com'), findsOneWidget);
    expect(relays.urls, isEmpty);
    await tester.tap(find.byKey(const ValueKey('added-relay-add')));
    await tester.pump();
    expect(relays.urls, ['wss://retry.example.com/hub']);
    expect(find.byKey(const ValueKey('added-relay-problem')), findsNothing);
    expect(attempts, 2);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('selecting the current relay is a no-op even with the default network', (tester) async {
    final previous = Net.homeHub;
    Net.homeHub = 'wss://current.example.com/hub';
    addTearDown(() => Net.homeHub = previous);
    await tester.pumpWidget(const SizedBox.shrink());
    final current = Net.instance.hubUrl;
    await useAddedRelay(tester.element(find.byType(SizedBox)), current);
    expect(Net.instance.hubUrl, current);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Your relays: each with how it answers, removed by its button, another added by its address', (tester) async {
    final h = await SpaceHarness.load(tester);
    var now = DateTime(2026, 12, 6);
    final relays = make(
      now: () => now,
      at: (url) {
        now = now.add(const Duration(milliseconds: 42));
        return dial(url);
      },
    );
    await tester.runAsync(() => relays.add('linked.example.com'));
    final box = Padding(padding: const EdgeInsets.all(16), child: Align(alignment: Alignment.topCenter, child: AddedRelaysBox(relays: relays)));
    await h.shoot(tester, box, 'added-relays', size: const Size(420, 420), dir: '../build/relays');
    expect(find.text('linked.example.com'), findsOneWidget);
    expect(find.text('Answers in 42 ms · Linked with other relays'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('added-relay-address')), 'relay-down.example.com');
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('added-relay-add')));
      await Future<void>.delayed(const Duration(milliseconds: 10));
    });
    await tester.pump();
    expect(find.byKey(const ValueKey('added-relay-problem')), findsOneWidget);
    expect(relays.urls, hasLength(1));

    await tester.enterText(find.byKey(const ValueKey('added-relay-address')), 'second.example.com');
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('added-relay-add')));
      await Future<void>.delayed(const Duration(milliseconds: 10));
    });
    await tester.pump();
    expect(relays.urls, ['wss://linked.example.com/hub', 'wss://second.example.com/hub']);
    expect(find.byKey(const ValueKey('added-relay-problem')), findsNothing);
    await h.again(tester, 'added-relays-two', dir: '../build/relays');

    await tester.tap(find.byKey(const ValueKey('added-relay-remove-wss://linked.example.com/hub')));
    await tester.pump();
    expect(relays.urls, ['wss://second.example.com/hub']);
    expect(find.text('linked.example.com'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('relays added by hand that say where they are: diamonds on the map, pressed to move to them', (tester) async {
    final h = await SpaceHarness.load(tester);
    const RelayAt reykjavik = (city: 'Reykjavík', lat: 64.15, lon: -21.94);
    final added = make(at: (url) async => greets(url, talks: true, place: url.contains('ice') ? reykjavik : null));
    await tester.runAsync(() async {
      await added.add('ice.example.com');
      await added.add('nowhere.example.com');
    });
    expect(added.statusOf('wss://ice.example.com/hub')!.place?.city, 'Reykjavík', reason: 'kept from its greeting');
    expect(added.placed.map((a) => a.url), ['wss://ice.example.com/hub'], reason: 'one that says no place is not on the map');
    final official = StandingRelays();
    // A circle's relay, hosted at home and reached through its official relay, says Charlotte; another says nothing.
    const RelayAt charlotte = (city: 'Charlotte', lat: 35.2271, lon: -80.8431);
    final circles = CircleRelayPlaces(
      relays: () => [
        (name: 'c' * 32, addr: 'ghost-relay://${'c' * 32}?via=wss%3A%2F%2Fdeepspaceshipping.co%2Fhub', circle: 'Deep Space Shipping Co'),
        (name: 'd' * 32, addr: 'ghost-relay://${'d' * 32}?via=wss%3A%2F%2Fdeepspaceshipping.co%2Fhub', circle: 'Book club'),
      ],
      check: (a) async => RelayCheck.answered(const Duration(milliseconds: 80), hosted: true, place: a.contains('c' * 32) ? charlotte : null),
    );
    await tester.runAsync(circles.refresh);
    expect(circles.placed.map((p) => [p.circle, p.place.city, p.ms]), [['Deep Space Shipping Co', 'Charlotte', 80]]);
    final picked = <String>[];
    Widget map() => Padding(
          padding: const EdgeInsets.all(16),
          child: Align(alignment: Alignment.topCenter, child: RelayWeb(relays: official, added: added, onPickAdded: picked.add, circles: circles)),
        );
    for (final dark in [false, true]) {
      await h.shoot(tester, map(), 'relay-web-added', size: const Size(720, 500), dark: dark, dir: '../build/relays');
      expect(find.byKey(const ValueKey('relay-web-added-wss://ice.example.com/hub')), findsOneWidget);
      expect(find.byKey(const ValueKey('relay-web-added-wss://nowhere.example.com/hub')), findsNothing);
      expect(find.text('Reykjavík'), findsOneWidget);
      // Among New Jersey's and Mexico City's names there is no room for its own: the diamond, read with its name.
      expect(find.byKey(ValueKey('relay-web-added-circle-${'c' * 32}')), findsOneWidget);
      expect(find.text('Charlotte'), findsNothing);
      expect(find.byKey(ValueKey('relay-web-added-circle-${'d' * 32}')), findsNothing);
      expect(find.bySemanticsLabel(RegExp('Charlotte, 80 ms, Deep Space Shipping Co')), findsOneWidget);
      final mark = tester.getRect(find.byKey(const ValueKey('relay-web-added-mark-wss://ice.example.com/hub')));
      final box = tester.getRect(find.byType(RelayWeb));
      expect(box.contains(mark.center), isTrue);
      // North Atlantic: west of Frankfurt, east of New Jersey, north of both.
      final fra = tester.getRect(find.byKey(const ValueKey('relay-web-fra'))).center;
      expect(mark.center.dx < fra.dx && mark.center.dy < fra.dy, isTrue);
    }
    await tester.tap(find.byKey(const ValueKey('relay-web-added-wss://ice.example.com/hub')));
    await tester.pump();
    expect(picked, ['wss://ice.example.com/hub']);
    await tester.tap(find.byKey(ValueKey('relay-web-added-circle-${'c' * 32}')), warnIfMissed: false);
    await tester.pump();
    expect(picked, ['wss://ice.example.com/hub'], reason: 'a circle\'s relay is only shown: the app goes onto it only by falling back');
    // The map waits a moment after a tap for a second one (a double tap zooms it).
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox());
  });
}
