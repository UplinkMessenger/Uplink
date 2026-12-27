// A space opened in the desktop shell's pane (lib/ui/shell/shell.dart): joining voice, recording beside the chat, plugin
// buttons in the header, and the room replay. test/ui/calls/hangout_actions_test.dart has the page by itself.

import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaDeviceInfo;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart' show Lucide;
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/ui/common/common.dart' show IconTap, PaneRoot;
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/chat/message_line.dart' show HostLine;
import 'package:ghost_messaging/ui/calls/recording_float.dart';
import 'package:ghost_messaging/ui/calls/recording_ui.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/space_designs/space_design.dart' show SpaceCallPage;
import 'package:ghost_messaging/ui/space_designs/telegram.dart';
import 'package:ghost_messaging/ui/spaces/space_thread.dart';
import 'package:ghost_messaging/ui/settings/sync_watch.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:uplink_voice/rtc.dart' show RtcMedia;
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart' show TokenSheet;

import '../../support/circle_records.dart';
import '../../support/list_harness.dart';
import '../../support/open_space_fakes.dart';
import '../../support/space_call_harness.dart';

class _RoomTools extends GhostPlugin {
  @override
  String get id => 'roomtools';
  @override
  String get name => 'Room tools';
  @override
  String get description => 'Copy the name of this space outside a call.';
  @override
  bool get onByDefault => true;
  @override
  List<SlotFill> get slots => [
    Slots.spaceHeader.fill(
      (place, prefs) => [
        if (!place.inCall)
          PluginAction(
            label: 'Copy room name',
            icon: Lucide.copy,
            run: (host) => host.copy(place.spaceName, say: 'Copied the room name'),
          ),
      ],
    ),
  ];
}

void main() {
  final voice = Voice.instance;
  late SpaceHarness harness;
  late HangoutRoom room;
  late AppState app;
  late ListPhone phone;
  late TokenSheet tokens;

  Future<void> prepare(WidgetTester t) async {
    harness = await SpaceHarness.load(t);
    tokens = TokenSheet.kept([...harness.sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]);
    phone = ListPhone(const [])..install();
    app = AppState();
    room = harness.room();
    addTearDown(() async {
      final session = voice.session;
      voice.session = null;
      voice.clearHangouts();
      await session?.leave();
      await room.close();
    });
  }

  VoiceSession session() => VoiceSession(channel: room.channel, route: FakeRoute(FakeHub(), room.me), media: FakeMedia(), name: 'Me')..joined = true;

  Future<AppShellState> openInShell(WidgetTester t) async {
    voice.putHangout(room);
    await pumpScreen(t, tokens, const AppShell(), app, size: const Size(1580, 1100), platform: 'desktop');
    final shell = AppShellState.live!;
    shell.show(HangoutScreen(channel: room.channel), showing: 'space');
    await settle(t);
    return shell;
  }

  testWidgets('a desktop join opens Voice even if the session connects just before the press', (t) async {
    await prepare(t);
    final shell = await openInShell(t);
    expect(shell.paneShowing, 'space');
    final connected = session();
    voice.session = connected;
    await t.tap(find.text('Join voice'));
    await settle(t);
    expect(voice.session, same(connected));
    expect(shell.paneShowing, 'voice');
    expect(find.byType(SpaceCallPage), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a recording stays alongside its chat inside the desktop pane', (t) async {
    await prepare(t);
    voice.session = session()..recording = 'rec-1';
    final shell = await openInShell(t);
    expect(shell.paneShowing, 'space');
    final studio = find.byType(RecordingStudio);
    expect(find.descendant(of: studio, matching: find.byKey(ValueKey('split-call-${room.channel.room}'))), findsOneWidget);
    expect(find.descendant(of: studio, matching: find.byType(HangoutChat)), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the space header sends the active room name to a plugin before joining a call', (t) async {
    await prepare(t);
    final previous = voice.app;
    final registry = PluginRegistry.instance;
    addTearDown(() {
      voice.testApp = previous;
      PluginRegistry.instance = registry;
    });
    voice.testApp = app;
    PluginRegistry.instance = PluginRegistry([_RoomTools()]);
    voice.putHangout(room);
    await pumpScreen(t, harness.sheet, HangoutScreen(channel: room.channel), app, size: const Size(920, 1000));
    final copy = find.byWidgetPredicate((w) => w is IconTap && w.label == 'Copy room name');
    expect(t.widget<IconTap>(copy).usageLabel, 'Copy room name');
    await t.tap(copy);
    await settle(t);
    expect(phone.copied, [room.channel.name]);
    expect(find.text('Copied the room name'), findsOneWidget);
    expect(voice.session, isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the bevel transcript restores blend changes in time order alongside its messages', (t) async {
    await prepare(t);
    final ch = room.channel;
    room.updateChannel(VoiceChannel(seed: ch.seed, name: ch.name, owner: ch.owner, circle: 'host', blend: true));
    await t.pump();
    final at = room.timeline.last.at;
    final joined = CircleSystemNote(kind: SystemNoteKind.blendIn, id: 'guest', name: 'Rockets', at: at - 1000);
    final left = CircleSystemNote(kind: SystemNoteKind.blendOut, id: 'guest', name: 'Rockets', at: at + 1000);
    final host = CircleManifest(owner: '', version: 1, name: 'Host', spaces: [CircleSpace(seed: ch.seed, name: ch.name).withBlendHost(newBlend())]);
    app.set('circles', jsonEncode([Circle(seed: 'a' * 64, owner: '', manifest: host).toJson()]));
    app.set(
      'circles_blends',
      jsonEncode({
        'n': {
          ch.seed: [left.toJson(), joined.toJson()],
        },
      }),
    );
    final circles = Circles.forTest(app: app);
    addTearDown(circles.clear);
    await circles.settled;
    expect(circles.blends.notesIn(ch.seed), hasLength(2));
    await pumpScreen(
      t,
      tokens,
      HangoutChat(room: room, circles: circles),
      app,
      size: const Size(870, 970),
    );
    Finder note(CircleSystemNote n) => find.byWidgetPredicate((w) => w is HostLine && w.text == '${n.line}.');
    final message = find.textContaining(room.timeline.last.text, findRichText: true);
    expect(t.getCenter(note(joined)).dy, lessThan(t.getCenter(message).dy));
    expect(t.getCenter(note(left)).dy, greaterThan(t.getCenter(message).dy));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('holding the microphone opens input choices without muting the call', (t) async {
    final h = await SpaceHarness.load(t);
    final previous = RtcMedia.enumerate;
    RtcMedia.enumerate = () async => [
      MediaDeviceInfo(kind: 'audioinput', deviceId: 'mic', label: 'Desk microphone'),
      MediaDeviceInfo(kind: 'audiooutput', deviceId: 'speaker', label: 'Studio monitors'),
    ];
    addTearDown(() => RtcMedia.enumerate = previous);
    final actions = <String>[];
    await pumpScreen(
      t,
      h.sheet,
      TelegramCall(
        call: h.call(log: actions, video: const {}, withChat: false),
      ),
      AppState(),
    );
    await t.longPress(find.bySemanticsLabel('Mute').first);
    await settle(t);
    expect(actions, isNot(contains('mute')));
    expect(find.text('Desk microphone'), findsOneWidget);
    expect(find.text('System default'), findsOneWidget);
    expect(find.text('Studio monitors'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('clearing a clipped mixer channel leaves the other warning lit', (t) async {
    final rec = CallRecorder.standing(names: {'me': 'Maya', 'guest': 'Sam'}, since: DateTime.now().subtract(const Duration(seconds: 20)));
    addTearDown(rec.dispose);
    rec.meter.seed({'me': List.filled(200, 0.8), 'guest': List.filled(200, 0.8)}, clipping: {'me', 'guest'});
    await pumpScreen(t, await loadSheet(t), RecordingMixerDrawer(recorder: rec), AppState(), size: const Size(1100, 720));
    await t.tap(find.byKey(const ValueKey('recording-view')));
    await settle(t);
    final lamps = find.bySemanticsLabel('Clipped. Clear');
    expect(lamps, findsNWidgets(2));
    await t.tap(find.descendant(of: find.byKey(const ValueKey('recording-meter-me')), matching: lamps));
    await settle(t);
    expect(rec.meter.clipped, {'guest'});
    expect(lamps, findsOneWidget);
    await t.tap(lamps);
    await settle(t);
    expect(rec.meter.clipped, isEmpty);
    expect(lamps, findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a chat embedded in an idle desktop pane opens threads locally when there is no selected page', (t) async {
    final h = await SpaceHarness.load(t);
    final preview = h.room(threaded: true);
    addTearDown(preview.close);
    ListPhone(const []).install();
    final shell = AppShell(
      nothing: (_) => PaneRoot(isBeside: true, child: HangoutChat(room: preview)),
    );
    await pumpScreen(t, h.sheet, shell, AppState()..set('tldr_dashboard', 'off'), size: const Size(1420, 980), platform: 'desktop');
    final root = AppShellState.live!;
    expect(root.paneShowing, isNull);
    await t.tap(find.byKey(const ValueKey('thread-card')));
    await settle(t);
    expect(root.asideOpen, isNull);
    expect(find.byType(SpaceThreadPanel), findsOneWidget);
    expect(find.textContaining('Which movie?', findRichText: true), findsWidgets);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Room replay explains an unavailable route, no subscriptions and a pending connection', (t) async {
    await prepare(t);
    addTearDown(() {
      voice.own = [];
      voice.testRoute = null;
    });
    await openInShell(t);
    void replay() => chooseSync(t.element(find.byType(HangoutScreen)));
    replay();
    await settle(t);
    expect(find.text('Connect to the relay server first.'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
    voice.testRoute = FakeRoute(FakeHub(), room.me);
    replay();
    await settle(t);
    expect(find.text('Join a circle or space first.'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
    voice.own = [VoiceChannel.make('Future', kind: SpaceKind.text)];
    replay();
    await settle(t);
    await t.tap(find.text('All circles and spaces'));
    await settle(t);
    expect(find.text('Wait for the spaces to connect.'), findsOneWidget);
    expect(find.byKey(const ValueKey('sync-watch')), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Replaying one unavailable circle reports incomplete subscriptions, replacing a previous monitor', (
    t,
  ) async {
    await prepare(t);
    final circle = Circle(
      seed: '4a' * 32,
      owner: '',
      manifest: CircleManifest(owner: '', name: 'QA lounge', version: 1, spaces: [CircleSpace.make('Studio')]),
    );
    await Circles.instance.join(circle);
    voice.testRoute = FakeRoute(FakeHub(), room.me);
    addTearDown(() async {
      voice.testRoute = null;
      await Circles.instance.clear();
    });
    final shell = await openInShell(t);
    final monitor = find.byKey(const ValueKey('sync-watch'));
    for (var i = 0; i < 2; i++) {
      final context = t.element(find.byType(HangoutScreen).first);
      chooseSync(context);
      await settle(t);
      await t.tap(find.text('QA lounge').last);
      await settle(t);
      expect(shell.circleOpen, isTrue);
      expect(monitor, findsOneWidget);
      expect(find.descendant(of: monitor, matching: find.textContaining('Incomplete')), findsOneWidget);
      expect(find.descendant(of: monitor, matching: find.textContaining('0/2 rooms')), findsOneWidget);
    }
    await t.tap(find.bySemanticsLabel('Close sync monitor'));
    await settle(t);
    expect(monitor, findsNothing);
    await t.pumpWidget(const SizedBox());
  });
}
