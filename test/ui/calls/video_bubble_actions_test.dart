// A video in a text conversation (lib/ui/calls/video.dart): its preview, its menu and pressing Play.
// Rows are reused as the list scrolls, so a late answer for one clip must not start or show another.
import 'dart:async';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/common/common.dart' show GhostSpinner;
import 'package:ghost_messaging/ui/common/skeleton.dart' show SkeletonPicture;
import 'package:ghost_messaging/ui/calls/video.dart';
import 'package:ghost_messaging/ui/calls/video_tracks.dart';

import '../../support/list_harness.dart';

class _Clips implements SmsCalls {
  final previews = <int, Completer<Map<String, int>>>{};
  final starts = <int>[];
  final downloads = <int>[];
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic args]) {
    if (method == 'videoPreview') {
      final id = args['part'] as int;
      final pending = previews.putIfAbsent(id, Completer<Map<String, int>>.new);
      return pending.future.then((v) => v as T?);
    }
    if (method == 'part') downloads.add(args['id'] as int);
    if (method == 'videoFile') {
      starts.add(args['part'] as int);
      throw PlatformException(code: 'unavailable', message: 'Clip unavailable');
    }
    return Future<T?>.value();
  }
}

void main() {
  late _Clips phone;
  late ValueNotifier<int> column;
  const short = {'millis': 67000, 'videoWidth': 320, 'videoHeight': 240, 'bytes': 21300};
  const full = {'millis': 9000, 'videoWidth': 1920, 'videoHeight': 1080, 'bytes': 8000000};
  final bubble = find.byType(VideoBubble);

  Future<void> show(WidgetTester t, int id, {double width = 280}) async {
    final old = Sms.calls;
    phone = _Clips();
    Sms.calls = phone;
    column = ValueNotifier(id);
    addTearDown(() {
      Sms.calls = old;
      column.dispose();
    });
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: ValueListenableBuilder(
          valueListenable: column,
          builder: (_, i, _) => VideoBubble(
            video: Attachment(id: i, type: 'video/mp4', name: 'Clip-$i.mp4'),
            radius: BorderRadius.circular(6),
            maxWidth: width,
            received: true,
            ground: const Color(0xff000044),
            ink: const Color(0xffffffff),
          ),
        ),
      ),
      AppState(),
    );
  }

  testWidgets('a recycled video bubble hides the previous clip while waiting for a preview', (t) async {
    await show(t, 7021);
    phone.previews[7021]!.complete(short);
    await settle(t);
    expect(find.text('1:07'), findsOneWidget);
    expect(find.text(shrunkNote), findsOneWidget);
    column.value = 7022;
    await t.pump();
    expect(find.text('1:07'), findsNothing);
    expect(find.text(shrunkNote), findsNothing);
    expect(find.byType(SkeletonPicture), findsOneWidget);
    phone.previews[7022]!.complete(full);
    await settle(t);
    expect(find.text('0:09'), findsOneWidget);
    expect(find.text('1920 × 1080 · 8.0 MB'), findsOneWidget);
    expect(find.text(shrunkNote), findsNothing);
  });

  testWidgets('a play request waiting for a preview cannot open the replacement clip', (t) async {
    await show(t, 7023);
    await t.tap(bubble);
    await settle(t);
    expect(find.byType(GhostSpinner), findsOneWidget);
    column.value = 7024;
    await t.pump();
    phone.previews[7023]!.complete(short);
    await settle(t);
    expect(phone.starts, isEmpty);
    expect(find.byType(GhostSpinner), findsNothing);
    await t.tap(bubble);
    await t.tap(bubble);
    phone.previews[7024]!.complete(full);
    await settle(t);
    expect(phone.starts, [7024]);
    expect(find.text('Clip unavailable'), findsOneWidget);
    expect(find.byType(GhostSpinner), findsNothing);
  });

  testWidgets('the video menu plays the selected clip and keeps a failed attempt retryable', (t) async {
    await show(t, 7025);
    phone.previews[7025]!.complete(full);
    await settle(t);
    await t.tap(bubble, buttons: kSecondaryButton);
    await settle(t);
    expect(find.text('Play'), findsOneWidget);
    expect(phone.starts, isEmpty);
    await t.tap(find.text('Play'));
    await settle(t);
    expect(phone.starts, [7025]);
    expect(find.text('Clip unavailable'), findsOneWidget);
    await t.tap(bubble);
    await settle(t);
    expect(phone.starts, [7025, 7025]);
  });

  testWidgets('a narrow reply preview remains within its column while loading', (t) async {
    await show(t, 7026, width: 60);
    expect(t.getSize(bubble).width, 60);
    expect(t.getSize(bubble).height, lessThanOrEqualTo(78));
    phone.previews[7026]!.complete({});
    await settle(t);
    expect(t.getSize(bubble).width, 60);
    expect(t.takeException(), isNull);
  });

  test('track plans with equivalent choices deduplicate and describe the stream and selected languages', () {
    const track = MediaTrack(id: '2', kind: TrackKind.audio, language: 'fr', title: 'Commentary');
    const chosen = TrackPlan(audio: '2', subtitlesOff: true);
    final same = TrackPlan(audio: track.id, subtitlesOff: true);
    final distinct = TrackPlan(audio: track.id, subtitle: '5');
    expect({chosen, same, distinct}, hasLength(2));
    expect(track.toString(), contains('audio 2 fr Commentary'));
    expect(chosen.toString(), contains('audio: 2, subtitle: null, off: true'));
    expect(distinct.toString(), contains('audio: 2, subtitle: 5, off: false'));
  });

  testWidgets('a Play menu left open when a row changes cannot start the wrong clip', (t) async {
    await show(t, 7027);
    phone.previews[7027]!.complete(short);
    await settle(t);
    await t.tap(bubble, buttons: kSecondaryButton);
    await settle(t);
    expect(find.text('Play'), findsOneWidget);
    column.value = 7028;
    await t.pump();
    phone.previews[7028]!.complete(full);
    await settle(t);
    if (find.text('Play').evaluate().isNotEmpty) {
      await t.tap(find.text('Play'));
      await settle(t);
    }
    expect(phone.starts, isEmpty);
    await t.tap(bubble);
    await settle(t);
    expect(phone.starts, [7028]);
  });

  testWidgets('saving an unavailable video only requests the attachment when Save is chosen', (t) async {
    const id = 791234567;
    await show(t, id);
    phone.previews[id]!.complete(full);
    await settle(t);
    await t.tap(bubble, buttons: kSecondaryButton);
    await settle(t);
    expect(phone.downloads, isEmpty);
    await t.tap(find.text('Save file'));
    await settle(t);
    for (var i = 0; i < 100 && phone.downloads.isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 30));
    }
    await settle(t);
    expect(phone.downloads, [id]);
    expect(phone.starts, isEmpty);
    expect(find.text('File unavailable'), findsOneWidget);
  });
}
