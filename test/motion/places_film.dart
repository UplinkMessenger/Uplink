// The third round, on film: places that still changed in one frame. Calls first.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/plugins/soundboard.dart' show SoundPlayedLine;
import 'package:ghost_messaging/ui/calls/call_layouts.dart';
import 'package:ghost_messaging/ui/motion/motion.dart';
import 'package:ghost_messaging/ui/calls/screen_share.dart' show ScreenStage;
import 'package:ghost_messaging/ui/space_designs/space_design.dart';
import 'package:ghost_messaging/ui/space_designs/telegram.dart';
import 'package:ghost_messaging/ui/inbox/spotify_panel.dart' show MusicLine, SongCover;
import 'package:ghost_messaging/ui/calls/whispers.dart' show WhisperCue;
import 'package:ghost_messaging/voice/soundboard.dart';
import 'package:ghost_messaging/voice/spotify.dart' show SpotifyMusic;
import 'package:ghost_messaging/voice/spotify_queue.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/voice.dart';

import '../ui/calls/call_layouts_shots_test.dart' show screenStandIn;
import '../studio/fixtures.dart';
import '../support/spotify_stand_ins.dart';
import 'film.dart';
import 'more_film.dart' show Stage, StageState;

class _Whispers extends ChangeNotifier implements Whispers {
  @override
  bool blocked = false, returned = false, talking = false, failed = false, interrupted = false, handsFree = false;
  @override
  String? target, listening;
  void say(void Function(_Whispers w) change) {
    change(this);
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Session implements VoiceSession {
  @override
  final _Whispers whispers = _Whispers();
  @override
  final Map<String, VoiceMember> members = {'a': VoiceMember('a', name: names[0])};
  @override
  bool muted = false, deafened = false, locked = false;
  @override
  bool get roomMicOff => whispers.blocked;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late StudioData data;
  setUpAll(() async => data = await filmSet());

  SpaceCall call({List<int> here = const [0, 1, 2, 4], bool muted = false, bool deafened = false, bool video = false, int? sharing, VoidCallback? onMute, VoidCallback? onDeafen, VoidCallback? onVideo, ValueNotifier<Map<String, double>>? levels}) {
    final none = levels ?? ValueNotifier<Map<String, double>>(const {});
    return SpaceCall(
      channel: data.room.channel, room: data.room, levels: none, changes: none,
      people: [
        SpacePerson(id: 'me', name: 'Jordan Lee', me: true, muted: muted || deafened),
        for (final i in here) SpacePerson(id: 'p$i', name: names[i], screen: i == sharing),
      ],
      muted: muted, deafened: deafened, video: video,
      since: DateTime.now().subtract(const Duration(minutes: 14)),
      onMute: onMute ?? () {}, onDeafen: onDeafen ?? () {}, onVideo: onVideo ?? () {}, onLeave: () {},
    );
  }

  film('mute', 'Trace: the line through the microphone is drawn', (f) async {
    final at = GlobalKey<StageState>();
    var muted = false, deaf = false;
    await f.open(
      size: const Size(620, 620),
      ratio: 2,
      screen: Stage(key: at, child: (_) => TelegramCall(call: call(
        here: const [0, 2], muted: muted, deafened: deaf,
        onMute: () => at.currentState!.say(() => muted = !muted),
        onDeafen: () => at.currentState!.say(() => deaf = !deaf),
      ))),
    );
    final mic = find.byType(IconChange).at(2), ear = find.byType(IconChange).at(1);
    final row = f.tester.getRect(mic).expandToInclude(f.tester.getRect(ear));
    f.place(row.center + const Offset(40, 40));
    await f.shoot('mute', Rect.fromCenter(center: row.center, width: 400, height: 170), () async {
      await f.roll(150);
      await f.click(mic, ms: 300);
      await f.roll(620);
      await f.press();
      await f.roll(620);
      await f.click(ear, ms: 300);
      await f.roll(620);
      await f.press();
      await f.roll(560);
    });
  }, () => data);

  film('screen-shared', 'Travel: a shared screen comes out of its tile', (f) async {
    f.state.set(CallLayout.pref, CallLayout.speaker.name);
    int? sharing;
    final at = GlobalKey<StageState>();
    await f.open(
      size: const Size(900, 600),
      screen: Stage(key: at, child: (_) => CallPeople(
        layout: sharing == null ? CallLayout.grid : CallLayout.speaker,
        call: call(sharing: sharing),
        stage: sharing == null ? null : ScreenStage(name: names[2], stream: null, onBack: () {}, picture: screenStandIn(), who: 'p2', desk: false),
      )),
    );
    f.hideHand();
    await f.shoot('screen-shared', const Rect.fromLTWH(0, 0, 900, 600), () async {
      await f.roll(300);
      at.currentState!.say(() => sharing = 2);
      await f.roll(1100);
      at.currentState!.say(() => sharing = null);
      await f.roll(800);
    });
    f.state.set(CallLayout.pref, CallLayout.auto.name);
  }, () => data);

  film('whisper', 'Unfold and trace: a word to one person', (f) async {
    final s = _Session();
    await f.open(size: const Size(620, 420), screen: Stage(child: (_) => Stack(children: [
      CallPeople(layout: CallLayout.faces, call: call(here: const [0, 1, 2])),
      Positioned(top: 14, left: 12, right: 12, child: WhisperCue(session: s)),
    ])));
    f.hideHand();
    await f.shoot('whisper', const Rect.fromLTWH(60, 0, 500, 330), () async {
      await f.roll(200);
      s.whispers.say((w) => w..blocked = true..target = 'a');
      await f.roll(1100);
      s.whispers.say((w) => w.talking = true);
      await f.roll(1500);
      s.whispers.say((w) => w..blocked = false..target = null..talking = false);
      await f.roll(500);
    });
  }, () => data);

  film('call-lines', 'Unfold: a sound, and the next song', (f) async {
    Future<ui.Image> cover(Color a, Color b) async {
      final rec = ui.PictureRecorder();
      Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 80, 80), Paint()..shader = ui.Gradient.linear(Offset.zero, const Offset(80, 80), [a, b]));
      return rec.endRecording().toImage(80, 80);
    }

    final covers = <String, ImageProvider>{};
    await f.tester.runAsync(() async {
      for (final (n, a, b) in const [('one', Color(0xFF2E3A8C), Color(0xFFE07A5F)), ('two', Color(0xFF1B6B5A), Color(0xFFF2CC8F))]) {
        covers[n] = MemoryImage(Uint8List.view((await (await cover(a, b)).toByteData(format: ui.ImageByteFormat.png))!.buffer));
      }
    });
    final held = SongCover.image;
    SongCover.image = (url) => covers[url.contains('ab67616d00001e02baf89eb11ec7c657805d2da0') ? 'one' : 'two']!;
    final m = SpotifyMusic.instance;
    MusicState playing(int id, String title, String artist, String cover) =>
        MusicState(now: QueuedSong(id: id, song: Song(track: const ['4cOdK2wGLETKBW3PvgPWqT', '11dFghVXANMlKmJXsNCbNl'][id - 1], title: title, artist: artist, cover: cover, length: const Duration(minutes: 3)), by: 'maya'), playing: true, at: DateTime.now());
    final hub = FakeHub(), channel = VoiceChannel.make('Friday');
    final me = VoiceSession(channel: channel, route: FakeRoute(hub, 'me-id'), media: FakeMedia(), name: 'Me');
    final maya = VoiceSession(channel: channel, route: FakeRoute(hub, 'maya'), media: FakeMedia(), name: names[0]);
    m
      ..isOn = (() => true)
      ..maySpeak = ((_) => true)
      ..app = (() => null)
      ..source = (() => null)
      ..lookUp = ((id) async => Song(track: id))
      ..ways = (() => (servers: const [], relay: false))
      ..player = (() => null)
      ..speaker = (() => null)
      ..makeEar = ({required servers, required relayOnly, required onCandidate, required onState, required onLossless}) => FakeEar(servers, relayOnly, onCandidate, onState, onLossless);
    await f.tester.runAsync(() async {
      await maya.join();
      await me.join();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      m.followSession(me);
    });
    Voice.instance.session = me;
    void music(MusicState s) => me.onMusic!('maya', {'k': 'state', ...s.toWire()});

    final board = Soundboard.instance;
    void sound(BoardPlayed? p) {
      board
        ..last = p
        ..shown = board.shown + (p == null ? 0 : 1)
        // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
        ..notifyListeners();
    }

    BoardPlayed played(String name, String emoji) => (by: 'me', sound: BoardSound(id: '1' * 32, name: name, emoji: emoji), at: DateTime.now());
    await f.open(size: const Size(620, 420), screen: Stage(child: (_) => Stack(children: [
      CallPeople(layout: CallLayout.faces, call: call(here: const [0, 1, 2])),
      const CallBanners(top: 14, children: [MusicLine(), SoundPlayedLine()]),
    ])));
    // Both covers are there before the camera rolls.
    await f.tester.runAsync(() async {
      for (final c in covers.values) {
        await precacheImage(ResizeImage.resizeIfNeeded(72, null, c), f.tester.element(find.byType(CallPeople)));
      }
    });
    f.hideHand();
    await f.shoot('call-lines', const Rect.fromLTWH(0, 0, 620, 360), () async {
      await f.roll(200);
      music(playing(1, 'Night Drive', 'Ella Brooks', 'ab67616d00001e02baf89eb11ec7c657805d2da0'));
      await f.roll(800);
      sound(played('Airhorn', '📯'));
      await f.roll(700);
      sound(played('Drum roll', '🥁'));
      await f.roll(700);
      music(playing(2, 'Slow Morning', 'The Harbor Lights', 'ab67616d00001e02baf89eb11ec7c657805d2da1'));
      await f.roll(800);
      sound(null);
      await f.roll(450);
    });
    Voice.instance.session = null;
    m.followSession(null);
    await f.tester.runAsync(() async {
      await me.leave();
      await maya.leave();
    });
    SongCover.image = held;
  }, () => data);
}
