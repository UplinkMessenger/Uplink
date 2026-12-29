import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/market/png_view.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/progress/page.dart';
import 'package:ghost_messaging/plugins/progress/old_school.dart';
import 'package:ghost_messaging/plugins/progress/tracker.dart';
import 'package:ghost_messaging/ui/chat/message_card_view.dart';
import 'package:ghost_messaging/ui/common/buttons.dart';
import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';
import '../../support/space_store.dart';
import 'fixtures.dart';

const capture = ValueKey('capture');

class _HostingStub extends DestinationStub implements JobDelivery {
  @override
  List<Destination> options = [target];
  final rosters = <List<String>>[];

  @override
  Future<Grant> prepare(Destination target, bool Function() authorized) async {
    expect(authorized(), isTrue);
    return (circle: target.circle, space: target.space, agent: 'hosted:fixture:1893456000000:1', owner: account!);
  }

  @override
  Future<void> syncRoster(Grant grant, List<String> players) async {
    rosters.add(players);
  }
}

Future<void> save(WidgetTester tester, String name) async {
  if (!const bool.fromEnvironment('PROGRESS_SHOTS')) return;
  await tester.runAsync(() async {
    final image = await tester.renderObject<RenderRepaintBoundary>(find.byKey(capture)).toImage(pixelRatio: 2);
    final png = cleanPng((await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
    expect(png[24], 8);
    expect(pngPixelsInDart(png), isNotNull);
    File('build/$name.png').writeAsBytesSync(png);
    image.dispose();
  });
}

void main() {
  testWidgets('hosted roster, permission changes, plugin deactivation and player feedback', (tester) async {
    final h = await SpaceHarness.load(tester);
    ListPhone([]).install();
    final changes = ValueNotifier(0);
    final delivery = _HostingStub()..options = [];
    final job = ProgressTracker(
      provider: OldSchoolHiscores(fetch: (_) async => sample(91)),
      delivery: delivery,
      enabled: () => true,
      read: () async => null,
      write: (_) async {},
      changed: () => changes.value++,
    );
    await job.restore();
    await pumpScreen(
      tester,
      h.sheet,
      ProgressPage(tracker: job, changes: changes, planner: const Text('Planner opened'), active: () => true),
      AppState(),
      size: const Size(840, 1050),
      theme: 'dark',
    );
    await settle(tester);
    expect(find.textContaining('Choose a Mixed text Space'), findsOneWidget);
    await tester.tap(find.text('XP planner'));
    await settle(tester);
    final planner = find.text('Planner opened');
    expect(planner, findsOneWidget);
    Navigator.of(tester.element(planner)).pop();
    await settle(tester);
    delivery.options = [target];
    changes.value++;
    await settle(tester);
    await tester.tap(find.text('Choose a Space'));
    await settle(tester);
    await tester.tap(find.text(target.label).last);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('progress-hosted')));
    await settle(tester);
    await tester.enterText(find.byType(EditableText), 'Rune Finch, Oak Leaf');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(delivery.rosters.single, ['Rune Finch', 'Oak Leaf']);
    expect(find.textContaining('Hosted by Uplink until'), findsOneWidget);
    await tester.tap(find.byWidgetPredicate((w) => w is IconTap && w.label == 'Remove Oak Leaf'));
    await settle(tester);
    expect(delivery.rosters.last, ['Rune Finch']);
    expect(find.text('Oak Leaf'), findsNothing);
    const feedback = {
      TrackIssue.invalid: 'spelling',
      TrackIssue.limit: 'up to five',
      TrackIssue.missing: 'not found',
      TrackIssue.unavailable: 'Hiscores are unavailable',
      TrackIssue.denied: 'Space access changed',
      TrackIssue.storage: 'save the roster',
      TrackIssue.delivery: 'delivery delayed',
      TrackIssue.duplicate: 'Already tracking',
      TrackIssue.host: 'connect the hosted bot',
      TrackIssue.stop: 'Stopping wasn’t confirmed',
    };
    for (final issue in TrackIssue.values) {
      job.issue = issue;
      changes.value++;
      await settle(tester);
      expect(find.textContaining(feedback[issue]!), findsOneWidget);
    }
    delivery.authorized = false;
    changes.value++;
    await settle(tester);
    expect(find.textContaining('Updates paused'), findsOneWidget);
    delivery.account = 'different-owner';
    changes.value++;
    await settle(tester);
    expect(find.text('This plugin is no longer active.'), findsOneWidget);
    expect(find.text('Rune Finch'), findsNothing);
  });

  for (final width in [360.0, 840.0]) {
    testWidgets('choose a Space, start tracking, inspect a player and stop at $width', (tester) async {
      final h = await SpaceHarness.load(tester);
      ListPhone([]).install();
      final changes = ValueNotifier(0);
      final delivery = _HostingStub();
      var now = DateTime.utc(2026, 12, 28, 12);
      int level = 91;
      final job = ProgressTracker(
        provider: OldSchoolHiscores(fetch: (url) async => sample(level)),
        delivery: delivery,
        enabled: () => true,
        read: () async => null,
        write: (_) async {},
        changed: () => changes.value++,
        clock: () => now,
      );
      await job.restore();
      final app = AppState();
      await pumpScreen(
        tester,
        h.sheet,
        RepaintBoundary(
          key: capture,
          child: ProgressPage(tracker: job, changes: changes, planner: const SizedBox.shrink(), active: () => true),
        ),
        app,
        size: Size(width, 820),
        theme: 'dark',
      );
      await settle(tester);
      await tester.tap(find.text('Choose a Space'));
      await settle(tester);
      await tester.tap(find.text(target.label).last);
      await settle(tester);
      await tester.enterText(find.byType(EditableText), 'Rune Finch, Oak Leaf');
      FocusManager.instance.primaryFocus?.unfocus();
      await settle(tester);
      await save(tester, 'progress-setup-${width.toInt()}');
      final hosting = find.byKey(const ValueKey('progress-hosted'));
      await tester.tap(hosting);
      await settle(tester);
      expect(find.textContaining('For 30 days, Uplink stores player names'), findsOneWidget);
      await save(tester, 'progress-hosted-${width.toInt()}');
      await tester.tap(hosting);
      await settle(tester);
      await tester.tap(find.text('Start tracking'));
      await settle(tester);
      expect(job.players, hasLength(2));
      expect(delivery.cards, isEmpty);
      expect(find.text('Rune Finch'), findsOneWidget);
      await save(tester, 'progress-roster-${width.toInt()}');
      level = 92;
      now = now.add(ProgressTracker.interval);
      await job.tick();
      await settle(tester);
      final card = delivery.cards.single;
      await tester.tap(find.text('Rune Finch'));
      await settle(tester);
      expect(find.text('Fishing'), findsOneWidget);
      expect(find.text('Zulrah'), findsOneWidget);
      Navigator.of(tester.element(find.text('Fishing'))).pop();
      await settle(tester);
      delivery.fail = true;
      level++;
      now = now.add(ProgressTracker.interval);
      await job.tick();
      await settle(tester);
      expect(find.textContaining('Card delivery delayed'), findsOneWidget);
      await tester.ensureVisible(find.text('Stop tracking'));
      await tester.tap(find.text('Stop tracking'));
      await settle(tester);
      expect(job.grant, isNull);
      expect(delivery.authorized, isFalse);
      final m = await tester.runAsync(
        () => messageOf({
          'id': '1',
          'at': 1,
          'x': card['ti'],
          'w': '',
          'em': [card],
        }, 'bot'),
      );
      expect(m!.cards.single.title, 'Rune Finch reached 92 Fishing');
      await pumpScreen(
        tester,
        h.sheet,
        RepaintBoundary(
          key: capture,
          child: ColoredBox(
            color: const Color(0xff101113),
            child: Center(child: MessageCardView(card: m.cards.single, maxWidth: 324)),
          ),
        ),
        app,
        size: const Size(360, 310),
        theme: 'dark',
      );
      await settle(tester);
      await save(tester, 'progress-card');
      expect(tester.takeException(), isNull);
    });
  }
}
