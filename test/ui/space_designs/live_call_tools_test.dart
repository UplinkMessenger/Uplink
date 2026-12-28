// The call's available controls come from the current video source and the packs enabled here.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaDeviceInfo;
import 'package:ghost_messaging/plugins/pack/call_media.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/plugin.dart' show PluginSource;
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/soundboard.dart';
import 'package:ghost_messaging/ui/inbox/spotify_panel.dart';
import 'package:ghost_messaging/ui/space_designs/call_plugins.dart';
import 'package:ghost_messaging/ui/space_designs/space_design.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/soundboard.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:uplink_plugin_kit/sdk.dart' show starterBoard, starterMusic;
import 'package:uplink_voice/rtc.dart' show RtcMedia;

import '../../support/list_harness.dart' as ui;
import '../../support/spotify_stand_ins.dart' show FakeHub;
import '../../voice/spotify_music_test.dart' show Device;

void main() {
  final voice = Voice.instance;
  Device inCall({String? circle}) {
    ui.ListPhone([]).install();
    final channel = VoiceChannel(seed: VoiceChannel.make('Book club').seed, name: 'Book club', circle: circle);
    final device = Device(FakeHub(), channel, 'maya')..on = false;
    voice.testApp = device.app;
    voice.session = device.session;
    addTearDown(() {
      voice.session = null;
      voice.testApp = null;
    });
    return device;
  }

  testWidgets('a desktop camera menu lists only video devices and disappears when sharing the screen', (t) async {
    final device = inCall();
    RtcMedia.platformForTest = 'macos';
    RtcMedia.enumerate = () async => [
      MediaDeviceInfo(kind: 'videoinput', deviceId: 'usb', label: 'USB camera'),
      MediaDeviceInfo(kind: 'audioinput', deviceId: 'mic', label: 'USB microphone'),
    ];
    addTearDown(() {
      RtcMedia.platformForTest = null;
      RtcMedia.enumerate = null;
    });
    expect(SpaceCall.live()!.onCamera, isNull);
    device.session.video = true;
    final call = SpaceCall.live()!;
    await ui.pumpScreen(t, await ui.loadSheet(t), Center(child: Builder(
      builder: (context) => GestureDetector(onTap: () => call.onCamera!(context), child: const Text('Choose camera')),
    )), device.app, platform: 'desktop');
    await t.tap(find.text('Choose camera'));
    await ui.settle(t);
    expect(find.text('USB camera'), findsOneWidget);
    expect(find.text('System default'), findsOneWidget);
    expect(find.text('USB microphone'), findsNothing);
    device.session.screen = true;
    expect(SpaceCall.live()!.onCamera, isNull);
  });

  testWidgets('portable music and sound packs provide one call banner each while granted', (t) async {
    final device = inCall(circle: 'a' * 64);
    final board = PackPlugin(parsePackJson(starterBoard('stagecues'), appVersion: '0.14.4').pack!, source: PluginSource.reviewed);
    final songs = PackPlugin(parsePackJson(starterMusic('listeningroom'), appVersion: '0.14.4').pack!, source: PluginSource.reviewed);
    final old = PluginRegistry.instance;
    final registry = PluginRegistry.instance = PluginRegistry([board, songs]);
    final store = AppStore(device.app);
    final player = Soundboard.forTest(isOn: () => false, player: (_, _) async {}, locate: (sound, _) async => sound.id, app: device.app);
    final previous = CallMediaRuntime.current;
    final approved = ValueNotifier({board.digest});
    addTearDown(approved.dispose);
    final runtime = CallMediaRuntime.current = CallMediaRuntime(
      session: device.session, registry: registry, store: store, board: player, music: device.music,
      circleAllows: (plugin) => approved.value.contains(plugin.digest),
      changes: Listenable.merge([device.app, approved]),
      stillHere: () => voice.session == device.session,
    );
    addTearDown(() {
      CallMediaRuntime.current = previous;
      runtime.dispose();
      PluginRegistry.instance = old;
    });
    registry.setOn(board, store, true);
    registry.setOn(songs, store, true);
    await ui.pumpScreen(t, await ui.loadSheet(t), ListenableBuilder(
      listenable: runtime,
      builder: (context, _) => Column(children: CallPlugins.banners(context)),
    ), device.app);
    expect(find.byType(MusicLine), findsNothing);
    expect(find.byType(SoundPlayedLine), findsOneWidget);
    approved.value = {board.digest, songs.digest};
    await ui.settle(t);
    expect(find.byType(MusicLine), findsOneWidget);
    expect(find.byType(SoundPlayedLine), findsOneWidget);
    registry.setOn(board, store, false);
    await ui.settle(t);
    expect(find.byType(MusicLine), findsOneWidget);
    expect(find.byType(SoundPlayedLine), findsNothing);
    registry.setOn(songs, store, false);
    await ui.settle(t);
    expect(find.byType(MusicLine), findsNothing);
  });
}
