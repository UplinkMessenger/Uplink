// What a circle's list shows of a call going on: the song playing in it (lib/voice/spotify_queue.dart), which space the
// row speaks for, and the latest message.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/ui/circles/circle_list.dart';
import 'package:ghost_messaging/ui/circles/circle_screen.dart';
import 'package:ghost_messaging/ui/chat/conversations.dart' show ConversationRow;
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/spotify.dart';
import 'package:ghost_messaging/voice/spotify_queue.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/circle_records.dart';
import '../support/list_harness.dart';
import '../support/space_call_harness.dart';
import '../support/spotify_stand_ins.dart' show FakeHub, FakeMedia, FakeRoute;
import '../support/space_store.dart';

void main() {
  final voice = Voice.instance;
  final music = SpotifyMusic.instance;
  final circles = Circles.instance;
  late Circle circle;
  late VoiceChannel lounge, general;
  late HangoutRoom local, remote;

  setUp(() async {
    final manifest = CircleManifest(
      owner: '',
      name: 'Community',
      version: 1,
      spaces: [
        CircleSpace.make('Lounge'),
        CircleSpace.make('General', kind: SpaceKind.text, order: 1),
      ],
    );
    circle = Circle(
      seed: 'ab' * 32,
      owner: '',
      manifest: manifest.next(extra: manifest.withPlugin('spotify', on: true)),
    );
    await circles.join(circle);
    lounge = circle.channelOf(circle.spaces.first);
    general = circle.channelOf(circle.spaces.last);
    final route = FakeRoute(FakeHub(), 'me');
    local = HangoutRoom(channel: lounge, route: route, name: 'Me');
    remote = HangoutRoom(channel: general, route: route, name: 'Me');
    voice.putHangout(local);
    voice.putHangout(remote);
  });
  tearDown(() async {
    voice.session = null;
    voice.putLook(lounge.room, []);
    voice.clearHangouts();
    music.state = null;
    music.setVolume(25);
    await circles.clear();
  });

  testWidgets('a circle opened during a song starts with its title and follows track changes', (tester) async {
    final sheet = (await SpaceHarness.load(tester)).sheet;
    final session = VoiceSession(channel: lounge, route: FakeRoute(FakeHub(), 'me'), media: FakeMedia(), name: 'Me');
    voice.session = session;
    void play(String title) {
      music.state = MusicState(
        now: QueuedSong(
          id: 1,
          song: Song(track: 'a' * 22, title: title),
          by: 'maya',
        ),
        playing: true,
        at: DateTime(2026, 12, 1),
      );
      music.setVolume(60);
    }

    play('Opening song');
    await pumpScreen(tester, sheet, CircleScreen(seed: circle.seed), AppState());
    String? title() => tester.widget<CircleList>(find.byType(CircleList)).view.spaces.first.music?.song;
    expect(title(), 'Opening song');
    play('Second song');
    await settle(tester);
    expect(title(), 'Second song');
    final view = tester.widget<CircleList>(find.byType(CircleList)).view;
    music.setVolume(20);
    await settle(tester);
    expect(tester.widget<CircleList>(find.byType(CircleList)).view, same(view));
    music.state = null;
    music.setVolume(20);
    await settle(tester);
    expect(title(), isNull);
  });

  testWidgets('a preview outside the call only uses a track advertised by someone still in voice', (tester) async {
    final sheet = (await SpaceHarness.load(tester)).sheet;
    local.present['maya'] = const HangoutPerson('maya', music: 'Quiet');
    local.present['sam'] = const HangoutPerson('sam', music: 'Live', inVoice: true);
    voice.putLook(lounge.room, ['sam']);
    await pumpScreen(tester, sheet, CircleScreen(seed: circle.seed), AppState());
    final current = tester.widget<CircleList>(find.byType(CircleList)).view.spaces.first;
    expect(current.here, isFalse);
    expect(current.music?.song, 'Live');
    expect(current.music?.cover, isNull);
  });

  testWidgets('recent messages compete across spaces and active calls take precedence', (tester) async {
    final sheet = (await SpaceHarness.load(tester)).sheet;
    await local.says(const HangoutMessage(id: 'first', from: 'maya', name: 'Maya', at: 100, text: 'Older'));
    await remote.says(const HangoutMessage(id: 'last', from: 'me', name: 'Me', at: 400, text: 'Latest'));
    Future<ConversationRow> row(List<String> speakers) async {
      voice.putLook(lounge.room, speakers);
      await pumpScreen(tester, sheet, Center(child: CircleRow(circle: circle)), AppState());
      return tester.widget<ConversationRow>(find.byType(ConversationRow));
    }

    expect((await row([])).conversation.snippet, 'General · You: Latest');
    expect((await row(['a'])).conversation.snippet, 'Someone is talking');
    final full = await row(['a', 'b', 'c', 'd']);
    expect(full.live, 4);
    expect(full.conversation.snippet, 'Someone, Someone, Someone talking');
  });

  test('the default quick join leaves no pending call while disconnected', () async {
    await expectLater(joinPressedSpace(lounge), throwsA(isA<StateError>().having((e) => e.message, 'message', contains('relay server'))));
    expect(voice.session, isNull);
    expect(voice.joining, isNull);
  });
}
