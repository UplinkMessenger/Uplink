import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/invite_word.dart';
import 'package:ghost_messaging/invites/invite_relay.dart' show InviteRelayError;
import 'package:ghost_messaging/kit/graphite.dart';
import 'package:uplink_crypto/crypto.dart' show NetKeys, NetCrypto;
import 'package:ghost_messaging/net/hub_carrier.dart' show RoomEvent, KeysSigner;
import 'package:ghost_messaging/sms.dart' show Person;
import 'package:ghost_messaging/ui/circles/alpha_invite.dart';
import 'package:ghost_messaging/ui/circles/arrange_spaces.dart';
import 'package:ghost_messaging/ui/circles/blend_ui.dart';
import 'package:ghost_messaging/ui/circles/circle_dock.dart';
import 'package:ghost_messaging/ui/circles/circle_invite_card.dart';
import 'package:ghost_messaging/ui/circles/circle_list.dart';
import 'package:ghost_messaging/ui/circles/circle_screen.dart';
import 'package:ghost_messaging/ui/circles/circle_settings.dart';
import 'package:ghost_messaging/ui/circles/circle_view.dart';
import 'package:ghost_messaging/ui/circles/members_drawer.dart';
import 'package:ghost_messaging/ui/circles/new_circle.dart';
import 'package:ghost_messaging/ui/common/common.dart' show GhostPage, IconTap;
import 'package:ghost_messaging/ui/chat/composer_box.dart';
import 'package:ghost_messaging/ui/people/contacts.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/people/invite_people.dart';
import 'package:ghost_messaging/ui/shell/nav_bar.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/settings/settings.dart' show SettingsScreen;
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/shell/split_handle.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice, SpaceThreadEntry;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart' show SpaceKind, VoiceChannel, VoiceRoute;
import 'package:glacier/glacier.dart' show GlacierContext;

import '../../support/circle_records.dart';
import '../../support/list_harness.dart';
import '../../support/space_store.dart';
import '../../support/relay_words.dart';

/// The dock inside a circle, its members in a drawer with Add
/// people at its top ("the member list should show up as a drawer like the add user, it should include a button to
/// switch to add user at the top"), and the room under the composer matching the room under the dock ("the space below
/// the navbar and the space below the composer input should be the same").
Future<void> _fonts() async {
  final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
  await loader.load();
}

final _circle = Circle(
  seed: '7' * 64,
  owner: '',
  manifest: CircleManifest(owner: '', version: 1, name: 'Night Owls', hue: 'indigo', icon: 'sparkles', spaces: [
    CircleSpace(seed: '7a' * 32, name: 'General', kind: SpaceKind.text),
    CircleSpace(seed: '7b' * 32, name: 'Lounge', order: 1),
  ]),
);

Finder _ring(String id) => find.byKey(ValueKey('nav-$id'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_fonts);
  // An invite word's slow key made in place: a widget test's clock is its own, and another isolate's answer would wait on it.
  setUp(() => ListPhone([ListPhone.conversation(1, '+15551230001', 'See you at 7', name: 'Maya Chen')]).install());
  tearDown(() async {
    await Circles.instance.clear();
  });

  for (final (name, size) in [('a phone', const Size(412, 892)), ('a wide window', const Size(900, 832))]) {
    testWidgets('on $name the dock is the circle\'s while it is open, and Home takes it back to the main layout', (tester) async {
      await Circles.instance.join(_circle);
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const AppShell(), AppState()..set(NavStyle.pref, NavStyle.classic.name), size: size);
      void checkClearance(int count) {
        final element = tester.element(find.byType(NavPill));
        final pill = element.widget as NavPill;
        expect(pill.items, hasLength(count));
        final t = element.tokens;
        expect(AppShell.pillRoom(element), pill.upright ? NavPill.railHeight(t, count) : NavPill.clearance(t));
      }
      expect(_ring('messages'), findsOneWidget);
      expect(_ring('home'), findsNothing);
      checkClearance(5);

      AppShellState.live!.openCircle(_circle);
      await settle(tester);
      // The circle's rings, and none of the app's: Home, its spaces, its members, its settings. Not its owner here, so
      // no New space.
      for (final id in ['home', 'circle-spaces', 'circle-members', 'circle-settings']) {
        expect(_ring(id), findsOneWidget, reason: id);
      }
      for (final id in ['new', 'messages', 'contacts', 'archive', 'settings', 'circle-new']) {
        expect(_ring(id), findsNothing, reason: id);
      }
      checkClearance(4);

      await tester.tap(_ring('home'));
      await settle(tester);
      expect(AppShellState.live!.circleOpen, isFalse);
      expect(_ring('home'), findsNothing);
      expect(_ring('messages'), findsOneWidget);
      checkClearance(5);
      expect(find.text('Lounge'), findsNothing, reason: 'the circle\'s list is gone from the list\'s place');
      expect(tester.takeException(), isNull);
    });
  }

  // Matt, 2026-11-18: "make the settings button in circles dock open the global app settings, to manage settings in a
  // given circle we shoould click the circle name and chevron in the top of the sidebar and replace "about this circle"
  // with "Circle Settings"".
  testWidgets('the dock\'s Settings is the app\'s; the circle\'s are in its menu, over the whole window', (tester) async {
    await Circles.instance.join(_circle);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const AppShell(), AppState()..set(NavStyle.pref, NavStyle.classic.name), size: const Size(900, 832));
    AppShellState.live!.openCircle(_circle);
    await settle(tester);
    await tester.tap(_ring('circle-settings'));
    await settle(tester);
    expect(find.byType(SettingsScreen), findsOneWidget, reason: 'the app\'s own Settings');
    expect(find.byType(CircleSettingsPage), findsNothing);
    // Its back arrow takes it away, back to the circle.
    await tester.tap(find.descendant(of: find.byType(SettingsScreen), matching: find.byWidgetPredicate((w) => w is IconTap && w.label == 'Back')).first);
    await settle(tester);
    expect(find.byType(SettingsScreen), findsNothing);
    expect(AppShellState.live!.circleOpen, isTrue);
    AppShellState.live!.home();
    await settle(tester);
    AppShellState.live!.openCircle(_circle);
    await settle(tester);
    showCircleMenu(tester.element(find.byType(AppShell)), _circle);
    await settle(tester);
    expect(find.text('About this circle'), findsNothing);
    await tester.tap(find.text('Circle settings'));
    await settle(tester);
    // Over the whole window, its sidebar beside the section.
    expect(find.byType(CircleSettingsPage), findsOneWidget);
    expect(find.byKey(const ValueKey('circle-settings-sidebar')), findsOneWidget);
    expect(tester.getRect(find.byType(CircleSettingsPage)).width, 900, reason: 'the whole window, not the pane');
    // A member is shown only what they may change (GMFB-120): not Roles; Leave circle always.
    expect(find.byKey(const ValueKey('circle-settings-tab-roles')), findsNothing);
    expect(find.byKey(const ValueKey('circle-leave')), findsOneWidget);
    // Closed, the circle is as it was.
    await tester.tap(find.byKey(const ValueKey('circle-settings-close')));
    await settle(tester);
    expect(find.byType(CircleSettingsPage), findsNothing);
    expect(AppShellState.live!.circleOpen, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the header holds only Add people, and the dock leads with Home, Invite in the face\'s room', (tester) async {
    await Circles.instance.join(_circle);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const AppShell(), AppState()..set(NavStyle.pref, NavStyle.classic.name));
    AppShellState.live!.openCircle(_circle);
    await settle(tester);
    expect(find.byKey(const ValueKey('circle-invite')), findsNothing, reason: 'Add people is in the Members drawer');
    expect(find.byKey(const ValueKey('circle-header-settings')), findsNothing, reason: 'the dock has Settings');
    expect(find.byKey(const ValueKey('nav-head')), findsNothing, reason: 'no face at the dock\'s head');
    final items = tester.widget<NavPill>(find.byKey(const ValueKey('circle-dock'))).items;
    expect([for (final i in items) i.id].first, CircleDock.home);
    expect([for (final i in items) i.id], isNot(contains(CircleDock.invite)));
  });

  testWidgets('from a circle, Home then a ring of the app\'s dock: that place in the main layout, nothing of the circle\'s', (tester) async {
    await Circles.instance.join(_circle);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const AppShell(), AppState()..set(NavStyle.pref, NavStyle.classic.name), size: const Size(900, 832));
    final shell = AppShellState.live!;
    // A space of the circle open beside its list, then Home and Contacts: the contacts in the pane, nothing of the
    // circle's anywhere.
    shell.openCircle(_circle);
    await settle(tester);
    expect(find.text('Lounge'), findsWidgets);
    await tester.tap(_ring('home'));
    await settle(tester);
    await tester.tap(_ring('contacts'));
    await settle(tester);
    expect(find.byType(ContactsScreen), findsOneWidget);
    expect(shell.circleOpen, isFalse);
    expect(find.text('Lounge'), findsNothing);
  });

  // Matt, 2026-11-23: "add a \"mark as read\" to the context menu for circles".
  testWidgets('a circle\'s menu has Mark as read: every space in it is read, and its unread count is gone', (tester) async {
    await Circles.instance.join(_circle);
    final mine = NetKeys.generate();
    final now = DateTime.now().millisecondsSinceEpoch;
    final v = Voice.instance;
    v.clearRead();
    for (final (i, c) in _circle.channels.indexed) {
      final store = MemoryHangoutStore()
        ..keepRoster(c.chatRoom, Roster.first(c.owner, kind: SpaceKind.text))
        ..keepMessages(c.chatRoom, [HangoutMessage(id: 'm$i', from: 'a', name: 'Maya Chen', text: 'Anyone up?', at: now - 60000 + i)]);
      v.putHangout(HangoutRoom(channel: c, route: _NoRoute(mine.id), name: 'Me', signer: KeysSigner(mine), store: store));
    }
    addTearDown(() {
      v.clearHangouts();
      v.clearRead();
    });
    await tester.pump();
    expect(Circles.instance.unread(_circle), 2, reason: 'one in each of its two spaces');
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const AppShell(), AppState(), size: const Size(900, 832));
    showCircleMenu(tester.element(find.byType(AppShell)), _circle);
    await settle(tester);
    await tester.tap(find.text('Mark as read'));
    await settle(tester);
    expect(Circles.instance.unread(_circle), 0);
    for (final c in _circle.channels) {
      expect(v.unreadIn(c), 0);
    }
    expect(tester.takeException(), isNull);
  });

  // A Galaxy Z Fold 8 opened
  // out (2448 by 1848 at 420 dpi: 933 by 704) has the list and the chat side by side but no room for the members as a
  // third column: they are behind the members button and open over the page, as on a phone.
  for (final (name, size, shot) in [
    ('a phone', const Size(412, 892), 'phone'),
    ('a Galaxy Z Fold 8 opened out, on its side', const Size(933, 704), 'fold'),
    ('a Galaxy Z Fold 8 opened out, upright', const Size(704, 933), 'fold-upright'),
    ('a wide window', const Size(1100, 832), 'wide'),
  ]) {
    testWidgets('Members opens the circle\'s people in an aside at the window\'s end, not a drawer, on $name; Members again or its close button puts it away', (tester) async {
      await Circles.instance.join(_circle);
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const AppShell(), AppState()..set(NavStyle.pref, NavStyle.classic.name), size: size);
      // Beside the chat only where the window has room for three columns.
      final wide = size.width >= AppShell.membersBesideAt;
      Circles.instance.noteSeen(Circles.instance.bySeed(_circle.seed)!, {'a1' * 33: 'Maya Chen', 'b2' * 33: 'Sam Rivera'});
      AppShellState.live!.openCircle(_circle);
      await settle(tester);
      // On a wide window it opens with its members beside it (GMFB-125); put away here, to open by its button.
      expect(find.byType(CircleMembersAside), wide ? findsOneWidget : findsNothing);
      // The list and the chat side by side wherever the window is wide enough for two, the chat to the window's end
      // where the members are not beside it.
      if (size.width >= AppShell.wideAt) {
        expect(tester.getRect(find.byKey(const ValueKey('shell-pane'))).left, greaterThan(300));
        if (!wide) expect(tester.getRect(find.byKey(const ValueKey('shell-pane'))).right, size.width);
        if (!wide && autoUpdateGoldenFiles) await expectLater(find.byType(AppShell), matchesGoldenFile('shots/circle-members-closed-$shot.png'));
      }
      if (wide) {
        AppShellState.live!.closeCircleMembers();
        await settle(tester);
      }
      await tester.tap(_ring('circle-members'));
      await settle(tester);
      expect(find.byType(MembersDrawer), findsNothing);
      final aside = find.byType(CircleMembersAside);
      expect(aside, findsOneWidget);
      expect(find.byType(CircleMembersList), findsOneWidget);
      expect(AppShellState.live!.circleMembersOpen, _circle.seed);
      // Both people are offline. The list shows just one section.
      expect(find.byType(CircleMemberRow), findsNWidgets(2));
      expect(find.byKey(const ValueKey('circle-member-group-members')), findsNothing);
      expect(find.byKey(const ValueKey('circle-member-group-offline')), findsOneWidget);
      expect(find.descendant(of: aside, matching: find.text('Offline')), findsOneWidget);
      // At the window's end, as tall as the window.
      expect(tester.getRect(aside).right, size.width);
      expect(tester.getRect(aside).height, size.height);
      if (wide) {
        // Beside the pane, which gives it its width: nothing dimmed, nothing covered.
        expect(tester.getRect(find.byKey(const ValueKey('shell-pane'))).right, lessThanOrEqualTo(tester.getRect(aside).left));
        expect(find.byKey(const ValueKey('circle-members-scrim')), findsNothing);
      } else {
        expect(tester.getRect(aside).width, lessThan(size.width));
        expect(find.byKey(const ValueKey('circle-members-scrim')), findsOneWidget);
      }
      if (autoUpdateGoldenFiles) await expectLater(find.byType(AppShell), matchesGoldenFile('shots/circle-members-aside-$shot.png'));
      // Add people in its head opens the invite drawer; the aside stays where it is on a wide window.
      await tester.tap(find.byKey(const ValueKey('members-add-people')));
      await settle(tester);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Invite people'), findsOneWidget);
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await settle(tester);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(CircleMembersAside), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('members-close')));
      await settle(tester);
      expect(find.byType(CircleMembersAside), findsNothing);
      expect(AppShellState.live!.circleMembersOpen, isNull);
      // Open again, and Members again closes it (a wide window), or a touch on the dimmed page does (a phone).
      AppShellState.live!.toggleCircleMembers(_circle);
      await settle(tester);
      expect(find.byType(CircleMembersAside), findsOneWidget);
      if (wide) {
        AppShellState.live!.toggleCircleMembers(_circle);
      } else {
        await tester.tapAt(const Offset(10, 400));
      }
      await settle(tester);
      expect(find.byType(CircleMembersAside), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the line between the chat and the members is dragged to make them wider or narrower, kept, and put back with a double tap', (tester) async {
    await Circles.instance.join(_circle);
    final sheet = await loadSheet(tester);
    final app = AppState()..set(NavStyle.pref, NavStyle.classic.name);
    await pumpScreen(tester, sheet, const AppShell(), app, size: const Size(1100, 832), platform: 'desktop');
    Circles.instance.noteSeen(Circles.instance.bySeed(_circle.seed)!, {'a1' * 33: 'Maya Chen', 'b2' * 33: 'Sam Rivera'});
    AppShellState.live!.openCircle(_circle);
    await settle(tester);
    final aside = find.byType(CircleMembersAside);
    final pane = find.byKey(const ValueKey('shell-pane'));
    final split = find.byKey(const ValueKey('members-split'));
    expect(aside, findsOneWidget);
    expect(split, findsOneWidget);
    // As it is made, the handle on the line between it and the chat.
    final made = tester.getRect(aside).width;
    expect(made, CircleMembersAside.widthOf(tester.element(aside).tokens));
    expect(tester.getCenter(split).dx, closeTo(tester.getRect(aside).left, 1));
    expect(PaneWidth.of(app, 'members'), isNull);
    // Toward the chat it is wider, the chat giving up the room; still at the window's end, and the line went with it.
    await tester.drag(split, const Offset(-60, 0));
    await tester.pump();
    expect(tester.getRect(aside).width, closeTo(made + 60, 1));
    expect(tester.getRect(aside).right, 1100);
    expect(tester.getRect(pane).right, lessThanOrEqualTo(tester.getRect(aside).left));
    expect(tester.getCenter(split).dx, closeTo(tester.getRect(aside).left, 1));
    expect(PaneWidth.of(app, 'members'), closeTo(made + 60, 1));
    // Its names have the room: nobody's is cut short.
    expect(find.text('Maya Chen'), findsOneWidget);
    // The grip shows under the pointer, as the list's does.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(split));
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(split) + const Offset(1, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widget<AnimatedOpacity>(find.descendant(of: split, matching: find.byType(AnimatedOpacity))).opacity, 1);
    if (autoUpdateGoldenFiles) await expectLater(find.byType(AppShell), matchesGoldenFile('shots/circle-members-aside-dragged.png'));
    await mouse.moveTo(const Offset(500, 400));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widget<AnimatedOpacity>(find.descendant(of: split, matching: find.byType(AnimatedOpacity))).opacity, 0, reason: 'unseen until the pointer is over it');
    // No wider than leaves the chat 360.
    await tester.drag(split, const Offset(-900, 0));
    await tester.pump();
    expect(tester.getRect(pane).width, closeTo(360, 1));
    expect(tester.getRect(aside).right, 1100);
    // No narrower than a name is still read in.
    await tester.drag(split, const Offset(900, 0));
    await tester.pump();
    expect(tester.getRect(aside).width, AppShell.membersLeast);
    expect(PaneWidth.of(app, 'members'), AppShell.membersLeast);
    // Put away and opened again, it is as it was left.
    AppShellState.live!.closeCircleMembers();
    await settle(tester);
    expect(split, findsNothing);
    AppShellState.live!.toggleCircleMembers(_circle);
    await settle(tester);
    expect(tester.getRect(aside).width, AppShell.membersLeast);
    // A double tap on the line: as it was made, and nothing kept.
    await tester.tap(split);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(split);
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.getRect(aside).width, made);
    expect(PaneWidth.of(app, 'members'), isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the members\' width kept is theirs when the app opens again; right to left the line is dragged the other way; over a phone\'s page there is no line', (tester) async {
    await Circles.instance.join(_circle);
    final sheet = await loadSheet(tester);
    final app = AppState()..set(NavStyle.pref, NavStyle.classic.name);
    PaneWidth.keep(app, 'members', 320);
    // Arabic, Hebrew, Persian and Urdu draw the app mirrored (lib/l10n/words.dart): the members are at the window's left.
    await pumpScreen(tester, sheet, const Directionality(textDirection: TextDirection.rtl, child: AppShell()), app, size: const Size(1100, 832), platform: 'desktop');
    AppShellState.live!.openCircle(_circle);
    await settle(tester);
    final aside = find.byType(CircleMembersAside);
    final split = find.byKey(const ValueKey('members-split'));
    expect(tester.getRect(aside).left, 0);
    expect(tester.getRect(aside).width, 320);
    expect(tester.getCenter(split).dx, closeTo(320, 1));
    // Toward the chat, which is to the right here, is still wider.
    await tester.drag(split, const Offset(30, 0));
    await tester.pump();
    expect(tester.getRect(aside).width, closeTo(350, 1));
    expect(tester.getCenter(split).dx, closeTo(350, 1));
    await tester.drag(split, const Offset(-100, 0));
    await tester.pump();
    expect(tester.getRect(aside).width, closeTo(250, 1));
    expect(PaneWidth.of(app, 'members'), closeTo(250, 1));

    // A phone: the aside is over the page's end, as wide as it is made whatever was dragged on a computer.
    await pumpScreen(tester, sheet, const AppShell(key: ValueKey('phone')), app, size: const Size(412, 892));
    AppShellState.live!.openCircle(_circle);
    await settle(tester);
    AppShellState.live!.toggleCircleMembers(_circle);
    await settle(tester);
    expect(aside, findsOneWidget);
    expect(split, findsNothing);
    final t = tester.element(aside).tokens;
    expect(tester.getRect(aside).width, CircleMembersAside.widthOf(t) + t.space(6));
    expect(tester.takeException(), isNull);
  });

  testWidgets('every Members button is the one aside: the space\'s own opens it and the dock\'s closes it, and the other way round', (tester) async {
    await Circles.instance.join(_circle);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const AppShell(), AppState()..set(NavStyle.pref, NavStyle.classic.name), size: const Size(1100, 832));
    AppShellState.live!.openCircle(_circle);
    await settle(tester);
    AppShellState.live!.closeCircleMembers();
    await settle(tester);
    // What Members in a space's header does (showSpaceMembers), for a space of this circle, inside the app's frame.
    final mine = NetKeys.generate();
    final channel = Circles.instance.bySeed(_circle.seed)!.channels.first;
    final room = HangoutRoom(channel: channel, route: _NoRoute(mine.id), name: 'Me', signer: KeysSigner(mine), store: MemoryHangoutStore());
    final inside = AppShellState.live!.context;
    unawaited(showSpaceMembers(inside, room));
    await settle(tester);
    expect(find.byType(MembersDrawer), findsNothing, reason: 'not the drawer it used to open');
    expect(find.byType(CircleMembersAside), findsOneWidget);
    await tester.tap(_ring('circle-members'));
    await settle(tester);
    expect(find.byType(CircleMembersAside), findsNothing, reason: 'the dock\'s Members closes what the space\'s opened');
    await tester.tap(_ring('circle-members'));
    await settle(tester);
    expect(find.byType(CircleMembersAside), findsOneWidget);
    unawaited(showSpaceMembers(inside, room));
    await settle(tester);
    expect(find.byType(CircleMembersAside), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Graphite keeps the Messages divider in place and opens the space menu below its title', (tester) async {
    await Circles.instance.join(_circle);
    final c = _circle.channelOf(_circle.manifest.spaces.first);
    final mine = NetKeys.generate();
    final store = MemoryHangoutStore()..keepRoster(c.chatRoom, Roster.first(c.owner, kind: SpaceKind.text));
    final room = HangoutRoom(channel: c, route: _NoRoute(mine.id), name: 'Me', signer: KeysSigner(mine), store: store);
    Voice.instance.putHangout(room);
    addTearDown(Voice.instance.clearHangouts);
    final state = AppState()..setTheme('dark')..set(NavStyle.pref, NavStyle.rail.name);
    await pumpScreen(tester, await loadSheet(tester), const AppShell(), state,
        platform: 'desktop', theme: 'dark', size: const Size(1200, 820));
    final side = find.byKey(const ValueKey('shell-side'));
    final before = tester.getRect(side);
    AppShellState.live!.openSpace(c);
    await settle(tester);
    expect(tester.getRect(side), before);
    final title = find.byKey(const ValueKey('space-title-menu'));
    final toggle = find.byWidgetPredicate((w) => w is IconTap && w.label == 'Toggle sidebar');
    final pane = tester.getRect(find.ancestor(of: toggle, matching: find.byType(GhostPage)).first);
    final inset = tester.element(toggle).tokens.space(1);
    expect(tester.getRect(toggle).left - pane.left, closeTo(inset, .1));
    expect(tester.getSize(toggle), const Size.square(36));
    expect(tester.getRect(title).left - tester.getRect(toggle).right, closeTo(8 + 19, .1));
    expect(find.byWidgetPredicate((w) => w is IconTap && w.label == 'More options'), findsNothing);
    await tester.tap(title);
    await settle(tester);
    final menu = tester.getRect(find.byKey(const ValueKey('choice-menu')));
    expect(menu.top - tester.getRect(title).bottom, closeTo(4, .1));
    expect(menu.left, closeTo(tester.getRect(title).left, .1));
    expect(find.byKey(const ValueKey('choice-Members')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (width, theme) in [(320.0, 'dark'), (390.0, 'dark'), (412.0, 'light')]) {
    testWidgets('phone shares the circle tree, title menu and roster at $width in $theme', (tester) async {
      await Circles.instance.join(_circle);
      Circles.instance.noteSeen(_circle, {
        'c' * 32: 'Cara Diaz',
        'd' * 32: 'Dina Park',
        'e' * 32: 'Eli Lee',
      });
      final mine = NetKeys.generate();
      final c = _circle.channelOf(_circle.manifest.spaces.first);
      final store = MemoryHangoutStore()..keepRoster(c.chatRoom, Roster.first(c.owner, kind: SpaceKind.text));
      Voice.instance.putHangout(HangoutRoom(
        channel: c, route: _NoRoute(mine.id), name: 'Me', signer: KeysSigner(mine), store: store,
      ));
      addTearDown(Voice.instance.clearHangouts);
      final state = AppState()..setTheme(theme)..set(NavStyle.pref, NavStyle.rail.name);
      await pumpScreen(tester, await loadSheet(tester), const AppShell(), state,
          platform: 'mobile', theme: theme, size: Size(width, 760));
      AppShellState.live!.openCircle(_circle);
      await settle(tester);
      final tree = find.byType(TreeTitle);
      expect(tree, findsOneWidget);
      await tester.tapAt(tester.getRect(tree).centerRight - const Offset(12, 0));
      await settle(tester);
      final menu = find.byKey(const ValueKey('choice-menu'));
      expect(tester.getRect(menu).top, closeTo(tester.getRect(tree).bottom + 4, .1));
      expect(find.byKey(const ValueKey('choice-Circle settings')), findsOneWidget);
      await tester.tapAt(const Offset(2, 2));
      await settle(tester);
      await tester.tap(find.text('General').first);
      await settle(tester);
      final title = find.byKey(const ValueKey('space-title-menu'));
      await tester.tap(title);
      await settle(tester);
      expect(tester.getRect(menu).top, closeTo(tester.getRect(title).bottom + 4, .1));
      expect(find.byKey(const ValueKey('choice-Members')), findsOneWidget);
      await tester.tapAt(const Offset(2, 2));
      await settle(tester);
      final members = find.byKey(const ValueKey('space-members'));
      expect(find.descendant(of: members, matching: find.byType(CircleMemberFace)), findsNWidgets(3));
      expect(tester.getSize(members).height, greaterThanOrEqualTo(44));
      await tester.tap(members);
      await settle(tester);
      expect(find.byType(CircleMembersAside), findsOneWidget);
      expect(find.text('Cara Diaz'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('on Graphite the face stack is the single Members control', (tester) async {
    final mine = NetKeys.generate();
    await Circles.instance.join(_circle);
    Circles.instance.noteSeen(_circle, {'cccccccccccccccccccccccccccccccc': 'Cara Diaz'});
    final c = _circle.channelOf(_circle.manifest.spaces.first);
    final store = MemoryHangoutStore()..keepRoster(c.chatRoom, Roster.first(c.owner, kind: SpaceKind.text));
    final room = HangoutRoom(channel: c, route: _NoRoute(mine.id), name: 'Me', signer: KeysSigner(mine), store: store);
    Voice.instance.putHangout(room);
    addTearDown(Voice.instance.clearHangouts);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, HangoutScreen(channel: c), AppState()..setTheme('dark'),
        platform: 'desktop', theme: 'dark', size: const Size(1100, 832));
    final members = find.byKey(const ValueKey('space-members'));
    expect(members, findsOneWidget);
    expect(find.descendant(of: members, matching: find.byType(CircleMemberFace)), findsWidgets);
    expect(find.byWidgetPredicate((w) => w is IconTap && w.label == 'Members'), findsNothing);
    await tester.tap(members);
    await settle(tester);
    expect(find.byType(SpaceMembers), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a circle\'s space has Members where the shield was, listing the circle\'s people in it (Matt, 2026-11-20: "remove the shield icon for the quick space settings, instead show a members icon there")', (tester) async {
    final mine = NetKeys.generate();
    await Circles.instance.join(_circle);
    Circles.instance.noteSeen(_circle, {'cccccccccccccccccccccccccccccccc': 'Cara Diaz'});
    final c = _circle.channelOf(_circle.manifest.spaces.first);
    final store = MemoryHangoutStore()..keepRoster(c.chatRoom, Roster.first(c.owner, kind: SpaceKind.text));
    final room = HangoutRoom(channel: c, route: _NoRoute(mine.id), name: 'Me', signer: KeysSigner(mine), store: store);
    Voice.instance.putHangout(room);
    addTearDown(Voice.instance.clearHangouts);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, HangoutScreen(channel: c), AppState());
    expect(find.bySemanticsLabel('Space settings'), findsNothing, reason: 'no shield in a circle\'s space');
    expect(find.byKey(const ValueKey('space-members')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('space-members')));
    await settle(tester);
    expect(find.byType(SpaceMembers), findsOneWidget);
    expect(find.textContaining('Cara Diaz', findRichText: true), findsWidgets, reason: 'a member of the circle, though not yet in the space');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a space\'s Members opens the drawer, and Add people switches it to the space\'s invite drawer', (tester) async {
    final mine = NetKeys.generate();
    final c = VoiceChannel.make('Book club', owner: NetCrypto.hex(mine.public), kind: SpaceKind.text);
    final store = MemoryHangoutStore()..keepRoster(c.chatRoom, Roster.first(c.owner, kind: SpaceKind.text));
    final room = HangoutRoom(channel: c, route: _NoRoute(mine.id), name: 'Me', signer: KeysSigner(mine), store: store);
    Voice.instance.putHangout(room);
    addTearDown(Voice.instance.clearHangouts);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, HangoutScreen(channel: c), AppState());
    await tester.tap(find.byKey(const ValueKey('space-members')));
    await settle(tester);
    expect(find.byType(MembersDrawer), findsOneWidget);
    expect(find.byType(SpaceMembers), findsOneWidget);
    expect(find.byType(HangoutChat), findsOneWidget, reason: 'the chat stays where it was, under the drawer');
    await tester.tap(find.byKey(const ValueKey('members-add-people')));
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(MembersDrawer), findsNothing);
    expect(find.text('Invite people'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('someone a space does not let invite sees Add people greyed in its members drawer', (tester) async {
    final owner = NetKeys.generate(), mine = NetKeys.generate();
    final c = VoiceChannel.make('Book club', owner: NetCrypto.hex(owner.public));
    final store = MemoryHangoutStore()
      ..keepRoster(c.chatRoom, Roster.first(c.owner).next(roles: [...Role.defaults, const Role(id: 'listener', name: 'Listener', rank: 5, perms: {Perm.speak, Perm.chat})], newcomer: 'listener'));
    final room = HangoutRoom(channel: c, route: _NoRoute(mine.id), name: 'Me', signer: KeysSigner(mine), store: store);
    await tester.pump();
    expect(room.can(Perm.invite), isFalse);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, Builder(builder: (context) => GestureDetector(onTap: () => showSpaceMembers(context, room), child: const ColoredBox(color: Color(0xFFFFFFFF)))), AppState());
    await tester.tapAt(const Offset(200, 200));
    await settle(tester);
    expect(find.byKey(const ValueKey('members-add-people')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('members-add-people')));
    await settle(tester);
    expect(find.byType(MembersDrawer), findsOneWidget, reason: 'greyed: nothing happens');
    expect(find.text('Invite people'), findsNothing);
  });

  group('circle navigation actions', () {
    final circles = Circles.instance;
    late NetKeys mine;
    late Circle c;
    final voice = Voice.instance;
    final host = GlobalKey();
    const wide = Size(1250, 910);

    setUp(() async {
      mine = NetKeys.generate();
      final pub = NetCrypto.hex(mine.public);
      final manifest = CircleManifest(
        owner: pub,
        version: 1,
        name: 'Reading group',
        spaces: [
          CircleSpace.make('Books', kind: SpaceKind.text),
          CircleSpace.make('Lounge', order: 1, section: 'Chats'),
          CircleSpace.make('Weekly', order: 2, section: 'Events'),
        ],
      );
      final signed = await manifest.signedBy(mine.id, mine.public, (b) async => NetCrypto.sign(mine, b));
      c = Circle(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), owner: pub, manifest: signed, mine: true);
      circles.signerOverride = KeysSigner(mine);
    });
    tearDown(() async {
      circles.signerOverride = null;
      await circles.clear();
      openCircleSpaceSeed.value = null;
      HangoutChat.threadAsked.value = null;
      voice.clearHangouts();
    });

    Future<void> render(WidgetTester tester, Widget child) async {
      final app = AppState()..set(NavStyle.pref, NavStyle.classic.name);
      await pumpScreen(
        tester,
        await loadSheet(tester),
        KeyedSubtree(key: host, child: child),
        app,
        platform: 'desktop',
        size: wide,
      );
    }

    Future<void> press(WidgetTester tester, Finder target) async {
      await tester.ensureVisible(target);
      await settle(tester);
      await tester.tap(target);
      await settle(tester);
    }

    Future<void> back(WidgetTester tester) async {
      await tester.binding.handlePopRoute();
      await settle(tester);
    }

    Future<CircleView> list(WidgetTester tester) async {
      await circles.join(c);
      await render(tester, CircleScreen(seed: c.seed));
      return tester.widget<CircleList>(find.byType(CircleList)).view;
    }

    HangoutRoom offlineRoom(CircleSpace space) {
      final channel = c.channelOf(space);
      final store = MemoryHangoutStore()..keepRoster(channel.chatRoom, Roster.first(c.owner, kind: space.kind));
      final room = HangoutRoom(channel: channel, route: _NoRoute(mine.id), name: 'Me', signer: KeysSigner(mine), store: store);
      voice.putHangout(room);
      return room;
    }

    for (final action in ['Tap', 'Open thread', 'Reply in thread', 'Jump to parent']) {
      testWidgets('a nested thread opens the correct space via $action', (tester) async {
        final room = offlineRoom(c.spaces.first);
        const root = HangoutMessage(id: 'asked-id', from: 'maya', name: 'Maya', text: 'Next meeting', at: 400);
        const thread = SpaceThreadEntry(root: root, count: 1, lastAt: 500);
        await room.holds([root]);
        final view = await list(tester);
        final asks = <({String seed, String root, bool write})>[];
        void changed() {
          if (HangoutChat.threadAsked.value case final request?) asks.add(request);
        }

        HangoutChat.threadAsked.addListener(changed);
        addTearDown(() => HangoutChat.threadAsked.removeListener(changed));
        if (action == 'Tap') {
          view.onThread!(view.spaces.first, thread);
          await settle(tester);
        } else {
          view.onThreadMenu!(view.spaces.first, thread);
          await settle(tester);
          await press(tester, find.text(action));
        }
        expect(openCircleSpaceSeed.value, room.channel.seed);
        expect(tester.widget<HangoutScreen>(find.byType(HangoutScreen)).channel.seed, room.channel.seed);
        if (action == 'Jump to parent') {
          expect(asks, isEmpty);
        } else {
          expect(asks, [(seed: room.channel.seed, root: root.id, write: action == 'Reply in thread')]);
        }
      });
    }

    testWidgets('a failed call from a wide sidebar leaves the chat open with the error', (tester) async {
      await circles.join(c);
      final room = offlineRoom(c.spaces[1]);
      final joining = <String>[];
      final old = joinPressedSpace;
      addTearDown(() => joinPressedSpace = old);
      joinPressedSpace = (channel) async {
        joining.add(channel.seed);
        throw StateError('Microphone unavailable');
      };
      await render(tester, const AppShell());
      AppShellState.live!.openCircle(c);
      await settle(tester);
      final context = tester.element(find.byType(CircleList).first);
      final view = circleView(context, c, onBack: () {});
      pressCircleSpace(context, view.spaces[1], wide: true);
      await settle(tester);
      expect(joining, [room.channel.seed]);
      expect(find.textContaining("Couldn't join: Microphone unavailable"), findsOneWidget);
      expect(openCircleSpaceSeed.value, room.channel.seed);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('a new space opened inside the shell stays in the selected circle', (tester) async {
      await circles.join(c);
      await render(tester, const AppShell());
      AppShellState.live!.openCircle(c);
      await settle(tester);
      final context = tester.element(find.byType(CircleList).first);
      openCircleNewSpace(context, c, section: 'Events');
      await settle(tester);
      final editor = tester.widget<NewCircleSpaceScreen>(find.byType(NewCircleSpaceScreen));
      expect(editor.circle.seed, c.seed);
      expect(editor.section, 'Events');
    });

    for (final joined in [true, false]) {
      testWidgets('the alpha banner respects existing membership and otherwise opens the joined circle, joined=$joined', (tester) async {
        if (joined) await circles.join(c);
        final state = AppState()..set(alphaInviteKey, alphaInviteDue);
        await render(
          tester,
          Stack(
            children: [
              const AppShell(),
              AppScope(
                state: state,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: AlphaInviteBanner(named: () => true, resolve: (_) async => c.link),
                ),
              ),
            ],
          ),
        );
        final join = find.byKey(const ValueKey('alpha-invite-join'));
        if (!joined) await press(tester, join);
        expect(join, findsNothing);
        expect(state.choice(alphaInviteKey, ''), alphaInviteDone);
        expect(circles.bySeed(c.seed)?.name, c.name);
        if (!joined) expect(AppShellState.live!.openCircleSeed, c.seed);
      });
    }

    Future<({Circle guest, BlendInvite invite})> shared() async {
      await circles.join(c);
      final seed = c.spaces.first.seed;
      final guest = (await circles.make(name: 'Visitors', hue: 'mint'))!;
      expect(await circles.blends.enable(c, seed), isTrue);
      final invite = (await circles.blends.invite(circles.bySeed(c.seed)!, seed))!;
      expect(await circles.blends.accept(guest, invite), isTrue);
      return (guest: circles.bySeed(guest.seed)!, invite: invite);
    }

    testWidgets('a joined blend link opens its chat and the speaker can switch circles', (tester) async {
      final pair = await shared();
      await render(tester, const AppShell());
      final shell = AppShellState.live!;
      expect(openCircleLink(shell, pair.invite.link), isTrue);
      await settle(tester);
      expect(find.byType(HangoutScreen), findsWidgets);
      final channel = pair.guest.channelOf(pair.guest.space(pair.invite.seed)!);
      pickBlendCircle(host.currentContext!, channel);
      await settle(tester);
      await press(tester, find.text('Visitors').last);
      expect(circles.blends.speaksFrom(pair.invite.seed)?.seed, pair.guest.seed);
      expect(shell.openCircleSeed, pair.guest.seed);
    });

    for (final removed in [false, true]) {
      testWidgets('the guest space menu distinguishes leaving from removing a stale blend, removed=$removed', (tester) async {
        final pair = await shared();
        final guest = pair.guest;
        final space = guest.space(pair.invite.seed)!;
        await render(tester, CircleScreen(seed: guest.seed));
        final selected = CircleSpaceView(space: space, channel: guest.channelOf(space), blendOut: removed);
        showCircleSpaceMenu(host.currentContext!, guest, selected);
        await settle(tester);
        final action = removed ? 'Remove it from the list' : 'Leave the blend';
        await press(tester, find.text(action).last);
        if (!removed) {
          expect(find.textContaining('Take Visitors out of'), findsOneWidget);
          circles.signerOverride = KeysSigner(NetKeys.generate());
          await press(tester, find.text('Leave the blend').last);
          expect(find.textContaining("Couldn't change the blend"), findsOneWidget);
          expect(circles.bySeed(guest.seed)!.space(space.seed), isNotNull);
          await tester.pump(const Duration(seconds: 7));
        } else {
          expect(circles.bySeed(guest.seed)!.space(space.seed), isNull);
        }
      });
    }

    testWidgets('losing management access while the space menu is open cannot enable blending', (tester) async {
      final view = await list(tester);
      view.onSpaceMenu!(view.spaces.first);
      await settle(tester);
      circles.signerOverride = KeysSigner(NetKeys.generate());
      await press(tester, find.text('Open to blend').last);
      expect(find.textContaining("Couldn't open Books to blend"), findsOneWidget);
      expect(circles.bySeed(c.seed)!.spaces.first.isBlend, isFalse);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('the owner can create a space from the list or its grouping menu', (tester) async {
      final view = await list(tester);
      view.onListMenu!();
      await settle(tester);
      await press(tester, find.text('New space').last);
      final editor = find.byType(NewCircleSpaceScreen);
      expect(tester.widget<NewCircleSpaceScreen>(editor).section, isNull);
      await back(tester);
      view.onGroupingMenu!('Events');
      await settle(tester);
      await press(tester, find.text('New space in Events'));
      expect(tester.widget<NewCircleSpaceScreen>(editor).section, 'Events');
      await back(tester);
      view.onNewSpace(section: 'Chats');
      await settle(tester);
      expect(tester.widget<NewCircleSpaceScreen>(editor).section, 'Chats');
    });

    testWidgets('the list retains both a moved space and the new grouping order', (tester) async {
      final view = await list(tester);
      view.onPlaceSpace!(view.spaces.first.seed, 'Events', before: view.spaces.last.seed);
      await settle(tester);
      expect(circles.bySeed(c.seed)!.spaces.where((s) => s.section == 'Events').map((s) => s.name), ['Books', 'Weekly']);
      view.onMoveGrouping!('Events', 0);
      await settle(tester);
      expect(circles.bySeed(c.seed)!.groupings, ['Events', 'Chats']);
    });

    testWidgets('the circle menu, settings and invite actions share the visible circle', (tester) async {
      final view = await list(tester);
      view.onMenu();
      await settle(tester);
      await press(tester, find.text('Members').last);
      expect(tester.widget<CircleMembersList>(find.byType(CircleMembersList)).seed, c.seed);
      await back(tester);
      view.onSettings();
      await settle(tester);
      expect(tester.widget<CircleSettingsPage>(find.byType(CircleSettingsPage)).seed, c.seed);
      await back(tester);
      view.onInvite();
      await settle(tester);
      expect(find.byType(InvitePeopleSheet), findsOneWidget);
    });

    testWidgets('the space menu leads to the selected space settings', (tester) async {
      final view = await list(tester);
      view.onSpaceMenu!(view.spaces.last);
      await settle(tester);
      await press(tester, find.text('Settings').last);
      expect(tester.widget<SpaceSettingsPage>(find.byType(SpaceSettingsPage)).spaceSeed, view.spaces.last.seed);
    });

    testWidgets('a removed circle is handled by the list and arrange pages', (tester) async {
      final arrange = ArrangeCircleSpacesScreen(seed: c.seed);
      expect(arrange.usagePage, 'circle/arrange-spaces');
      await render(tester, arrange);
      expect(find.text('You left this circle.'), findsOneWidget);
      await render(tester, CircleScreen(seed: c.seed));
      expect(find.text('You left this circle.'), findsOneWidget);
      final files = FilesNotHere(channel: c.channelOf(CircleSpace.make('Docs', kind: SpaceKind.files)));
      expect(files.usagePage, 'space/files-unavailable');
      await render(tester, files);
      expect(find.textContaining('on a phone or a computer'), findsOneWidget);
    });

    testWidgets('joining from an invitation list works without the desktop shell', (tester) async {
      circles.offer(c, from: 'Maya');
      await render(tester, Builder(builder: (context) => ListView(children: circleInviteRows(context, circles.invites))));
      await press(tester, find.byKey(ValueKey('circle-invite-join-${c.seed}')));
      expect(circles.invites, isEmpty);
      expect(circles.bySeed(c.seed)?.name, 'Reading group');
      expect(tester.widget<CircleScreen>(find.byType(CircleScreen)).seed, c.seed);
    });

    testWidgets('direct links raise unjoined invites, respect another relay and reopen a joined circle', (tester) async {
      await render(tester, const AppShell());
      final shell = AppShellState.live!;
      expect(openCircleLink(shell, 'No invite here'), isFalse);
      expect(openCircleLink(shell, '${c.link}@elsewhere.example.org'), isTrue);
      await settle(tester);
      expect(circles.invites, isEmpty);
      expect(find.textContaining('elsewhere.example.org'), findsWidgets);
      expect(openCircleLink(shell, c.link), isTrue);
      await settle(tester);
      expect(circles.inviteFor(c.seed), isNotNull);
      expect(circles.bySeed(c.seed), isNull);
      circles.acceptInvite(c.seed);
      expect(openCircleLink(shell, c.link), isTrue);
      await settle(tester);
      expect(shell.circleOpen, isTrue);
      expect(circles.invites, isEmpty);
      await tester.pump(const Duration(seconds: 7));
    });

    for (final state in ['unknown', 'refused', 'found']) {
      testWidgets('invite word resolution uses the configured directory, state=$state', (tester) async {
        await render(tester, const AppShell());
        const word = 'book-club';
        final asked = <String>[];
        final words = InviteWords(
          ask: (m) async {
            asked.add(m['dir'] as String);
            if (state == 'refused') throw const InviteRelayError('This directory is offline');
            return {if (state == 'found') 'b': await sealInviteWord(word, c.link)};
          },
        );
        expect(openCircleLink(AppShellState.live!, 'https://uplinkmessenger.com/c/$word', words: words), isTrue);
        await settle(tester);
        expect(asked, ['word']);
        if (state == 'found') {
          expect(circles.inviteFor(c.seed)?.circle.name, c.name);
        } else {
          expect(circles.invites, isEmpty);
          expect(find.textContaining(state == 'unknown' ? 'No circle has the invite word' : 'This directory is offline'), findsOneWidget);
        }
        await tester.pump(const Duration(seconds: 7));
      });
    }
  });

  // Measured from the screen's foot: the dock's lowest edge over the
  // list on a phone, and the composer's box in a conversation, with the bar a phone keeps at its foot.
  testWidgets('the composer stands as far above the screen\'s foot as the dock does', (tester) async {
    final sheet = await loadSheet(tester);
    tester.view.padding = const FakeViewPadding(top: 48, bottom: 32);
    addTearDown(tester.view.reset);
    await pumpScreen(tester, sheet, const AppShell(), AppState()..set(NavStyle.pref, NavStyle.classic.name));
    final screen = tester.view.physicalSize.height / tester.view.devicePixelRatio;
    final pill = tester.getRect(find.descendant(of: find.byType(NavPill), matching: find.byType(ClipRRect)).first);
    final dockGap = screen - pill.bottom;

    await pumpScreen(tester, sheet, const ThreadScreen(thread: 1, people: [Person(address: '+15551230001', name: 'Maya Chen')]), AppState());
    final box = tester.getRect(find.byType(ComposerBox));
    final composerGap = screen - box.bottom;
    // 25 and 34 points before (2026-11-17); the same since.
    expect(composerGap, moreOrLessEquals(dockGap, epsilon: 0.5), reason: 'composer $composerGap above the foot, the dock $dockGap');
  });
}

/// A relay that is never reached: the room is drawn from its store alone.
class _NoRoute implements VoiceRoute {
  _NoRoute(this.me);
  @override
  final String me;
  @override
  Future<List<String>> join(String room, String token) async => const [];
  @override
  void leave(String room) {}
  @override
  void send(String room, Uint8List bytes) {}
  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => const Stream.empty();
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => const Stream.empty();
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
}
