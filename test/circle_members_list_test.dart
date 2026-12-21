import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/me/pictures.dart' show ProfilePictures;
import 'package:ghost_messaging/net/crypto.dart' show NetCrypto, NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/net/packet.dart' show Envelope;
import 'package:ghost_messaging/ui/hangout_screen.dart' show SpacePicture;
import 'package:ghost_messaging/ui/circles/members_drawer.dart';
import 'package:ghost_messaging/ui/common.dart' show Avatar;
import 'package:ghost_messaging/ui/circles/new_circle.dart' show CirclePerson, circleAdminInk, circleHueInk;
import 'package:ghost_messaging/ui/name_tags/name_tags.dart' show GalaxyFrame, GalaxyWings, NameTag, galaxyId, galaxyTop;
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart' show VoiceMember, VoiceSession;
import 'package:glacier/glacier.dart';

import 'support/list_harness.dart' show pumpScreen, settle;
import 'support/open_space_fakes.dart' show FakeHub, FakeMedia, FakeRoute;
import 'support/space_call_harness.dart';

/// Admins, custom roles and regular members, with online and offline people in each group.
const _people = [
  CirclePerson(id: 'o', name: 'Matt', owner: true, here: true, me: true, hue: 'orange', status: 'Shipping 0.12'),
  CirclePerson(id: 'a1', name: 'Maya Chen', admin: true, here: true, hue: 'indigo', status: 'Playing Hades II'),
  CirclePerson(id: 'a2', name: 'Riley Park', admin: true, hue: 'indigo'),
  CirclePerson(id: 't1', name: 'Sam Rivera', here: true, hue: 'green', roleName: 'Testers'),
  CirclePerson(id: 't2', name: 'Jo Tan', here: true, hue: 'green', roleName: 'Testers', status: 'Out climbing'),
  CirclePerson(id: 'm1', name: 'Ben Ortiz', here: true),
  CirclePerson(id: 't3', name: 'Ana Silva', hue: 'green', roleName: 'Testers'),
  CirclePerson(id: 'm2', name: 'Kevin Wu'),
];

/// Friends as this device keeps them, and nothing sent anywhere.
class _KeptBuddies implements BuddiesPort {
  _KeptBuddies(this.list);
  final List<Buddy> list;
  @override
  Future<({String id, String key})> me() async => (id: 'me', key: 'k');
  @override
  String? get username => 'matt';
  @override
  String get displayName => 'Matt';
  @override
  String get bio => '';
  @override
  Future<({String id, String key})?> whois(String username) async => null;
  @override
  Future<void> keep(String json) async {}
  @override
  Future<String> kept() async => jsonEncode([for (final b in list) b.toJson()]);
  @override
  Future<bool> send(String id, Envelope envelope, {bool sealed = true}) async => true;
  @override
  Stream<({String from, Envelope envelope})> get received => const Stream.empty();
  @override
  Stream<({String from, Envelope envelope})> get greetings => const Stream.empty();
}

void main() {
  setUp(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
  });

  test('the owner sorts among admins and all offline people share one alphabetical section at the end', () {
    final groups = circleMemberGroups(_people);
    expect([for (final g in groups) '${g.title} ${g.people.length}'], ['Admins 2', 'Testers 2', 'Members 1', 'Offline 3']);
    expect(groups[0].people.map((p) => p.id), ['o', 'a1']);
    expect(groups[1].people.map((p) => p.id), ['t2', 't1']);
    expect(groups[2].people.map((p) => p.id), ['m1']);
    expect(groups.last.people.map((p) => p.id), ['t3', 'm2', 'a2']);
    expect(circleMemberGroups(const [CirclePerson(id: 'o', name: 'Matt', owner: true)]).single.id, 'offline');
    final admins = circleMemberGroups(const [
      CirclePerson(id: 'o', name: 'Matt', owner: true, here: true),
      CirclePerson(id: 'a', name: 'Ana', admin: true, here: true),
    ]).single;
    expect(admins.people.map((p) => p.name), ['Ana', 'Matt']);
    expect(circleMemberGroups([]), isEmpty);
  });

  test('custom role ids stay distinct even when names coincide with each other or a built-in group', () {
    final groups = circleMemberGroups(const [
      CirclePerson(id: 'a', name: 'Ana', here: true, admin: true, roleName: 'Staff'),
      CirclePerson(id: 'b', name: 'Ben', here: true, roleId: 'one', roleName: 'Admins'),
      CirclePerson(id: 'c', name: 'Cal', here: true, roleId: 'two', roleName: 'Admins'),
    ]);
    expect(groups.map((g) => g.id), ['admins', 'role-one', 'role-two']);
    expect(groups.map((g) => g.people.single.id), ['a', 'b', 'c']);
  });

  // Matt, 2026-12-18: "if users have multiple roles, their color should match the highest role they have".
  testWidgets('a name is in its highest role\'s colour, as the heading it is under', (tester) async {
    final h = await SpaceHarness.load(tester);
    final owner = NetKeys.generate(), me = NetKeys.generate();
    final key = NetCrypto.hex(owner.public);
    final base = CircleManifest(owner: key, name: 'Night Owls', adminGrants: {'kevin': NetCrypto.hex(NetCrypto.sign(owner, CircleManifest.grantMessage(key, 'kevin')))});
    const leads = CircleRole(id: 'leads', name: 'Leads', hue: 'rose'), testers = CircleRole(id: 'testers', name: 'Testers', hue: 'amber');
    final manifest = base.next(extra: base.withRoles(roles: [leads, testers], assignments: {
      'kevin': [testers.id],
      owner.id: [testers.id],
      'sam': [testers.id, leads.id],
      'zoe': [leads.id, testers.id],
      'alex': [testers.id],
    }));
    final circles = Circles.instance..signerOverride = KeysSigner(me);
    addTearDown(() async {
      circles.signerOverride = null;
      await circles.clear();
    });
    final c = circles.join(Circle(seed: 'af' * 32, owner: key, manifest: manifest));
    circles.noteSeen(c, {'kevin': 'Kevin', owner.id: 'Jordan', 'sam': 'Sam', 'zoe': 'Zoe', 'alex': 'Alex', 'nina': 'Nina'});
    await h.shoot(tester, CircleMembersList(seed: c.seed), 'circle-members-highest-role');
    final t = tester.element(find.byType(CircleMembersList)).tokens;
    Color? nameColor(String name) => tester.widget<Text>(find.text(name)).style!.color;
    expect(nameColor('Kevin'), circleAdminInk(t), reason: 'an admin, whatever else they hold');
    expect(nameColor('Jordan'), circleAdminInk(t), reason: 'the owner is listed among the admins');
    expect(nameColor('Sam'), circleHueInk(t, leads.hue), reason: 'the higher role, though given second');
    expect(nameColor('Zoe'), circleHueInk(t, leads.hue));
    expect(nameColor('Alex'), circleHueInk(t, testers.hue), reason: 'one role, as before');
    expect(nameColor('Nina'), isNot(anyOf(circleAdminInk(t), circleHueInk(t, leads.hue), circleHueInk(t, testers.hue))));

    // A plate's lettering takes the same colour.
    await h.shoot(tester, CircleMemberRow(person: const CirclePerson(id: 'kevin', name: 'Kevin', admin: true, here: true, hue: 'amber', nameplate: 'brackets'), onPress: () {}), 'circle-members-highest-role-plate');
    expect(tester.widget<NameTag>(find.byType(NameTag)).textColor, circleAdminInk(tester.element(find.byType(CircleMemberRow)).tokens));
  });

  testWidgets('the Circle roster combines role sections with real call state and searchable status lines', (tester) async {
    final h = await SpaceHarness.load(tester);
    final owner = NetKeys.generate(), me = NetKeys.generate();
    final key = NetCrypto.hex(owner.public);
    final base = CircleManifest(
      owner: key,
      name: 'Night Owls',
      spaces: [CircleSpace.make('Lounge')],
      adminGrants: {
        for (final id in ['maya', 'ella']) id: NetCrypto.hex(NetCrypto.sign(owner, CircleManifest.grantMessage(key, id))),
      },
    );
    const designers = CircleRole(id: 'design', name: 'Designers', hue: 'rose');
    final manifest = base.next(extra: base.withRoles(roles: [designers], assignments: {
      for (final id in ['sam', 'zoe', 'alex']) id: [designers.id],
    }));
    final circles = Circles.instance..signerOverride = KeysSigner(me);
    final c = circles.join(Circle(seed: 'ae' * 32, owner: key, manifest: manifest));
    final channel = c.channels.single;
    final media = FakeMedia()..levels.value = {'maya': .5, 'sam': .8};
    final route = FakeRoute(FakeHub(), me.id);
    final room = HangoutRoom(channel: channel, route: route, name: 'Me', signer: KeysSigner(me), store: MemoryHangoutStore());
    room.present.addAll({
      owner.id: HangoutPerson(owner.id, name: 'Jordan Lee', status: 'Back at 3'),
      'ella': const HangoutPerson('ella', name: 'Ella Brooks', status: 'On a walk'),
      'maya': const HangoutPerson('maya', name: 'Maya Chen', status: 'In the studio'),
      'sam': const HangoutPerson('sam', name: 'Sam Rivera'),
      'zoe': const HangoutPerson('zoe', name: 'Zoe Ellis', status: 'Sketching icons'),
    });
    circles.noteSeen(c, {'alex': 'Alex Kim', 'nina': 'Nina Patel'});
    final s = VoiceSession(channel: channel, route: route, media: media, name: 'Me')
      ..members['maya'] = const VoiceMember('maya')
      ..members['sam'] = const VoiceMember('sam', muted: true);
    final voice = Voice.instance
      ..putHangout(room)
      ..session = s;
    addTearDown(() async {
      voice.session = null;
      voice.putLook(channel.room, []);
      voice.clearHangouts();
      circles.signerOverride = null;
      await circles.clear();
    });
    final aside = CircleMembersAside(seed: c.seed, onClose: () {}, onAddPeople: () {});
    Finder byKey(String key) => find.byKey(ValueKey(key));
    final offline = byKey('circle-member-group-offline');
    Color? nameColor(String name) => tester.widget<Text>(find.text(name)).style!.color;
    for (final theme in ['light', 'dark']) {
      await pumpScreen(tester, h.sheet, aside, AppState()..setTheme(theme), theme: theme, platform: 'desktop', size: const Size(268, 628));
      final t = tester.element(offline).tokens;
      expect(nameColor('Ella Brooks'), circleAdminInk(t));
      expect(nameColor('Jordan Lee'), circleAdminInk(t));
      expect(nameColor('Sam Rivera'), circleHueInk(t, designers.hue));
      expect(nameColor('Alex Kim'), circleHueInk(t, designers.hue));
      expect(find.text('Offline'), findsOneWidget);
      expect(find.descendant(of: offline, matching: find.text('2')), findsOneWidget);
      expect(tester.getTopLeft(offline).dy, greaterThan(tester.getTopLeft(byKey('circle-member-${me.id}')).dy));
      expect(tester.getTopLeft(find.text('Alex Kim')).dy, greaterThan(tester.getTopLeft(offline).dy));
      if (autoUpdateGoldenFiles) {
        await expectLater(find.byType(CircleMembersAside), matchesGoldenFile('shots/circle-members-list-$theme.png'));
      }
      expect(tester.takeException(), isNull);
    }
    expect(find.descendant(of: byKey('members-count'), matching: find.text('8')), findsOneWidget);
    expect(find.text('Owner'), findsNothing);
    expect(find.descendant(of: byKey('circle-member-${owner.id}'), matching: byKey('circle-member-owner')), findsOneWidget);
    expect(tester.getTopLeft(find.text('Jordan Lee')).dy, greaterThan(tester.getTopLeft(find.text('Ella Brooks')).dy));
    expect(find.text('In Lounge'), findsNWidgets(3));
    expect(byKey('circle-member-speaking-maya'), findsOneWidget);
    expect(byKey('circle-member-muted-sam'), findsOneWidget);
    expect(byKey('circle-member-mic-${me.id}'), findsOneWidget);
    final roster = tester.widget<CircleMemberRow>(byKey('circle-member-maya'));
    media.levels.value = {'me': .7};
    await tester.pump();
    expect(byKey('circle-member-mic-maya'), findsOneWidget);
    expect(byKey('circle-member-speaking-${me.id}'), findsOneWidget);
    expect(tester.widget<CircleMemberRow>(byKey('circle-member-maya')), same(roster));

    await tester.tap(find.text('Designers'));
    await settle(tester);
    expect(find.text('Sam Rivera'), findsNothing);
    expect(find.text('Alex Kim'), findsOneWidget);
    await tester.tap(offline);
    await settle(tester);
    expect(find.text('Alex Kim'), findsNothing);
    expect(find.text('Nina Patel'), findsNothing);
    await tester.tap(byKey('members-search'));
    await settle(tester);
    await tester.enterText(find.byType(EditableText), 'designers');
    await settle(tester);
    expect(find.text('Alex Kim'), findsOneWidget);
    expect(find.descendant(of: offline, matching: find.text('1')), findsOneWidget);
    expect(find.text('Nina Patel'), findsNothing);
    await tester.enterText(find.byType(EditableText), 'lounge');
    await settle(tester);
    expect(find.byType(CircleMemberRow), findsNWidgets(3));
    expect(find.text('Sam Rivera'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), 'absent');
    await settle(tester);
    expect(find.text('Nothing found'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(byKey('members-search-field'), findsNothing);
    expect(find.text('Sam Rivera'), findsNothing, reason: 'search does not change the fold state');
    expect(find.text('Alex Kim'), findsNothing);
    await tester.tap(offline);
    await tester.tap(find.text('Designers'));
    await settle(tester);
    voice.session = null;
    voice.putLook(channel.room, ['sam']);
    await tester.pump();
    expect(find.text('In Lounge'), findsOneWidget);
    expect(find.text('In the studio'), findsOneWidget);
    expect(byKey('circle-member-muted-sam'), findsNothing, reason: 'the relay only reports room membership');
    voice.putLook(channel.room, ['sam', 'alex']);
    await tester.pump();
    expect(find.descendant(of: offline, matching: find.text('1')), findsOneWidget);
    expect(tester.getTopLeft(find.text('Alex Kim')).dy, lessThan(tester.getTopLeft(offline).dy));
    expect(nameColor('Alex Kim'), nameColor('Sam Rivera'));
    await pumpScreen(tester, h.sheet, aside, AppState(), size: const Size(200, 700), platform: 'desktop', direction: TextDirection.rtl);
    expect(tester.takeException(), isNull);

    await pumpScreen(tester, h.sheet, aside, AppState(), platform: 'desktop');
    await tester.tap(byKey('members-search'));
    await settle(tester);
    await tester.enterText(find.byType(EditableText), 'Designers');
    await settle(tester);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await settle(tester);
    expect(find.descendant(of: byKey('profile-name'), matching: find.text('Alex Kim')), findsOneWidget);
  });

  testWidgets('each row has a dot for on or away and says what the person says; a press opens them', (tester) async {
    final h = await SpaceHarness.load(tester);
    final pressed = <String>[];
    final rows = Column(children: [
      for (final p in _people) CircleMemberRow(key: ValueKey('circle-member-${p.id}'), person: p, onPress: () => pressed.add(p.id)),
    ]);
    await pumpScreen(tester, h.sheet, rows, AppState());
    expect(find.text('Offline'), findsNothing, reason: 'the section heading already says Offline');
    expect(find.bySemanticsLabel('Kevin Wu, Offline'), findsOneWidget);
    expect(find.byKey(const ValueKey('circle-member-owner')), findsOneWidget);
    expect(find.text('Playing Hades II'), findsOneWidget);
    expect(find.byKey(const ValueKey('circle-member-dot-a1')), findsOneWidget);
    // A little under the share anyone's face wears it (Matt, 2026-12-06: "make them a bit smaller than standard in the
    // member list"), and away a grey disc with no grey outline (2026-12-05: "remove the border from the offline
    // indicator circle").
    final face = tester.getSize(find.byType(CircleMemberFace).first).width;
    expect(tester.getSize(find.byKey(const ValueKey('circle-member-dot-a1'))), Size.square(Avatar.dotInListOn(face)));
    expect(Avatar.dotInListOn(face), lessThan(Avatar.dotOn(face)));
    final away = tester.widget<Container>(find.byKey(const ValueKey('circle-member-dot-m2'))).decoration! as BoxDecoration;
    final ground = tester.element(find.byKey(const ValueKey('circle-member-dot-m2'))).tokens.color('app-paper-2');
    expect(away.color, isNot(ground), reason: 'filled, not a ring');
    expect((away.border! as Border).top.color, ground, reason: 'ringed only in the drawer\'s own ground, as the green one is');
    await tester.tap(find.byKey(const ValueKey('circle-member-t2')));
    expect(pressed, ['t2']);
  });

  testWidgets('a member whose picture this device has is drawn with it, not their initial (GMFB-80)', (tester) async {
    final h = await SpaceHarness.load(tester);
    // A 1x1 PNG.
    const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
    ProfilePictures.instance.keep('m1', png);
    addTearDown(() => ProfilePictures.instance.keep('m1', ''));
    await h.shoot(
      tester,
      Builder(builder: (context) => Column(mainAxisSize: MainAxisSize.min, children: [
            for (final p in const [CirclePerson(id: 'm1', name: 'Ben Ortiz', here: true), CirclePerson(id: 'm2', name: 'Kevin Wu')])
              CircleMemberRow(key: ValueKey('circle-member-${p.id}'), person: p, onPress: () {}),
          ])),
      'circle-members-pictures',
    );
    Finder imageIn(String id) => find.descendant(of: find.byKey(ValueKey('circle-member-$id')), matching: find.byType(Image));
    expect(imageIn('m1'), findsOneWidget, reason: 'Ben\'s kept picture is his face');
    expect(imageIn('m2'), findsNothing, reason: 'Kevin has none here: his initial');
    expect(find.descendant(of: find.byKey(const ValueKey('circle-member-m2')), matching: find.text('K')), findsOneWidget);
  });

  // A friend away from a space, with no picture of theirs kept for it here, is the picture they sent as a friend, as the
  // members list draws them; until 2026-12-03 they were their initial in its chat, its call and its list of who is in
  // voice. Someone who is no friend and has none kept is still their initial.
  testWidgets('a friend away from a space is drawn with the picture they sent, not their initial', (tester) async {
    final h = await SpaceHarness.load(tester);
    const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
    final buddies = Buddies(_KeptBuddies(const [Buddy(username: 'maya', id: 'a', key: 'k', name: 'Maya Chen', picture: png)]));
    await tester.runAsync(buddies.start);
    Buddies.instance = buddies;
    addTearDown(() => Buddies.instance = null);
    final room = h.room();
    await h.shoot(
      tester,
      Column(mainAxisSize: MainAxisSize.min, children: [
        for (final id in ['a', 'c']) SpacePicture(key: ValueKey('space-face-$id'), room: room, id: id, builder: (context, picture) => Text(picture == null ? 'initial' : 'picture')),
      ]),
      'space-friend-picture',
    );
    expect(find.descendant(of: find.byKey(const ValueKey('space-face-a')), matching: find.text('picture')), findsOneWidget, reason: 'Maya, a friend, away: the picture she sent');
    expect(find.descendant(of: find.byKey(const ValueKey('space-face-c')), matching: find.text('initial')), findsOneWidget, reason: 'Riley, no friend, none kept');
  });

  testWidgets('members keep their nameplates with plain names as a fallback', (tester) async {
    final h = await SpaceHarness.load(tester);
    addTearDown(tester.view.reset);
    const people = [
      CirclePerson(id: 'a1', name: 'Maya Chen', admin: true, here: true, hue: 'indigo', status: 'Playing Hades II', nameplate: 'bolt'),
      CirclePerson(id: 't1', name: 'Sam Rivera', here: true, nameplate: 'controller'),
      CirclePerson(id: 'm1', name: 'Ben Ortiz', here: true),
      CirclePerson(id: 'm2', name: 'Kai Wu', nameplate: 'from-a-newer-build'),
    ];
    for (final dark in [false, true]) {
      await h.shoot(
        tester,
        Builder(builder: (context) => Align(
              alignment: Alignment.bottomCenter,
              child: Container(
                margin: const EdgeInsets.all(12),
                padding: const EdgeInsets.all(12),
                color: context.tokens.color('app-paper-2'),
                child: Column(mainAxisSize: MainAxisSize.min, children: [for (final p in people) CircleMemberRow(key: ValueKey('circle-member-${p.id}'), person: p, onPress: () {})]),
              ),
            )),
        'circle-members-nameplates',
        dark: dark,
      );
    }
    expect(find.byKey(const ValueKey('circle-member-plate-a1')), findsOneWidget);
    final plate = find.byKey(const ValueKey('circle-member-plate-a1'));
    final name = find.descendant(of: plate, matching: find.byType(Text));
    expect(tester.widgetList<Text>(name).last.style!.color, circleAdminInk(tester.element(plate).tokens), reason: 'an admin before any other role');
    expect(find.byKey(const ValueKey('circle-member-plate-t1')), findsOneWidget);
    expect(find.byKey(const ValueKey('circle-member-plate-m1')), findsNothing);
    expect(find.byKey(const ValueKey('circle-member-plate-m2')), findsNothing, reason: 'a plate this build hasn\'t got: the name alone');
    expect(find.text('Kai Wu'), findsOneWidget);
    expect(find.byType(NameTag), findsNWidgets(2));
    expect(find.text('Playing Hades II'), findsOneWidget, reason: 'what they say stays under the plate');
  });

  // GMFB-107 (tintin): a Galaxy plate's wings hung over what the person says under their name.
  testWidgets('a winged plate fits the name\'s line, its wings and all, over what they say', (tester) async {
    final h = await SpaceHarness.load(tester);
    addTearDown(tester.view.reset);
    final people = [
      CirclePerson(id: 'o', name: 'Matt', owner: true, here: true, status: 'Chirp Music', nameplate: galaxyId(galaxyTop, GalaxyWings.prismatic, GalaxyFrame.uplink)),
      CirclePerson(id: 'a1', name: 'Maya Chen', here: true, status: 'Playing Hades II', nameplate: galaxyId(galaxyTop, GalaxyWings.moonfae, GalaxyFrame.filigree)),
      const CirclePerson(id: 'm1', name: 'Ben Ortiz', here: true, status: 'Out climbing'),
    ];
    await h.shoot(
      tester,
      Builder(builder: (context) => Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              width: 272,
              margin: const EdgeInsets.all(12),
              padding: const EdgeInsets.all(12),
              color: context.tokens.color('app-paper-2'),
              child: Column(mainAxisSize: MainAxisSize.min, children: [for (final p in people) CircleMemberRow(key: ValueKey('circle-member-${p.id}'), person: p, onPress: () {})]),
            ),
          )),
      'circle-members-galaxy',
      dark: true,
      dir: '../build/members',
    );
    for (final (id, says) in [('o', 'Chirp Music'), ('a1', 'Playing Hades II')]) {
      final plate = tester.getRect(find.byKey(ValueKey('circle-member-plate-$id')));
      expect(plate.height, lessThanOrEqualTo(CircleMemberRow.plateLine + 0.5), reason: 'the plate\'s box held to its line');
      expect(tester.getRect(find.text(says)).top, greaterThanOrEqualTo(plate.bottom - 0.5), reason: 'what they say under it');
    }
    expect(tester.takeException(), isNull);
  });

  // Matt, 2026-12-04: "on some nameplates they're comically large please unify them all to be small". A plate with
  // nothing round it (brackets, a line under the name) was blown up to fill the whole line, twice a plain name's size.
  testWidgets('a plate is only ever made smaller to fit its line, never larger than a name alone', (tester) async {
    final h = await SpaceHarness.load(tester);
    addTearDown(tester.view.reset);
    final people = [
      const CirclePerson(id: 'd', name: 'david', here: true, status: 'learning about local ai models'),
      const CirclePerson(id: 'k', name: 'kevin', here: true, status: 'Playing wallpaper_engine', nameplate: 'brackets'),
      const CirclePerson(id: 's', name: 'fluffyvee', here: true, status: 'Out climbing', nameplate: 'squiggle'),
      CirclePerson(id: 'g', name: 'Matt', here: true, status: 'Chirp Music', nameplate: galaxyId(galaxyTop, GalaxyWings.prismatic, GalaxyFrame.uplink)),
    ];
    await h.shoot(
      tester,
      Align(child: SizedBox(width: 272, child: Column(mainAxisSize: MainAxisSize.min, children: [for (final p in people) CircleMemberRow(person: p, onPress: () {})]))),
      'circle-members-plate-sizes',
      dark: true,
      dir: '../build/members',
    );
    final plain = tester.getRect(find.text('david')).height;
    for (final id in ['k', 's']) {
      expect(tester.getRect(find.byKey(ValueKey('circle-member-plate-$id'))).height, lessThanOrEqualTo(plain), reason: 'no taller than a name alone');
    }
    // A plate with nothing round it sits as close over what they say as a name alone does.
    double gap(String name, String says) => tester.getRect(find.text(says)).top - tester.getRect(find.text(name)).bottom;
    expect(gap('kevin', 'Playing wallpaper_engine'), lessThanOrEqualTo(gap('david', 'learning about local ai models') + 0.5));
    expect(tester.getRect(find.byKey(const ValueKey('circle-member-plate-g'))).height, lessThanOrEqualTo(CircleMemberRow.plateLine + 0.5));
    expect(tester.takeException(), isNull);
  });
}
