// Blends, spaces that two circles share (lib/ui/circles/blend_ui.dart): inviting by link or QR code, accepting,
// leaving, and what an owner, an admin and a guest may each do.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/ui/common/boned.dart';
import 'package:ghost_messaging/ui/circles/blend_invite.dart';
import 'package:ghost_messaging/ui/circles/blend_ui.dart';
import 'package:ghost_messaging/ui/circles/circle_invite_card.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:glacier/glacier.dart' show GlacierSwitch, TokenSheet;
import 'package:ghost_messaging/voice/space_facts.dart';

import '../../support/circle_records.dart';
import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';
import '../../support/space_store.dart';
import '../../support/open_space_fakes.dart' show FakeHub, FakeRoute;

void main() {
  final circles = Circles.instance;
  late Circle host, guest;
  late String seed;
  late BlendInvite invite;
  Finder key(String id) => find.byKey(ValueKey(id));

  Future<void> setupPair(WidgetTester tester) async {
    ListPhone(const []).install();
    BlendKeys.app.clear();
    circles.signerOverride = KeysSigner(NetKeys.generate());
    addTearDown(() async {
      await circles.clear();
      circles.signerOverride = null;
      BlendKeys.app.clear();
    });
    await tester.runAsync(() async {
      host = (await circles.make(name: 'Owls', spaces: [CircleSpace.make('Lounge')]))!;
      seed = host.spaces.single.seed;
      guest = (await circles.make(name: 'Comets'))!;
      expect(await circles.blends.enable(host, seed), isTrue);
      invite = (await circles.blends.invite(circles.bySeed(host.seed)!, seed))!;
      host = circles.bySeed(host.seed)!;
    });
  }

  Future<void> show(WidgetTester tester, Widget child) async {
    await pumpScreen(tester, await loadSheet(tester), SingleChildScrollView(child: child), AppState(), size: const Size(420, 1100));
  }

  testWidgets('only the owner can end a blend or recall an outstanding invitation', (tester) async {
    await setupPair(tester);
    final space = host.space(seed)!;
    final pending = space.blendHost!.waiting.single;
    await show(tester, BlendSection(circle: host, space: space));
    expect(find.text('Host'), findsOneWidget);
    expect(key('blend-invite'), findsOneWidget);
    await tester.tap(key('blend-circle-${pending.id}'));
    await settle(tester);
    expect(find.text('Call it back'), findsOneWidget);
    await tester.tap(find.text('Call it back'));
    await settle(tester);
    expect(circles.bySeed(host.seed)!.space(seed)!.blendHost!.waiting, isEmpty);
    expect(circles.blends.inviteOf(seed, pending.id), isNull);

    final latest = circles.bySeed(host.seed)!;
    circles.signerOverride = KeysSigner(NetKeys.generate());
    await show(tester, BlendSection(circle: latest, space: latest.space(seed)!));
    final toggle = tester.widget<GlacierSwitch>(find.byType(GlacierSwitch));
    expect(toggle.checked, isTrue);
    expect(toggle.disabled, isTrue);
    expect(key('blend-invite'), findsNothing);
  });

  testWidgets('pasted invites show errors and host details before adding a shared space', (tester) async {
    await setupPair(tester);
    var joined = 0;
    await show(tester, JoinBlendSection(circle: guest, section: '  Social  ', onJoined: () => joined++));
    final input = find.descendant(of: key('join-blend-code'), matching: find.byType(EditableText));
    await tester.enterText(input, 'unrelated');
    await settle(tester);
    expect(find.text("That isn't a blend invite."), findsOneWidget);
    expect(key('join-blend-add'), findsNothing);
    await tester.enterText(input, invite.link);
    await settle(tester);
    expect(find.textContaining('hosted by Owls'), findsOneWidget);
    expect(find.text('Lounge'), findsOneWidget);
    expect(circles.bySeed(guest.seed)!.space(seed), isNull);
    await tester.tap(key('join-blend-add'));
    // A device in both circles also reconciles the host's roster. Let the
    // real signing futures complete and the widget process the result.
    for (var i = 0; i < 100 && joined == 0; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await settle(tester);
    expect(joined, 1);
    final current = circles.bySeed(guest.seed)!;
    final space = current.space(seed)!;
    expect(space.section, 'Social');
    expect(space.blendGuest!.hostName, 'Owls');
    await show(tester, BlendSection(circle: current, space: space));
    expect(key('blend-host'), findsOneWidget);
    expect(key('blend-on'), findsNothing);
    await tester.tap(key('blend-leave'));
    await settle(tester);
    expect(find.text('Take Comets out of Lounge?'), findsOneWidget);
    expect(circles.bySeed(guest.seed)!.space(seed), isNotNull);
  });

  group('blend membership actions', () {
    Future<void> join(WidgetTester tester) async {
      await setupPair(tester);
      expect(await tester.runAsync(() => circles.blends.accept(guest, invite)), isTrue);
      host = circles.bySeed(host.seed)!;
      guest = circles.bySeed(guest.seed)!;
      expect(host.space(seed)!.blendHost!.joined.single.id, invite.id);
      circles.blends.speakFrom(host, seed);
    }

    Future<void> press(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await settle(tester);
      await tester.tap(finder);
      await settle(tester);
    }

    Future<void> waitFor(WidgetTester tester, bool Function() done) async {
      for (var i = 0; i < 120 && !done(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await settle(tester);
      expect(done(), isTrue);
    }

    testWidgets('a host can turn blending off and reopen it without stale invites', (tester) async {
      await setupPair(tester);
      await show(tester, BlendSection(circle: host, space: host.space(seed)!));
      await press(tester, find.byType(GlacierSwitch));
      expect(circles.blends.hostOf(seed), isNotNull);
      await press(tester, find.text('End the blend'));
      await waitFor(tester, () => circles.blends.hostOf(seed) == null);
      final now = circles.bySeed(host.seed)!;
      await show(tester, BlendSection(circle: now, space: now.space(seed)!));
      expect(tester.widget<GlacierSwitch>(find.byType(GlacierSwitch)).checked, isFalse);
      await press(tester, find.byType(GlacierSwitch));
      await waitFor(tester, () => circles.blends.hostOf(seed) != null);
      expect(circles.blends.hostOf(seed)!.host.waiting, isEmpty);
    });

    testWidgets('the active circle can be changed from the composer or the members drawer', (tester) async {
      final h = await SpaceHarness.load(tester);
      await join(tester);
      final channel = host.channelOf(host.space(seed)!);
      final room = h.room(of: channel)..facts = () => factsFrom(circles, channel);
      await show(tester, BlendWritingAs(room: room));
      final base = tester.element(find.byType(BlendWritingAs));
      expect(find.text('Owls'), findsOneWidget);
      await press(tester, key('blend-writing-as'));
      await press(tester, find.text('Comets'));
      expect(circles.blends.speaksFrom(seed)!.seed, guest.seed);
      showBlendDrawer(base, channel);
      await settle(tester);
      expect(key('blend-drawer-circle-${invite.id}'), findsOneWidget);
      await press(tester, key('blend-drawer-as'));
      await press(tester, find.text('Owls').last);
      expect(circles.blends.speaksFrom(seed)!.seed, host.seed);
    });

    testWidgets('guest leaves from the drawer after confirmation and the host keeps the chat', (tester) async {
      await join(tester);
      final channel = host.channelOf(host.space(seed)!);
      await show(tester, const SizedBox(key: ValueKey('entry')));
      final base = tester.element(key('entry'));
      showBlendDrawer(base, channel);
      await settle(tester);
      await press(tester, key('blend-drawer-leave-${guest.seed}'));
      expect(circles.bySeed(guest.seed)!.space(seed), isNotNull);
      await press(tester, find.text('Leave the blend'));
      await waitFor(tester, () => circles.bySeed(guest.seed)!.space(seed) == null);
      expect(circles.bySeed(host.seed)!.space(seed), isNotNull);
    });

    testWidgets('the guest removes a disconnected blend after the host takes it out', (tester) async {
      await join(tester);
      final channel = guest.channelOf(guest.space(seed)!);
      circles.blends.speakFrom(guest, seed);
      await show(tester, BlendSection(circle: host, space: host.space(seed)!));
      await press(tester, key('blend-circle-${invite.id}'));
      await press(tester, find.text('Take Comets out'));
      await waitFor(tester, () => circles.blends.hostOf(seed)!.host.joined.isEmpty);
      expect(circles.bySeed(guest.seed)!.space(seed), isNotNull);
      await show(tester, BlendOutFoot(channel: channel));
      await press(tester, key('blend-out-remove'));
      await waitFor(tester, () => circles.bySeed(guest.seed)!.space(seed) == null);
    });

    testWidgets('the host adds its own second circle without sharing the pending link', (tester) async {
      await setupPair(tester);
      final channel = host.channelOf(host.space(seed)!);
      await show(tester, const SizedBox(key: ValueKey('entry')));
      showBlendAdd(tester.element(key('entry')), channel);
      await settle(tester);
      expect(find.text('Add people to Owls'), findsOneWidget);
      await press(tester, find.text('Invite a circle'));
      await press(tester, key('invite-circle-own-${guest.seed}'));
      await waitFor(tester, () => circles.bySeed(guest.seed)!.space(seed) != null);
      expect(circles.blends.hostOf(seed)!.host.waiting.single.id, invite.id);
      expect(find.text('In the blend'), findsOneWidget);
    });

    testWidgets('a pending link can be shown as a QR code, copied and recalled', (tester) async {
      await setupPair(tester);
      final phone = ListPhone(const [])..install();
      await show(tester, InviteCircleList(circle: host.seed, seed: seed, circles: circles));
      final waiting = key('invite-circle-waiting-${invite.id}');
      await press(tester, waiting);
      await press(tester, find.text('Show the link'));
      expect(find.bySemanticsLabel('The invite link, as a QR code'), findsOneWidget);
      await press(tester, find.text('Copy an invite link').last);
      expect(phone.copied.single, invite.link);
      await press(tester, waiting);
      await press(tester, find.text('Call it back'));
      await waitFor(tester, () => circles.blends.hostOf(seed)!.host.waiting.isEmpty);
      expect(waiting, findsNothing);
    });

    testWidgets('a waiting invite\'s menu takes the place of the drawer it was pressed in', (tester) async {
      await setupPair(tester);
      ListPhone(const []).install();
      await show(tester, const SizedBox(key: ValueKey('entry')));
      showInviteCircle(tester.element(key('entry')), host, seed, circles: circles);
      await settle(tester);
      await press(tester, key('invite-circle-waiting-${invite.id}'));
      expect(find.byType(InviteCircleList), findsNothing);
      await press(tester, find.text('Show the link'));
      expect(find.bySemanticsLabel('The invite link, as a QR code'), findsOneWidget);
    });

    testWidgets('a new QR code and copied link use the same invitation', (tester) async {
      await setupPair(tester);
      final phone = ListPhone(const [])..install();
      final channel = host.channelOf(host.space(seed)!);
      await show(tester, const SizedBox(key: ValueKey('entry')));
      showBlendDrawer(tester.element(key('entry')), channel);
      await settle(tester);
      await press(tester, key('blend-drawer-invite'));
      await press(tester, key('invite-circle-qr'));
      await waitFor(tester, () => key('invite-circle-qr-code').evaluate().isNotEmpty);
      await press(tester, key('invite-circle-copy'));
      expect(circles.blends.hostOf(seed)!.host.waiting, hasLength(2));
      final copied = BlendInvite.parse(phone.copied.single)!;
      expect(copied.id, isNot(invite.id));
      expect(circles.blends.inviteOf(seed, copied.id)!.link, phone.copied.single);
      await press(tester, key('invite-circle-qr'));
      expect(key('invite-circle-qr-code'), findsNothing);
    });

    testWidgets('a received invite can be deferred, reopened, and dismissed without accepting it', (tester) async {
      await setupPair(tester);
      await show(tester, const SizedBox(key: ValueKey('entry')));
      final base = tester.element(key('entry'));
      expect(openBlendInvite(base, 'not an invite'), isFalse);
      expect(openBlendInvite(base, invite.link, from: 'Maya'), isTrue);
      await settle(tester);
      expect(find.textContaining('Maya invited'), findsOneWidget);
      expect(key('blend-offer-circle-${guest.seed}'), findsOneWidget);
      await press(tester, key('blend-offer-later'));
      expect(circles.blends.offerOf(invite.id)!.later, isTrue);
      showBlendOffer(base, circles.blends.offerOf(invite.id)!);
      await settle(tester);
      await press(tester, key('blend-offer-dismiss'));
      expect(circles.blends.offerOf(invite.id), isNull);
      expect(circles.bySeed(guest.seed)!.space(seed), isNull);
    });

    testWidgets('a received invite adds the chosen circle once and clears the offer', (tester) async {
      await setupPair(tester);
      await show(tester, const SizedBox(key: ValueKey('entry')));
      final base = tester.element(key('entry'));
      expect(openBlendInvite(base, invite.link), isTrue);
      await settle(tester);
      await press(tester, key('blend-offer-circle-${guest.seed}'));
      await waitFor(tester, () => circles.bySeed(guest.seed)!.space(seed) != null);
      expect(circles.blends.offerOf(invite.id), isNull);
      expect(openBlendInvite(base, invite.link), isTrue);
      await settle(tester);
      expect(key('blend-offer-what'), findsNothing);
      expect(circles.bySeed(guest.seed)!.space(seed)!.blendGuest!.id, invite.id);
    });
  });

  testWidgets('a new blend invite banner opens the circles list, defers, or opens a choice directly', (tester) async {
    await setupPair(tester);
    final blends = circles.blends;
    Future<void> offer() async {
      expect((await blends.offer(invite.link, from: 'Maya')), isNotNull);
      await settle(tester);
      expect(key('blend-offer-banner-${invite.id}'), findsOneWidget);
    }

    await show(tester, CircleInviteBanner(circles: circles));
    await offer();
    await tester.tap(key('blend-offer-banner-open'));
    await settle(tester);
    expect(blends.offerNow, isNull);
    expect(blends.offerOf(invite.id)!.later, isFalse);
    await offer();
    await tester.tap(key('blend-offer-banner-later'));
    await settle(tester);
    expect(blends.offerOf(invite.id)!.later, isTrue);
    await offer();
    await tester.tap(key('blend-offer-banner-choose'));
    await settle(tester);
    expect(blends.offerNow, isNull);
    expect(key('blend-offer-circle-${guest.seed}'), findsOneWidget);
  });

  testWidgets('deferred blend invitations can be reviewed from either list and dismissed', (tester) async {
    await setupPair(tester);
    final blends = circles.blends;
    expect((await blends.offer(invite.link, from: 'Maya')), isNotNull);
    await show(
      tester,
      ListenableBuilder(
        listenable: circles,
        builder: (context, _) => Column(children: circleInviteRows(context, const [], circles: circles, circlesFollow: true)),
      ),
    );
    final id = invite.id;
    await tester.tap(key('blend-offer-choose-$id'));
    await settle(tester);
    expect(blends.offerNow, isNull);
    await tester.tap(key('blend-offer-later'));
    await settle(tester);
    expect(key('blend-offer-row-$id'), findsOneWidget);
    await tester.tap(key('blend-offer-row-choose-$id'));
    await settle(tester);
    expect(key('blend-offer-what'), findsOneWidget);
    await tester.tap(key('blend-offer-later'));
    await settle(tester);
    await tester.tap(key('blend-offer-dismiss-$id'));
    await settle(tester);
    expect(blends.offerOf(id), isNull);
    expect(key('circle-invites-heading'), findsNothing);
  });

  testWidgets('a member without access can pass the invitation on to an admin', (tester) async {
    await setupPair(tester);
    circles.signerOverride = KeysSigner(NetKeys.generate());
    final phone = ListPhone(const [])..install();
    await show(tester, const SizedBox(key: ValueKey('entry')));
    expect(openBlendInvite(tester.element(key('entry')), invite.link), isTrue);
    await settle(tester);
    await tester.tap(key('blend-offer-pass-on'));
    await settle(tester);
    expect(phone.copied.single, invite.link);
    expect(circles.bySeed(guest.seed)!.space(seed), isNull);
    await tester.pump(const Duration(seconds: 6));
  });

  group('shared space surfaces', () {
    final v = Voice.instance;
    Future<void> bevel(WidgetTester tester, Widget page) async {
      final sheet = await loadSheet(tester);
      final tokens = TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]);
      await pumpScreen(tester, tokens, SingleChildScrollView(child: page), AppState(), size: const Size(540, 1150));
    }

    testWidgets('a missing blend key keeps chat available and explains why a message waits', (tester) async {
      final h = await SpaceHarness.load(tester);
      await setupPair(tester);
      final channel = host.channelOf(host.space(seed)!);
      final room = h.room(of: channel);
      v.putHangout(room);
      addTearDown(room.close);
      addTearDown(v.clearHangouts);
      BlendKeys.app.clear();
      expect(room.waitingForKey, isTrue);
      await pumpScreen(tester, h.sheet, HangoutScreen(channel: channel), AppState(), size: const Size(930, 1100));
      expect(find.textContaining('Waiting for the blend'), findsOneWidget);
      expect(find.byType(HangoutChat), findsOneWidget);
      await tester.tap(key('blend-strip'));
      await settle(tester);
      expect(key('invite-circle-intro'), findsOneWidget);
    });

    testWidgets('while history loads the compact member count remains an accessible drawer button', (tester) async {
      final h = await SpaceHarness.load(tester);
      await setupPair(tester);
      final channel = host.channelOf(host.space(seed)!);
      final hub = FakeHub(), room = HangoutRoom(channel: channel, route: FakeRoute(hub, 'a' * 32), name: 'Me', store: MemoryHangoutStore());
      v.putHangout(room);
      addTearDown(room.close);
      addTearDown(v.clearHangouts);
      // Somebody is there who has yet to say what was said.
      unawaited(FakeRoute(hub, 'b' * 32).join(room.hubRoom, ''));
      unawaited(room.open());
      await tester.pump();
      expect(circles.loadingPeople(host), isTrue);
      await pumpScreen(tester, h.sheet, HangoutStage(channel: channel), AppState(), size: const Size(485, 950));
      final members = key('space-members');
      expect(find.descendant(of: members, matching: find.byType(Boned)), findsOneWidget);
      await tester.tap(members);
      await settle(tester);
      expect(find.byType(SpaceMembers), findsOneWidget);
    });

    testWidgets('the drawer counts present people and groups unknown affiliations separately', (tester) async {
      final h = await SpaceHarness.load(tester);
      await setupPair(tester);
      expect(await tester.runAsync(() => circles.blends.accept(guest, invite)), isTrue);
      host = circles.bySeed(host.seed)!;
      guest = circles.bySeed(guest.seed)!;
      final channel = host.channelOf(host.space(seed)!);
      final guestTag = circles.blends.tagFor(guest.channelOf(guest.space(seed)!))!;
      final room = h.room(of: channel)..facts = () => factsFrom(circles, channel);
      v.putHangout(room);
      addTearDown(room.close);
      addTearDown(v.clearHangouts);
      await room.greets(HangoutPerson('a', circle: guestTag));
      await room.greets(const HangoutPerson('b', circle: BlendTag(id: 'old', name: 'Retired')));
      final groups = blendPeopleByCircle(room, [room.me, 'a', 'b', 'unknown', 'also-mine'], mine: {'also-mine'});
      expect(groups.map((g) => g.tag?.name), ['Owls', 'Comets', 'Retired', null]);
      expect(groups.first.ids, [room.me, 'also-mine']);
      expect(groups.last.ids, ['unknown']);
      expect(blendHereByCircle(room), {blendHostId: 1, guestTag.id: 1, 'old': 1});
      expect(shownTag(seed, BlendTag(id: guestTag.id, name: 'Old guest name'))!.name, 'Comets');
      await bevel(tester, BlendDrawerList(channel: channel));
      expect(key('blend-drawer-circle-${guestTag.id}'), findsOneWidget);
      expect(find.text('Comets'), findsWidgets);
    });

    testWidgets('an invite drawer without manage access stays read only and reports a closed blend', (tester) async {
      await setupPair(tester);
      final channel = host.channelOf(host.space(seed)!);
      circles.signerOverride = KeysSigner(NetKeys.generate());
      expect(BlendStrip.shownFor(channel), isFalse);
      await show(tester, InviteCircleList(circle: host.seed, seed: seed, circles: circles));
      expect(find.textContaining('Only people who can manage'), findsOneWidget);
      showBlendAdd(tester.element(find.byType(InviteCircleList)), channel);
      await settle(tester);
      expect(find.text('People come into a blend with their circle.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      await show(tester, InviteCircleList(circle: guest.seed, seed: seed, circles: circles));
      expect(find.text('This space is no longer open to blend.'), findsOneWidget);
    });

    testWidgets('beveled links allow review even on a device with no circles', (tester) async {
      await setupPair(tester);
      await circles.clear();
      await bevel(tester, BlendLinkCard(link: invite.link));
      await tester.tap(key('blend-link-card-open'));
      await settle(tester);
      expect(key('blend-offer-no-circle'), findsOneWidget);
      await tester.tap(key('blend-offer-later'));
      await settle(tester);
      expect(circles.blends.offerOf(invite.id)!.later, isTrue);
    });

    testWidgets('beveled invitations switch between banners, active cards and waiting rows', (tester) async {
      await setupPair(tester);
      final other = (await Circles.forTest(signer: KeysSigner(NetKeys.generate())).make(name: 'Moths'))!;
      final offer = (await circles.blends.offer(invite.link, from: 'Sam'))!;
      await bevel(tester, CircleInviteBanner(circles: circles));
      expect(key('blend-offer-banner-${offer.id}'), findsOneWidget);
      await tester.tap(key('blend-offer-banner-open'));
      await settle(tester);
      final friend = (await circles.offer(other, from: 'Maya'))!;
      await bevel(tester, CircleInviteBanner(circles: circles));
      expect(key('circle-invite-banner-${friend.seed}'), findsOneWidget);
      await tester.tap(key('circle-invite-banner-open'));
      await settle(tester);
      await bevel(
        tester,
        ListenableBuilder(
          listenable: circles,
          builder: (context, _) => Column(children: circleInviteRows(context, circles.invites, circles: circles)),
        ),
      );
      expect(key('circle-invite-card-${friend.seed}'), findsOneWidget);
      await tester.tap(key('circle-invite-later-${friend.seed}'));
      await settle(tester);
      await tester.tap(key('blend-offer-later-${offer.id}'));
      await settle(tester);
      expect(key('circle-invite-row-${friend.seed}'), findsOneWidget);
      expect(key('blend-offer-row-${offer.id}'), findsOneWidget);
    });
  });
}
