import 'dart:collection' show MapBase;
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/looks.dart' show Look;
import 'package:ghost_messaging/chat/mentions.dart' show Mention;
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/live_chat.dart';
import 'package:ghost_messaging/circles/paid_circle.dart';
import 'package:ghost_messaging/files/files_http.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/kit/settings_kit.dart' show SettingRow;
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/me/pictures.dart' show ProfilePictures;
import 'package:ghost_messaging/me/verified_numbers.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/ui/circles/circle_face.dart' show CircleFace;
import 'package:ghost_messaging/ui/circles/circle_list.dart' show CircleBanner, CircleSpaceList;
import 'package:ghost_messaging/ui/circles/circle_screen.dart';
import 'package:ghost_messaging/ui/circles/circle_settings.dart';
import 'package:ghost_messaging/ui/circles/live_chat_card.dart';
import 'package:ghost_messaging/ui/circles/members_drawer.dart';
import 'package:ghost_messaging/ui/circles/new_circle.dart' show CirclePerson, circlePeople;
import 'package:ghost_messaging/ui/chat/conversations.dart' show ConversationsScreen;
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:glacier/glacier.dart' show GlacierPressable;

import '../../support/pass_chain.dart';
import '../../support/still_clock.dart';
import '../../support/wallet_harness.dart' show ownWallet;
import '../../support/circle_records.dart';
import '../../support/circle_rooms.dart';
import '../../support/list_harness.dart';
import '../../support/listed_friends.dart';
import '../../support/open_space_fakes.dart';
import '../../support/space_store.dart';

/// What the screens beside a circle cost when something happens that they do not show, and that they still show what
/// does change (performance audit 6): the members beside a space, the circle's list of spaces, its settings and the
/// live chat card. Each cost is counted and printed: `PERF|finding|what was counted|number|unit`.
void _perf(String id, String what, int n, String unit) => debugPrint('PERF|$id|$what|$n|$unit');

/// How many widgets were built while [during] ran, by the name [name] gives each; those it gives null are left out.
Future<Map<String, int>> _built(String? Function(Element e) name, Future<void> Function() during) async {
  final out = <String, int>{};
  debugOnRebuildDirtyWidget = (e, _) {
    final n = name(e);
    if (n != null) out[n] = (out[n] ?? 0) + 1;
  };
  try {
    await during();
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  return out;
}

String? _type(Element e) => '${e.widget.runtimeType}';

int get _now => DateTime.now().millisecondsSinceEpoch;
final _began = _now - const Duration(hours: 2).inMilliseconds;

Finder _key(String key) => find.byKey(ValueKey(key));

/// [n] messages of [writers] people, two of them started a thread each and got [replies] replies.
List<HangoutMessage> _talk(String space, {required int n, required int writers, int from = 0, int replies = 3}) => [
      for (var i = 0; i < n; i++)
        HangoutMessage(
          id: '$space-$i',
          from: 'person-${from + i % writers}',
          name: 'Person ${from + i % writers}',
          text: 'Message $i',
          at: _began + i * 1000,
          thread: i >= n - 2 * replies ? '$space-${i.isEven ? 0 : 1}' : null,
        ),
    ];

Circle _circle(String digit, String name, List<CircleSpace> spaces) =>
    Circle(seed: digit * 64, owner: '', manifest: CircleManifest(owner: '', version: 1, name: name, hue: 'indigo', icon: 'sparkles', spaces: spaces));

CircleSpace _space(String digit, int i, String name, {SpaceKind kind = SpaceKind.text}) =>
    CircleSpace(seed: '$digit${i.toRadixString(16)}' * 32, name: name, kind: kind, order: i);

/// Someone else's device in [channel]: come in there, and heard by this one's room, before the next frame.
Future<HangoutRoom> _comes(WidgetTester tester, FakeHub hub, VoiceChannel channel, String name) async {
  final k = NetKeys.generate();
  final room = HangoutRoom(channel: channel, route: FakeRoute(hub, k.id), name: name, signer: KeysSigner(k), store: MemoryHangoutStore());
  addTearDown(room.close);
  await _does(tester, () => room.open(), heard: () => Voice.instance.heldHangout(channel)?.present.containsKey(k.id) ?? true);
  return room;
}

/// [what] done, and what comes of it [heard], however busy the machine is; nothing drawn yet.
Future<void> _does(WidgetTester tester, void Function() what, {bool Function()? heard}) => tester.runAsync(() async {
      what();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      for (var i = 0; i < 200 && heard?.call() == false; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });

/// What was just told is drawn: some of it is looked at once for a run of news, and drawn with the frame after (Look).
Future<void> _drawn(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

/// Waits until [rooms] have what was said before this device came into them.
Future<void> _caughtUp(WidgetTester tester, List<HangoutRoom> rooms) async {
  for (var i = 0; i < 200 && rooms.any((r) => r.receivingHistory); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect([for (final r in rooms) if (r.receivingHistory) r.channel.name], isEmpty);
}

/// This device on [hub], holding [circles]; everything put back after the test.
Future<FakeRoute> _device(FakeHub hub, List<Circle> circles, {bool sharedRooms = false}) async {
  final route = FakeRoute(hub, NetKeys.generate().id);
  Voice.instance.testRoute = route;
  for (final c in circles) {
    await Circles.instance.join(c);
    if (sharedRooms) {
      for (final ch in c.channels) {
        final room = HangoutRoom(channel: ch, route: route, name: 'Me', store: MemoryHangoutStore(Circles.instance.seat));
        Voice.instance.putHangout(room);
        await room.debugHear(const []);
      }
    }
  }
  await Circles.instance.settled;
  addTearDown(() async {
    for (final c in circles) {
      for (final ch in c.channels) {
        Voice.instance.putLook(ch.room, []);
        await Voice.instance.heldHangout(ch)?.close();
      }
    }
    Voice.instance
      ..session = null
      ..clearHangouts()
      ..testRoute = null;
    Circles.instance.signerOverride = null;
    await Circles.instance.clear();
  });
  return route;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
    await loader.load();
  });

  group('circles2: the members beside a space', () {
    /// The app's own window at a circle of 200 people: its first space open, its members beside it, and 2,000 messages
    /// held over its four spaces. Another circle's space is held too.
    Future<({FakeHub hub, Circle busy, HangoutRoom elsewhere})> window(WidgetTester tester) async {
      ListPhone([for (var i = 1; i < 4; i++) ListPhone.conversation(i, '+1555123000$i', 'See you at $i', name: 'Friend $i')]).install();
      final hub = FakeHub();
      final busy = _circle('7', 'Night Owls', [for (final (i, n) in ['General', 'Lounge', 'Games', 'Music'].indexed) _space('7', i, n)]);
      final other = _circle('8', 'Runners', [_space('8', 0, 'Routes')]);
      await _device(hub, [busy, other], sharedRooms: true);
      _numbers(VerifiedNumbers(ask: (_, _) async => (ids: const <String>{}, names: const <String>{})));
      Circles.instance.noteSeen(busy, {for (var i = 0; i < 200; i++) 'person-$i': 'Person $i'});
      await pumpScreen(tester, await loadSheet(tester), const AppShell(), AppState(), size: const Size(1400, 900), platform: 'desktop');
      final rooms = [for (final c in [busy, other]) for (final ch in c.channels) Voice.instance.hangoutFor(ch)!];
      for (final (i, room) in rooms.take(4).indexed) {
        await room.holds(_talk('s$i', n: 500, writers: 25, from: i * 25));
      }
      await _does(tester, () {
        for (final r in rooms) {
          r.open();
        }
      });
      await _caughtUp(tester, rooms);
      AppShellState.live!.openCircle(busy);
      await settle(tester);
      await settle(tester);
      expect(find.byType(CircleMembersList), findsOneWidget);
      return (hub: hub, busy: busy, elsewhere: rooms.last);
    }

    testWidgets('what someone coming into another circle costs', (tester) async {
      final w = await window(tester);
      expect(_key('members-count'), findsOneWidget);
      // Whose number is verified is asked as they are first drawn, and the first news after the answer draws it in, once.
      await _comes(tester, w.hub, w.elsewhere.channel, 'Ann');
      await tester.pump();
      final rows = find.byType(CircleMemberRow).evaluate().length;
      CirclePerson.rosters = CirclePerson.messagesRead = 0;
      late HangoutRoom zoe;
      final built = await _built((e) => switch (e.widget) {
            CircleMemberRow _ => 'row',
            CircleMemberFace _ => e.findAncestorWidgetOfExactType<CircleMemberRow>() == null ? 'face over the space' : 'face in a row',
            _ => null,
          }, () async {
        zoe = await _comes(tester, w.hub, w.elsewhere.channel, 'Zoe');
        await tester.pump();
      });
      expect(w.elsewhere.present.keys, contains(zoe.me));
      _perf('circles2', 'rosters worked out for one person coming into another circle', CirclePerson.rosters, 'rosters');
      _perf('circles2', 'held messages read for those rosters', CirclePerson.messagesRead, 'messages');
      _perf('circles2', 'member rows drawn again for it ($rows on the screen or near it)', built['row'] ?? 0, 'rows');
      _perf('circles2', 'faces over the space drawn again for it', built['face over the space'] ?? 0, 'faces');
      expect(rows, greaterThan(12));
      // One for the members, one for the faces over the space, and neither from the messages again nor drawn again.
      expect(CirclePerson.rosters, lessThan(3));
      expect(CirclePerson.messagesRead, 0);
      expect(built, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('and what does change is drawn: someone coming, their status, picture and role, their going', (tester) async {
      final w = await window(tester);
      final lounge = Voice.instance.hangoutFor(w.busy.channels[1])!;
      List<String> faces() => [for (final f in tester.widgetList<CircleMemberFace>(find.descendant(of: _key('space-members'), matching: find.byType(CircleMemberFace)))) f.person.name];
      String over() => tester.widget<GlacierPressable>(_key('space-members')).semanticLabel!;
      Finder row(String id, Finder what) => find.descendant(of: _key('circle-member-$id'), matching: what);
      expect(over(), '201 members');
      expect(faces(), ['Person 0', 'Person 1', 'Person 10']);

      // Someone new, first by name: a row, a face over the space, and one more in both counts.
      final abe = await _comes(tester, w.hub, lounge.channel, 'Abe');
      await Circles.instance.settled;
      await tester.pump();
      expect(row(abe.me, find.text('Abe')), findsOneWidget);
      expect(row(abe.me, find.text('Online')), findsNothing);
      expect(find.descendant(of: _key('members-count'), matching: find.text('202')), findsOneWidget);
      expect(over(), '202 members');
      expect(faces(), ['Abe', 'Person 0', 'Person 1']);

      // What they say of themselves.
      Future<void> says(HangoutPerson p) async {
        await lounge.greets(p);
        await Circles.instance.settled;
        await tester.pump();
      }

      await says(HangoutPerson(abe.me, name: 'Abe', status: 'Out climbing'));
      expect(row(abe.me, find.text('Out climbing')), findsOneWidget);
      await says(HangoutPerson(abe.me, name: 'Abel', status: 'Out climbing'));
      expect(row(abe.me, find.text('Abel')), findsOneWidget);
      expect(faces().first, 'Abel');

      // Their picture, by the mark their greeting gives it: a new one, and none.
      const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
      addTearDown(() => ProfilePictures.instance.keep(abe.me, ''));
      final pictures = [row(abe.me, find.byType(Image)), find.descendant(of: _key('space-members'), matching: find.byType(Image))];
      await says(HangoutPerson(abe.me, name: 'Abel'));
      expect(row(abe.me, find.text('Out climbing')), findsNothing);
      for (final picture in pictures) {
        expect(picture, findsNothing);
      }
      ProfilePictures.instance.keep(abe.me, png);
      await tester.pump();
      for (final picture in pictures) {
        expect(picture, findsNothing, reason: 'they say they have none');
      }
      await says(HangoutPerson(abe.me, name: 'Abel', pictureHash: ProfilePictures.hashOf(png)));
      for (final picture in pictures) {
        expect(picture, findsOneWidget);
      }
      await says(HangoutPerson(abe.me, name: 'Abel'));
      for (final picture in pictures) {
        expect(picture, findsNothing, reason: 'taken away again');
      }

      // A role given: a heading of its own, and their name in its colour.
      Color? ink() => tester.widget<Text>(row(abe.me, find.text('Abel'))).style!.color;
      final plain = ink();
      const leads = CircleRole(id: 'leads', name: 'Leads', hue: 'rose');
      final m = w.busy.manifest;
      Circles.instance.all = [w.busy.copyWith(manifest: m.next(extra: m.withRoles(roles: [leads], assignments: {abe.me: [leads.id]}))), ...Circles.instance.all.skip(1)];
      await Circles.instance.settled;
      await tester.pump();
      expect(_key('circle-member-group-role-leads'), findsOneWidget);
      expect(ink(), isNot(plain));

      // Gone: offline, and still a member.
      await _does(tester, () => abe.close(), heard: () => !lounge.present.containsKey(abe.me));
      await Circles.instance.settled;
      await tester.pump();
      expect(_key('circle-member-group-role-leads'), findsNothing);
      expect(over(), '202 members');
      expect(tester.takeException(), isNull);
    });

    testWidgets('whoever mutes, deafens or leaves the call this device is in is marked so', (tester) async {
      final circle = _circle('6', 'Night Owls', [_space('6', 0, 'Lounge', kind: SpaceKind.voice)]);
      // Use a settled empty room on the same core as the circle. While
      // history is pending the drawer deliberately shows placeholders.
      final route = await _device(FakeHub(), [circle], sharedRooms: true);
      final channel = circle.channels.single;
      final me = Voice.instance.me!;
      Circles.instance.noteSeen(circle, {'sam': 'Sam'});
      final call = VoiceSession(channel: channel, route: route, media: FakeMedia(), name: 'Me')..members['sam'] = const VoiceMember('sam');
      // Joining emits Voice.shape in the app. Setting the test session alone
      // cannot tell the circle which call this device joined.
      Voice.instance
        ..session = call
        ..putLook(channel.room, const ['sam']);
      await Circles.instance.settled;
      await pumpScreen(tester, await loadSheet(tester), CircleMembersAside(seed: circle.seed, onClose: () {}), AppState(), size: const Size(268, 628), platform: 'desktop');
      Finder mark(String state, String id) => _key('circle-member-$state-$id');
      expect(mark('mic', 'sam'), findsOneWidget);
      expect(mark('mic', me), findsOneWidget);
      Future<void> told() async {
        Voice.instance.putLook('elsewhere', const []);
        await Circles.instance.settled;
        await tester.pump();
      }

      call.members['sam'] = const VoiceMember('sam', muted: true);
      await told();
      expect(mark('muted', 'sam'), findsOneWidget);
      call.muted = true;
      await told();
      expect(mark('muted', me), findsOneWidget);
      call.deafened = true;
      await told();
      expect(mark('deafened', me), findsOneWidget);
      call
        ..muted = false
        ..deafened = false
        ..members['sam'] = const VoiceMember('sam');
      await told();
      expect(mark('mic', 'sam'), findsOneWidget);
      expect(mark('mic', me), findsOneWidget);
      (call.media as FakeMedia).levels.value = const {'sam': .8};
      await tester.pump();
      expect(mark('speaking', 'sam'), findsOneWidget);
      // Out of the call: who is in it is known, and nothing of their microphones.
      Voice.instance
        ..session = null
        ..putLook(channel.room, const ['sam']);
      await Circles.instance.settled;
      await tester.pump();
      expect(find.text('In Lounge'), findsOneWidget);
      expect(mark('mic', 'sam'), findsNothing);
      expect(mark('speaking', 'sam'), findsNothing);
      Voice.instance.putLook(channel.room, const []);
      await Circles.instance.settled;
      await tester.pump();
      expect(find.text('In Lounge'), findsNothing);
    });

    testWidgets('a picture someone says they have, and whether they verified a number, are asked for again until they come', (tester) async {
      final circle = _circle('5', 'Night Owls', [_space('5', 0, 'General')]);
      final route = await _device(FakeHub(), [circle]);
      final room = _Asked(channel: circle.channels.single, route: route);
      await room.greets(const HangoutPerson('sam', name: 'Sam', pictureHash: 'abcdef'));
      await Circles.instance.settled;
      Voice.instance.putHangout(room);
      final numbers = _Unanswered();
      _numbers(numbers);
      await pumpScreen(tester, await loadSheet(tester), CircleMembersList(seed: circle.seed), AppState());
      expect(find.text('Sam'), findsOneWidget);
      expect([room.asked, numbers.asked], [1, 1]);
      Future<void> look() async {
        Voice.instance.putLook('elsewhere', const []);
        await tester.pump();
      }

      for (var again = 2; again < 5; again++) {
        await look();
        expect([room.asked, numbers.asked], [again, again], reason: 'no answer yet: the next look asks');
      }
      // No picture any more: the number alone.
      await room.greets(const HangoutPerson('sam', name: 'Sam'));
      await Circles.instance.settled;
      for (var again = 5; again < 8; again++) {
        await look();
        expect([room.asked, numbers.asked], [4, again]);
      }
    });

    testWidgets('this person\'s own mark comes as they verify their number, and goes with it', (tester) async {
      final circle = _circle('5', 'Night Owls', [_space('5', 0, 'General')]);
      await _device(FakeHub(), [circle]);
      final had = Me.instance.links;
      addTearDown(() => Me.instance.links = had);
      await pumpScreen(tester, await loadSheet(tester), CircleMembersList(seed: circle.seed), AppState());
      final mark = _key('verified-${Voice.instance.me}');
      expect(_key('circle-member-${Voice.instance.me}'), findsOneWidget);
      for (final number in [null, '+14155550100', null]) {
        Me.instance
          ..links = {'phone': ?number}
          ..notifyListeners();
        await tester.pump();
        expect(mark, number == null ? findsNothing : findsOneWidget);
      }
    });

    test('the roster is as going through every message gives it', () async {
      final random = math.Random(6);
      final circles = Circles.instance;
      T any<T>(List<T> of) => of[random.nextInt(of.length)];
      final me = NetKeys.generate();
      final owner = NetKeys.generate();
      final key = NetCrypto.hex(owner.public);
      final names = ['', '', 'Ana', 'ana', 'Ben', 'Cleo', 'Dee', '@Eve'];
      final people = [for (var i = 0; i < 14; i++) 'person-$i', me.id, owner.id];
      const rockets = BlendTag(id: '0123456789ab', name: 'Rockets', hue: 'coral');
      const home = BlendTag(id: blendHostId, name: 'Night Owls');
      var guests = 0, kicked = 0, alike = 0;
      for (var round = 0; round < 120; round++) {
        final spaces = [
          for (var i = 0; i < 1 + random.nextInt(4); i++)
            if (_space('a', i, 'Space $i', kind: any(const [SpaceKind.text, SpaceKind.voice])) case final s) random.nextInt(3) == 0 ? s.withBlendHost(newBlend()) : s,
        ];
        final base = CircleManifest(
          owner: key,
          version: 1,
          name: 'Night Owls',
          spaces: spaces,
          adminGrants: {if (random.nextBool()) 'person-1': NetCrypto.hex(NetCrypto.sign(owner, grantMessage(key, 'person-1')))},
        );
        const roles = [CircleRole(id: 'r1', name: 'Leads', hue: 'rose'), CircleRole(id: 'r2', name: 'Testers', hue: 'amber')];
        final roled = base.next(extra: base.withRoles(roles: roles, assignments: {for (final p in people) if (random.nextInt(4) == 0) p: [any(roles).id, if (random.nextBool()) any(roles).id]}));
        final manifest = roled.next(extra: roled.withKicked(any(people), 1));
        late Circle circle;
        final said = [
          for (final _ in spaces)
            [
              for (var i = 0; i < random.nextInt(50); i++)
                HangoutMessage(id: '$i', from: any(people), name: any(names), text: 'Hello', at: 1000 + i, circle: any(const [null, null, home, rockets])),
            ],
        ];
        final here = [for (final _ in spaces) {for (final p in people) if (random.nextInt(5) == 0) p: HangoutPerson(p, name: any(names), status: any(const ['', 'Out climbing']))}];
        final tags = [for (final _ in spaces) {for (final p in people) if (random.nextInt(4) == 0) p: any(const [home, rockets])}];
        final calls = any(people);
        // The same state twice over, each time a circle nobody has been seen in yet; and again with those seen.
        Future<List<List<Object>>> read(String way, List<CirclePerson> Function(Circle c, {bool includeVoice}) of) async {
          circle = Circle(seed: NetCrypto.hex(NetCrypto.sha256(utf8.encode('$way $round'))), owner: key, manifest: manifest);
          Voice.instance.clearHangouts();
          await circles.clear();
          final seat = CircleRoomSeat();
          circles
            ..seat = seat
            ..signerOverride = KeysSigner(me);
          // Build the same isolated device twice. Room events update the real core
          // and the visible room that the old, exhaustive reference reads.
          for (final (i, ch) in circle.channels.indexed) {
            final store = MemoryHangoutStore(seat)..keepMessages(ch.chatRoom, said[i]);
            final room = HangoutRoom(channel: ch, route: FakeRoute(FakeHub(), me.id), name: 'Me', store: store);
            await room.debugHear(const []);
            Voice.instance.putHangout(room);
            for (final id in {...here[i].keys, ...tags[i].keys}) {
              final p = here[i][id];
              await room.greets(HangoutPerson(id, name: p?.name ?? '', status: p?.status ?? '', circle: tags[i][id]));
              if (p == null) await seat.went(room, id);
            }
            Voice.instance.putLook(ch.room, ch.hasVoice ? [calls] : const []);
          }
          circles.all = [circle];
          await circles.settled;
          final channels = [for (final ch in circle.channels) ch.seed];
          List<Object> facts(CirclePerson p) => [p.id, p.name, p.owner, p.admin, p.guest, p.here, p.me, p.hue ?? '', p.roleId ?? '', p.roleName ?? '', p.status, p.nameplate, channels.indexOf(p.room?.channel.seed ?? ''), p.voice?.id ?? '', p.voice?.channel.seed ?? ''];
          return [
            for (final includeVoice in [false, true, false]) ...[
              for (final p in of(circle, includeVoice: includeVoice)) facts(p),
              [for (final e in circles.seenIn(circle).entries) '${e.key} ${e.value}'],
            ],
          ];
        }

        final was = await read('was', _everyMessage), now = await read('now', circlePeople);
        expect(now, was, reason: 'round $round');
        final roster = circlePeople(circle);
        guests += roster.where((p) => p.guest).length;
        kicked += people.where((p) => circles.isOut(circle, p)).length;
        alike += roster.length - {for (final p in roster) p.name.toLowerCase()}.length;

        // And as what is held changes: a message more, one in place, one fewer.
        final room = Voice.instance.heldHangout(circle.channels.first)!;
        const fresh = HangoutMessage(id: 'x', from: 'someone-new', name: 'Nina', text: 'Hi', at: 9000);
        await room.says(fresh);
        await circles.settled;
        expect(circlePeople(circle).map((p) => p.id), contains('someone-new'));
        await room.says(const HangoutMessage(id: 'y', from: 'another-new', name: 'Omar', text: 'Hi', at: 9001));
        await circles.settled;
        expect(circlePeople(circle).map((p) => p.id), contains('another-new'));
        circles.forgetSeen(circle, ['another-new', 'someone-new']);
        await room.takesAway(room.messages.last);
        await circles.settled;
        expect(circlePeople(circle).map((p) => p.id), isNot(contains('another-new')));
      }
      expect([guests, kicked, alike], everyElement(greaterThan(20)), reason: 'blends, kicks and namesakes were among them');
      for (final (i, kind) in const [SpaceKind.text, SpaceKind.voice, SpaceKind.text, SpaceKind.text].indexed) {
        Voice.instance.putLook(_circle('a', 'Night Owls', [_space('a', i, 'Space $i', kind: kind)]).channels.single.room, const []);
      }
      Voice.instance.clearHangouts();
      circles.signerOverride = null;
      await circles.clear();
    });
  });

  // A friend's word drew every screen of an iPhone again until performance audit 6, and these names came with it: they
  // are followed by themselves since (circle_screen.dart, namesIn).
  group('the names of who is in a circle\'s calls follow the friends', () {
    Buddy friend(String id, String name) => Buddy(username: id, id: '$id-id', key: 'k', name: name);

    /// A circle whose Lounge Bea, a friend, and somebody not known here are in.
    Future<(_Friends, Circle)> lounge(WidgetTester tester) async {
      final friends = _Friends([friend('sam', 'Sam'), friend('bea', 'Bea')]);
      Buddies.instance = friends;
      addTearDown(() => Buddies.instance = null);
      _files(tester);
      final circle = _circle('7', 'Night Owls', [_space('7', 0, 'General'), _space('7', 1, 'Lounge', kind: SpaceKind.voice)]);
      await _device(FakeHub(), [circle]);
      Voice.instance.putLook(circle.channels.last.room, const ['bea-id', 'kai-id']);
      return (friends, circle);
    }

    Future<void> drawn(WidgetTester tester) async {
      await tester.pump();
      await tester.pump();
    }

    testWidgets('on the circle\'s page: another name, and one just known', (tester) async {
      final (friends, circle) = await lounge(tester);
      await pumpScreen(tester, await loadSheet(tester), CircleScreen(seed: circle.seed), AppState());
      expect(find.text('Bea'), findsOneWidget);
      expect(find.text('Someone'), findsOneWidget);
      friends.are([friend('sam', 'Sam'), friend('bea', 'Anna')]);
      await drawn(tester);
      expect(find.text('Anna'), findsOneWidget);
      expect(find.text('Bea'), findsNothing);
      friends.are([...friends.all, friend('kai', 'Kai')]);
      await drawn(tester);
      expect(find.text('Kai'), findsOneWidget);
      expect(find.text('Someone'), findsNothing);
      // A word of a friend that is said nowhere here draws nothing.
      circleViewRuns = 0;
      friends.are([friends.all[1], friends.all[2], friend('sam', 'Samuel')]);
      await drawn(tester);
      expect(circleViewRuns, 0);
    });

    testWidgets('in the circle\'s row of the Circles tab', (tester) async {
      final (friends, circle) = await lounge(tester);
      ListPhone(const []).install();
      ConversationsScreen.wantTab.value = ConversationsScreen.circlesTab;
      await pumpScreen(tester, await loadSheet(tester), const ConversationsScreen(), classicListState());
      expect(find.textContaining('Bea, Someone talking'), findsOneWidget);
      friends.are([friend('sam', 'Sam'), friend('bea', 'Anna'), friend('kai', 'Kai')]);
      await drawn(tester);
      expect(find.textContaining('Anna, Kai talking'), findsOneWidget);
      expect(find.textContaining('Bea'), findsNothing);
      Voice.instance.putLook(circle.channels.last.room, const []);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('circles5: a circle\'s list of spaces', () {
    /// A circle's list on a phone: ten spaces of 2,000 messages each, and a Files space of three files. Another circle's
    /// space is held too, where Zoe writes.
    Future<({FakeHub hub, Circle circle, HangoutRoom elsewhere, HangoutRoom zoe})> list(WidgetTester tester) async {
      final hub = FakeHub();
      final circle = _circle('7', 'Night Owls', [for (var i = 0; i < 10; i++) _space('7', i, 'Space $i'), _space('7', 10, 'Shelf', kind: SpaceKind.files)]);
      final other = _circle('8', 'Runners', [_space('8', 0, 'Routes')]);
      await _device(hub, [circle, other]);
      _files(tester).put(circle.channels.last, [for (var i = 0; i < 3; i++) _file(i)]);
      for (final (i, ch) in circle.channels.take(10).indexed) {
        await Voice.instance.hangoutFor(ch)!.holds(_talk('s$i', n: 2000, writers: 40));
      }
      final elsewhere = Voice.instance.hangoutFor(other.channels.single)!;
      await _does(tester, () => elsewhere.open());
      final zoe = await _comes(tester, hub, elsewhere.channel, 'Zoe');
      await _does(tester, () => zoe.send('Hello'));
      await pumpScreen(tester, await loadSheet(tester), CircleScreen(seed: circle.seed), AppState());
      await _caughtUp(tester, [elsewhere]);
      await settle(tester);
      expect(elsewhere.messages, hasLength(1));
      return (hub: hub, circle: circle, elsewhere: elsewhere, zoe: zoe);
    }

    void reset() {
      circleViewRuns = 0;
      Voice.threadMessagesVisited = 0;
    }

    testWidgets('what someone coming into another circle, a message there and a file on its way cost', (tester) async {
      final w = await list(tester);
      reset();
      await _comes(tester, w.hub, w.elsewhere.channel, 'Abe');
      await tester.pump();
      _perf('circles5', 'views of the whole list made for one person coming into another circle', circleViewRuns, 'views');
      _perf('circles5', 'messages gone through for threads for it (20,000 held)', Voice.threadMessagesVisited, 'messages');
      expect(circleViewRuns, lessThan(2));
      expect(Voice.threadMessagesVisited, 0);

      reset();
      await _does(tester, () => w.zoe.send('Who is running today?'), heard: () => w.elsewhere.messages.length == 2);
      await tester.pump();
      expect(w.elsewhere.messages, hasLength(2));
      _perf('circles5', 'views of the whole list made for one message in another circle', circleViewRuns, 'views');
      _perf('circles5', 'messages gone through for threads for that message (20,000 held)', Voice.threadMessagesVisited, 'messages');
      expect(circleViewRuns, 0);
      expect(Voice.threadMessagesVisited, 0);

      reset();
      final built = await _built(_type, () async {
        for (var i = 0; i < 20; i++) {
          FilesStore.instance.notifyListeners();
          await tester.pump();
        }
      });
      _perf('circles5', 'times the list was drawn again for 20 ticks of a file going up elsewhere', built['CircleSpaceList'] ?? 0, 'draws');
      _perf('circles5', 'views of the whole list made for those 20 ticks', circleViewRuns, 'views');
      expect([built['CircleSpaceList'] ?? 0, circleViewRuns], [0, 0]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('and what does change is drawn: a thread\'s replies, who is in a call, how many files', (tester) async {
      final w = await list(tester);
      final space = Voice.instance.hangoutFor(w.circle.channels[4])!;
      Finder replies(int n) => find.descendant(of: _key('circle-thread-${space.channel.seed}-s4-0'), matching: find.text('$n'));
      Future<void> told(List<HangoutMessage> messages) async {
        await _does(tester, () => space.holds(messages));
        await tester.pump();
      }

      await tester.scrollUntilVisible(replies(3), 200, scrollable: find.descendant(of: find.byType(CircleSpaceList), matching: find.byType(Scrollable)).first);
      final before = space.messages;
      await told([...before, HangoutMessage(id: 'new', from: 'person-1', name: 'Person 1', text: 'And me', at: _now, thread: 's4-0')]);
      expect(replies(4), findsOneWidget, reason: 'a reply more');
      await told(before);
      expect(replies(3), findsOneWidget, reason: 'and taken back');
      await told([for (final m in before) if (m.id != 's4-0') m]);
      expect(_key('circle-thread-${space.channel.seed}-s4-0'), findsNothing, reason: 'its first message gone');

      // The Files space's count, as its list changes and while it is read for the first time.
      Finder count(int n) => find.descendant(of: _key('circle-space-${w.circle.channels.last.seed}'), matching: find.text('$n files'));
      await tester.scrollUntilVisible(_key('circle-space-${w.circle.channels.last.seed}'), 200, scrollable: find.descendant(of: find.byType(CircleSpaceList), matching: find.byType(Scrollable)).first);
      expect(count(3), findsOneWidget);
      FilesStore.instance.put(w.circle.channels.last, [for (var i = 0; i < 5; i++) _file(i)]);
      await _drawn(tester);
      expect(count(5), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test('a space\'s threads are as going through its messages gives them', () async {
      final random = math.Random(5);
      final voice = Voice.instance;
      addTearDown(voice.clearHangouts);
      final channel = VoiceChannel.make('General', kind: SpaceKind.text);
      final room = HangoutRoom(channel: channel, route: FakeRoute(FakeHub(), 'me'), name: 'Me', store: MemoryHangoutStore());
      voice.putHangout(room);
      List<Object> facts(List<SpaceThreadEntry> of) => [for (final t in of) (t.root.id, t.count, t.lastAt)];
      void same(String why) {
        final want = facts(_everyThread(room.messages));
        expect(facts(voice.threadsIn(channel)), want, reason: why);
        expect(facts(voice.threadsIn(channel)), want, reason: '$why, asked again');
      }

      same('none');
      for (var round = 0; round < 60; round++) {
        await room.holds([
          for (var i = 0; i < random.nextInt(40); i++)
            HangoutMessage(id: '$i', from: 'a', name: 'A', text: 'x', at: random.nextInt(50), thread: random.nextBool() ? '${random.nextInt(45)}' : null),
        ]);
        same('round $round');
        await room.says(HangoutMessage(id: 'r$round', from: 'b', name: 'B', text: 'y', at: 99, thread: '0'));
        same('round $round, a reply more');
        await room.holds([for (final m in room.messages) if (m.id != '0') m]);
        same('round $round, a first message gone');
      }
      // Two spaces, neither the other's.
      final second = VoiceChannel.make('Lounge', kind: SpaceKind.text);
      voice.putHangout(HangoutRoom(channel: second, route: FakeRoute(FakeHub(), 'me'), name: 'Me', store: MemoryHangoutStore()..keepMessages(second.chatRoom, _talk('b', n: 20, writers: 2))));
      await pumpEventQueue();
      expect(facts(voice.threadsIn(second)), facts(_everyThread(_talk('b', n: 20, writers: 2))));
      same('beside another');
    });

    testWidgets('a banner that could not come down is shown once the file is here', (tester) async {
      final store = _files(tester);
      final file = _file(9, name: 'banner.png');
      final circle = _circle('7', 'Night Owls', [_space('7', 0, 'General')]);
      final m = circle.manifest;
      final bannered = circle.copyWith(manifest: m.next(extra: {...m.extra, 'bf': file.toJson()}));
      await _device(FakeHub(), [bannered]);
      final sheet = await loadSheet(tester);
      var errors = 0;
      final told = FlutterError.onError;
      FlutterError.onError = (_) => errors++;
      try {
        await pumpScreen(tester, sheet, CircleScreen(seed: circle.seed), AppState());
      } finally {
        FlutterError.onError = told;
      }
      _perf('circles5', 'times the list was asked to draw again in the middle of being drawn, opened with its banner still to come', errors, 'errors in a debug build');
      expect(errors, 0);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
      bool isBanner(ImageProvider of) => switch (of) {
            ResizeImage(:final imageProvider) => isBanner(imageProvider),
            FileImage(:final file) => file.path == store.cachedPath(_file(9, name: 'banner.png')),
            _ => false,
          };
      Finder full() => find.descendant(of: find.byType(CircleBanner), matching: find.byWidgetPredicate((w) => w is Image && isBanner(w.image)));
      expect(find.byType(CircleBanner), findsOneWidget);
      expect(full(), findsNothing, reason: 'no relay to bring it from');
      // Brought down by something else that shows it.
      File(store.cachedPath(file))
        ..createSync(recursive: true)
        ..writeAsBytesSync(base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='));
      store.notifyListeners();
      await _drawn(tester);
      expect(full(), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('what a picture of the circle costs that the relay does not have, and it is shown once it is here', (tester) async {
      final relay = _Gone();
      final store = _files(tester, relay: relay);
      final file = _file(8, name: 'face.png');
      // A stand-in one pixel across: a face of any size is drawn from the whole picture, three across.
      const standIn = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
      const whole = 'iVBORw0KGgoAAAANSUhEUgAAAAMAAAADCAIAAADZSiLoAAAAEElEQVR42mM4oaEBQQxYWACZZgnZXI/qHgAAAABJRU5ErkJggg==';
      final circle = _circle('7', 'Night Owls', [_space('7', 0, 'General')]);
      final m = circle.manifest;
      await _device(FakeHub(), [circle.copyWith(manifest: m.next(picture: standIn, extra: {...m.extra, 'pf': {...file.toJson(), 'of': markOf(standIn)}}))]);
      bool shown() => tester.widgetList<RawImage>(find.descendant(of: find.byType(CircleFace), matching: find.byType(RawImage))).any((r) => r.image?.width == 3);

      /// Frames until [so], or until nothing has been on its way for [quiet] of them.
      Future<bool> frames(bool Function() so, {int quiet = 12}) async {
        for (var i = 0, still = 0; i < 200 && still < quiet; i++) {
          if (so()) return true;
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
          await tester.pump(const Duration(milliseconds: 16));
          still = store.downloading(file) == null ? still + 1 : 0;
        }
        return so();
      }

      final sheet = await loadSheet(tester);
      var errors = 0;
      final told = FlutterError.onError;
      FlutterError.onError = (_) => errors++;
      try {
        // In a look whose header has the circle's face.
        await pumpScreen(tester, sheet, CircleScreen(seed: circle.seed), AppState()..setLook(Look.mist));
        expect(await frames(() => relay.asked > 0), isTrue);
        var again = 0;
        final built = await _built(_type, () async {
          for (var i = 0; i < 10; i++) {
            final before = relay.asked;
            if (await frames(() => relay.asked > before)) again++;
          }
        });
        _perf('circles5', 'times a picture of the circle that the relay does not have was asked for again by itself, in ten looks', again, 'requests');
        expect([again, built['CircleSpaceList'] ?? 0], [0, 0]);

        // Asked for again as the list is drawn again: someone has come, or the relay is back.
        final before = relay.asked;
        Voice.instance.notifyListeners();
        await tester.pump();
        expect(await frames(() => relay.asked > before), isTrue);
        await frames(() => false);
        expect(shown(), isFalse);

        // Brought down by something else that shows it.
        File(store.cachedPath(file))
          ..createSync(recursive: true)
          ..writeAsBytesSync(base64Decode(whole));
        store.notifyListeners();
        await _drawn(tester);
        expect(await frames(shown, quiet: 200), isTrue);
        await settle(tester);
      } finally {
        FlutterError.onError = told;
      }
      expect(errors, 0);
      expect(tester.takeException(), isNull);
    });
  });

  group('circles7 and lens-layout3: a circle\'s settings', () {
    /// A circle this device owns, of [people] who each have a role, the first of them two; its settings open at Members.
    Future<({FakeHub hub, Circle circle, _Counted given, HangoutRoom elsewhere, HangoutRoom zoe})> members(WidgetTester tester, int people) async {
      final hub = FakeHub();
      final owner = NetKeys.generate();
      final key = NetCrypto.hex(owner.public);
      final base = CircleManifest(owner: key, version: 1, name: 'Night Owls', spaces: [_space('7', 0, 'General')]);
      final extra = base.withRoles(roles: _roles, assignments: {
        for (var i = 0; i < people; i++) 'person-$i': [_roles[i % 3].id, if (i == 0) _roles[2].id],
      });
      final given = _Counted((extra['ra'] as Map).cast());
      final circle = Circle(seed: '7' * 64, owner: key, manifest: base.next(extra: {...extra, 'ra': given}), mine: true);
      final other = _circle('8', 'Runners', [_space('8', 0, 'Routes')]);
      await _device(hub, [circle, other], sharedRooms: true);
      Circles.instance.signerOverride = KeysSigner(owner);
      Circles.instance.noteSeen(circle, {for (var i = 0; i < people; i++) 'person-$i': 'Person $i'});
      final elsewhere = Voice.instance.hangoutFor(other.channels.single)!;
      await _does(tester, () => elsewhere.open());
      final zoe = await _comes(tester, hub, elsewhere.channel, 'Zoe');
      await _does(tester, () => zoe.send('Hello'));
      await _caughtUp(tester, [elsewhere]);
      given.reads = 0;
      await pumpScreen(tester, await loadSheet(tester), CircleSettingsPage(seed: circle.seed, section: CircleSettingsSection.members), AppState(), size: const Size(1180, 820), platform: 'desktop');
      expect(find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('circle-person-')), findsNWidgets(people + 1));
      return (hub: hub, circle: circle, given: given, elsewhere: elsewhere, zoe: zoe);
    }

    /// The Members section, whose own name is private.
    String? section(Element e) => '${e.widget.runtimeType}' == '_Members' ? 'members' : null;

    testWidgets('what drawing the members and a message in another circle cost', (tester) async {
      final w = await members(tester, 500);
      w.given.reads = 0;
      CirclePerson.rosters = 0;
      final once = await _built(section, () async {
        // A new list of the circle's people, and nothing else.
        Circles.instance.notifyListeners();
        await tester.pump();
      });
      expect(once, {'members': 1});
      _perf('circles7', 'times who has which roles was read to draw 500 members once', w.given.reads, 'readings of 500 people\'s roles');
      // Once for the list, and what each one's own way to be changed asks of the manifest (Circles.canQuickEdit).
      expect(w.given.reads, lessThan(500 * 2 + 100));

      w.given.reads = 0;
      CirclePerson.rosters = 0;
      final built = await _built(section, () async {
        await _does(tester, () => w.zoe.send('Who is running today?'), heard: () => w.elsewhere.messages.length == 2);
        await tester.pump();
      });
      expect(w.elsewhere.messages, hasLength(2));
      _perf('circles7', 'times the 500 members were drawn again for one message in another circle', built['members'] ?? 0, 'draws');
      _perf('circles7', 'times who has which roles was read for that message', w.given.reads, 'readings of 500 people\'s roles');
      expect(built, isEmpty);
      expect(w.given.reads, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('what a letter typed in the members\' search costs', (tester) async {
      final w = await members(tester, 300);
      final box = find.descendant(of: _key('circle-members-search'), matching: find.byType(EditableText));
      await tester.enterText(box, 'p');
      await settle(tester);
      final rows = find.byType(SettingRow).evaluate().length;
      w.given.reads = 0;
      CirclePerson.rosters = 0;
      tester.testTextInput.enterText('pe');
      await tester.pump();
      _perf('lens-layout3', 'rosters worked out for one letter typed in the members\' search', CirclePerson.rosters, 'rosters');
      _perf('lens-layout3', 'times who has which roles was read for that letter (300 members)', w.given.reads, 'readings of 300 people\'s roles');
      _perf('lens-layout3', 'rows of members there after it', find.byType(SettingRow).evaluate().length, 'rows');
      expect([CirclePerson.rosters, w.given.reads], [0, 0]);
      expect(find.byType(SettingRow).evaluate().length, rows);
      expect(_key('circle-person-person-299'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('what a role\'s own list of members costs to draw', (tester) async {
      final w = await members(tester, 100);
      await _open(tester, _roles.first);
      await tester.tap(find.descendant(of: _key('role-tabs'), matching: find.text('Members')));
      await settle(tester);
      expect(_key('role-holder-person-99'), findsOneWidget);
      w.given.reads = 0;
      Circles.instance.notifyListeners();
      await tester.pump();
      _perf('lens-layout3', 'times who has which roles was read to draw one role\'s 100 members', w.given.reads, 'readings of 100 people\'s roles');
      expect(w.given.reads, lessThan(100 + 50));
      expect(tester.takeException(), isNull);
    });

    testWidgets('and what does change is drawn: people, roles, the search, the filters and who is chosen', (tester) async {
      final w = await members(tester, 12);
      List<String> listed() => [
            for (final e in find.byType(SettingRow).evaluate())
              if (e.widget.key case ValueKey<String>(:final value) when value.startsWith('circle-person-')) value.substring('circle-person-'.length),
          ];
      Finder chip(String id, CircleRole r) => _key('member-role-$id-${r.id}');
      final search = find.descendant(of: _key('circle-members-search'), matching: find.byType(EditableText));
      Future<void> find_(String words) async {
        await tester.enterText(search, words);
        await settle(tester);
      }

      // Two roles, in the circle's order, whichever way round they were given.
      expect(chip('person-0', _roles[0]), findsOneWidget);
      expect(chip('person-0', _roles[2]), findsOneWidget);
      expect(chip('person-1', _roles[1]), findsOneWidget);
      expect(chip('person-1', _roles[0]), findsNothing);
      expect(tester.getTopLeft(chip('person-0', _roles[0])).dx, lessThan(tester.getTopLeft(chip('person-0', _roles[2])).dx));
      expect(find.text('13 PEOPLE'), findsOneWidget);

      // By a role's name, a person's name, and neither.
      await find_('readers');
      expect(listed().toSet(), {'person-0', 'person-2', 'person-5', 'person-8', 'person-11'});
      await find_('person 1');
      expect(listed().toSet(), {'person-1', 'person-10', 'person-11'});
      await find_('nobody');
      expect(listed(), isEmpty);
      expect(find.text('No one matches "nobody"'), findsOneWidget);
      await find_('');
      expect(listed(), hasLength(13));

      // Chosen, and chosen no more.
      await tester.tap(_key('select-member-person-3'));
      await settle(tester);
      expect(find.text('1 selected'), findsOneWidget);
      await tester.tap(_key('select-member-person-3'));
      await settle(tester);
      expect(find.text('1 selected'), findsNothing);

      // Someone new comes in, while the page is open.
      final general = Voice.instance.hangoutFor(w.circle.channels.single)!;
      await _does(tester, () => general.open());
      await _caughtUp(tester, [general]);
      final abe = await _comes(tester, w.hub, general.channel, 'Abe');
      await Circles.instance.settled;
      await tester.pump();
      expect(listed(), contains(abe.me));
      expect(find.text('14 PEOPLE'), findsOneWidget);
      await tester.tap(find.text('Online'));
      await settle(tester);
      expect(listed(), contains(abe.me));
      expect(listed(), hasLength(2), reason: 'Abe and this device');
      await _does(tester, () => abe.close(), heard: () => !general.present.containsKey(abe.me));
      await Circles.instance.settled;
      await tester.pump();
      expect(listed(), isNot(contains(abe.me)));
      await tester.tap(find.text('No roles'));
      await settle(tester);
      expect(listed(), [abe.me]);
      await tester.tap(find.text('All'));
      await settle(tester);

      // A role given and one taken away, by whoever changed the circle.
      final m = w.circle.manifest;
      Circles.instance.all = [
        w.circle.copyWith(manifest: m.next(extra: m.withRoles(assignments: {...m.roleAssignments, 'person-1': [_roles[0].id], 'person-3': []}))),
        ...Circles.instance.all.skip(1),
      ];
      await Circles.instance.settled;
      await tester.pump();
      expect(chip('person-1', _roles[0]), findsOneWidget);
      expect(chip('person-1', _roles[1]), findsNothing);
      expect(chip('person-3', _roles[0]), findsNothing);
      await find_('leads');
      expect(listed().toSet(), {'person-0', 'person-1', 'person-6', 'person-9'});
      expect(tester.takeException(), isNull);
    });

    testWidgets('a receipt that comes while the prices are open is there to collect', (tester) async {
      final owner = NetKeys.generate(), member = NetKeys.generate();
      final key = NetCrypto.hex(owner.public);
      final unit = BigInt.from(10).pow(18);
      final payer = ownWallet(11);
      addTearDown(payer.forget);
      final seat = pumpedCore(), chain = PassChain(now: () => 0), wallet = Wallet.instance;
      final own = Wallet.instance = PassWallet(seat, chain, 7);
      addTearDown(() => Wallet.instance = wallet);
      await own.load();
      final terms = CirclePay.make(owner: own.own!.address, price: unit * BigInt.two, days: 30, postPrice: unit ~/ BigInt.from(4)).signedBy(owner);
      chain.putIn(terms, member.id, payer.address, unit);
      Circles.instance.seat = seat;
      final circle = Circle(
        seed: '7' * 64,
        owner: key,
        manifest: CircleManifest(owner: key, version: 1, name: 'Studio', spaces: [_space('7', 0, 'General')], extra: {'pay': jsonDecode(terms.text)}),
        mine: true,
      );
      final hub = FakeHub();
      await _device(hub, [circle]);
      Circles.instance.signerOverride = KeysSigner(owner);
      Circles.instance.noteSeen(circle, {member.id: 'Kai'});
      final general = Voice.instance.hangoutFor(circle.channels.single)!..pays = null;
      await _does(tester, () => general.open());
      final kai = await _comes(tester, hub, general.channel, 'Kai');
      await _does(tester, () => kai.send('Hello'));
      await _caughtUp(tester, [general]);
      expect(general.messages, hasLength(1));
      await pumpScreen(tester, await loadSheet(tester), CircleSettingsPage(seed: circle.seed, section: CircleSettingsSection.paid), AppState(), size: const Size(1180, 2200), platform: 'desktop');
      expect(find.text('Nothing to collect yet.'), findsOneWidget);
      // As a post of someone who has written here before comes in, its receipt taken first.
      expect(await Circles.instance.paid.pays(circle.seed, member.id, 'story-1', receiptOf(terms, member.id, payer, unit, post: 'story-1')), isTrue);
      await _does(tester, () => kai.send('A story'), heard: () => general.messages.length == 2);
      await _drawn(tester);
      expect(general.messages, hasLength(2));
      expect(find.text('Up to 1 Stardust in all'), findsOneWidget);
      expect(_key('circle-paid-collect-${member.id}-${payer.address}'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  });

  group('circles6: the live chat card', () {
    HangoutMessage post(String who, int ago, {String text = 'Hello', PollSpec? poll, List<Mention> mentions = const []}) =>
        HangoutMessage(id: '$who-$ago', from: who, name: who, text: text, at: _now - ago, poll: poll, mentions: mentions);
    const old = 600000;

    /// [spaces] of circles as this device holds them, each with what was said there; opened, with a few people about.
    Future<List<HangoutRoom>> rooms(WidgetTester tester, List<Circle> circles, List<HangoutMessage> Function(VoiceChannel c) said) async {
      Circles.instance.all = circles;
      final out = <HangoutRoom>[];
      await tester.runAsync(() async {
        for (final c in circles) {
          for (final ch in c.channels) {
            final store = MemoryHangoutStore()
              ..keepRoster(ch.chatRoom, Roster.first(ch.owner))
              ..keepMessages(ch.chatRoom, said(ch));
            final room = HangoutRoom(channel: ch, route: FakeRoute(FakeHub(), 'me'), name: 'me', store: store);
            await room.open();
            // One with nothing kept waits a moment for what may still come of before.
            while (room.receivingHistory) {
              await Future<void>.delayed(const Duration(milliseconds: 20));
            }
            room.present.addAll({for (final n in ['me', 'Maya', 'Sam', 'Leo']) n: HangoutPerson(n, name: n)});
            Voice.instance.putHangout(room);
            out.add(room);
          }
        }
      });
      addTearDown(() async {
        for (final r in out) {
          Voice.instance.putLook(r.channel.room, const []);
          await r.close();
        }
        Voice.instance
          ..session = null
          ..clearHangouts()
          ..testRoute = null;
        Circles.instance.all = [];
      });
      return out;
    }

    LiveChatCard? card(WidgetTester tester) => tester.widgetList<LiveChatCard>(find.byType(LiveChatCard)).firstOrNull;

    testWidgets('what a message in a space of no circle costs', (tester) async {
      final circles = [
        for (var c = 0; c < 8; c++)
          _circle('$c', 'Circle $c', [for (var i = 0; i < 10; i++) _space('$c', i, 'Space $i', kind: i.isEven ? SpaceKind.text : SpaceKind.voice), if (c == 3) _space('$c', 10, 'Busy')]),
      ];
      final busy = circles[3].channels.last;
      await rooms(tester, circles, (c) => c.seed == busy.seed ? [post('Sam', old), post('Maya', 20000), post('Leo', 10000, text: 'Now')] : [post('Sam', old), post('Maya', old - 5000)]);
      final hub = FakeHub();
      Voice.instance.testRoute = FakeRoute(hub, 'me');
      final elsewhere = Voice.instance.hangoutFor(VoiceChannel.make('Elsewhere', kind: SpaceKind.text))!;
      addTearDown(elsewhere.close);
      await _does(tester, () => elsewhere.open());
      final zoe = await _comes(tester, hub, elsewhere.channel, 'Zoe');
      await _does(tester, () => zoe.send('Hello'));
      await _caughtUp(tester, [elsewhere]);
      await pumpScreen(tester, await loadSheet(tester), ListView(children: const [LiveChats()]), AppState());
      final before = card(tester)!.chat;
      LiveChat.reads = 0;
      await _does(tester, () => zoe.send('Anyone?'), heard: () => elsewhere.messages.length == 2);
      await tester.pump();
      expect(elsewhere.messages, hasLength(2));
      _perf('circles6', 'spaces of circles looked into for one message in a space of none (81 held)', LiveChat.reads, 'spaces');
      expect(LiveChat.reads, 1);
      final now = card(tester)!;
      expect(now.chat, isNot(same(before)), reason: 'read again');
      expect(now.chat.channel.seed, busy.seed);
      expect(now.chat.writers, ['Leo', 'Maya']);
      expect([for (final m in now.chat.excerpts) m.text], ['Hello', 'Now']);
      expect(now.next, isNull, reason: 'the only one');
      expect(tester.takeException(), isNull);
    });

    testWidgets('each kind of live chat has its card, and what is none has not', (tester) async {
      final sheet = await loadSheet(tester);
      Future<LiveChatCard?> shown(List<HangoutMessage> said, {SpaceKind kind = SpaceKind.text, void Function(HangoutRoom room)? then}) async {
        final circle = _circle('4', 'Night Owls', [_space('4', 0, 'Lounge', kind: kind)]);
        final room = (await rooms(tester, [circle], (_) => said)).single;
        then?.call(room);
        await pumpScreen(tester, sheet, ListView(key: UniqueKey(), children: const [LiveChats()]), AppState());
        expect(tester.takeException(), isNull);
        final c = card(tester);
        Voice.instance.putLook(circle.channels.single.room, const []);
        return c;
      }

      expect(await shown([post('Sam', old)]), isNull, reason: 'said ten minutes ago');
      expect(await shown(const []), isNull, reason: 'nothing said');
      expect(await shown([post('Sam', 1000)]), isNull, reason: 'one person writing');
      expect((await shown([post('Sam', 2000), post('Maya', 1000)]))!.chat.writers, ['Maya', 'Sam']);
      expect((await shown([post('Sam', 1000, text: '@me look', mentions: const [Mention(0, 3, 'me')])]))!.chat.mentioned, isTrue);
      final inCall = await shown([post('Sam', old)], kind: SpaceKind.voice, then: (r) => Voice.instance.putLook(r.channel.room, const ['Maya']));
      expect(inCall!.chat.voice, ['Maya'], reason: 'talking, with nothing written');
      final alone = await shown(const [], kind: SpaceKind.voice, then: (r) => Voice.instance.putLook(r.channel.room, const ['Maya']));
      expect(alone!.chat.voice, ['Maya']);
      final mine = await shown(const [], kind: SpaceKind.voice, then: (r) => Voice.instance.session = VoiceSession(channel: r.channel, route: FakeRoute(FakeHub(), 'me'), media: FakeMedia(), name: 'me'));
      expect(mine!.chat.voice, ['me'], reason: 'this device in it alone');
      Voice.instance.session = null;
      // A gathering asked for ten minutes ago that runs for twenty more, and one that is over.
      PollSpec gathering(int until) => PollSpec(options: PollSpec.gatheringOptions, gathering: (needed: 2, until: until));
      final waiting = await shown([post('Sam', old, text: 'Climbing?', poll: gathering(_now + 1200000))]);
      expect(waiting!.chat.featured!.message.text, 'Climbing?');
      expect(waiting.chat.active, isFalse);
      expect(await shown([post('Sam', old, text: 'Climbing?', poll: gathering(_now - 1000))]), isNull);
    });
  });
}

const _roles = [
  CircleRole(id: 'aa', name: 'Leads', hue: 'rose', perms: {CirclePerm.invite}),
  CircleRole(id: 'bb', name: 'Moderators', hue: 'green', perms: {CirclePerm.invite}),
  CircleRole(id: 'cc', name: 'Readers', hue: 'amber'),
];

/// Opens [role]'s page from the settings' Roles.
Future<void> _open(WidgetTester tester, CircleRole role) async {
  await tester.tap(find.text('Roles').first);
  await settle(tester);
  await tester.tap(find.text(role.name).first);
  await settle(tester);
}

/// Who has which roles as a circle's manifest carries it, counting each time it is gone through
/// (CircleManifest.roleAssignments).
class _Counted extends MapBase<String, Object?> {
  _Counted(this._kept);
  final Map<String, Object?> _kept;
  int reads = 0;

  @override
  Iterable<MapEntry<String, Object?>> get entries {
    reads++;
    return _kept.entries;
  }

  @override
  Iterable<String> get keys => _kept.keys;
  @override
  Object? operator [](Object? key) => _kept[key];
  @override
  void operator []=(String key, Object? value) => _kept[key] = value;
  @override
  void clear() => _kept.clear();
  @override
  Object? remove(Object? key) => _kept.remove(key);
}

/// Who verified a phone number, as [numbers] says, for this test.
void _numbers(VerifiedNumbers numbers) {
  final was = VerifiedNumbers.instance;
  VerifiedNumbers.instance = numbers;
  addTearDown(() => VerifiedNumbers.instance = was);
}

/// Asked who verified a phone number, with no relay to say.
class _Unanswered extends VerifiedNumbers {
  int asked = 0;

  @override
  bool? of(String id, {String? username}) {
    asked++;
    return null;
  }
}

/// A space's room that is asked for pictures and never has one.
class _Asked extends HangoutRoom {
  _Asked({required super.channel, required super.route}) : super(name: 'Me', store: MemoryHangoutStore(Circles.instance.seat));
  int asked = 0;

  @override
  Future<String?> pictureOf(String id) async {
    asked++;
    return null;
  }
}

/// A relay that does not have what it is asked for, and how often it was asked.
class _Gone implements FilesHttp {
  int asked = 0;

  @override
  Future<FilesAnswer> send(String method, Uri url, Map<String, String> headers, List<int>? body) async {
    asked++;
    return (status: 404, body: const Stream<List<int>>.empty());
  }

  @override
  void close({bool force = false}) {}
}

/// Friends that are kept nowhere and written to nobody, as the test says they are.
class _Friends extends Buddies {
  _Friends(List<Buddy> friends) : super(ListedFriends()) {
    all = friends;
  }

  /// The friends are [friends] now, and whoever follows them is told.
  void are(List<Buddy> friends) {
    all = friends;
    notifyListeners();
  }
}

/// The app's files, with no relay or [relay], for this test.
FilesStore _files(WidgetTester tester, {FilesHttp? relay}) {
  final dir = Directory.systemTemp.createTempSync('uplink-circleside');
  final had = FilesStore.instance;
  final store = FilesStore.instance = FilesStore.forTest(base: relay == null ? null : Uri.parse('https://relay.test'), signer: KeysSigner(NetKeys.generate()), data: dir, http: () => relay!);
  addTearDown(() {
    FilesStore.instance = had;
    dir.deleteSync(recursive: true);
  });
  return store;
}

SpaceFile _file(int i, {String name = 'cat.heic'}) =>
    SpaceFile(id: '$i' * 32, name: name, size: 10, mime: FileKind.mimeOf(name), sha: '0' * 64, key: Uint8List(32), prefix: Uint8List(8), by: 'kevin1', byName: 'Kevin', at: 1);

/// Voice.threadsIn as it went through every message each time it was asked (until performance audit 6): what it must
/// still say.
List<SpaceThreadEntry> _everyThread(List<HangoutMessage> messages) {
  final byId = {for (final m in messages) m.id: m};
  final out = <String, SpaceThreadEntry>{};
  for (final m in messages) {
    final root = m.thread == null ? null : byId[m.thread!];
    if (root == null) continue;
    final had = out[root.id];
    out[root.id] = SpaceThreadEntry(root: root, count: (had?.count ?? 0) + 1, lastAt: math.max(had?.lastAt ?? 0, m.at));
  }
  return out.values.toList()..sort((a, b) => b.lastAt.compareTo(a.lastAt));
}

/// circlePeople as it went through every message held of a circle each time (until performance audit 6): the roster it
/// must still give. Copied as it was, but for whoever is away and changed their name: they went by the oldest name they
/// wrote under, and go by the newest (circles34).
List<CirclePerson> _everyMessage(Circle c, {bool includeVoice = false}) {
  final voice = Voice.instance;
  final me = Circles.instance.signer?.id ?? voice.me;
  final m = c.manifest;
  final ownerNow = m.ownerId;
  final ids = <String>{if (ownerNow.isNotEmpty) ownerNow, for (final id in m.adminGrants.keys) if (m.granted(id)) id};
  final here = <String>{...Circles.instance.presentIn(c)};
  final names = <String, String>{};
  // When what a name is from was written, where it is not one said by someone here.
  final wrote = <String, int>{};
  final saying = <String, String>{};
  final roomOf = <String, HangoutRoom>{};
  final plates = <String, String>{};
  final circles = Circles.instance;
  final calls = <String, ({VoiceChannel channel, String id})>{};
  String same(String id) => id == ownerNow ? id : circles.sameAs(id);
  final guests = <String>{}, strangers = <String>{}, guestsHere = <String>{};
  String? ownPlace(VoiceChannel ch) => ch.blend ? circles.blends.tagFor(ch)?.id : blendHostId;
  bool another(BlendTag? tag, String? own) => tag != null && own != null && tag.id != own;
  for (final ch in c.channels) {
    if (includeVoice && ch.hasVoice) {
      final session = voice.session;
      if (session != null && session.channel.room == ch.room) {
        if (me != null) calls[me] = (channel: ch, id: 'me');
        for (final id in session.members.keys) {
          calls[same(id)] = (channel: ch, id: id);
        }
      } else {
        for (final id in voice.inChannel(ch)) {
          calls.putIfAbsent(same(id), () => (channel: ch, id: id));
        }
      }
    }
    final room = voice.hangoutFor(ch);
    if (room == null) continue;
    final own = ownPlace(ch);
    for (final p in room.present.values) {
      if (ch.blend && another(room.blendTags[p.id], own)) {
        guests.add(p.id);
        guestsHere.add(p.id);
        roomOf.putIfAbsent(p.id, () => room);
        if (p.name.isNotEmpty) names.putIfAbsent(p.id, () => p.name);
        continue;
      }
      here.add(p.id);
      roomOf.putIfAbsent(p.id, () => room);
      if (p.cosmetics.nameplate.isNotEmpty) plates.putIfAbsent(p.id, () => p.cosmetics.nameplate);
      if (p.name.isNotEmpty) {
        names[p.id] = p.name;
        wrote.remove(p.id);
      }
      final says = p.status.isNotEmpty ? p.status : (p.game?.name.isNotEmpty == true ? '${p.game!.music ? 'Listening to' : 'Playing'} ${p.game!.name}' : '');
      if (says.isNotEmpty) saying.putIfAbsent(p.id, () => says);
    }
    for (final e in room.worn.entries) {
      if (e.value.nameplate.isNotEmpty && !room.present.containsKey(e.key)) plates.putIfAbsent(e.key, () => e.value.nameplate);
    }
    if (includeVoice && room.receivingHistory) continue;
    for (final msg in room.messages) {
      if (another(msg.circle ?? (ch.blend ? room.blendTags[msg.from] : null), own)) {
        (ch.blend ? guests : strangers).add(msg.from);
      } else {
        ids.add(msg.from);
      }
      if (msg.name.isNotEmpty && (wrote.containsKey(msg.from) ? msg.at > wrote[msg.from]! : !names.containsKey(msg.from))) {
        names[msg.from] = msg.name;
        wrote[msg.from] = msg.at;
      }
    }
  }
  final files = FilesStore.instance;
  for (final ch in c.channels) {
    if (ch.kind != SpaceKind.files) continue;
    final s = files.of(ch);
    if (!s.ready) continue;
    final tags = ch.blend ? voice.heldHangout(ch)?.blendTags : null;
    for (final f in s.files.values) {
      another(tags?[f.by], ownPlace(ch)) ? guests.add(f.by) : ids.add(f.by);
      if (f.byName.isNotEmpty) names.putIfAbsent(f.by, () => f.byName);
    }
  }
  ids.addAll(here);
  for (final e in [...names.entries]) {
    if (same(e.key) != e.key) names.putIfAbsent(same(e.key), () => e.value);
  }
  for (final e in [...saying.entries]) {
    if (same(e.key) != e.key) saying.putIfAbsent(same(e.key), () => e.value);
  }
  for (final e in [...plates.entries]) {
    if (same(e.key) != e.key) plates.putIfAbsent(same(e.key), () => e.value);
  }
  for (final e in [...roomOf.entries]) {
    if (same(e.key) != e.key) roomOf.putIfAbsent(same(e.key), () => e.value);
  }
  final folded = {for (final id in {...ids, ...m.roleAssignments.keys}) same(id)};
  final hereNow = {for (final id in here) same(id)};
  final visiting = {for (final id in guests) same(id)}.difference(folded);
  circles.forgetSeen(c, {for (final id in {...guests, ...strangers}) if (!folded.contains(same(id))) id});
  circles.noteSeen(c, {for (final id in folded) if (id != me) id: names[id] ?? ''});
  for (final e in circles.seenIn(c).entries) {
    folded.add(same(e.key));
    if (e.value.isNotEmpty) names.putIfAbsent(same(e.key), () => e.value);
  }
  folded.addAll(visiting);
  hereNow.addAll({for (final id in guestsHere) same(id)});
  if (me != null && me.isNotEmpty) folded.add(me);
  folded.removeWhere((id) => id != me && circles.isOut(c, id));
  String nameOf(String id) {
    if (id == me) return 'You';
    final said = names[id];
    if (said != null) return said;
    final known = voice.nameOf(id);
    return known == 'Someone' ? 'Someone (${id.length > 6 ? id.substring(0, 6) : id})' : known;
  }

  final people = <CirclePerson>[];
  final roles = m.roles;
  final assignments = m.roleAssignments;
  final rank = <String, int>{};
  for (final id in folded) {
    if (id.isEmpty) continue;
    final assigned = assignments[id] ?? const <String>[];
    final index = roles.indexWhere((r) => assigned.contains(r.id));
    final role = index < 0 ? null : roles[index];
    final admin = id != ownerNow && m.granted(id);
    rank[id] = id == ownerNow ? -2 : index >= 0 ? index : admin ? -1 : roles.length;
    final hue = roles.where((r) => assigned.contains(r.id) && r.hue != circleRoleNoHue && circleHues.contains(r.hue)).firstOrNull?.hue;
    people.add(CirclePerson(
      id: id, name: nameOf(id), owner: id == ownerNow, admin: admin, guest: visiting.contains(id),
      here: id == me || hereNow.contains(id) || calls.containsKey(id), me: id == me,
      hue: hue, roleName: role?.name, roleId: role?.id,
      status: id == me ? Me.instance.status : saying[id] ?? '', room: roomOf[id], voice: calls[id],
      nameplate: id == me ? Me.instance.cosmetics.nameplate : (plates[id] ?? ''),
    ));
  }
  people.sort((a, b) => rank[a.id] != rank[b.id] ? rank[a.id]! - rank[b.id]! : a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return people;
}
