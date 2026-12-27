// Voice clips and calls as they are drawn: waveforms, the light around a caller, live chat cards and the Orbit artwork.
// Most cases are fallbacks, such as a circle that is gone or a player that cannot start.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/discord_voice.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/sms.dart' show Attachment;
import 'package:ghost_messaging/ui/circles/live_chat_card.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/orbit/orbit_scene.dart' show OrbitLaunch;
import 'package:ghost_messaging/ui/people/person_light.dart';
import 'package:ghost_messaging/ui/calls/space_voice.dart';
import 'package:ghost_messaging/ui/calls/video_engine.dart';
import 'package:ghost_messaging/ui/calls/voice.dart';
import 'package:ghost_messaging/ui/calls/voice_screen.dart' show callLight;
import 'package:ghost_messaging/ui/calls/voice_strands.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/heard_shapes.dart';
import 'package:ghost_messaging/voice/recording_playback.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_messaging/voice/voice_shape.dart';
import 'package:glacier/glacier.dart' show TokenSheet;

import '../inbox/inbox_account_helper_test.dart' show FakeHelper;
import '../support/fake_video.dart';
import '../support/list_harness.dart' show loadSheet, pumpScreen, settle;
import '../support/open_space_fakes.dart';
import '../support/solid_png.dart';
import '../support/space_call_harness.dart';
import '../support/space_store.dart';

class _VoiceFilesStore extends Fake with ChangeNotifier implements FilesStore {
  @override
  bool browser = false;
  final local = <String, String>{};
  Object? fetchError;

  @override
  String? cached(SpaceFile f) => local[f.id];

  @override
  Transfer? downloading(SpaceFile f) => null;

  @override
  Future<String> fetch(VoiceChannel c, SpaceFile f) async {
    if (fetchError != null) throw fetchError!;
    return local[f.id] ?? '/kept/${f.id}.m4a';
  }
}

Uint8List _wavBytes() {
  final samples = Int16List(16000)..setAll(8000, [for (var i = 0; i < 8000; i++) (math.sin(i / 6) * 20000).round()]);
  final head = ByteData(44);
  void word(int at, String s) => [for (final (i, c) in s.codeUnits.indexed) head.setUint8(at + i, c)];
  word(0, 'RIFF');
  head.setUint32(4, 36 + samples.lengthInBytes, Endian.little);
  word(8, 'WAVEfmt ');
  head
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, 8000, Endian.little)
    ..setUint32(28, 16000, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  word(36, 'data');
  head.setUint32(40, samples.lengthInBytes, Endian.little);
  return Uint8List.fromList([...head.buffer.asUint8List(), ...samples.buffer.asUint8List()]);
}

SpaceFile _voiceFile({String? id, int size = 30000}) => SpaceFile(
  id: id ?? NetCrypto.hex(NetCrypto.randomBytes(16)),
  name: 'voice.m4a',
  size: size,
  mime: 'audio/mp4',
  sha: '',
  key: NetCrypto.randomBytes(32),
  prefix: NetCrypto.randomBytes(8),
  by: 'a',
  byName: 'Maya',
  at: 0,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    VideoEngine.make = VideoEngine.defaultEngine;
    RecordingPlayback.opensHereForTest = null;
    Voice.instance.session = null;
    Voice.instance.clearHangouts();
    Circles.instance.all = [];
    Buddies.instance.all = [];
    messenger.setMockMethodCallHandler(const MethodChannel('ghost/scribe'), null);
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), null);
  });

  testWidgets('GatheringBubble falls back to unavailable state when its circle disappears', (tester) async {
    final sheet = await loadSheet(tester);
    final now = DateTime.now().millisecondsSinceEpoch;
    final circle = Circle(
      seed: '1' * 64,
      owner: '',
      manifest: CircleManifest(
        owner: '',
        name: 'Night Owls',
        version: 1,
        spaces: [CircleSpace(seed: '2' * 64, name: 'Lounge', kind: SpaceKind.voice)],
      ),
    );
    Circles.instance.all = [circle];
    final channel = circle.channels.single;
    final poll = HangoutMessage(
      id: 'plan',
      from: 'Maya',
      name: 'Maya',
      text: 'Game night?',
      at: now - 30000,
      poll: PollSpec(options: PollSpec.gatheringOptions, gathering: (needed: 3, until: now + 60000)),
    );
    final store = MemoryHangoutStore()
      ..keepRoster(channel.chatRoom, Roster.first(channel.owner))
      ..keepMessages(channel.chatRoom, [poll]);
    final room = HangoutRoom(channel: channel, route: FakeRoute(FakeHub(), 'me'), name: 'me', store: store);
    addTearDown(room.close);
    await tester.runAsync(room.open);
    Voice.instance.putHangout(room);

    await pumpScreen(
      tester,
      sheet,
      Center(child: GatheringBubble(room: room, message: poll, maxWidth: 400)),
      AppState(),
    );
    expect(find.byKey(const ValueKey('gathering-figure')), findsOneWidget);
    expect(find.text('Game night?'), findsOneWidget);
    expect(find.text('Gathering unavailable'), findsNothing);

    await tester.runAsync(Circles.instance.clear);
    await settle(tester);
    expect(find.byKey(const ValueKey('gathering-figure')), findsNothing);
    expect(find.text('Game night?'), findsOneWidget);
    expect(find.text('Gathering unavailable'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('HangoutChat supplies photo thumbnail loaders to the desktop chat spine', (tester) async {
    final h = await SpaceHarness.load(tester);
    final thumb = Uint8List.fromList(File('test/fixtures/circle-face.png').readAsBytesSync());
    final keys = NetKeys.generate();
    final channel = VoiceChannel.make('Photos', owner: NetCrypto.hex(keys.public));
    final store = MemoryHangoutStore()..keepRoster(channel.chatRoom, Roster.first(channel.owner));
    final start = DateTime(2026, 9, 1, 12).millisecondsSinceEpoch;
    final messages = <HangoutMessage>[
      for (var i = 0; i < 80; i++)
        HangoutMessage(
          id: 'm-$i',
          from: i.isEven ? 'a' : keys.id,
          name: i.isEven ? 'Maya' : 'Me',
          text: 'Photo history message $i',
          at: start + i * Duration.millisecondsPerDay,
          files: i == 40
              ? [
                  SpaceFile(
                    id: NetCrypto.hex(NetCrypto.randomBytes(16)),
                    name: 'snap.png',
                    size: thumb.length,
                    mime: 'image/png',
                    sha: '',
                    key: NetCrypto.randomBytes(32),
                    prefix: NetCrypto.randomBytes(8),
                    by: 'a',
                    byName: 'Maya',
                    at: start + i * Duration.millisecondsPerDay,
                    width: 64,
                    height: 64,
                    thumb: thumb,
                  ),
                ]
              : const [],
        ),
    ];
    store.keepMessages(channel.chatRoom, messages);
    final room = HangoutRoom(channel: channel, route: FakeRoute(FakeHub(), keys.id), name: 'Me', store: store);
    addTearDown(room.close);
    await tester.runAsync(room.open);

    await pumpScreen(
      tester,
      h.sheet,
      HangoutChat(room: room),
      AppState(),
      size: const Size(900, 700),
      platform: 'desktop',
    );
    await tester.pumpAndSettle();

    final bar = find.byKey(const ValueKey('chat-spine'));
    expect(bar, findsOneWidget);
    final edge = tester.getRect(bar);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset(edge.right - 4, edge.center.dy));
    await mouse.moveTo(Offset(edge.right - 4, edge.center.dy + 1));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();

    expect(tester.getSize(bar).width, greaterThan(edge.width));
    expect(
      find.byWidgetPredicate(
        (w) => w is Image && w.width == 32 && w.height == 32 && w.image is ResizeImage,
      ),
      findsOneWidget,
    );
    await mouse.moveTo(const Offset(40, 40));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('OrbitLaunch keeps its static starfield painter unchanged across motion updates', (tester) async {
    final sheet = await loadSheet(tester);
    final reduced = ValueNotifier(false);
    addTearDown(reduced.dispose);

    await pumpScreen(
      tester,
      sheet,
      ValueListenableBuilder<bool>(
        valueListenable: reduced,
        builder: (context, disabled, _) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: disabled),
          child: const OrbitLaunch(world: Size(300, 340), inset: 0),
        ),
      ),
      AppState(),
      size: const Size(300, 340),
      platform: 'desktop',
    );

    final sky = find.byKey(const ValueKey('launch-sky'));
    List<CustomPaint> skyPaints() =>
        tester.widgetList<CustomPaint>(find.descendant(of: sky, matching: find.byType(CustomPaint))).toList();

    final animatedPaints = skyPaints();
    final stars = animatedPaints[2].painter!;
    expect(stars.shouldRepaint(stars), isFalse);

    reduced.value = true;
    await tester.pump();
    final stillPaints = skyPaints();
    expect(stillPaints.length, animatedPaints.length - 1);
    expect(stillPaints[1].painter!.shouldRepaint(stars), isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  group('SpaceVoice', () {
    testWidgets('resets playback on file reuse and lights strands from SpacePicture unless in Dial-Up', (tester) async {
      final h = await SpaceHarness.load(tester);
      final room = h.room();
      addTearDown(room.close);
      final png = File('test/fixtures/circle-face.png').readAsBytesSync();
      Buddies.instance.all = [Buddy(username: 'maya', id: 'a', key: '', picture: base64Encode(png))];

      final store = _VoiceFilesStore();
      addTearDown(store.dispose);
      final engines = <FakeVideoEngine>[];
      VideoEngine.make = () => (engines..add(FakeVideoEngine(at: Duration.zero))).last;

      final fileA = _voiceFile(size: 12000);
      final fileB = _voiceFile(size: 48000);
      store.local[fileA.id] = '/kept/a.m4a';
      final shapeA = VoiceShape.of([.2, .8, .4], const Duration(seconds: 15));
      final msg = ValueNotifier<HangoutMessage>(
        HangoutMessage(id: 'm1', from: 'a', name: 'Maya', text: '', files: [fileA], voice: true, shape: shapeA, at: 1),
      );
      addTearDown(msg.dispose);

      Widget voiceWidget() => ValueListenableBuilder<HangoutMessage>(
        valueListenable: msg,
        builder: (_, current, _) => Center(
          child: SpaceVoice(
            channel: room.channel,
            message: current,
            store: store,
            room: room,
            open: () {},
            width: 260,
            ground: const Color(0xff222222),
            ink: const Color(0xffeeeeee),
            radius: BorderRadius.circular(12),
          ),
        ),
      );

      await pumpScreen(tester, h.sheet, voiceWidget(), AppState());
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await settle(tester);

      expect(find.byType(SpacePicture), findsOneWidget);
      expect(find.byType(LitBy), findsOneWidget);
      expect(tester.widget<VoiceStrands>(find.byType(VoiceStrands)).shape, shapeA);
      expect(find.text('0:15'), findsOneWidget);

      await tester.tap(find.byType(VoicePress));
      await settle(tester);
      expect(engines.single.calls, ['open /kept/a.m4a', 'play']);

      // Reusing the widget for a different file releases the old engine and clears duration and shape.
      msg.value = HangoutMessage(id: 'm2', from: 'a', name: 'Maya', text: '', files: [fileB], voice: true, at: 2);
      await settle(tester);
      expect(engines.single.calls, containsAllInOrder(['play', 'pause', 'release']));
      expect(find.byType(VoiceStrands), findsNothing);
      expect(find.text('Voice message'), findsOneWidget);

      // In Dial-Up chrome, a room voice message skips SpacePicture and draws plain strands.
      msg.value = HangoutMessage(id: 'm3', from: 'a', name: 'Maya', text: '', files: [fileA], voice: true, shape: shapeA, at: 3);
      final bevelSheet = TokenSheet.kept([
        ...h.sheet.rules,
        ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules,
      ]);
      await pumpScreen(tester, bevelSheet, voiceWidget(), AppState());
      await settle(tester);
      expect(find.byType(SpacePicture), findsNothing);
      expect(find.byType(VoiceStrands), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('falls back to open when engine creation throws and reports fetch errors', (tester) async {
      final sheet = await loadSheet(tester);
      final channel = VoiceChannel.make('Voice');
      final store = _VoiceFilesStore();
      addTearDown(store.dispose);
      final file = _voiceFile();
      final message = HangoutMessage(
        id: 'err-1',
        from: 'a',
        name: 'Maya',
        text: '',
        files: [file],
        voice: true,
        shape: VoiceShape.of([.3, .7], const Duration(seconds: 5)),
        at: 1,
      );
      var opened = 0;

      await pumpScreen(
        tester,
        sheet,
        Center(
          child: SpaceVoice(
            channel: channel,
            message: message,
            store: store,
            open: () => opened++,
            width: 260,
            ground: const Color(0xff222222),
            ink: const Color(0xffeeeeee),
            radius: BorderRadius.circular(12),
          ),
        ),
        AppState(),
      );

      VideoEngine.make = () => throw UnsupportedError('inline audio unavailable');
      await tester.tap(find.byType(VoicePress));
      await settle(tester);
      expect(opened, 1);

      VideoEngine.make = () => FakeVideoEngine(at: Duration.zero);
      store.fetchError = StateError('relay offline');
      await tester.tap(find.byType(VoicePress));
      await settle(tester);
      expect(find.textContaining("can't be played here"), findsOneWidget);
      expect(tester.widget<VoicePress>(find.byType(VoicePress)).busy, isFalse);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('VoiceBubble decodes its attachment waveform after playback begins', (tester) async {
    final sheet = await loadSheet(tester);
    final partId = DateTime.now().microsecondsSinceEpoch;
    final decoded = <String>[];
    final playback = <String>[];
    final cacheDir = Directory('${Directory.systemTemp.path}${Platform.pathSeparator}ghost-text-files${Platform.pathSeparator}$partId');
    expect(cacheDir.existsSync(), isFalse);
    // Start with a downloaded attachment so platform quarantine and network I/O
    // cannot delay the waveform request beyond the widget's test clock.
    final audio = File('${cacheDir.path}/voice-$partId.wav');
    cacheDir.createSync(recursive: true);
    addTearDown(() {
      if (audio.existsSync()) audio.deleteSync();
      if (cacheDir.existsSync()) cacheDir.deleteSync();
    });

    audio.writeAsBytesSync(_wavBytes());
    RecordingPlayback.opensHereForTest = true;
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      playback.add(call.method);
      switch (call.method) {
        case 'voiceLength':
          return 2000;
        case 'voicePlay':
          return null;
      }
      return null;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('ghost/scribe'), (call) async {
      final a = call.arguments as Map;
      decoded.add('${call.method} ${a['path']}');
      File(a['out'] as String).writeAsBytesSync(File(a['path'] as String).readAsBytesSync().sublist(44));
      return {'rate': 8000, 'channels': 1};
    });

    await pumpScreen(
      tester,
      sheet,
      Center(
        child: SizedBox(
          width: 260,
          child: VoiceBubble(
            part: partId,
            attachment: Attachment(id: partId, type: 'audio/wav', name: 'voice-$partId.wav'),
            playable: true,
            ground: const Color(0xff222222),
            ink: const Color(0xffeeeeee),
            radius: BorderRadius.zero,
          ),
        ),
      ),
      AppState(),
    );
    await settle(tester);

    expect(tester.widget<VoiceStrands>(find.byType(VoiceStrands)).shape, VoiceShape.quiet);
    expect(decoded, isEmpty);

    await tester.tap(find.byType(VoicePress));
    for (var i = 0; i < 100 && HeardShapes.of('part $partId') == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    await settle(tester);

    expect(playback, contains('voicePlay'));
    expect(decoded, hasLength(1), reason: 'Playback $playback, file present ${cacheDir.existsSync()}');
    final shape = tester.widget<VoiceStrands>(find.byType(VoiceStrands)).shape;
    expect(shape.levels.first, 0);
    expect(shape.levels.last, 1);
    expect(shape.seconds, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('callLight resolves Discord participant light from AccountHelper and falls back to route avatar', (tester) async {
    final sheet = await loadSheet(tester);
    final dir = Directory.systemTemp.createTempSync('call-light-discord');
    addTearDown(() => dir.deleteSync(recursive: true));

    final fallbackFile = File('${dir.path}/fallback.png')..writeAsBytesSync(solidPng(0xff0000));
    final liveFile = File('${dir.path}/live.png')..writeAsBytesSync(solidPng(0x0000ff));

    final fakeHelper = FakeHelper()..linked = true;
    final helper = AccountHelper(discordService, link: () async => fakeHelper.lines, folder: '${dir.path}/helper');
    addTearDown(helper.dispose);
    await tester.runAsync(() async {
      await helper.start(AppState());
      await Future<void>.delayed(Duration.zero);
    });

    final channel = discordCallChannel(guild: '100', channel: '300', name: 'Lounge');
    final route = DiscordVoiceRoute(link: helper, channel: channel, guild: '100', channelId: '300', myUserId: '9');
    addTearDown(route.detach);
    route.people['discord:11'] = DiscordVoicer(id: '11', name: 'Ann Lee', avatar: fallbackFile.path);
    Voice.instance.session = VoiceSession(channel: channel, route: route, media: FakeMedia(), name: 'Me');

    PersonLight? latest;
    Future<void> waitForLightChange(PersonLight previous) async {
      for (var i = 0; i < 100 && (latest == null || latest == previous); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      expect(latest?.room, isNotNull);
      expect(latest!.vivid, isNot(previous.vivid));
    }

    await pumpScreen(
      tester,
      sheet,
      Builder(
        builder: (context) => callLight(
          context,
          channel,
          'discord:11',
          builder: (_, light) {
            latest = light;
            return ColoredBox(key: const ValueKey('discord-light'), color: light.vivid);
          },
        ),
      ),
      AppState(),
    );
    await waitForLightChange(PersonLight.plain);

    final initialLit = tester.widget<LitBy>(find.byType(LitBy));
    expect(initialLit.file, isTrue);
    expect(initialLit.picture, fallbackFile.path);
    final fallback = latest!;
    fakeHelper.event({'ev': 'voice_avatar', 'id': '11', 'avatar': liveFile.path});
    await waitForLightChange(fallback);

    final updatedLit = tester.widget<LitBy>(find.byType(LitBy));
    expect(updatedLit.file, isTrue);
    expect(updatedLit.picture, liveFile.path);
    expect(identical(latest, PersonLight.plain), isFalse);
    await tester.pumpWidget(const SizedBox());
  });
}
