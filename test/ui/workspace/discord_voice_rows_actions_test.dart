// Discord's voice and stage channels in a server's list (lib/ui/workspace/discord_voice_rows.dart): who is in them, who
// is talking, and joining, with a full or blocked channel never asked for.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/discord_voice.dart';
import 'package:ghost_messaging/ui/shell/sidebar_voice.dart';
import 'package:ghost_messaging/ui/calls/voice_screen.dart';
import 'package:ghost_messaging/ui/workspace/discord_voice_rows.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../../support/list_harness.dart';
import '../../support/open_space_fakes.dart';
import '../../support/space_call_harness.dart';

class _Helper extends Fake implements AccountHelper {
  late final events = StreamController<Map<String, Object?>>.broadcast(sync: true);
  final calls = <(String, Map<String, Object?>)>[];
  @override
  String get myServiceId => 'me';
  @override
  bool get hasProfiles => false;
  @override
  String? faceOf(String user) => null;
  @override
  Stream<Map<String, Object?>> get voiceEvents => events.stream;
  @override
  Future<Object?> askVoice(String op, Map<String, Object?> args) async {
    calls.add((op, args));
    return null;
  }
}

void main() {
  const ann = DiscordVoicer(id: 'a', name: 'Ann', speaking: true);
  const abe = DiscordVoicer(id: 'b', name: 'Abe', deafened: true);
  const guild = 'Club';
  const stage = DiscordVoiceChannel(id: '1', name: 'Lounge', stage: true, canSpeak: false, people: [ann, abe]);
  final voice = Voice.instance;
  late _Helper helper;
  late BuildContext origin;
  final current = discordCallChannel(guild: guild, channel: stage.id, name: stage.name);
  setUp(() => helper = _Helper());
  tearDown(() {
    voice.joining = null;
    voice.session = null;
    unawaited(helper.events.close());
  });

  Future<void> show(WidgetTester t, {Widget? content}) async {
    final h = await SpaceHarness.load(t);
    final app = AppState()..setLook(Look.mist);
    await pumpScreen(
      t,
      h.sheet,
      Center(
        child: Builder(
          builder: (context) {
            origin = context;
            return content ?? const Text('Home');
          },
        ),
      ),
      app,
      size: const Size(690, 980),
    );
  }

  testWidgets('a blocked channel and a full channel never contact the helper', (t) async {
    await show(t);
    await joinDiscordVoice(origin, helper, guild, const DiscordVoiceChannel(id: '9', name: 'Private', canConnect: false));
    await settle(t);
    expect(find.textContaining("You can't join this voice channel"), findsOneWidget);
    await joinDiscordVoice(origin, helper, guild, const DiscordVoiceChannel(id: '10', name: 'Locked', limit: 1, people: [ann]));
    await settle(t);
    expect(find.textContaining('This voice channel is full'), findsOneWidget);
    expect(helper.calls, isEmpty);
    expect(helper.events.hasListener, isFalse);
  });

  testWidgets('tapping a channel that is still connecting does not leak a second subscription', (t) async {
    await show(t);
    voice.joining = current;
    await joinDiscordVoice(origin, helper, guild, stage);
    await settle(t);
    expect(helper.calls, isEmpty);
    expect(helper.events.hasListener, isFalse);
    expect(voice.joining, same(current));
    expect(find.byType(VoiceScreen), findsNothing);
  });

  testWidgets('an active channel reopens its own call, respecting guild identity', (t) async {
    await show(t);
    final live = VoiceSession(channel: current, route: FakeRoute(FakeHub(), 'me'), media: FakeMedia(), name: 'Me')..joined = true;
    voice.session = live;
    expect(discordCallIn(guild, stage.id), same(live));
    expect(discordCallIn('other', stage.id), isNull);
    await joinDiscordVoice(origin, helper, guild, stage);
    await settle(t);
    expect(find.byType(VoiceScreen), findsOneWidget);
    expect(helper.calls, isEmpty);
    expect(helper.events.hasListener, isFalse);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('stage and voice rows show occupancy, a lone speaker and the active channel', (t) async {
    final opened = <String>[];
    const channels = [
      stage,
      DiscordVoiceChannel(id: '2', name: 'Desk', limit: 2),
      DiscordVoiceChannel(id: '3', name: 'Team', stage: true, people: [abe]),
      DiscordVoiceChannel(id: '4', name: 'Work', people: [abe]),
    ];
    await show(
      t,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [for (final c in channels) DiscordVoiceTile(channel: c, here: c == stage, onPress: () => opened.add(c.id))],
      ),
    );
    expect(find.text('Ann is talking'), findsOneWidget);
    expect(find.text('0/2'), findsOneWidget);
    expect(find.text('Stage · 1 in it'), findsOneWidget);
    expect(find.text('1 in voice'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('workspace-voice-1')));
    expect(opened, ['1']);
  });

  testWidgets('the live speaking indicator follows helper events instead of the stale channel snapshot', (t) async {
    final route = DiscordVoiceRoute(link: helper, channel: current, guild: guild, channelId: stage.id, myUserId: 'me');
    final s = VoiceSession(channel: current, route: route, media: FakeMedia(), name: 'Me');
    await t.runAsync(() => route.join(current.room, ''));
    var opened = false;
    await show(
      t,
      content: DiscordVoicePeople(channel: stage, helper: helper, session: s, onPress: () => opened = true),
    );
    List<String> talking() => [
      for (final p in t.widget<SidebarVoicePeople>(find.byType(SidebarVoicePeople)).people)
        if (p.speaking) p.name,
    ];
    expect(talking(), isEmpty);
    helper.events.add({'ev': 'voice_speaking', 'who': 'b', 'speaking': true});
    await settle(t);
    expect(talking(), ['Abe']);
    helper.events.add({'ev': 'voice_speaking', 'who': 'b', 'speaking': false});
    await settle(t);
    expect(talking(), isEmpty);
    await t.tap(find.text('Abe'));
    expect(opened, isTrue);
    await t.pumpWidget(const SizedBox());
    route.leave(current.room);
    unawaited(route.close());
    await t.pump();
    expect(helper.events.hasListener, isFalse);
  });

  testWidgets('a failed Discord join closes its channel subscription and explains the error', (t) async {
    await show(t);
    await joinDiscordVoice(
      origin,
      helper,
      guild,
      stage,
      join: (channel, {required via}) async {
        expect(channel.room, current.room);
        expect(via.stage, isTrue);
        throw StateError('helper unavailable');
      },
    );
    await settle(t);
    expect(helper.events.hasListener, isFalse);
    expect(find.textContaining('helper unavailable'), findsOneWidget);
    expect(voice.session, isNull);
  });

  testWidgets('the stage audience enters muted and receives errors only while their channel is mounted', (t) async {
    await show(t);
    late DiscordVoiceRoute route;
    await joinDiscordVoice(
      origin,
      helper,
      guild,
      stage,
      join: (channel, {required via}) async {
        route = via;
        await t.runAsync(() => route.join(channel.room, ''));
        voice.session = VoiceSession(channel: channel, route: route, media: FakeMedia(), name: 'Me')..joined = true;
      },
    );
    await settle(t);
    expect(voice.session!.muted, isTrue);
    expect(find.byType(VoiceScreen), findsOneWidget);
    Navigator.of(t.element(find.byType(VoiceScreen))).pop();
    await settle(t);
    route.onVideoError!('No camera');
    await settle(t);
    expect(find.text('No camera'), findsOneWidget);
    helper.events.add({'ev': 'voice_ended', 'error': ''});
    await settle(t);
    expect(find.textContaining('Discord ended the call.'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    route.onVideoError!('Disconnected');
    expect(t.takeException(), isNull);
    unawaited(route.close());
    await t.pump();
    expect(helper.events.hasListener, isFalse);
  });

  testWidgets('outside a call the default channel list shows who is talking from the workspace roster', (t) async {
    final h = await SpaceHarness.load(t);
    var opened = false;
    await pumpScreen(
      t,
      h.sheet,
      Column(
        children: [
          DiscordVoiceTile(channel: stage, here: false, onPress: () => opened = true),
          DiscordVoicePeople(channel: stage, helper: helper, onPress: () => opened = true),
        ],
      ),
      AppState(),
    );
    final roster = t.widget<SidebarVoicePeople>(find.byType(SidebarVoicePeople));
    expect(roster.people.where((p) => p.speaking).single.name, 'Ann');
    expect(find.byKey(const ValueKey('workspace-voice-1-b-deaf')), findsOneWidget);
    await t.tap(find.text('Lounge'));
    expect(opened, isTrue);
    expect(helper.events.hasListener, isFalse);
  });
}
