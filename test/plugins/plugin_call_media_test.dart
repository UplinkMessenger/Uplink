// Plugins that play sounds or music in a call (lib/plugins/pack/call_media.dart). A preview stays on this device, and
// sharing needs the person's yes, the circle's permission and the right to speak.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart' show Circles;
import 'package:ghost_messaging/plugins/pack/call_media.dart';
import 'package:ghost_messaging/plugins/pack/portable_ui.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/voice/soundboard.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:uplink_plugin_kit/sdk.dart' show starterBoard, starterMusic;

import '../voice/spotify_music_test.dart' show Device, a, b, c, link;
import '../support/list_harness.dart' as ui;
import '../support/spotify_stand_ins.dart';

class _Client {
  _Client(FakeHub hub, VoiceChannel channel, String id) : device = Device(hub, channel, id)..on = false;

  final Device device;
  final played = <String>[];
  final board = PackPlugin(
    parsePackJson(starterBoard('stagecues'), appVersion: '0.14.4').pack!,
    source: PluginSource.reviewed,
  );
  final songs = PackPlugin(
    parsePackJson(starterMusic('listeningroom'), appVersion: '0.14.4').pack!,
    source: PluginSource.reviewed,
  );
  late final registry = PluginRegistry([board, songs]);
  final store = MemoryStore({});
  bool approved = true;
  late final player = Soundboard.forTest(
    isOn: () => false,
    player: (path, _) async => played.add(path),
    locate: (s, _) async => s.id,
    app: device.app,
  )..followSession(device.session);
  late final runtime = CallMediaRuntime(
    session: device.session,
    registry: registry,
    store: store,
    board: player,
    music: device.music,
    circleAllows: (p) => p.matchesCircle({'on': true, 'digest': approved ? p.digest : 'old'}),
    changes: device.app,
    stillHere: () => true,
  );
  CallMediaGrant? grant(PackPlugin p) => runtime.bind(p, device.session.channel.seed, registry.prefsOf(p, store));

  Future<void> join() async {
    await device.join();
    for (final p in [board, songs]) {
      registry.setOn(p, store, true);
    }
    expect(grant(board), isNotNull);
  }

  Future<void> leave() async {
    runtime.dispose();
    player.followSession(null);
    await device.leave();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (_) async => null,
    ),
  );

  Future<void> tap(WidgetTester t, Finder control) async {
    await t.ensureVisible(control);
    await t.pump();
    await t.tap(control);
    await ui.settle(t);
  }

  Future<void> openTool(WidgetTester t, PackPlugin plugin, {CallMediaGrant? grant, double width = 480}) async {
    await ui.pumpScreen(
      t,
      await ui.loadSheet(t),
      PortableToolPage(pack: plugin.pack, media: grant),
      AppState(),
      size: Size(width, 1340),
    );
  }

  Future<void> request(WidgetTester t, String value) async {
    await t.enterText(find.byType(EditableText), value);
    await t.pump();
    await tap(t, find.text('Request a song'));
  }

  Future<_Client> client(WidgetTester t) async {
    final channel = VoiceChannel(seed: VoiceChannel.make('Friday').seed, name: 'Friday', circle: 'a' * 64);
    final client = _Client(FakeHub(), channel, 'maya');
    await t.runAsync(client.join);
    addTearDown(client.leave);
    return client;
  }

  testWidgets('Reviewing a portable sound pad plays only its local preview', (t) async {
    final board = Soundboard.instance;
    final locate = board.locate, play = board.player;
    final heard = <String>[];
    addTearDown(() {
      board.locate = locate;
      board.player = play;
    });
    board.locate = (s, _) async => s.id;
    board.player = (path, _) async => heard.add(path);
    final plugin = PackPlugin(
      parsePackJson(starterBoard('stagecues'), appVersion: '0.14.4').pack!,
      source: PluginSource.reviewed,
    );
    await openTool(t, plugin, width: 272);
    await tap(t, find.byKey(const ValueKey('tool-pad-0')));
    expect(heard, ['tada']);
    expect(find.textContaining('Local preview'), findsOneWidget);
    expect(board.last, isNull);
    expect(find.text('Mute sounds here'), findsNothing);
  });

  testWidgets('Music preview rejects invalid requests and can pause and skip simulated songs', (t) async {
    final plugin = PackPlugin(
      parsePackJson(starterMusic('listeningroom'), appVersion: '0.14.4').pack!,
      source: PluginSource.reviewed,
    );
    await openTool(t, plugin);
    await request(t, 'Not a track');
    expect(find.textContaining('Paste a song'), findsOneWidget);
    await request(t, link(a));
    expect(find.text('1 waiting'), findsOneWidget);
    await tap(t, find.text('Pause'));
    expect(find.text('Play'), findsOneWidget);
    await tap(t, find.text('Skip'));
    expect(find.text('1 waiting'), findsNothing);
    expect(find.text('Stop sharing'), findsNothing);
  });

  testWidgets('A listener without permission to speak has no control for starting a stream', (t) async {
    final host = await client(t);
    final grant = host.grant(host.songs)!;
    host.device.mayNot.add('maya');
    await openTool(t, host.songs, grant: grant);
    expect(find.textContaining('Waiting for someone'), findsOneWidget);
    expect(find.byKey(const ValueKey('call-music-start')), findsNothing);
    expect(grant.live, isFalse);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('losing speaking permission leaves volume but hides transport controls', (t) async {
    final host = await client(t);
    final grant = host.grant(host.songs)!;
    expect(await grant.start(), isNull);
    host.device.mayNot.add('maya');
    await openTool(t, host.songs, grant: grant);
    expect(grant.live, isTrue);
    expect(find.text('Only people with permission to speak can choose music.'), findsOneWidget);
    expect(find.text('Skip'), findsNothing);
    expect(find.text('Pause'), findsNothing);
    expect(find.text('Play'), findsNothing);
    final volume = grant.volume;
    await tap(t, find.text('−'));
    expect(grant.volume, volume - 10);
    await t.pumpWidget(const SizedBox());
    await grant.stop();
  });

  testWidgets('A live sound pad respects local volume, mute and the call capability', (t) async {
    final host = await client(t);
    final grant = host.grant(host.board)!;
    await openTool(t, host.board, grant: grant, width: 640);
    await tap(t, find.byKey(const ValueKey('tool-pad-0')));
    expect(host.played, ['tada']);
    expect(find.textContaining('Played '), findsOneWidget);
    final before = grant.soundVolume;
    await tap(t, find.text('−'));
    expect(grant.soundVolume, before - 10);
    await tap(t, find.text('+'));
    expect(grant.soundVolume, before);
    await tap(t, find.text('Mute sounds here'));
    expect(grant.quiet, isTrue);
    await tap(t, find.text('Unmute sounds here'));
    expect(grant.quiet, isFalse);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('Sharing requires confirmation, then the call host can manage playback and queue order', (t) async {
    final host = await client(t);
    final grant = host.grant(host.songs)!;
    await openTool(t, host.songs, grant: grant);
    final start = find.byKey(const ValueKey('call-music-start'));
    await tap(t, start);
    await tap(t, find.text('Cancel'));
    expect(grant.live, isFalse);
    await tap(t, start);
    await tap(t, find.text('Start sharing'));
    expect(grant.live, isTrue);
    expect(find.textContaining('Sharing Spotify audio'), findsOneWidget);
    await request(t, link(a));
    expect(host.device.spotify.log, contains('play $a'));
    await request(t, link(b));
    await request(t, link(c));
    expect(grant.queue, hasLength(2));
    final second = grant.queue.last.id;
    await tap(t, find.text('Up'));
    expect(grant.queue.first.id, second);
    await tap(t, find.text('Remove').last);
    expect(grant.queue.single.id, second);
    final volume = grant.volume;
    await tap(t, find.text('−'));
    expect(grant.volume, volume - 10);
    await tap(t, find.text('+'));
    expect(grant.volume, volume);
    await tap(t, find.text('Pause'));
    expect(host.device.spotify.log, contains('pause'));
    await tap(t, find.text('Skip'));
    expect(host.device.spotify.log, contains('play $c'));
    await tap(t, find.text('Stop sharing'));
    expect(grant.live, isFalse);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  test(
    'two peers with only portable plugins play cues and share a queue, with revocable local and circle grants',
    () async {
      final hub = FakeHub();
      final channel = VoiceChannel(seed: VoiceChannel.make('Friday').seed, name: 'Friday', circle: 'a' * 64);
      final dj = _Client(hub, channel, 'maya');
      final guest = _Client(hub, channel, 'sam');
      // The call now uses its device's circle key store. With no store the
      // core deliberately sends nothing to a circle, even one with no rotations.
      final devices = {dj: Circles.forTest(), guest: Circles.forTest()};
      for (final MapEntry(key: client, value: circles) in devices.entries) {
        addTearDown(circles.clear);
        await circles.settled;
        client.device.session.circleKeys = circles.keys;
        await client.join();
        addTearDown(client.leave);
      }

      Future<void> delivered(_Client sender) async {
        await devices[sender]!.settled;
        await settle(); // FakeHub delivers to the other device on a stream.
        await devices[sender == dj ? guest : dj]!.settled;
        await settle();
      }

      await delivered(guest);
      expect(dj.device.session.members, contains('sam'));
      expect(guest.device.session.members, contains('maya'));
      final cue = guest.grant(guest.board)!;
      expect(cue.pad(0), isNull);
      await delivered(guest);
      expect(guest.played, ['tada']);
      expect(dj.played, ['tada']);
      dj.approved = false;
      expect(dj.grant(dj.board), isNull);
      expect(cue.pad(1), isNull);
      await delivered(guest);
      expect(dj.played, ['tada']);
      dj.approved = true;
      guest.device.mayNot.add('sam');
      expect(cue.pad(2), isNotNull);
      guest.device.mayNot.clear();
      expect(await dj.device.music.start(), isFalse);
      final host = dj.grant(dj.songs)!;
      final listener = guest.grant(guest.songs)!;
      expect(await host.start(), isNull);
      await delivered(dj);
      expect(listener.live, isTrue);
      expect(await listener.add('https://invalid.example/track/$a'), isNotNull);
      expect(await listener.add(link(a)), isNull);
      await delivered(guest);
      expect(dj.device.spotify.log, ['play $a']);
      guest.registry.setOn(guest.songs, guest.store, false);
      guest.registry.setOn(guest.songs, guest.store, true);
      expect(listener.active(), isFalse);
      expect(await listener.add(link(a)), isNotNull);
      expect(guest.grant(guest.songs)!.active(), isTrue);
      dj.registry.setOn(dj.songs, dj.store, false);
      await settle();
      expect(dj.device.music.mine, isFalse);
      expect(host.active(), isFalse);
    },
  );
}
