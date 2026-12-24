// Small parts of a call and a profile that change as they are shown: the song's progress (lib/ui/chat/activity_card.dart),
// its cover (lib/ui/inbox/spotify_panel.dart), and the remembered shape of each video (lib/ui/calls/tile_grid.dart).
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/games/game_activity.dart';
import 'package:ghost_messaging/ui/chat/activity_card.dart';
import 'package:ghost_messaging/ui/inbox/spotify_panel.dart';
import 'package:ghost_messaging/ui/calls/tile_grid.dart';

import '../../support/list_harness.dart';

void main() {
  testWidgets('a song reaches its full progress, stops updating and restarts only for the next song', (t) async {
    ListPhone(const []).install();
    var now = DateTime.utc(2026, 8, 10, 10);
    var reads = 0;
    final track = ValueNotifier(
      GameActivity.song('Morning', artist: 'Ada', length: const Duration(seconds: 2), now: now),
    );
    addTearDown(track.dispose);
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: ValueListenableBuilder(
          valueListenable: track,
          builder: (_, value, _) => ActivityCard(
            activity: value,
            clock: () {
              reads++;
              return now;
            },
          ),
        ),
      ),
      AppState(),
    );
    double progress() => t.widget<FractionallySizedBox>(find.byKey(const ValueKey('activity-bar'))).widthFactor!;
    expect(progress(), 0);
    now = now.add(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(progress(), .5);
    expect(find.text('0:01'), findsOneWidget);
    now = now.add(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(progress(), 1);
    final idle = reads;
    now = now.add(const Duration(seconds: 5));
    await t.pump(const Duration(seconds: 5));
    expect(reads, idle, reason: 'A completed song must not occupy a one-second timer.');
    track.value = GameActivity.song('Sunrise', length: const Duration(seconds: 10), now: now);
    await t.pump();
    expect(progress(), 0);
    now = now.add(const Duration(seconds: 3));
    await t.pump(const Duration(seconds: 3));
    expect(progress(), .3);
    track.value = GameActivity('Morning game', now);
    await t.pump();
    expect(find.text('Playing Morning game'), findsOneWidget);
    expect(find.byKey(const ValueKey('activity-at')), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a corrupt cover returns to the music note without moving the row or fetching it again', (t) async {
    ListPhone(const []).install();
    final saved = SongCover.image;
    addTearDown(() => SongCover.image = saved);
    final asked = <String>[];
    SongCover.image = (url) {
      asked.add(url);
      return MemoryImage(Uint8List.fromList([0, 1, 2]));
    };
    await pumpScreen(
      t,
      await loadSheet(t),
      const Center(child: SongCover(url: 'local-bad-cover', size: 56)),
      AppState(),
    );
    final note = find.byWidgetPredicate((w) => w is AppIcon && w.icon == LucideMore.music);
    for (var i = 0; i < 120 && note.evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump();
    }
    expect(note, findsOneWidget);
    expect(t.getSize(find.byType(SongCover)), const Size.square(56));
    expect(asked, ['local-bad-cover']);
    expect(t.takeException(), isNull);
  });

  test('rotation retains the changed stream and evicts the oldest unchanged video shape', () {
    final old = VideoShapes.changes.value;
    addTearDown(() => VideoShapes.changes.value = old);
    VideoShapes.changes.value = const {};
    for (var i = 0; i < 32; i++) {
      VideoShapes.say('stream-$i', 16 / 9);
    }
    VideoShapes.say('stream-0', 9 / 16);
    VideoShapes.say('stream-1', 16 / 9 + .005);
    VideoShapes.say('broken', double.nan);
    VideoShapes.say('new', 4 / 3);
    expect(VideoShapes.changes.value, hasLength(32));
    expect(VideoShapes.of('stream-0'), 9 / 16);
    expect(VideoShapes.of('stream-1'), isNull);
    expect(VideoShapes.of('broken'), isNull);
    expect(VideoShapes.of('new'), 4 / 3);
    expect(wholeTile(width: 400, shape: VideoShapes.of('stream-0')!, most: 320), const Size(180, 320));
  });
}
