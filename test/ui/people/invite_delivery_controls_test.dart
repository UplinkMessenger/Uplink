// Inviting people to a space, a circle or a call (lib/ui/people/invite_people.dart): friends in the app, others by a shared
// link. A failed send can be tried again without leaving the sheet.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circle.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/inbox/people.dart';
import 'package:ghost_messaging/ui/people/add_friend_drawer.dart';
import 'package:ghost_messaging/ui/people/invite_people.dart';
import 'package:ghost_messaging/ui/spaces/space_invite.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/voice.dart';

import '../../support/list_harness.dart';
import '../../support/open_space_fakes.dart' show FakeHub, FakeMedia, FakeRoute;
import '../../support/profile_actions.dart';

const _buddy = Buddy(username: 'riley', name: 'Riley Park', id: 'riley-id', key: 'key');
const _phone = '+15550100042';

class _KnownNumbers extends Fake implements Friends {
  @override
  bool isFriend(String address) => address == _phone;
  @override
  String? idOf(String address) => isFriend(address) ? _buddy.id : null;
}

void main() {
  late ProfileFriends friends;
  final shared = <(String, String)>[];
  final channel = VoiceChannel(seed: '62' * 32, name: 'Painting club', kind: SpaceKind.text);
  final circle = Circle(
    seed: '73' * 32,
    owner: 'host',
    manifest: CircleManifest.placeholder(owner: 'host', name: 'Ceramicists'),
  );
  setUp(() async {
    friends = ProfileFriends();
    await startProfile(friends);
    Friends.instance = _KnownNumbers();
    addTearDown(() => Friends.instance = null);
    shared.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async {
        if (call.method == 'shareText') {
          final args = call.arguments as Map;
          shared.add((args['subject'] as String, args['text'] as String));
        }
        if (call.method == 'searchContacts') {
          return [
            {'name': 'Riley from phone', 'address': _phone},
            {'name': 'Jamie from phone', 'address': '+15550100036'},
            {'name': 'No number', 'address': ''},
          ];
        }
        return null;
      },
    );
  });
  Future<void> start(WidgetTester t) async {
    await pumpScreen(t, await loadSheet(t), const Center(child: Text('Start')), AppState(), size: const Size(700, 980));
  }

  Future<void> open(
    WidgetTester t, {
    Future<List<Someone>> Function()? contacts,
    Future<List<Buddy>> Function(VoiceChannel, List<Buddy>)? send,
  }) async {
    await start(t);
    final context = t.element(find.text('Start'));
    unawaited(
      showSpaceInvite(
        context,
        channel,
        buddies: friends,
        contacts: contacts,
        send: send ?? (_, _) async => [],
        canText: true,
      ),
    );
    await settle(t);
    expect(t.widget<InvitePeopleSheet>(find.byType(InvitePeopleSheet)).usagePage, 'drawer/invite');
  }

  Future<void> tap(WidgetTester t, String label) async {
    await t.ensureVisible(find.text(label).first);
    await t.tap(find.text(label).first);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  testWidgets('A matching friend and contact are invited in the app once, even after a failed send and retry', (
    t,
  ) async {
    friends.all = [_buddy];
    final sent = <List<Buddy>>[];
    await open(
      t,
      send: (space, to) async {
        expect(space, same(channel));
        sent.add(to);
        if (sent.length == 1) throw StateError('Delivery is offline');
        return [];
      },
    );
    expect(find.text('Riley from phone'), findsNothing);
    expect(find.text('No number'), findsNothing);
    expect(find.text('Jamie from phone'), findsOneWidget);
    await tap(t, 'Riley Park');
    await tap(t, 'Send invite');
    expect(find.textContaining('Delivery is offline'), findsWidgets);
    expect(find.byType(InvitePeopleSheet), findsOneWidget);
    await tap(t, 'Send invite');
    expect(sent, [
      [_buddy],
      [_buddy],
    ]);
    expect(shared, isEmpty);
    expect(find.text('Invited Riley Park'), findsWidgets);
    expect(find.byType(InvitePeopleSheet), findsNothing);
    await close(t);
  });
  testWidgets('Denied contacts explain what happened and leave the add-friend route usable', (t) async {
    await open(t, contacts: () async => throw StateError('Access denied'));
    expect(find.textContaining("Your contacts can't be read here"), findsOneWidget);
    await tap(t, 'Add a friend');
    expect(find.byType(InvitePeopleSheet), findsNothing);
    expect(find.byType(AddFriendDrawer), findsOneWidget);
    expect(shared, isEmpty);
    await close(t);
  });
  testWidgets('Tapping outside the invitation closes it without sharing', (t) async {
    await open(t, contacts: () async => []);
    await t.tapAt(const Offset(10, 120));
    await settle(t);
    expect(find.byType(InvitePeopleSheet), findsNothing);
    expect(shared, isEmpty);
    await close(t);
  });
  for (final label in ['Text an invite', 'Share link…']) {
    testWidgets('Space $label outside the shell hands the complete invite to the platform', (t) async {
      await open(t, contacts: () async => []);
      await tap(t, label);
      expect(find.byType(InvitePeopleSheet), findsNothing);
      expect(shared, [(channel.name, spaceInviteWords(channel))]);
      await close(t);
    });
  }
  testWidgets('Circle invite includes the circle link when opened from outside the app shell', (t) async {
    await start(t);
    final context = t.element(find.text('Start'));
    unawaited(
      showCircleInvitePeople(context, circle, buddies: friends, contacts: () async => [], send: (_, _) async => []),
    );
    await settle(t);
    await tap(t, 'Text an invite');
    expect(shared, [(circle.name, 'Join my circle Ceramicists on Uplink: ${circle.link}')]);
    expect(find.byType(InvitePeopleSheet), findsNothing);
    await close(t);
  });
  testWidgets('An active call marks existing participants and does not invite them again', (t) async {
    friends.all = [_buddy];
    final previous = Voice.instance.session;
    final room = VoiceChannel(seed: '21' * 32, name: 'Reading room');
    final call = VoiceSession(channel: room, route: FakeRoute(FakeHub(), 'me'), media: FakeMedia(), name: 'Me')
      ..members[_buddy.id] = const VoiceMember('riley-id', name: 'Riley Park');
    Voice.instance.session = call;
    addTearDown(() {
      Voice.instance.session = previous;
      call.dispose();
    });
    final sent = <Buddy>[];
    await start(t);
    unawaited(
      showSpaceInvite(
        t.element(find.text('Start')),
        room,
        buddies: friends,
        contacts: () async => [],
        send: (_, people) async {
          sent.addAll(people);
          return [];
        },
      ),
    );
    await settle(t);
    expect(find.text('In the space'), findsOneWidget);
    await tap(t, 'Riley Park');
    expect(find.text('Send invite'), findsNothing);
    expect(sent, isEmpty);
    expect(shared, isEmpty);
    await close(t);
  });

  testWidgets('A visitor cannot distribute a standalone link to a blended space', (t) async {
    await start(t);
    final context = t.element(find.text('Start'));
    await showSpaceInvite(context, VoiceChannel(seed: '28' * 32, name: 'Weekend blend', blend: true));
    await settle(t);
    expect(find.byType(InvitePeopleSheet), findsNothing);
    expect(find.text('People come into a blend with their circle.'), findsWidgets);
    expect(shared, isEmpty);
    await close(t);
  });
}
