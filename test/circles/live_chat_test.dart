// The card for a circle's live space or chat, and the gatherings started from it (lib/circles/live_chat.dart). It
// counts only people who wrote lately, and never suggests inviting someone who is there already, away or blocked.

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/mentions.dart' show Mention;
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/gathering_alerts.dart';
import 'package:ghost_messaging/circles/live_chat.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/ui/circles/live_chat_card.dart';
import 'package:ghost_messaging/ui/common/common.dart' show GhostPage;
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/people/invite_people.dart';
import 'package:ghost_messaging/ui/chat/poll_card.dart';
import 'package:ghost_messaging/ui/people/standing.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/mention_alerts.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/list_harness.dart' show pumpScreen, settle;
import '../support/open_space_fakes.dart';
import '../support/space_call_harness.dart';
import '../support/space_store.dart';

int get _now => DateTime.now().millisecondsSinceEpoch;

HangoutMessage _post(String who, int at) => HangoutMessage(id: '$who-$at', from: who, name: who, text: 'Hello', at: at);

Future<HangoutRoom> _room({
  SpaceKind kind = SpaceKind.voice,
  List<HangoutMessage>? history,
  Map<String, (List<int>, int)>? votes,
  Map<String, Object?> extra = const {},
  FakeHub? hub,
  String me = 'me',
  String name = 'Lounge',
  String id = '2',
  Set<String> banned = const {},
}) async {
  final circle = Circle(
    seed: id == '2' ? '1' * 64 : id * 64,
    owner: '',
    manifest: CircleManifest(
      owner: '',
      name: 'Night Owls',
      version: 1,
      spaces: [CircleSpace(seed: id * 64, name: name, kind: kind, extra: extra)],
    ),
  );
  Circles.instance.all = [circle];
  final channel = circle.channels.single;
  final store = MemoryHangoutStore();
  store.keepRoster(channel.chatRoom, Roster.first(channel.owner).next(banned: banned));
  store.keepMessages(channel.chatRoom, history ?? [_post('Sam', _now - 600000)]);
  if (votes != null) {
    store.keepVotes(
      channel.chatRoom,
      jsonEncode({
        'plan': {for (final v in votes.entries) v.key: [v.value.$1, v.value.$2]},
      }),
    );
  }
  final room = HangoutRoom(channel: channel, route: FakeRoute(hub ?? FakeHub(), me), name: me, store: store);
  await room.open();
  for (final name in ['Maya', 'Sam', 'Leo', 'Alex']) {
    await room.greets(HangoutPerson(name, name: name));
  }
  Voice.instance.putHangout(room);
  addTearDown(room.close);
  return room;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() {
    for (final c in Circles.instance.all) {
      for (final channel in c.channels) {
        Voice.instance.putLook(channel.room, []);
      }
    }
    Voice.instance.clearHangouts();
    Circles.instance.all = [];
    Buddies.instance.all = [];
    MentionAlerts.showing = null;
  });

  test('a background subscriber is not a writer and old or future messages do not count', () async {
    final now = _now;
    final room = await _room(
      kind: SpaceKind.text,
      history: [_post('Sam', now - 300000), _post('Maya', now - 10), _post('Leo', now), _post('Alex', now + 1000000)],
    );
    final chat = LiveChat.read(room, now: now)!;
    expect(chat.writers, ['Leo', 'Maya']);
    expect(chat.active, isTrue);
    expect(LiveChat.read(room, now: now + 300000)!.active, isFalse);
    await room.close();
    expect(LiveChat.read(room)!.active, isFalse);
  });

  test('suggestions omit speakers, writers, self, blocked, banned and absent people and recheck on send', () async {
    final room = await _room(history: [_post('Alex', _now - 10)], banned: {'out'});
    Buddies.instance.all = [
      const Buddy(username: 'sam', id: 'Sam', key: ''),
      const Buddy(username: 'absent', id: 'absent', key: ''),
      const Buddy(username: 'leo', id: 'Leo', key: '', state: 'blocked'),
    ];
    await room.greets(const HangoutPerson('out', name: 'Banned'));
    Voice.instance.putLook(room.channel.room, ['Maya']);
    final chat = LiveChat.read(room)!;
    expect(chat.voice, ['Maya']);
    expect(chat.suggestions.single.id, 'Sam');
    expect(chat.suggestions.single.reason, 'Friend in this Circle');
    final selected = {'Sam'};
    final draft = chat.preview(selected)!;
    expect(draft.text, '@Sam Want to join voice here?');
    expect(chat.preview({'out', 'me'}), isNull);
    expect(room.messages, hasLength(1));
    Voice.instance.putLook(room.channel.room, ['Maya', 'Sam']);
    expect(await chat.invite(selected, draft.text), isFalse);
    Voice.instance.putLook(room.channel.room, []);
    expect(await chat.invite(selected, draft.text), isTrue);
    expect(room.messages.last.mentions.single.id, 'Sam');
    expect(room.messages.last.text, isNot(contains('uplink://')));
    expect(await chat.invite(selected, draft.text), isFalse);
    expect(Voice.instance.session, isNull);
  });

  test('a stale card cannot invite after leaving or losing permission', () async {
    final room = await _room();
    final chat = LiveChat.read(room)!;
    final draft = chat.preview({'Sam'})!;
    room.knows(factsOf(open: false));
    await pumpEventQueue();
    expect(await chat.invite({'Sam'}, draft.text), isFalse);
    expect(await chat.start(3, 15), isFalse);
    Circles.instance.all = [];
    expect(chat.refresh(), isNull);
  });

  test('SMS bridges and web spaces cannot receive gathering messages', () async {
    expect(LiveChat.read(await _room(kind: SpaceKind.text, extra: {'sms': 'sender'})), isNull);
    expect(LiveChat.read(await _room(kind: SpaceKind.text, extra: {'web': _now})), isNull);
  });

  test('a gathering uses a normal poll, counts its host once and permits withdrawal', () async {
    final room = await _room();
    final chat = LiveChat.read(room)!;
    expect(await chat.start(1, 15), isFalse);
    expect(await chat.start(4, 500), isFalse);
    expect(await chat.start(4, 30), isTrue);
    final poll = room.messages.last;
    expect(poll.poll?.options, PollSpec.gatheringOptions);
    expect(chat.refresh()!.featured!.count, 1);
    expect(await chat.start(4, 30), isFalse);
    expect(await room.vote(poll, const []), isTrue);
    expect(chat.refresh()!.featured!.count, 0);
    expect(LiveChat.read(room, now: poll.poll!.gathering!.until)!.featured, isNull);
    expect(Voice.instance.session, isNull);
  });

  test('two members exchange a gathering and a withdrawal in the same chat without joining a call', () async {
    final hub = FakeHub();
    final host = await _room(hub: hub, me: 'a' * 32);
    final friend = await _room(hub: hub, me: 'b' * 32);
    expect(await LiveChat.read(host)!.start(2, 15, activity: 'Co-op tonight'), isTrue);
    await Future<void>.delayed(Duration.zero);
    final plan = LiveChat.read(friend)!.featured!;
    expect(plan.count, 1);
    expect(plan.mine, isFalse);
    expect(plan.message.text, startsWith('Co-op tonight'));
    expect(await friend.vote(plan.message, const [0]), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(LiveChat.read(host)!.featured!.ready, isTrue);
    expect(await friend.vote(plan.message, const []), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(LiveChat.read(host)!.featured!.ready, isFalse);
    expect(Voice.instance.session, isNull);
  });

  for (final muted in [false, true]) {
    test('a threshold sends one invitation only to an opt-in, muted=$muted', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('ghost_messaging/sms'),
        (call) async => null,
      );
      final now = _now;
      final poll = HangoutMessage(
        id: 'plan',
        from: 'Maya',
        name: 'Maya',
        text: 'Anyone free?',
        at: now - 5000,
        poll: PollSpec(options: PollSpec.gatheringOptions, gathering: (needed: 2, until: now + 60000)),
      );
      final room = await _room(
        history: [poll],
        votes: {
          'Maya': (const [0], now - 2000),
          'Maya2': (const [0], now - 1000),
          'future': (const [0], now + 90000),
          'old': (const [0], now - 8000),
        },
      );
      await room.greets(const HangoutPerson('Maya', name: 'Maya', username: 'maya'));
      await room.greets(const HangoutPerson('Maya2', name: 'Maya', username: 'MAYA'));
      final notices = <MentionAlert>[];
      final app = AppState();
      final tracker = GatheringAlerts();
      var on = !muted;
      final alerts = MentionAlerts(notify: notices.add, cancel: (_) {}, inFront: () => false, on: () => on);
      expect(LiveChat.read(room)!.featured!.count, 1);
      tracker.changed(room, app, alerts);
      expect(notices, isEmpty);
      expect(await room.vote(poll, const [0]), isTrue);
      expect(LiveChat.read(room)!.featured!.ready, isTrue);
      tracker.changed(room, app, alerts);
      expect(jsonDecode(app.choice('gatherings_${room.channel.room}', '{}')), {'plan': now + 60000});
      on = true;
      tracker.changed(room, app, alerts);
      await room.vote(poll, const []);
      await room.vote(poll, const [0]);
      GatheringAlerts().changed(room, app, alerts);
      expect(notices.length, muted ? 0 : 1);
      if (!muted) expect(notices.single.key, 'space:${room.channel.room}');
      expect(Voice.instance.session, isNull);
      expect(room.messages, hasLength(1));
      await room.close();
    });
  }

  testWidgets('phone card shows a real call and offers an explicit, reviewed invitation', (tester) async {
    final h = await SpaceHarness.load(tester);
    final room = (await tester.runAsync(
      () => _room(
        history: [
          _post('Sam', _now - 600000),
          _post('Maya', _now - 120000).copyWith(text: 'Want to try the new map tonight?'),
          _post('Jo', _now - 30000).copyWith(text: 'We need one more. Who’s around?'),
        ],
      ),
    ))!;
    final channel = room.channel;
    Voice.instance.putLook(channel.room, ['Maya']);
    await h.shoot(
      tester,
      GhostPage(
        title: 'Messages',
        body: ListView(children: const [LiveChats()]),
      ),
      'live-chat',
      dir: '../build/live-preview',
      size: const Size(320, 740),
    );
    expect(find.text('Night Owls'), findsOneWidget);
    expect(find.text('#Lounge'), findsOneWidget);
    expect(find.text('1 in voice'), findsOneWidget);
    expect(find.text('Join'), findsOneWidget);
    expect(find.text('Open chat'), findsOneWidget);
    await tester.tap(find.text('Invite'));
    await tester.pump();
    expect(find.textContaining('new map', findRichText: true), findsNothing);
    expect(find.byKey(const ValueKey('suggest-Maya')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('suggest-Sam')));
    await tester.pump();
    expect(find.text('@Sam Want to join voice here?'), findsOneWidget);
    await h.again(tester, 'invite-review', dir: '../build/live-preview');
    expect(room.messages, hasLength(3));
    await tester.ensureVisible(find.text('Send invite'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send invite'));
    await roomSettled(tester);
    expect(room.messages.last.mentions.single.id, 'Sam');
    Voice.instance.putLook(channel.room, []);
    await tester.pump();
    expect(find.text('Join'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(room.close);
  });

  testWidgets('dark live card previews only recent eligible messages in time order', (tester) async {
    final h = await SpaceHarness.load(tester);
    final now = _now;
    final room = (await tester.runAsync(
      () => _room(
        history: [
          _post('Sam', now - 600000).copyWith(text: 'Expired excerpt'),
          _post('Jo', now - 270000).copyWith(text: 'Fourth from the end'),
          _post('Maya', now - 220000).copyWith(text: 'Want to try the new map tonight?'),
          _post('Eli', now - 100000).copyWith(text: 'I can play support. Grabbing my headset.'),
          _post('Jo', now - 8000).copyWith(text: 'We need one more. Who’s around?'),
          _post('blocked', now - 3000).copyWith(text: 'Blocked excerpt'),
        ],
      ),
    ))!;
    Buddies.instance.all = [const Buddy(username: 'blocked', id: 'blocked', key: '', state: 'blocked')];
    Voice.instance.putLook(room.channel.room, ['Maya', 'Jo']);
    await pumpScreen(
      tester,
      h.sheet,
      const Center(child: LiveChats()),
      AppState(),
      platform: 'desktop',
      theme: 'dark',
      size: const Size(668, 434),
    );
    final card = find.byType(LiveChatCard);
    final surface = find.descendant(of: card, matching: find.byType(Container)).first;
    expect(tester.getSize(surface).width, 638);
    expect(find.textContaining('Expired excerpt', findRichText: true), findsNothing);
    expect(find.textContaining('Blocked excerpt', findRichText: true), findsNothing);
    expect(find.textContaining('Fourth from the end', findRichText: true), findsNothing);
    final first = tester.getTopLeft(find.textContaining('new map', findRichText: true));
    final middle = tester.getTopLeft(find.textContaining('play support', findRichText: true));
    final last = tester.getTopLeft(find.textContaining('one more', findRichText: true));
    expect(first.dy, lessThan(middle.dy));
    expect(middle.dy, lessThan(last.dy));
    expect(find.text('2 in voice'), findsOneWidget);
    expect(find.text('Suggested invites'), findsOneWidget);
    await h.again(tester, 'live-room', dark: true, dir: '../build/live-preview');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(room.close);
  });

  testWidgets('quiet desktop invite card starts a gathering, with withdrawal in the chat', (tester) async {
    final h = await SpaceHarness.load(tester);
    final room = (await tester.runAsync(() => _room(kind: SpaceKind.text)))!;
    await pumpScreen(
      tester,
      h.sheet,
      InvitePeopleSheet(
        target: InviteTarget.space(room.channel, send: (_, _) async => throw StateError('No external sharing'), words: ''),
        contacts: () async => const [],
        canText: false,
      ),
      AppState(),
      platform: 'desktop',
      size: const Size(920, 760),
    );
    await h.again(tester, 'gather-desktop', dir: '../build/live-preview');
    expect(find.text('Quiet now'), findsNothing, reason: 'the sheet is for inviting, not for what goes on there');
    await tester.tap(find.text('I’m in if…'));
    await tester.pump();
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey('gather-activity')), matching: find.byType(EditableText)), 'Co-op tonight');
    await tester.pump();
    await tester.ensureVisible(find.text('15m'));
    await tester.tap(find.text('15m'));
    await tester.pump();
    await tester.ensureVisible(find.text('Post and count me in'));
    await tester.tap(find.text('Post and count me in'));
    await roomSettled(tester);
    final message = room.messages.last;
    expect(message.text, startsWith('Co-op tonight'));
    expect(message.poll!.gathering!.needed, 4);
    expect(find.textContaining('1/4'), findsOneWidget);
    await h.again(tester, 'gather-started', dir: '../build/live-preview');
    expect(find.text('Join'), findsNothing);
    await h.shoot(
      tester,
      GhostPage(
        title: 'Lounge',
        body: PollCard(room: room, message: message, maxWidth: 280),
      ),
      'gather-poll',
      dir: '../build/live-preview',
    );
    await tester.tap(find.text('Withdraw'));
    await roomSettled(tester);
    expect(find.textContaining('0/4'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(room.close);
  });

  group('live space controls', () {
    final voice = Voice.instance;
    Future<void> show(WidgetTester tester, {Widget content = const LiveChats()}) async {
      final h = await SpaceHarness.load(tester);
      await pumpScreen(tester, h.sheet, ListView(children: [content]), AppState(), size: const Size(690, 1150));
    }

    Future<void> tap(WidgetTester tester, String label) async {
      final item = find.text(label).last;
      await tester.ensureVisible(item);
      await tester.tap(item);
      await settle(tester);
    }

    testWidgets('a live space can be opened when attempts to join the call fail offline', (tester) async {
      final room = (await tester.runAsync(_room))!;
      voice.putLook(room.channel.room, ['Maya']);
      await show(tester);
      await tap(tester, 'Join');
      expect(find.textContaining('Couldn’t join Lounge'), findsOneWidget);
      expect(voice.session, isNull);
      await tap(tester, 'Open chat');
      expect(tester.widget<HangoutScreen>(find.byType(HangoutScreen)).channel.seed, room.channel.seed);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('guests can be cleared if they joined while an invitation was being reviewed', (tester) async {
      final room = (await tester.runAsync(_room))!;
      voice.putLook(room.channel.room, ['Maya']);
      await show(tester);
      await tap(tester, 'Invite');
      await tester.tap(find.byKey(const ValueKey('suggest-Sam')));
      await settle(tester);
      expect(find.textContaining('@Sam Want to join'), findsOneWidget);
      voice.putLook(room.channel.room, ['Maya', 'Sam']);
      await settle(tester);
      expect(find.text('Send invite'), findsNothing);
      await tap(tester, 'Clear selection');
      expect(find.textContaining('guest list changed'), findsNothing);
      expect(room.messages, hasLength(1));
    });

    testWidgets('ready groups, mentions, calls and active chats rotate in priority order', (tester) async {
      final now = _now;
      final circles = <Circle>[];
      Future<void> make(String id, String name, {List<HangoutMessage>? history, List<String> call = const [], Map<String, (List<int>, int)>? votes}) async {
        final room = (await tester.runAsync(() => _room(id: id, name: name, history: history, votes: votes)))!;
        circles.add(Circles.instance.all.single);
        if (call.isNotEmpty) voice.putLook(room.channel.room, call);
      }

      await make('2', 'Older', history: [_post('Sam', now - 5000), _post('Maya', now - 3000)]);
      await make(
        '3',
        'Mention',
        history: [
          HangoutMessage(id: 'hello', from: 'Maya', name: 'Maya', text: '@Me hello', at: now - 400, mentions: const [Mention(0, 3, 'me')]),
        ],
      );
      await make('4', 'Small', call: ['Sam']);
      await make('5', 'Large', call: ['Sam', 'Maya']);
      await make('6', 'Recent', history: [_post('Maya', now - 400), _post('Sam', now - 300)]);
      await make(
        '7',
        'Gathering',
        history: [
          HangoutMessage(
            id: 'plan',
            from: 'Maya',
            name: 'Maya',
            text: 'Co-op?',
            at: now - 3000,
            poll: PollSpec(options: PollSpec.gatheringOptions, gathering: (needed: 2, until: now + 60000)),
          ),
        ],
        votes: {
          'Maya': (const [0], now - 2000),
          'me': (const [0], now - 1000),
        },
      );
      Circles.instance.all = circles;
      await show(tester);
      for (final (index, name) in ['Gathering', 'Mention', 'Large', 'Small', 'Recent', 'Older'].indexed) {
        expect(find.text('#$name'), findsOneWidget);
        if (index == 0) expect(find.textContaining('Your group is ready'), findsOneWidget);
        if (index == 1) expect(find.text('You were mentioned'), findsOneWidget);
        await tap(tester, '${index + 1}/6');
      }
      expect(find.text('#Gathering'), findsOneWidget);
    });

    testWidgets('several posts by the same writer count once on the activity card', (tester) async {
      final now = _now;
      final room = (await tester.runAsync(() => _room(history: [_post('Maya', now - 2000), _post('Maya', now - 500)])))!;
      await show(tester, content: LiveChatCard(chat: LiveChat.read(room, now: now)!));
      expect(find.text('1 writer in the last 5 min'), findsOneWidget);
      expect(find.textContaining('writers in the last'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(room.close);
    });

    testWidgets('the invite sheet of a room does not say who wrote there, nor that it is connecting', (tester) async {
      final room = (await tester.runAsync(() => _room(history: [_post('Maya', _now - 1200)])))!;
      await show(tester, content: LiveChats(channel: room.channel));
      expect(find.byType(LiveChatCard), findsOneWidget);
      expect(find.text('1 writer in the last 5 min'), findsNothing);
      await tester.runAsync(room.close);
      await settle(tester);
      expect(find.text('Connecting…'), findsNothing);
      expect(find.text('Join'), findsNothing);
    });

    testWidgets('the gathering poll distinguishes a ready group, a disconnected room and an ended invitation', (tester) async {
      final now = _now;
      HangoutMessage plan(int until) => HangoutMessage(
        id: 'plan',
        from: 'Maya',
        name: 'Maya',
        text: 'Join?',
        at: now - 90000,
        poll: PollSpec(options: PollSpec.gatheringOptions, gathering: (needed: 2, until: until)),
      );
      final poll = plan(now + 60000);
      final room = (await tester.runAsync(
        () => _room(
          history: [poll],
          votes: {
            'Maya': (const [0], now - 2000),
            'Sam': (const [0], now - 1000),
          },
        ),
      ))!;
      Widget bubble(HangoutMessage p) => GatheringBubble(room: room, message: p, maxWidth: 450);
      await show(tester, content: bubble(poll));
      expect(find.textContaining('Group ready'), findsOneWidget);
      expect(find.text('2'), findsOneWidget, reason: 'how many it takes');
      expect(find.byType(StandingFace), findsNWidgets(2));
      await tester.runAsync(room.close);
      await settle(tester);
      expect(find.textContaining('Connecting…'), findsOneWidget);
      await show(tester, content: bubble(plan(now - 1000)));
      expect(find.textContaining('Ended'), findsOneWidget);
      expect(find.byType(StandingFace), findsNothing);
    });

    testWidgets('the call card highlights the current speaker and follows mute state', (tester) async {
      final room = (await tester.runAsync(_room))!;
      final media = FakeMedia();
      final session = VoiceSession(channel: room.channel, route: FakeRoute(FakeHub(), room.me), media: media, name: 'Me');
      voice.session = session;
      addTearDown(() => voice.session = null);
      session.members['Sam'] = VoiceMember('Sam', name: 'Sam');
      await show(tester);
      media.levels.value = {'Sam': 0.8};
      await settle(tester);
      expect(find.textContaining('Sam speaking'), findsOneWidget);
      session.members['Sam'] = VoiceMember('Sam', name: 'Sam', muted: true);
      media.levels.value = {'Sam': 0.9};
      await settle(tester);
      expect(find.textContaining('Sam speaking'), findsNothing);
    });
  });
}
