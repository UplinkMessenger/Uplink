// Running a space: roles, what newcomers may do, bans, removing someone and the automod page.
// What a person may do comes from lib/voice/roles.dart, and it can be lost while an editor is still open.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/analytics/analytics.dart' show UsagePage;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/spaces/automod_screens.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:uplink_crypto/crypto.dart';

import '../support/list_harness.dart';
import '../support/space_call_harness.dart';
import '../support/space_store.dart';

void main() {
  Future<HangoutRoom> open(WidgetTester tester, {HangoutRoom? of, Widget Function(HangoutRoom)? screen, String theme = 'light'}) async {
    final h = await SpaceHarness.load(tester);
    final room = of ?? h.room();
    addTearDown(room.close);
    await pumpScreen(
      tester,
      h.sheet,
      screen?.call(room) ?? RolesScreen(room: room, settings: true),
      AppState(),
      size: const Size(700, 1800),
      theme: theme,
    );
    return room;
  }

  Future<void> press(WidgetTester tester, String label) async {
    final target = find.text(label).last;
    await tester.ensureVisible(target);
    await settle(tester);
    await tester.tap(target);
    await settle(tester);
  }

  testWidgets('owners can create, rename, reorder and remove a space role', (tester) async {
    final room = await open(tester);
    await press(tester, 'Add a role');
    expect(find.byType(RoleScreen), findsOneWidget);
    final id = room.roster.ranked.singleWhere((r) => r.name == 'New role').id;
    await tester.enterText(find.byType(EditableText).first, '  Planner  ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(room.roster.roleById(id)?.name, 'Planner');
    for (final (rank, label) in [(25, 'Above Moderator'), (5, 'Below Member'), (15, 'Between Member and Moderator')]) {
      await press(tester, 'Ranks');
      await press(tester, label);
      expect(room.roster.roleById(id)?.rank, rank);
    }
    await press(tester, 'Delete Planner');
    expect(room.roster.roleById(id), isNull);
    expect(find.byType(RoleScreen), findsNothing);
    await press(tester, 'Admin');
    expect(find.textContaining('Admins may do everything'), findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
  });

  testWidgets('newcomers can join as moderators, never as admin, and a banned person is reinstated by name', (tester) async {
    final room = await open(tester);
    await press(tester, 'Join as');
    expect(find.text('New people join as'), findsOneWidget);
    await press(tester, 'Moderator');
    expect(room.roster.newcomer, Role.moderator);
    expect(await room.ban('a'), isTrue);
    await settle(tester);
    expect(room.roster.banned, contains('a'));
    await press(tester, 'Unban');
    expect(room.roster.banned, isNot(contains('a')));
  });

  testWidgets('the description can be committed from the keyboard and Automod opens on the same room', (tester) async {
    final room = await open(tester);
    await press(tester, 'Description');
    expect(find.byWidgetPredicate((w) => w is UsagePage && (w as UsagePage).usagePage == 'space/about'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('about-words')), '  Release planning  ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(room.about, 'Release planning');
    expect(find.text('Release planning'), findsOneWidget);
    await press(tester, 'Automod');
    expect(tester.widget<SpaceAutomodScreen>(find.byType(SpaceAutomodScreen)).room, room);
  });

  testWidgets('a moderator who loses access cannot change a description from a stale editor', (tester) async {
    final owner = NetKeys.generate(), mine = NetKeys.generate(), channel = VoiceChannel.make('Friday hang', owner: NetCrypto.hex(owner.public));
    final grant = NetCrypto.hex(NetCrypto.sign(owner, Roster.grantMessage(channel.owner, mine.id)));
    final before = Roster.first(channel.owner).next(assigned: {mine.id: Role.admin}, adminGrants: {mine.id: grant});
    final after = await before.next(assigned: {}, adminGrants: {}).signedBy(owner.id, owner.public, KeysSigner(owner).sign);
    final store = MemoryHangoutStore()..keepRoster(channel.chatRoom, before);
    final room = await open(tester, of: HangoutRoom(channel: channel, route: OfflineVoiceRoute(mine.id), name: 'Me', signer: KeysSigner(mine), store: store));
    await press(tester, 'Description');
    await tester.enterText(find.byKey(const ValueKey('about-words')), 'Unapproved change');
    await room.debugHear([(owner.id, {'t': 'roster', 'r': after.toJson()})]);
    await press(tester, 'Save');
    expect(room.about, isNull);
    expect(find.textContaining('Only the owner and admins can change'), findsOneWidget);
    expect(find.byKey(const ValueKey('about-words')), findsOneWidget);
  });

  /// Something to press that opens Maya's moderation over it.
  Widget moderate(HangoutRoom room) => Builder(
    builder: (context) => GestureDetector(
      onTap: () => Navigator.of(context).push(
        PageRouteBuilder<void>(
          pageBuilder: (_, _, _) => Center(
            child: HangoutModeration(room: room, id: 'a', name: 'Maya'),
          ),
        ),
      ),
      child: const Text('Moderate'),
    ),
  );

  testWidgets('an owner can change a caller’s role and must confirm a ban, each asked in place of the moderation', (tester) async {
    final room = await open(tester, screen: moderate);
    await press(tester, 'Moderate');
    await press(tester, 'Role');
    expect(find.text("Maya's role"), findsOneWidget);
    expect(find.byType(HangoutModeration), findsNothing);
    await press(tester, 'Member');
    expect(room.roster.roleOf('a').id, Role.member);
    await press(tester, 'Moderate');
    await press(tester, 'Ban');
    expect(find.byType(HangoutModeration), findsNothing);
    expect(find.textContaining('Ban Maya?'), findsOneWidget);
    expect(room.roster.banned, isEmpty);
    await press(tester, 'Ban');
    expect(room.roster.banned, contains('a'));
  });

  testWidgets('a space without an owner explains why its roles cannot be managed', (tester) async {
    final keys = NetKeys.generate();
    final room = await open(
      tester,
      of: HangoutRoom(channel: VoiceChannel.make('Friday hang'), route: OfflineVoiceRoute(keys.id), name: 'Me', signer: KeysSigner(keys), store: MemoryHangoutStore()),
    );
    expect(room.canManage, isFalse);
    expect(find.textContaining('before roles'), findsOneWidget);
    expect(find.text('Add a role'), findsNothing);
  });

  testWidgets('the member profile opens the role selector for a person the owner manages', (tester) async {
    final room = await open(
      tester,
      theme: 'dark',
      screen: (room) {
        room.present['a'] = const HangoutPerson('a', name: 'Maya');
        return SpaceMembers(room: room);
      },
    );
    await tester.tap(find.textContaining('Maya'));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('profile-more')));
    await settle(tester);
    await press(tester, 'Change role');
    await press(tester, 'Member');
    expect(room.roster.roleOf('a').id, Role.member);
  });

  testWidgets('removing a member closes moderation and leaves them free to return', (tester) async {
    final room = await open(tester, screen: moderate);
    await press(tester, 'Moderate');
    await press(tester, 'Remove from space');
    expect(room.roster.banned, isNot(contains('a')));
    expect(find.byType(HangoutModeration), findsNothing);
  });
}
