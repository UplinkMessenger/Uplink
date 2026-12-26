// What a circle shows until its history has come from the relay (lib/voice/initial_replay.dart): one steady loading
// view, never half a list of members, and never longer than a set time.
import 'dart:async';
import 'dart:ui' show FrameTiming;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glacier/glacier.dart' show GlacierPressable;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/ui/common/boned.dart';
import 'package:ghost_messaging/ui/circles/circle_list.dart';
import 'package:ghost_messaging/ui/circles/circle_screen.dart';
import 'package:ghost_messaging/ui/circles/members_drawer.dart';
import 'package:ghost_messaging/ui/chat/composer_box.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/chat/skeleton.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/initial_replay.dart';
import 'package:ghost_messaging/voice/roles.dart' show Roster;
import 'package:ghost_messaging/voice/voice.dart';

import '../support/circle_records.dart';
import '../support/list_harness.dart';
import '../support/open_space_fakes.dart';

final general = VoiceChannel(
  seed: 'ab' * 32,
  name: 'General',
  kind: SpaceKind.text,
);

Future<Circle> signedCircle({bool empty = false, bool twoRooms = false}) async {
  final keys = NetKeys.generate();
  final owner = NetCrypto.hex(keys.public);
  final manifest = CircleManifest(
    owner: owner,
    version: 1,
    name: 'Reading group',
    spaces: [
      if (!empty)
        CircleSpace(seed: general.seed, name: general.name, kind: general.kind),
      if (twoRooms)
        CircleSpace(seed: 'ef' * 32, name: 'Off topic', kind: SpaceKind.text),
    ],
  );
  return Circle(
    seed: 'be' * 32,
    owner: owner,
    manifest: await manifest.signedBy(
      keys.id,
      keys.public,
      (b) async => NetCrypto.sign(keys, b),
    ),
  );
}

Finder bones(String label) =>
    find.byWidgetPredicate((w) => w is BonedList && w.label == label);

void main() {
  final circles = Circles.instance;
  final voice = Voice.instance;

  setUp(() => ListPhone(const []).install());
  tearDown(() async {
    voice.testRoute = null;
    voice.own = [];
    await circles.clear();
    voice.clearHangouts();
    openCircleSpaceSeed.value = null;
  });

  testWidgets(
    'an invite holds space for the list, chat and members until the manifest arrives',
    (tester) async {
      final circle = await signedCircle();
      final link = await circles.join(Circle.fromLink(circle.link)!);
      final sheet = await loadSheet(tester);
      await pumpScreen(
        tester,
        sheet,
        const AppShell(),
        AppState(),
        size: const Size(1440, 820),
        platform: 'desktop',
      );
      AppShellState.live!.openCircle(link, land: true);
      await settle(tester);
      expect(bones('Loading spaces…'), findsOneWidget);
      expect(bones('Loading members…'), findsOneWidget);
      for (final label in ['Loading spaces…', 'Loading members…']) {
        final buttons = tester.widgetList<GlacierPressable>(
          find.descendant(of: bones(label), matching: find.byType(GlacierPressable)),
        );
        expect(buttons, isNotEmpty);
        expect(buttons.every((button) => button.onPressed == null && button.onLongPress == null), isTrue);
      }
      expect(find.byType(SkeletonChat), findsOneWidget);
      expect(find.textContaining('0 spaces'), findsNothing);
      expect(find.textContaining('No spaces yet'), findsNothing);
      final banner = find.byKey(const ValueKey('circle-banner-strip'));
      final before = tester.getRect(banner);
      if (autoUpdateGoldenFiles) {
        await expectLater(
          find.byType(WidgetsApp),
          matchesGoldenFile('../build/loading/circle.png'),
        );
      }

      await circles.join(circle);
      await settle(tester);
      expect(tester.getRect(banner), before);
      expect(bones('Loading spaces…'), findsNothing);
      expect(bones('Loading members…'), findsNothing);
      expect(openCircleSpaceSeed.value, general.seed);
      expect(
        find.byKey(ValueKey('circle-space-page-${general.seed}')),
        findsOneWidget,
      );
      expect(find.text('No messages yet'), findsNothing);
    },
  );

  testWidgets('historical greetings arrive together and never reveal a partial roster', (tester) async {
    final sheet = await loadSheet(tester);
    final circle = await circles.join(await signedCircle());
    voice.testRoute = FakeRoute(FakeHub(), 'reader');
    final channel = circle.channels.first;
    final room = (await voice.hold(channel))!;
    expect(room.receivingHistory, isTrue);
    var updates = 0;
    void count() => updates++;
    circles.addListener(count);
    addTearDown(() => circles.removeListener(count));
    await circles.heardJoined(circle, 'author', 'Jo', 1);
    await circles.heardJoined(circle, 'reader2', 'Ada', 2);
    expect(updates, 0);
    await pumpScreen(tester, sheet, CircleMembersList(seed: circle.seed), AppState());
    expect(updates, 1);
    expect(circles.seenIn(circle)['author'], 'Jo');
    expect(bones('Loading members…'), findsOneWidget);
    await tester.pump(InitialReplay.firstReply);
    await tester.pump();
    expect(bones('Loading members…'), findsNothing);
    expect(find.text('Jo'), findsOneWidget);
    expect(find.text('Ada'), findsOneWidget);
    unawaited(voice.release(channel));
  });

  testWidgets('space previews stay grouped while the second room is receiving history', (tester) async {
    final sheet = await loadSheet(tester);
    final circle = await circles.join(await signedCircle(twoRooms: true));
    voice.testRoute = FakeRoute(FakeHub(), 'reader');
    final channels = circle.channels.toList();
    final first = (await voice.hold(channels.first))!;
    await tester.pump(const Duration(milliseconds: 300));
    final second = (await voice.hold(channels.last))!;
    await pumpScreen(tester, sheet, CircleScreen(seed: circle.seed), AppState());
    expect(first.receivingHistory, isFalse);
    expect(second.receivingHistory, isTrue);
    List<bool> previews() => tester.widget<CircleList>(find.byType(CircleList)).view.spaces.map((s) => s.loadingPreview).toList();
    expect(previews(), [true, true]);
    await tester.pump(InitialReplay.firstReply);
    await tester.pump();
    expect(previews(), [false, false]);
    for (final channel in channels) {
      unawaited(voice.release(channel));
    }
  });

  testWidgets('the first circle replaces its rail placeholder in place', (tester) async {
    final reply = Completer<void>();
    final read = circles.readInitialList(() => reply.future);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const AppShell(), AppState(), size: const Size(1440, 820), platform: 'desktop');
    final slot = find.byKey(const ValueKey('rail-circle-loading'));
    final before = tester.getRect(slot);
    final circle = await circles.join(await signedCircle());
    reply.complete();
    await read;
    await settle(tester);
    expect(slot, findsNothing);
    final face = find.byKey(ValueKey('rail-circle-${circle.seed}'));
    expect(tester.getRect(face).center, before.center);
    expect(tester.getSize(face).height, closeTo(before.height, .001));
  });

  testWidgets('saving room metadata does not invalidate the app during replay', (tester) async {
    final app = AppState();
    var rebuilds = 0;
    app.addListener(() => rebuilds++);
    final store = AppHangoutStore(app);
    for (var i = 0; i < 16; i++) {
      store.keepVotes('room$i:n', '{"member":"name"}');
      store.keepVotes('room$i:cx', '{}');
      store.keepRoster('room$i', Roster.first('owner'));
    }
    expect(rebuilds, 0);
    expect(store.votesOf('room15:n'), '{"member":"name"}');
    expect(app.choice('hangout_room15_r', ''), isNotEmpty);
  });

  testWidgets('a signed empty circle is really empty', (tester) async {
    final circle = await circles.join(await signedCircle(empty: true));
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const AppShell(), AppState());
    AppShellState.live!.openCircle(circle, land: true);
    await settle(tester);
    expect(bones('Loading spaces…'), findsNothing);
    expect(find.textContaining('No spaces yet'), findsOneWidget);
  });

  testWidgets(
    'the Circles tab waits for both first reads, then shows its empty state',
    (tester) async {
      final phone = Completer<void>(), account = Completer<void>();
      final reads = Future.wait([
        circles.readInitialList(() => phone.future),
        circles.readInitialList(() => account.future),
      ]);
      final sheet = await loadSheet(tester);
      await pumpScreen(
        tester,
        sheet,
        const AppShell(),
        AppState()..set(NavStyle.pref, NavStyle.dock.name),
      );
      await tester.tap(
        find
            .byWidgetPredicate(
              (w) => w is AppIcon && w.icon == Lucide.circleDot,
            )
            .first,
      );
      await settle(tester);
      phone.complete();
      await tester.pump();
      expect(find.byType(SkeletonCards), findsOneWidget);
      expect(find.text('No circles yet'), findsNothing);
      account.complete();
      await reads;
      await settle(tester);
      expect(find.text('No circles yet'), findsOneWidget);
      expect(find.byType(SkeletonCards), findsNothing);
    },
  );

  testWidgets(
    'late route and successive batches keep a single loading view and a steady composer',
    (tester) async {
      final hub = FakeHub();
      final peer = HangoutRoom(
        channel: general,
        route: FakeRoute(hub, 'peer'),
        name: 'Grace',
      );
      await peer.open();
      final sheet = await loadSheet(tester);
      await pumpScreen(
        tester,
        sheet,
        HangoutScreen(channel: general),
        AppState(),
      );
      expect(find.byType(SkeletonChat), findsOneWidget);
      voice.testRoute = FakeRoute(hub, 'reader');
      voice.view(null);
      await tester.pump();
      await tester.pump();
      final room = voice.heldHangout(general)!;
      expect(room.reached, isTrue);
      expect(find.text('No messages yet'), findsNothing);
      final composer = find.byType(ComposerBox);
      final before = tester.getRect(composer);
      for (final line in ['first batch', 'second batch']) {
        expect(peer.send(line), isTrue);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 180));
        expect(room.messages.last.text, line);
        expect(find.byType(SkeletonChat), findsOneWidget);
        expect(find.text(line, findRichText: true), findsNothing);
      }
      await tester.pump(InitialReplay.quiet);
      expect(find.byType(SkeletonChat), findsNothing);
      expect(tester.getRect(composer), before);
      expect(find.text('second batch', findRichText: true), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(room.opened, isFalse);
      unawaited(peer.close());
    },
  );

  testWidgets(
    'a local send, cached messages and a known empty room never wait for replay',
    (tester) async {
      final hub = FakeHub(), store = MemoryHangoutStore();
      HangoutRoom make() => HangoutRoom(
        channel: general,
        route: FakeRoute(hub, 'me'),
        name: 'Me',
        store: store,
      );
      final empty = make();
      await empty.open();
      expect(empty.loadingHistory, isTrue);
      await tester.pump(InitialReplay.firstReply);
      expect(empty.loadingHistory, isFalse);
      unawaited(empty.close());
      await tester.pump();
      await empty.open();
      expect(empty.loadingHistory, isFalse);
      unawaited(empty.close());

      final writer = make();
      await writer.open();
      expect(writer.loadingHistory, isTrue);
      expect(writer.send('hello'), isTrue);
      expect(writer.loadingHistory, isFalse);
      unawaited(writer.close());
      final cached = make();
      final join = cached.open();
      expect(cached.messages.single.text, 'hello');
      expect(cached.loadingHistory, isFalse);
      await join;
      unawaited(cached.close());
    },
  );

  testWidgets('a busy room still appears at the deadline', (tester) async {
    var ready = 0;
    final replay = InitialReplay(() => ready++)..start();
    const step = Duration(milliseconds: 200);
    for (var t = Duration.zero; t < InitialReplay.maximum; t += step) {
      expect(ready, 0);
      replay.received();
      await tester.pump(step);
    }
    expect(ready, 1);
    await tester.pump(InitialReplay.maximum);
    expect(ready, 1);
  });

  testWidgets(
    'a stalled or failed refresh restores the saved view and reports failure',
    (tester) async {
      var ready = 0;
      final delayed = Completer<void>();
      final pending = InitialReplay(
        () => ready++,
      ).refresh(() => delayed.future);
      await tester.pump(InitialReplay.maximum);
      expect(await pending, isFalse);
      delayed.complete();
      final failed = InitialReplay(
        () => ready++,
      ).refresh(() async => throw StateError('offline'));
      await tester.pump();
      expect(await failed, isFalse);
      expect(ready, 2);
    },
  );

  testWidgets(
    'the monitor keeps counting late packets after the room becomes usable',
    (tester) async {
      final hub = FakeHub();
      voice.testRoute = FakeRoute(hub, 'reader');
      voice.own = [general];
      final room = (await voice.hold(general))!;
      expect(room.send('kept'), isTrue);
      final sheet = await loadSheet(tester);
      final state = AppState()..setFlag('dev_mode', true);
      await pumpScreen(
        tester,
        sheet,
        const AppShell(),
        state,
        size: const Size(1280, 800),
        platform: 'desktop',
      );
      AppShellState.live!.settings('developer');
      await settle(tester);
      final button = find.byKey(const ValueKey('clear-sync-cache'));
      await tester.ensureVisible(button);
      await settle(tester);
      await tester.tap(button);
      await settle(tester);
      await tester.tap(find.text('All circles and spaces'));
      await tester.pump();
      await tester.pump();
      final monitor = find.byKey(const ValueKey('sync-watch'));
      expect(monitor, findsOneWidget);
      expect(room.loadingHistory, isTrue);
      tester.binding.platformDispatcher.onReportTimings!([
        FrameTiming(
          vsyncStart: 0,
          buildStart: 0,
          buildFinish: 51000,
          rasterStart: 51000,
          rasterFinish: 53000,
          rasterFinishWallTime: 53000,
        ),
      ]);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.textContaining('51.0 ms peak'), findsOneWidget);
      await tester.pump(InitialReplay.firstReply);
      await tester.pump(const Duration(seconds: 2));
      expect(find.textContaining('Watching sync'), findsOneWidget);
      expect(room.loadingHistory, isFalse);
      expect(room.messages.single.text, 'kept');
      int packets() {
        final label = tester.widget<Text>(find.textContaining('Watching sync')).data!;
        return int.parse(RegExp(r'(\d+) packets').firstMatch(label)!.group(1)!);
      }

      final first = packets();
      await tester.pump(const Duration(minutes: 1));
      expect(find.textContaining('Watching sync · 63s'), findsOneWidget);
      final peer = HangoutRoom(
        channel: general,
        route: FakeRoute(hub, 'late'),
        name: 'Grace',
      );
      await peer.open();
      expect(peer.send('late batch'), isTrue);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(packets(), greaterThan(first));
      expect(room.messages.last.text, 'late batch');
      expect(room.loadingHistory, isFalse);
      unawaited(peer.close());
      await tester.tap(find.bySemanticsLabel('Close sync monitor'));
      await tester.pump();
      expect(monitor, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      unawaited(voice.release(general));
      voice.testRoute = null;
    },
  );
}
