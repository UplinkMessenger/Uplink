import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/plugins/pack/call_media.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/voice/soundboard.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:uplink_plugin_kit/sdk.dart' show starterBoard, starterMusic;

import 'spotify_music_test.dart' show Device, a, link;
import 'support/spotify_stand_ins.dart';

class _Client {
  _Client(FakeHub hub, VoiceChannel channel, String id) : device = Device(hub, channel, id)..on = false;

  final Device device;
  final played = <String>[];
  final board = PackPlugin(parsePackJson(starterBoard('stagecues'), appVersion: '0.14.4').pack!, source: PluginSource.reviewed);
  final songs = PackPlugin(parsePackJson(starterMusic('listeningroom'), appVersion: '0.14.4').pack!, source: PluginSource.reviewed);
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

  test('two peers with only portable plugins play cues and share a queue, with revocable local and circle grants', () async {
    final hub = FakeHub();
    final channel = VoiceChannel(seed: VoiceChannel.make('Friday').seed, name: 'Friday', circle: 'a' * 64);
    final dj = _Client(hub, channel, 'maya');
    final guest = _Client(hub, channel, 'sam');
    for (final client in [dj, guest]) {
      await client.join();
      addTearDown(client.leave);
    }
    final cue = guest.grant(guest.board)!;
    expect(cue.pad(0), isNull);
    await settle();
    expect(guest.played, ['tada']);
    expect(dj.played, ['tada']);
    dj.approved = false;
    expect(dj.grant(dj.board), isNull);
    expect(cue.pad(1), isNull);
    await settle();
    expect(dj.played, ['tada']);
    dj.approved = true;
    guest.device.mayNot.add('sam');
    expect(cue.pad(2), isNotNull);
    guest.device.mayNot.clear();
    expect(await dj.device.music.start(), isFalse);
    final host = dj.grant(dj.songs)!;
    final listener = guest.grant(guest.songs)!;
    expect(await host.start(), isNull);
    await settle();
    expect(listener.live, isTrue);
    expect(await listener.add('https://invalid.example/track/$a'), isNotNull);
    expect(await listener.add(link(a)), isNull);
    await settle();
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
  });
}
