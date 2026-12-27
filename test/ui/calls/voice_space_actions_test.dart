// Making, joining, inviting to and leaving spaces from the Spaces page (lib/ui/calls/voice_screen.dart).
// Most of it runs with no relay, and the page must say so and lose nothing.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/calls/voice_screen.dart';
import 'package:ghost_messaging/ui/spaces/space_invite.dart' show showSpaceInvite;
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/friend_calls.dart';
import 'package:ghost_messaging/voice/remote_call.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';

void main() {
  final v = Voice.instance;

  Future<void> show(WidgetTester tester, Widget screen) async {
    final h = await SpaceHarness.load(tester);
    await pumpScreen(tester, h.sheet, screen, AppState(), size: const Size(810, 1120));
  }

  Future<void> press(WidgetTester tester, Finder finder, {bool held = false}) async {
    await tester.ensureVisible(finder);
    await settle(tester);
    if (held) {
      await tester.longPress(finder);
    } else {
      await tester.tap(finder);
    }
    await settle(tester);
  }

  tearDown(() async {
    v.ringing = null;
    v.offers = [];
    await v.clearTestSpaces();
    v.clearHangouts();
    v.viewing = null;
    Buddies.instance.all = [];
  });

  testWidgets('a new texting space can be made when a selected friend is offline', (tester) async {
    Buddies.instance.all = [const Buddy(username: 'maya', name: 'Maya', id: 'abc', key: '')];
    await show(tester, const VoiceScreen());
    expect(find.textContaining('Every group of friends'), findsOneWidget);
    await press(tester, find.bySemanticsLabel('New space'));
    await tester.enterText(find.byType(EditableText).first, '  Planning  ');
    await press(tester, find.text('Text'));
    await press(tester, find.bySemanticsLabel('Maya').last);
    await press(tester, find.byKey(const ValueKey('new-space-make')));
    expect(v.own.single.name, 'Planning');
    expect(v.own.single.kind, SpaceKind.text);
    expect(find.textContaining("couldn't reach Maya"), findsOneWidget);
    final opened = tester.widget<HangoutScreen>(find.byType(HangoutScreen)).channel;
    expect((opened.wire, opened.web), (v.own.single.wire, v.own.single.web));
    expect(v.session, isNull);
  });

  testWidgets('a new call keeps its space after the join fails offline', (tester) async {
    await show(tester, const NewChannelScreen());
    await tester.enterText(find.byType(EditableText).first, 'Team');
    await press(tester, find.byKey(const ValueKey('new-space-make')));
    expect(v.own.single.name, 'Team');
    expect(v.own.single.hasVoice, isTrue);
    expect(v.session, isNull);
    expect(find.textContaining("Couldn't join"), findsOneWidget);
    expect(find.byType(VoiceScreen), findsOneWidget);
    await press(tester, find.text('Team'));
    final opened = tester.widget<HangoutScreen>(find.byType(HangoutScreen)).channel;
    expect((opened.wire, opened.web), (v.own.single.wire, v.own.single.web));
  });

  testWidgets('joining a group from Spaces reports a disconnected relay', (tester) async {
    final group = VoiceChannel.ofGroup('film', 'Film club');
    v.own = [group];
    await show(tester, const VoiceScreen());
    await press(tester, find.text(group.name));
    expect(find.textContaining("Couldn't join"), findsOneWidget);
    expect(v.session, isNull);
  });

  testWidgets('opening settings offline explains why, deleting a space requires confirmation', (tester) async {
    final c = VoiceChannel.make('Friday');
    await v.takeShared(c);
    v.view(c);
    await show(
      tester,
      Center(
        child: Builder(
          builder: (context) => GestureDetector(onLongPress: () => showHangoutMenu(context, c), child: Text(c.name)),
        ),
      ),
    );
    final tile = find.text(c.name);
    await press(tester, tile, held: true);
    await press(tester, find.text('Settings and permissions'));
    expect(find.textContaining("settings can't be reached"), findsOneWidget);
    Navigator.pop(tester.element(find.byType(HangoutSettingsScreen)));
    await settle(tester);
    await press(tester, tile, held: true);
    await press(tester, find.text('Delete space'));
    expect(find.textContaining('Delete Friday?'), findsOneWidget);
    expect([for (final channel in v.own) (channel.wire, channel.web)], [(c.wire, c.web)]);
    await press(tester, find.text('Delete space'));
    expect(v.own, isEmpty);
    expect(v.viewing, isNull);
    expect(find.text('Deleted Friday'), findsOneWidget);
  });

  testWidgets('copying an invitation uses the shareable link, leaving only forgets the local copy', (tester) async {
    final c = VoiceChannel.make('Book club');
    await v.takeShared(c);
    v.view(c);
    await show(
      tester,
      Center(
        child: Builder(
          builder: (context) => Column(
            children: [
              GestureDetector(
                onTap: () => showSpaceInvite(context, c, contacts: () async => const [], compose: (_) {}, canText: false),
                child: const Text('Invite'),
              ),
              GestureDetector(onTap: () => confirmLeaveHangout(context, c), child: const Text('Leave')),
            ],
          ),
        ),
      ),
    );
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    await press(tester, find.text('Invite'));
    await press(tester, find.byKey(const ValueKey('invite-copy')));
    expect(copied, c.link);
    expect(find.textContaining('Invite link copied'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await press(tester, find.text('Leave'));
    expect([for (final channel in v.own) (channel.wire, channel.web)], [(c.wire, c.web)]);
    await press(tester, find.text('Leave space'));
    expect(v.own, isEmpty);
    expect(v.viewing, isNull);
    expect(find.text('Left Book club'), findsOneWidget);
  });

  testWidgets('accepting a texting invitation without voice adds it just once', (tester) async {
    final previous = FriendCalls.instance;
    final calls = FriendCalls.instance = FriendCalls();
    addTearDown(() => FriendCalls.instance = previous);
    addTearDown(calls.close);
    final offered = VoiceChannel.make('Plans', kind: SpaceKind.text);
    expect(await v.offerSpace(offered, 'Maya'), isTrue);
    final c = v.offers.single.channel;
    expect(c.wire, offered.wire);
    expect((v.ringing?.channel, v.ringing?.from, v.ringing?.offer, v.ringing?.invite), (c, 'Maya', true, true));
    expect(v.own, isEmpty);
    await show(tester, const RingCard());
    await press(tester, find.byKey(const ValueKey('ring-answer')));
    expect(v.ringing, isNull);
    expect(v.offers, isEmpty);
    expect([for (final channel in v.own) (channel.wire, channel.web)], [(c.wire, c.web)]);
    expect((v.own.single.wire, v.own.single.web), (offered.wire, offered.web));
    expect(v.session, isNull);
    expect(find.text('Join'), findsNothing);
  });

  testWidgets('answering a call while offline reports the problem without dropping the ring', (tester) async {
    final c = VoiceChannel.make('Private call');
    final ring = VoiceRing(c, 'Maya', DateTime.now(), call: 'call-id', video: true);
    v.ringing = ring;
    await show(tester, const RingCard());
    await press(tester, find.byKey(const ValueKey('ring-answer')));
    expect(v.ringing, ring);
    expect(v.session, isNull);
    expect(find.textContaining("Couldn't join"), findsOneWidget);
    expect(find.text('Answer'), findsOneWidget);
  });

  testWidgets('a quiet group keeps its saved last call time until someone joins again', (tester) async {
    final h = await SpaceHarness.load(tester);
    final channel = VoiceChannel.ofGroup('quiet', 'Book club');
    final time = DateTime(2024, 4, 3, 13, 7);
    final app = AppState()..keep('voice_seen', jsonEncode({channel.room: time.millisecondsSinceEpoch}));
    final previous = RemoteCall.instance;
    RemoteCall.instance = RemoteCall();
    await v.start(app);
    RemoteCall.instance.dispose();
    RemoteCall.instance = previous;
    addTearDown(() {
      v.testApp = null;
      v.putLook(channel.room, const []);
    });
    // As a space's row in Messages asks (lib/ui/chat/conversations.dart).
    await pumpScreen(tester, h.sheet, Text(channel.name), app);
    expect(v.live(channel), isFalse);
    expect(v.lastActive(channel), time);
    v.putLook(channel.room, ['maya']);
    await settle(tester);
    expect(v.live(channel), isTrue);
    expect(v.lastActive(channel)!.isAfter(time), isTrue);
  });
}
