import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaStream;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/discord_voice.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/sms.dart' show Sms, SmsCalls;
import 'package:ghost_messaging/ui/common/common.dart' show Avatar, showChoices;
import 'package:ghost_messaging/ui/calls/screen_share.dart' show discordGoLiveChoice, toggleScreenShare, ScreenChoices;
import 'package:ghost_messaging/ui/shell/sidebar_voice.dart';
import 'package:ghost_messaging/ui/workspace/workspace_screen.dart' show WorkspaceScreen, workspaceListsMade;
import 'package:ghost_messaging/voice/call_wait.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:uplink_voice/rtc.dart' show PeerLink;
import 'package:ghost_messaging/voice/voice.dart';

import 'inbox_account_helper_test.dart' show FakeHelper, settle;
import '../support/space_call_harness.dart';

/// Discord's voice channels joined as the person through the Discord helper (lib/inbox/discord_voice.dart,
/// native/bridges/discord/PROTOCOL.md Voice): the app's own call over a route that is the helper, tried against a
/// stand-in for it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
    dir = Directory.systemTemp.createTempSync('ghost-discord-voice');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  const ann = {'id': '11', 'name': 'Ann Lee', 'muted': true};
  const ben = {'id': '12', 'name': 'Benny'};

  test('a generic join cannot send a Discord channel to the Uplink hub', () async {
    final c = discordCallChannel(guild: '100', channel: '300', name: 'Lounge');
    await expectLater(Voice.instance.join(c), throwsA(isA<StateError>().having((e) => e.message, 'reason', contains('Discord server'))));
  });

  test('Discord audio waits for each helper response before sending early ICE', () async {
    final link = _Link();
    final offered = Completer<Object?>(), answered = Completer<Object?>();
    link.answer = (op, a) => switch (op) {
      'voice_join' => {'people': [ann, ben]},
      'voice_offer' when a['who'] == '11' => offered.future,
      'voice_offer' => {'sdp': 'answer'},
      'voice_connect' => {'sdp': 'offer'},
      'voice_answer' => answered.future,
      _ => null,
    };
    final c = discordCallChannel(guild: '100', channel: '300', name: 'Lounge');
    final route = DiscordVoiceRoute(link: link, channel: c, guild: '100', channelId: '300', myUserId: '9');
    final media = _Media()..earlyIce = true;
    final s = VoiceSession(channel: c, route: route, media: media, name: 'Me');
    route.attach(s);
    addTearDown(() async {
      await s.leave();
      route.detach();
    });
    expect(CallWait.of(s, joining: true)?.detail, 'Joining Discord voice');
    await s.join();
    expect(s.members.keys, ['discord:11', 'discord:12']);
    CallWait? wait(PeerLink a, PeerLink b) => CallWait.of(s, joining: false, links: {'discord:11': a, 'discord:12': b});
    expect(wait(PeerLink.connecting, PeerLink.connecting)?.detail, 'Setting up Discord audio');
    expect(wait(PeerLink.failed, PeerLink.failed)?.detail, 'Retrying Discord audio');
    expect(wait(PeerLink.connecting, PeerLink.connected), isNull);
    final ice = link.asked.where((a) => a.$1 == 'voice_ice').map((a) => a.$2['who']);
    await _until(() => ice.isNotEmpty);
    expect(ice, ['12'], reason: 'Ben can connect while Ann is still negotiating');
    offered.complete({'sdp': 'answer'});
    await _until(() => ice.length == 2);
    expect(ice, ['12', '11']);
    link.event({'ev': 'voice_member', 'person': {'id': '13'}});
    await _until(() => link.asked.any((a) => a.$1 == 'voice_answer'));
    expect(ice, ['12', '11'], reason: 'a helper-initiated connection waits for voice_answer');
    answered.complete(null);
    await _until(() => ice.length == 3);
    expect(ice, ['12', '11', '13']);
  });

  test('a late helper answer cannot send ICE to a replacement connection', () async {
    final link = _Link();
    final reply = Completer<Object?>();
    link.answer = (op, a) => switch (op) {
      'voice_join' => {'people': [ann]},
      'voice_offer' => reply.future,
      'voice_connect' => {'sdp': 'new offer'},
      _ => null,
    };
    final c = discordCallChannel(guild: '100', channel: '300', name: 'Lounge');
    final route = DiscordVoiceRoute(link: link, channel: c, guild: '100', channelId: '300', myUserId: '9');
    final media = _Media()..earlyIce = true;
    final s = VoiceSession(channel: c, route: route, media: media, name: 'Me');
    route.attach(s);
    await s.join();
    await _until(() => link.asked.any((a) => a.$1 == 'voice_offer'));
    link.event({'ev': 'voice_member', 'person': ann, 'gone': true});
    link.event({'ev': 'voice_member', 'person': ann});
    await _until(() => link.asked.any((a) => a.$1 == 'voice_ice'));
    reply.complete({'sdp': 'old answer'});
    await settle();
    expect(link.asked.where((a) => a.$1 == 'voice_ice').single.$2['candidate'], {'candidate': 'from answer'});
    expect(media.log, isNot(contains('took answer from discord:11')));
    await s.leave();
    route.detach();
  });

  test('a call over the helper: who is there, offers and answers through it, someone coming and going, mute, Discord ending it', () async {
    final link = _Link();
    link.answer = (op, a) => switch (op) {
      'voice_join' => {
        'people': [
          ann,
          {'id': '9', 'name': 'Me'},
        ],
        'dave': 1,
      },
      'voice_offer' => {'sdp': 'helper-answer-${a['who']}'},
      'voice_connect' => {'sdp': 'helper-offer-${a['who']}'},
      _ => null,
    };
    final c = discordCallChannel(guild: '100', channel: '300', name: 'Lounge');
    expect(isDiscordVoice(c), isTrue);
    expect(c.hangout, isFalse, reason: 'no room on the relay');
    expect(
      discordCallChannel(guild: '100', channel: '300', name: 'Lounge').seed,
      c.seed,
      reason: 'the same channel is the same call',
    );
    final route = DiscordVoiceRoute(link: link, channel: c, guild: '100', channelId: '300', myUserId: '9');
    final media = _Media();
    final s = VoiceSession(channel: c, route: route, media: media, name: 'Me', directWith: (_) => true);
    var putOut = false;
    s.onPutOut = () => putOut = true;
    String? ended;
    route.onEnded = (why) => ended = why;
    route.attach(s);
    expect(s.videoLocked, isTrue, reason: 'waiting for permission');

    await s.join();
    expect(s.videoLocked, isTrue, reason: 'old helper');
    await _until(() => media.log.contains('took answer from discord:11'));
    expect(link.asked.first.$1, 'voice_join');
    expect(link.asked.first.$2, {'team': '100', 'channel': '300'});
    // Oneself is not among the others; Ann is, by her name, muted as Discord says.
    expect(s.members.keys, ['discord:11']);
    await _until(() => s.members['discord:11']?.name == 'Ann Lee');
    expect(s.members['discord:11']!.muted, isTrue);
    // This side offered to her; the helper answered for her connection.
    expect(media.log, containsAllInOrder(['offer to discord:11', 'took answer from discord:11']));
    expect(link.asked.where((a) => a.$1 == 'voice_offer').single.$2['who'], '11');

    // A way to connect said to her goes to her connection in the helper.
    route.send(
      c.room,
      NetCrypto.seal(
        c.key,
        utf8.encode(
          jsonEncode({
            't': 'ice',
            'to': 'discord:11',
            'c': {'candidate': 'candidate:1 1 udp 1 127.0.0.1 5000 typ host', 'sdpMid': '0', 'sdpMLineIndex': 0},
          }),
        ),
      ),
    );
    // What is for nobody in the channel, or not sealed with the call's key, goes nowhere.
    route.send(c.room, NetCrypto.seal(c.key, utf8.encode(jsonEncode({'t': 'ice', 'to': 'discord:99', 'c': {}}))));
    route.send(c.room, utf8.encode('{"t":"ice","to":"discord:11"}'));
    await settle();
    final ice = link.asked.where((a) => a.$1 == 'voice_ice').toList();
    expect(ice, hasLength(1));
    expect(ice.single.$2['who'], '11');
    expect((ice.single.$2['candidate'] as Map)['sdpMid'], '0');

    // Ben comes in: he offers (the helper makes his connection's offer), this side answers.
    link.event({'ev': 'voice_member', 'person': ben});
    await _until(() => link.asked.any((a) => a.$1 == 'voice_answer'));
    expect(s.members.containsKey('discord:12'), isTrue);
    expect(link.asked.where((a) => a.$1 == 'voice_connect').single.$2['who'], '12');
    expect(media.log, contains('answer discord:12'));
    expect(link.asked.where((a) => a.$1 == 'voice_answer').single.$2['who'], '12');
    expect(s.members['discord:12']!.name, 'Benny');

    // Speaking, as Discord says it.
    link.event({'ev': 'voice_speaking', 'who': '12', 'speaking': true});
    await settle();
    expect(route.speaking.value, {'discord:12'});

    // Muted and deafened here: Discord is told, once for each change.
    await s.setMuted(true);
    await settle();
    await s.setMuted(true);
    await settle();
    expect(link.asked.where((a) => a.$1 == 'voice_mute').map((a) => a.$2), [
      {'mute': true, 'deaf': false},
    ]);

    // Ben goes.
    link.event({
      'ev': 'voice_member',
      'person': {'id': '12'},
      'gone': true,
    });
    await settle();
    expect(s.members.containsKey('discord:12'), isFalse);
    expect(route.speaking.value, isEmpty);

    // Discord ends the call: said in its words, and the call is left as when the relay puts one out.
    link.event({'ev': 'voice_ended', 'team': '100', 'channel': '300', 'error': 'Discord disconnected you from the voice channel.'});
    await settle();
    expect(ended, 'Discord disconnected you from the voice channel.');
    expect(putOut, isTrue);
    await s.leave();
    // Ended by Discord, so nothing more to tell it.
    expect(link.asked.where((a) => a.$1 == 'voice_leave'), isEmpty);
    route.detach();
  });

  test('Discord video follows the channel permissions, camera and screen, including a pending stop', () async {
    final link = _Link();
    final pending = Completer<void>();
    link.answer = (op, a) => switch (op) {
      'voice_join' => {'people': [ann], 'video': true, 'can_video': true},
      'voice_offer' => {'sdp': 'answer'},
      'voice_video' when a['screen'] == true => pending.future,
      _ => null,
    };
    final c = discordCallChannel(guild: '100', channel: '300', name: 'Lounge');
    final route = DiscordVoiceRoute(link: link, channel: c, guild: '100', channelId: '300', myUserId: '9');
    final s = VoiceSession(channel: c, route: route, media: _Media(), name: 'Me', directWith: (_) => true);
    route.attach(s);
    await s.join();
    expect(s.videoLocked, isFalse);
    await _until(() => s.members['discord:11']?.name == 'Ann Lee');
    link.event({'ev': 'voice_member', 'person': {...ann, 'video': true}});
    await settle();
    expect(s.members['discord:11']?.video, isTrue);
    await s.setVideo(true);
    await settle();
    await s.setMuted(true);
    expect(await s.setScreen(true), isTrue);
    await s.setVideo(false);
    await s.setScreen(false);
    final changes = link.asked.where((a) => a.$1 == 'voice_video').map((a) => a.$2);
    expect(changes, hasLength(2));
    pending.complete();
    await settle();
    expect(changes, [
      {'channel': '300', 'video': true, 'screen': false},
      {'channel': '300', 'video': true, 'screen': true},
      {'channel': '300', 'video': false, 'screen': false},
    ]);
    await s.setVideo(true);
    link.event({'ev': 'voice_video_state', 'channel': '300', 'video': false, 'can_video': false});
    await settle();
    expect(s.videoLocked, isTrue);
    expect(s.video, isFalse);
    expect(s.joined, isTrue);
    expect(await s.setScreen(true), isFalse);
    expect(s.members['discord:11']?.video, isFalse);
    link.event({'ev': 'voice_video_state', 'channel': '300', 'video': true, 'can_video': true});
    await settle();
    expect(s.members['discord:11']?.video, isTrue);
    expect(s.videoLocked, isFalse);
    expect(s.video, isFalse, reason: 'capture never resumes automatically');
    await s.leave();
    route.detach();
  });

  test('leaving tells the helper; a channel full or closed is said before anything is asked', () async {
    final link = _Link()..answer = (op, a) => op == 'voice_join' ? {'people': const []} : null;
    final c = discordCallChannel(guild: '100', channel: '300', name: 'Lounge');
    final route = DiscordVoiceRoute(link: link, channel: c, guild: '100', channelId: '300', myUserId: '9');
    final s = VoiceSession(channel: c, route: route, media: _Media(), name: 'Me', directWith: (_) => true);
    route.attach(s);
    await s.join();
    await s.leave();
    route.detach();
    expect(link.asked.map((a) => a.$1), ['voice_join', 'voice_leave']);

    final full = DiscordVoiceChannel.fromJson({
      'id': '1',
      'name': 'Duo',
      'limit': 2,
      'people': [ann, ben],
    });
    expect(full.fullFor('9'), isTrue);
    expect(full.fullFor('11'), isFalse, reason: 'one already in it is not kept out');
    expect(
      DiscordVoiceChannel.fromJson({
        'id': '1',
        'name': 'Any',
        'people': [ann, ben],
      }).fullFor('9'),
      isFalse,
    );
    expect(discordUserOf(discordMember('42')), '42');
    expect(discordUserOf('ab12'), isNull);
  });

  test('the account helper reads a server\'s voice channels, and again when Discord says someone came or went', () async {
    final helper = FakeHelper()..linked = true;
    var people = [ann];
    helper.answer = (r) => switch (r['op']) {
      'workspaces' => [
        {'id': '100', 'name': 'Book Club', 'me': '9', 'connected': true},
      ],
      'voice_channels' => [
        {'id': '300', 'name': 'Lounge', 'category_position': -1, 'position': 0, 'people': people},
      ],
      _ => null,
    };
    final n = AccountHelper(discordService, link: () async => helper.lines, folder: dir.path);
    await n.start(AppState());
    await settle();
    expect(n.hasVoiceChannels, isTrue);
    expect(n.voiceChannels('100'), isEmpty);
    await n.readVoiceChannels('100');
    expect(n.voiceChannels('100').single.people.map((p) => p.name), ['Ann Lee']);
    final heard = <String>[];
    final sub = n.voiceEvents.listen((e) => heard.add('${e['ev']}'));
    people = [ann, {...ben, 'avatar': 'benny.png'}];
    helper.event({'ev': 'voice_states', 'team': '100'});
    await settle();
    expect(n.voiceChannels('100').single.people.map((p) => p.name), ['Ann Lee', 'Benny']);
    expect(heard, ['voice_states']);
    expect(n.faceOf('12'), 'benny.png', reason: 'a voice picture is also available to chat and the call');
    // Asked through the helper as any op is.
    await n.askVoice('voice_leave', const {});
    expect(helper.ops, contains('voice_leave'));
    expect(AccountHelper(slackService, link: () async => null).hasVoiceChannels, isFalse);
    await sub.cancel();
    n.dispose();
  });

  testWidgets('Go Live opens the voice channel without starting capture or leaving the Uplink call', (tester) async {
    final h = await SpaceHarness.load(tester);
    addTearDown(tester.view.reset);
    final link = _Link();
    final c = discordCallChannel(guild: '100', channel: '300', name: 'Lounge');
    final route = DiscordVoiceRoute(link: link, channel: c, guild: '100', channelId: '300', myUserId: '9');
    addTearDown(route.close);
    final media = _Media();
    final session = VoiceSession(channel: c, route: route, media: media, name: 'Me')
      ..joined = true
      ..video = true;
    final was = Sms.calls;
    Sms.calls = _Computer();
    addTearDown(() => Sms.calls = was);
    final opened = <String>[];
    await h.shoot(tester, Builder(builder: (context) => Center(child: Column(children: [
      GestureDetector(onTap: () => toggleScreenShare(context, session), child: const Text('Share')),
      GestureDetector(onTap: () => showChoices(context, choices: [
        discordGoLiveChoice(context, route.guild, route.channelId, open: (guild, channel) async {
          opened.add('$guild/$channel');
          return false;
        }),
      ]), child: const Text('Channel menu')),
    ]))), 'discord-share-options', dir: '../build/discord-share');
    Future<void> press(String label) async {
      await tester.tap(find.text(label));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }
    await press('Share');
    expect(find.text('Open Discord for Go Live'), findsOneWidget);
    expect(find.text('Share as camera in Uplink'), findsOneWidget);
    expect(media.log, isEmpty);
    await press('Cancel');
    await press('Channel menu');
    await press('Open Discord for Go Live');
    expect(opened, ['100/300']);
    expect(find.textContaining('Couldn’t open Discord'), findsOneWidget);
    expect(media.log, isEmpty);
    expect(link.asked, isEmpty);
    expect(session.video, isTrue);
    expect(session.joined, isTrue);
    expect(session.screen, isFalse);
    await tester.pump(const Duration(seconds: 6));

    // The local screen picker is still usable, even via a menu that closes.
    await press('Share');
    await press('Share as camera in Uplink');
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ScreenChoices), findsOneWidget);
    expect(find.text('Share sound too'), findsNothing);
    expect(media.log, contains('screen sources'));
    await press('Cancel');
    session.videoLocked = true;
    await press('Share');
    expect(find.text('Open Discord for Go Live'), findsOneWidget);
    expect(find.text('Share as camera in Uplink'), findsNothing);
    await press('Cancel');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a server\'s voice channels under their categories with who is in each; a full one says so', (tester) async {
    final h = await SpaceHarness.load(tester);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
    for (final dark in [false, true]) {
      final helper = FakeHelper()..linked = true;
      helper.answer = (r) => switch (r['op']) {
        'workspaces' => [
          {'id': '100', 'name': 'Book Club', 'domain': '', 'url': 'https://discord.com/channels/100', 'me': '9', 'connected': true},
        ],
        'channels' => [
          {'id': 'guild:100:1', 'name': 'general', 'member': true, 'category_position': -1, 'position': 0},
        ],
        'voice_channels' => [
          {
            'id': '300',
            'name': 'Lounge',
            'category_position': -1,
            'position': 0,
            'people': [
              ann,
              {...ben, 'deafened': true},
            ],
          },
          {
            'id': '301',
            'name': 'Duo',
            'category': 'Games',
            'category_id': '60',
            'category_position': 1,
            'position': 0,
            'limit': 2,
            'people': [ann, ben],
          },
          {'id': '302', 'name': 'Town hall', 'stage': true, 'category': 'Games', 'category_id': '60', 'category_position': 1, 'position': 1},
        ],
        _ => null,
      };
      final n = AccountHelper(discordService, link: () async => helper.lines, folder: '${dir.path}/$dark');
      await tester.runAsync(() async {
        await n.start(AppState());
        await settle();
      });
      await h.shoot(
        tester,
        WorkspaceScreen(network: n, workspace: '100'),
        'discord-voice-channels',
        dark: dark,
      );
      await tester.runAsync(settle);
      await h.again(tester, 'discord-voice-channels', dark: dark);
      expect(find.text('VOICE CHANNELS'), findsNothing);
      expect(find.text('GAMES'), findsOneWidget);
      for (final name in ['Lounge', 'Duo', 'Town hall']) {
        expect(find.text(name), findsOneWidget, reason: name);
      }
      expect(find.text('Ann Lee'), findsNWidgets(2));
      expect(find.byType(SidebarVoicePeople), findsNWidgets(2));
      final lists = workspaceListsMade;
      helper.event({'ev': 'voice_avatar', 'id': '11', 'avatar': '/tmp/ann.png'});
      await tester.pump();
      await tester.pump();
      final avatar = find.descendant(of: find.byKey(const ValueKey('workspace-voice-300-11')), matching: find.byType(Avatar));
      expect(tester.widget<Avatar>(avatar).people.single.photo, '/tmp/ann.png');
      expect(workspaceListsMade, lists, reason: 'a new picture redraws the person without rearranging every channel');
      // Let the file lookup finish so the avatar's loading animation can stop.
      await tester.runAsync(settle);
      expect(find.text('2/2'), findsOneWidget, reason: 'how full a channel with a limit is');
      expect(find.byKey(const ValueKey('workspace-voice-300-12-deaf')), findsOneWidget);
      expect(find.byKey(const ValueKey('workspace-voice-300-11-muted')), findsOneWidget);
      // Below the text channels, and the people under their channel.
      expect(tester.getTopLeft(find.text('general')).dy, lessThan(tester.getTopLeft(find.text('Lounge')).dy));
      expect(tester.getTopLeft(find.text('Benny').first).dx, greaterThan(tester.getTopLeft(find.text('Lounge')).dx));
      await tester.longPress(find.text('Lounge'));
      await tester.pumpAndSettle();
      expect(find.text('Open Discord for Go Live'), findsOneWidget);
      await tester.tapAt(const Offset(4, 6));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Town hall'));
      await tester.pumpAndSettle();
      expect(find.text('Open Discord for Go Live'), findsNothing, reason: 'a stage has its own controls');
      await tester.tapAt(const Offset(4, 6));
      await tester.pumpAndSettle();
      // A full one is not joined: said so, nothing asked of Discord.
      await tester.tap(find.text('Duo'));
      await tester.pump();
      expect(find.text('This voice channel is full.'), findsOneWidget);
      expect(helper.ops, isNot(contains('voice_join')));
      await tester.pump(const Duration(seconds: 6));
      n.dispose();
    }
  });
}

/// The helper stood in for, as the route sees it: what it was asked, and what it says.
class _Link implements DiscordVoiceLink {
  final asked = <(String, Map<String, Object?>)>[];
  Object? Function(String op, Map<String, Object?> args) answer = (_, _) => null;
  final _out = StreamController<Map<String, Object?>>.broadcast();

  void event(Map<String, Object?> e) => _out.add(e);

  @override
  Future<Object?> askVoice(String op, Map<String, Object?> args) async {
    asked.add((op, args));
    return answer(op, args);
  }

  @override
  Stream<Map<String, Object?>> get voiceEvents => _out.stream;
}

class _Computer implements SmsCalls {
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async => null;
}

/// WebRTC stood in for: each connection says what it was asked to make and take.
class _Media implements VoiceMedia, ScreenMedia {
  bool earlyIce = false;
  @override
  bool get screenSupported => true;
  @override
  Future<List<ScreenSource>> screenSources() async {
    log.add('screen sources');
    return const [ScreenSource(id: 'screen:0', name: 'Screen', window: false)];
  }
  @override
  Future<bool> setScreen(bool on, {String? source, void Function()? onEnded}) async => true;
  @override
  final localScreen = ValueNotifier<MediaStream?>(null);
  @override
  final ValueNotifier<Map<String, double>> levels = ValueNotifier(const {});
  final log = <String>[];
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
  @override
  set muted(bool on) {}
  @override
  set deafened(bool on) {}
  @override
  Future<void> setVideo(bool on) async {}
  @override
  VoicePeer peer(String id, {required void Function(Map<String, dynamic> candidate) onCandidate}) => _Peer(this, id, onCandidate);
  @override
  void setPeerVolume(String id, double volume) {}
  @override
  void setPeerMuted(String id, bool muted) {}
}

class _Peer implements VoicePeer {
  _Peer(this.media, this.id, this.onCandidate);
  final _Media media;
  final String id;
  final void Function(Map<String, dynamic>) onCandidate;
  static const _opus = 'v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=rtpmap:111 opus/48000/2\r\n';
  @override
  Future<String> makeOffer() async {
    media.log.add('offer to $id');
    if (media.earlyIce) onCandidate({'candidate': 'from offer'});
    return _opus;
  }

  @override
  Future<String> takeOffer(String sdp) async {
    media.log.add('answer $id');
    if (media.earlyIce) onCandidate({'candidate': 'from answer'});
    return _opus;
  }

  @override
  Future<void> takeAnswer(String sdp) async => media.log.add('took answer from $id');
  @override
  Future<void> addCandidate(Map<String, dynamic> candidate) async {}
  @override
  Future<void> close() async {}
}

Future<void> _until(bool Function() ok) async {
  final end = DateTime.now().add(const Duration(seconds: 5));
  while (!ok() && DateTime.now().isBefore(end)) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}
