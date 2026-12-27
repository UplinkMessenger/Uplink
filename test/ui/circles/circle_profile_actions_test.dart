// A circle's picture, its role overrides, deleting it, and the card of a chat that is live now
// (lib/ui/circles/live_chat_card.dart). The call that a card joins has a stand-in microphone.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaDeviceInfo, MediaStream, MediaStreamTrack;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/live_chat.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/ui/circles/circle_picture.dart';
import 'package:ghost_messaging/ui/circles/circle_settings.dart';
import 'package:ghost_messaging/ui/circles/live_chat_card.dart';
import 'package:ghost_messaging/ui/circles/perm_toggle.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:uplink_voice/rtc.dart';

import '../../support/circle_records.dart';
import '../../support/list_harness.dart';
import '../../support/open_space_fakes.dart';
import '../../support/space_call_harness.dart';
import '../../support/space_store.dart';

Finder _key(String name) => find.byKey(ValueKey(name));

class _Track extends Fake implements MediaStreamTrack {
  @override
  String get id => 'offline-mic';
  @override
  String get kind => 'audio';
  @override
  bool enabled = true;
  @override
  Future<void> stop() async {}
}

class _Input extends Fake implements MediaStream {
  final track = _Track();
  @override
  String get id => 'offline-input';
  @override
  List<MediaStreamTrack> getAudioTracks() => [track];
  @override
  List<MediaStreamTrack> getTracks() => [track];
  @override
  List<MediaStreamTrack> getVideoTracks() => const [];
  @override
  Future<void> dispose() async {}
}

class _Audio implements SoundDevices {
  final requests = <Map<String, dynamic>>[];
  @override
  Future<void> ready() async {}
  @override
  Future<List<MediaDeviceInfo>> list() async => const [];
  @override
  Future<MediaStream> open(Map<String, dynamic> constraints) async {
    requests.add(constraints);
    return _Input();
  }

  @override
  Future<void> selectInput(String id) async {}
  @override
  Future<void> selectOutput(String id) async {}
  @override
  Future<void> speakerphone(bool on) async {}
  @override
  Future<({String input, String output})> defaults() async => (input: '', output: '');
}

void main() {
  final circles = Circles.instance;
  late NetKeys owner, moderator;
  late Circle circle;
  late CircleRole team, guest;

  setUp(() async {
    owner = NetKeys.generate();
    moderator = NetKeys.generate();
    team = CircleRole.make('Organizers', hue: 'blue', perms: {CirclePerm.spaces, CirclePerm.roles});
    guest = CircleRole.make('Guests', hue: 'amber');
    final pub = NetCrypto.hex(owner.public);
    final grant = NetCrypto.hex(NetCrypto.sign(owner, grantMessage(pub, moderator.id)));
    final m = CircleManifest(owner: pub, name: 'Study Group', version: 1, spaces: [CircleSpace.make('Lounge')], adminGrants: {moderator.id: grant});
    final roles = m.withRoles(
      roles: [team, guest],
      assignments: {
        moderator.id: [team.id],
      },
    );
    final signed = await m.next(extra: roles).signedBy(owner.id, owner.public, (b) async => NetCrypto.sign(owner, b));
    circle = Circle(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), owner: pub, manifest: signed, mine: true);
    circles.signerOverride = KeysSigner(owner);
    await circles.join(circle);
  });
  tearDown(() async {
    Voice.instance.putLook(circle.channels.single.room, []);
    Voice.instance.clearHangouts();
    circles.signerOverride = null;
    await circles.clear();
  });

  Future<void> show(WidgetTester t, Widget page) async {
    final h = await SpaceHarness.load(t);
    ListPhone(const []).install();
    await pumpScreen(t, h.sheet, page, AppState(), size: const Size(1400, 1370), platform: 'desktop');
    await settle(t);
  }

  Future<void> tap(WidgetTester t, Finder finder) async {
    await t.ensureVisible(finder);
    await settle(t);
    await t.tap(finder);
    await settle(t);
  }

  testWidgets('space managers see why overrides for their own role are locked but can edit a lower role', (t) async {
    circles.signerOverride = KeysSigner(moderator);
    expect(circles.can(circle, CirclePerm.spaces), isTrue);
    await show(t, CircleSettingsPage(seed: circle.seed, section: CircleSettingsSection.spaces));
    await tap(t, _key('circle-settings-space-${circle.spaces.single.seed}'));
    await tap(t, _key('space-perm-role-${team.id}'));
    final locked = find.text('Organizers is at or above your own highest role.');
    expect(locked, findsOneWidget);
    expect(t.widget<PermTriToggle>(_key('space-perm-toggle-v')).disabled, isTrue);
    await tap(t, _key('space-perm-role-${guest.id}'));
    expect(locked, findsNothing);
    expect(t.widget<PermTriToggle>(_key('space-perm-toggle-v')).disabled, isFalse);
  });

  testWidgets('the owner sees a size error after both versions of a circle picture are refused', (t) async {
    await show(t, const SizedBox(key: ValueKey('pick')));
    final offered = <String?>[];
    final accepted = await sendCirclePicture(
      t.element(_key('pick')),
      circle,
      const CirclePick(small: 'large', lighter: 'small'),
      change: (c, {picture, pictureFile, banner, bannerFile}) async {
        offered.add(picture);
        return false;
      },
    );
    await settle(t);
    expect(offered, ['large', 'small']);
    expect(accepted, isFalse);
    expect(find.textContaining('Study Group has no room left for it'), findsOneWidget);
    expect(circles.bySeed(circle.seed)!.manifest.picture, isNull);
  });

  testWidgets('deleting the active circle in a desktop pane closes its open list', (t) async {
    await show(t, const AppShell());
    final shell = AppShellState.live!;
    shell.openCircle(circle, bare: true);
    await settle(t);
    expect(shell.openCircleSeed, circle.seed);
    shell.show(
      CircleSettingsPage(seed: circle.seed, section: CircleSettingsSection.members),
      showing: 'settings',
    );
    await settle(t);
    await tap(t, _key('circle-delete'));
    expect(circles.bySeed(circle.seed), isNotNull);
    await tap(t, find.text('Delete circle').last);
    for (var i = 0; i < 100 && circles.bySeed(circle.seed) != null; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 25));
    }
    await settle(t);
    expect(circles.bySeed(circle.seed), isNull);
    expect(shell.circleOpen, isFalse);
    await t.pumpWidget(const SizedBox());
  });

  for (final join in [false, true]) {
    testWidgets('a live chat selects its own circle and room from the desktop pane, joining voice=$join', (t) async {
      final audio = _Audio();
      final voice = Voice.instance;
      final oldAudio = RtcMedia.sound, oldSeen = CallSeen.now, oldRoute = voice.route;
      final hidden = ValueNotifier(false);
      // Use a fake microphone, no peer routes and no level-meter connections.
      RtcMedia.sound = audio;
      CallSeen.now = hidden;
      const rtc = MethodChannel('FlutterWebRTC.Method');
      const events = EventChannel('FlutterWebRTC.Event');
      final messenger = t.binding.defaultBinaryMessenger;
      // Desktop discovery subscribes to events even when no screen is shared.
      messenger.setMockStreamHandler(events, MockStreamHandler.inline(onListen: (_, _) {}));
      messenger.setMockMethodCallHandler(rtc, (call) async => call.method == 'getDesktopSources' ? {'sources': []} : null);
      addTearDown(() {
        RtcMedia.sound = oldAudio;
        CallSeen.now = oldSeen;
        hidden.dispose();
        voice.testRoute = oldRoute;
        messenger.setMockMethodCallHandler(rtc, null);
        messenger.setMockStreamHandler(events, null);
      });
      final channel = circle.channels.single;
      final store = MemoryHangoutStore();
      store.keepRoster(channel.chatRoom, Roster.first(channel.owner));
      store.keepMessages(channel.chatRoom, [
        HangoutMessage(id: 'note', from: 'maya', name: 'Maya', text: 'Join us!', at: DateTime.now().millisecondsSinceEpoch - 60000),
      ]);
      final room = HangoutRoom(channel: channel, route: FakeRoute(FakeHub(), owner.id), name: 'Me', store: store);
      await room.open();
      room.present['maya'] = const HangoutPerson('maya', name: 'Maya');
      voice.testRoute = FakeRoute(FakeHub(), owner.id);
      voice.putHangout(room);
      Voice.instance.putLook(channel.room, ['maya']);
      try {
        await show(t, const AppShell());
        final shell = AppShellState.live!;
        expect(LiveChat.read(room)?.connected, isTrue);
        expect(LiveChat.read(room)?.voice, contains('maya'));
        shell.show(ListView(children: const [LiveChats()]), showing: 'live');
        await settle(t);
        await tap(t, find.text(join ? 'Join' : 'Open chat').last);
        if (join) {
          for (var i = 0; i < 100 && voice.joining != null; i++) {
            await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
            await t.pump(const Duration(milliseconds: 30));
          }
          await settle(t);
          expect(voice.joining, isNull);
          expect(audio.requests.single['video'], isFalse);
          expect(voice.session?.joined, isTrue);
          expect(voice.session?.channel.room, channel.room);
        } else {
          expect(audio.requests, isEmpty);
          expect(voice.session, isNull);
        }
        expect(shell.openCircleSeed, circle.seed);
        expect(t.widget<HangoutScreen>(find.byType(HangoutScreen)).channel.seed, channel.seed);
      } finally {
        await t.pumpWidget(const SizedBox());
        if (join) {
          var left = false;
          final leaving = voice.leave().whenComplete(() => left = true);
          // Unsubscribing the shared voice streams also schedules real microtasks.
          for (var i = 0; i < 100 && !left; i++) {
            await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
            await t.pump(const Duration(milliseconds: 30));
          }
          expect(left, isTrue, reason: 'the fake call released its room and input');
          await leaving;
        }
        await room.close();
      }
    });
  }
}
