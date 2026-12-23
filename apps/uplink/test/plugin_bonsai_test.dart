import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/bonsai/bonsai_form.dart';
import 'package:ghost_messaging/bonsai/bonsai_model.dart';
import 'package:ghost_messaging/bonsai/bonsai_store.dart';
import 'package:ghost_messaging/bonsai/bonsai_tree.dart';
import 'package:ghost_messaging/plugins/bonsai.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/ui/bonsai_3d.dart';
import 'package:ghost_messaging/ui/bonsai_canvas.dart';
import 'package:ghost_messaging/ui/bonsai_ui.dart';
import 'package:ghost_messaging/ui/hangout_screen.dart' show SpaceComposer;

import 'support/list_harness.dart';
import 'support/space_call_harness.dart';

class _RecordingHost implements PluginHost {
  _RecordingHost(this.prefs);

  @override
  final PluginPrefs prefs;
  final List<String> written = [];
  final List<String> said = [];
  WidgetBuilder? presented;

  @override
  void write(String text) => written.add(text);

  @override
  void say(String words) => said.add(words);

  @override
  void copy(String text, {String? say}) {}

  @override
  void open(int thread) {}

  @override
  Future<void> markRead(int thread) async {}

  @override
  void move(int thread, String? section) {}

  @override
  void present(WidgetBuilder page) => presented = page;

  @override
  Future<void> deleteThread(int thread) async {}

  @override
  Future<void> reload() async {}
}

void main() {
  tearDown(() => BonsaiStorage.clock = null);

  group('BonsaiState daily care lifecycle', () {
    test('fresh sapling grows with daily watering and prevents double watering same day', () {
      final day1 = DateTime(2026, 5, 1, 9, 0);
      final fresh = BonsaiState.fresh(day1, seed: 42);
      expect(fresh.growthDays, 0);
      expect(fresh.stage, BonsaiStage.sapling);
      expect(fresh.healthAt(day1), BonsaiHealth.thirsty);
      expect(fresh.needsWaterAt(day1), isTrue);

      final w1 = fresh.water(day1);
      expect(w1.changed, isTrue);
      expect(w1.state.growthDays, 1);
      expect(w1.state.streak, 1);
      expect(w1.state.bestStreak, 1);
      expect(w1.state.healthAt(day1), BonsaiHealth.thriving);
      expect(w1.state.wateredToday(day1), isTrue);

      // Second watering on the same day is a no-op.
      final again = w1.state.water(DateTime(2026, 5, 1, 21, 30));
      expect(again.changed, isFalse);
      expect(again.state.growthDays, 1);
      expect(again.state.streak, 1);

      // Watering on the next day extends the streak.
      final day2 = DateTime(2026, 5, 2, 8, 15);
      expect(w1.state.healthAt(day2), BonsaiHealth.thirsty);
      final w2 = w1.state.water(day2);
      expect(w2.changed, isTrue);
      expect(w2.state.growthDays, 2);
      expect(w2.state.streak, 2);
      expect(w2.state.bestStreak, 2);
    });

    test('missing days transitions thirsty -> parched -> wilting -> dead and replant preserves best streak', () {
      var s = BonsaiState.fresh(DateTime(2026, 6, 1), seed: 99);
      s = s.water(DateTime(2026, 6, 1)).state;
      s = s.water(DateTime(2026, 6, 2)).state;
      s = s.water(DateTime(2026, 6, 3)).state;
      expect(s.streak, 3);
      expect(s.bestStreak, 3);

      // Day 4: needs today's water (1 day since last water).
      expect(s.healthAt(DateTime(2026, 6, 4)), BonsaiHealth.thirsty);

      // Day 5: missed 1 full day -> parched, streak resets on evaluate.
      final day5 = DateTime(2026, 6, 5);
      expect(s.healthAt(day5), BonsaiHealth.parched);
      expect(s.evaluate(day5).streak, 0);

      // Day 6: missed 2 full days -> wilting.
      final day6 = DateTime(2026, 6, 6);
      expect(s.healthAt(day6), BonsaiHealth.wilting);

      // Day 7: missed 3 full days -> withered/dead.
      final day7 = DateTime(2026, 6, 7);
      expect(s.healthAt(day7), BonsaiHealth.dead);
      final evaluated = s.evaluate(day7);
      expect(evaluated.dead, isTrue);
      expect(evaluated.causeOfDeath, isNotNull);

      // Dead tree cannot be watered or pruned.
      expect(evaluated.water(day7).changed, isFalse);
      expect(evaluated.prune(day7).changed, isFalse);

      // Replant starts fresh while remembering bestStreak and name.
      final named = evaluated.rename('matsu');
      final replanted = named.replant(day7, seed: 1234);
      expect(replanted.changed, isTrue);
      expect(replanted.state.dead, isFalse);
      expect(replanted.state.growthDays, 0);
      expect(replanted.state.bestStreak, 3);
      expect(replanted.state.name, 'matsu');
    });

    test('wild shoots accumulate over growth days and pruning clears overgrowth', () {
      var s = BonsaiState.fresh(DateTime(2026, 7, 1), seed: 77);
      for (var d = 0; d < 6; d++) {
        s = s.water(DateTime(2026, 7, 1 + d)).state;
      }
      expect(s.overgrowth, greaterThanOrEqualTo(BonsaiState.pruneThreshold));
      expect(s.needsPrune, isTrue);

      final pruned = s.prune(DateTime(2026, 7, 6));
      expect(pruned.changed, isTrue);
      expect(pruned.state.overgrowth, 0);
      expect(pruned.state.needsPrune, isFalse);
      expect(pruned.state.pruneCount, 1);

      // Pruning again when already tidy does nothing.
      final redundant = pruned.state.prune(DateTime(2026, 7, 6));
      expect(redundant.changed, isFalse);
    });

    test('Day 45 evolves exactly once, even with tangled shoots and a broken streak', () {
      var tree = BonsaiState.fresh(DateTime(2026, 1, 1), seed: 42);
      for (var day = 1; day <= 44; day++) {
        tree = tree.water(DateTime(2026, 1, day)).state;
        expect(tree.isBionic, isFalse);
        expect(tree.stage, switch (day) {
          <= 3 => BonsaiStage.sprout,
          <= 10 => BonsaiStage.juvenile,
          <= 24 => BonsaiStage.mature,
          _ => BonsaiStage.ancient,
        });
      }
      final now = DateTime(2026, 1, 46);
      expect(tree.needsPrune, isTrue);
      final result = tree.water(now);
      final evolved = result.state;
      expect(result.changed, isTrue);
      expect(result.message, contains('Day 45'));
      expect(result.message, contains('Bionic'));
      expect(evolved.growthDays, 45);
      expect(evolved.streak, 1);
      expect(evolved.isBionic, isTrue);
      expect(evolved.stage, BonsaiStage.bionic);
      expect(evolved.water(now).changed, isFalse);
      final tidy = evolved.prune(now).state;
      expect(tidy.overgrowth, 0);
      final next = tidy.water(DateTime(2026, 1, 47));
      expect(next.message, isNot(contains('evolved')));
      expect(next.state.isBionic, isTrue);
      expect(next.state.canPrune, isTrue);
      expect(next.state.replant(now).state.isBionic, isFalse);
      expect(BonsaiState.decode(evolved.encode()), evolved);
      final legacy = BonsaiState.decode('{"v":1,"seed":42,"planted":"2026-01-01","growth":45}');
      expect(legacy?.stage, BonsaiStage.bionic);
    });

    test('Bionic trees can recover on day four of drought and power down on day five', () {
      final start = DateTime(2026, 6, 1);
      final ancient = BonsaiState.fresh(start).water(start).state.copyWith(growthDays: 44);
      final evolved = ancient.copyWith(growthDays: 45, overgrowth: 4);
      expect(ancient.fatalMissThreshold, 4);
      expect(evolved.fatalMissThreshold, 5);
      for (final (gap, expected) in [
        BonsaiHealth.thriving,
        BonsaiHealth.thirsty,
        BonsaiHealth.parched,
        BonsaiHealth.wilting,
        BonsaiHealth.wilting,
        BonsaiHealth.dead,
      ].indexed) {
        final now = DateTime(2026, 6, 1 + gap);
        final current = evolved.evaluate(now);
        expect(evolved.healthAt(now), expected);
        expect(current.dead, gap == 5);
        expect(current.streak, gap >= 2 ? 0 : 1);
        expect(current.causeOfDeath, gap == 5 ? contains('5 days') : isNull);
      }
      final lastChance = DateTime(2026, 6, 5);
      expect(ancient.evaluate(lastChance).dead, isTrue);
      expect(ancient.water(lastChance).changed, isFalse);
      expect(evolved.water(lastChance).changed, isTrue);
      final offline = evolved.evaluate(DateTime(2026, 6, 10));
      expect(offline.causeOfDeath, contains('powered down after 5 days'));
      expect(offline.water(DateTime(2026, 6, 10)).changed, isFalse);
      expect(offline.prune(DateTime(2026, 6, 10)).changed, isFalse);
    });

    test('JSON encode/decode round-trips state and ignores corrupt input', () {
      final now = DateTime(2026, 8, 10);
      final state = BonsaiState.fresh(now, seed: 2026, name: 'hinoki', bestStreak: 12)
          .water(now)
          .state
          .copyWith(overgrowth: 4, pruneCount: 2);
      final decoded = BonsaiState.decode(state.encode());
      expect(decoded, state);
      expect(BonsaiState.decode('not json'), isNull);
      expect(BonsaiState.decode('{}'), isNull);
    });
  });

  group('BonsaiGenerator ASCII & vector', () {
    test('day 0 renders classic late.sh sapling above pot', () {
      final now = DateTime(2026, 9, 1);
      final fresh = BonsaiState.fresh(now, seed: 42);
      final art = BonsaiGenerator.ascii(fresh, now);
      final joined = art.lines.join('\n');
      expect(joined, contains('|'));
      expect(joined, contains('[=====]'));
    });

    test('overgrown tree produces visible shoots in both ASCII and vector and clears after prune', () {
      final now = DateTime(2026, 9, 10);
      final overgrown = BonsaiState(
        seed: 555,
        plantedDay: '2026-09-01',
        lastWateredDay: '2026-09-10',
        growthDays: 10,
        streak: 10,
        bestStreak: 10,
        overgrowth: 5,
      );
      final asciiBefore = BonsaiGenerator.ascii(overgrown, now);
      final vectorBefore = BonsaiGenerator.buildVector(overgrown, now);
      expect(asciiBefore.grid.expand((r) => r).any((c) => c.kind == BonsaiCellKind.shoot), isTrue);
      expect(vectorBefore.shoots, isNotEmpty);

      final trimmed = overgrown.prune(now).state;
      final asciiAfter = BonsaiGenerator.ascii(trimmed, now);
      final vectorAfter = BonsaiGenerator.buildVector(trimmed, now);
      expect(asciiAfter.grid.expand((r) => r).any((c) => c.kind == BonsaiCellKind.shoot), isFalse);
      expect(vectorAfter.shoots, isEmpty);
    });

    test('Bionic ASCII has a reinforced planter, living conduits and removable sparks', () {
      final now = DateTime(2026, 10, 5);
      final tree = BonsaiState.fresh(now, seed: 777).water(now).state.copyWith(growthDays: 45, overgrowth: 4);
      final snap = BonsaiGenerator.chatSnapshot(tree, now);
      expect(snap.split('\n').reversed.elementAt(1), contains('bionic'));
      expect(snap, contains('[<=====>]'));
      expect(snap, matches(RegExp(r'^[ -~\n]+$')));
      for (final (width, height) in [(27, 14), (23, 11), (17, 7)]) {
        BonsaiAsciiArt art(BonsaiState state) => BonsaiGenerator.ascii(state, now, width: width, height: height);
        Iterable<BonsaiCellKind> kinds(BonsaiState state) => art(state).grid.expand((row) => row).map((c) => c.kind);
        expect(art(tree).lines.last.trim(), width == 17 ? '[==+==]' : '[<=====>]');
        expect(kinds(tree), containsAll([BonsaiCellKind.alloy, BonsaiCellKind.conduit, BonsaiCellKind.spark]));
        expect(kinds(tree.prune(now).state), isNot(contains(BonsaiCellKind.spark)));
        final offline = kinds(tree.copyWith(dead: true));
        expect(offline, contains(BonsaiCellKind.alloy));
        expect(offline, isNot(contains(BonsaiCellKind.conduit)));
        expect(offline, isNot(contains(BonsaiCellKind.spark)));
      }
    });

    test('chatSnapshot formats a fenced monospace block with tree and metadata', () {
      final now = DateTime(2026, 10, 5);
      final tree = BonsaiState(
        seed: 777,
        name: 'zen',
        plantedDay: '2026-09-20',
        lastWateredDay: '2026-10-05',
        growthDays: 15,
        streak: 7,
        bestStreak: 7,
      );
      final snap = BonsaiGenerator.chatSnapshot(tree, now);
      expect(snap.startsWith('```\n— zen '), isTrue);
      expect(snap, contains('[=======]'));
      expect(snap, contains('day 15 · alive · 7d streak'));
      expect(snap.endsWith('\n```'), isTrue);
    });
  });

  group('Bonsai painted views', () {
    final now = DateTime(2026, 12, 1);
    final fresh = BonsaiState.fresh(now, seed: 104729);
    final mature = fresh.water(now).state.copyWith(growthDays: 14);

    test('3D style survives a fresh preference reader and unknown IDs keep the ASCII default', () {
      const plugin = BonsaiPlugin();
      final registry = PluginRegistry([plugin]);
      final store = MemoryStore({'plugin_bonsai': 'on'});
      expect(BonsaiStyle.fromId('3d'), BonsaiStyle.threeD);
      expect(BonsaiStyle.fromId('unknown'), BonsaiStyle.ascii);
      BonsaiStorage.setStyle(registry.prefsOf(plugin, store), BonsaiStyle.threeD);
      final prefs = registry.prefsOf(plugin, store);
      expect(prefs.get(BonsaiPrefsKeys.style), '3d');
      expect(BonsaiStorage.styleOf(prefs), BonsaiStyle.threeD);
    });

    test('blossoms, branches and wild shoots follow the same care state in both views', () {
      BonsaiForm form(BonsaiState s) => BonsaiForm(s, s.healthAt(now));
      expect(form(mature.copyWith(growthDays: 13)).blooming, isFalse);
      expect(form(mature).blooming, isTrue);
      final pads = form(mature).pads;
      expect(pads.any((pad) => pad.center.z > 20), isTrue);
      expect(pads.any((pad) => pad.center.z < -20), isTrue);
      final wild = mature.copyWith(overgrowth: BonsaiState.pruneThreshold);
      expect(form(wild).blooming, isFalse);
      expect(form(wild).shoots, isNotEmpty);
      final trimmed = form(wild.prune(now).state);
      expect(trimmed.shoots, isEmpty);
      expect(trimmed.blooming, isTrue);
      expect(trimmed.pads, pads);
      expect(form(wild.copyWith(dead: true)).shoots, isEmpty);
    });

    testWidgets('Vector and 3D paint saplings, blossoms, shoots, drought and bare trees at both sizes', (tester) async {
      final sheet = await loadSheet(tester);
      for (final state in [
        fresh,
        mature,
        mature.copyWith(overgrowth: 8),
        mature.copyWith(lastWateredDay: '2026-11-29'),
        mature.copyWith(lastWateredDay: '2026-11-28'),
        mature.copyWith(dead: true),
      ]) {
        await pumpScreen(
          tester,
          sheet,
          Column(
            children: [
              BonsaiVectorCanvas(state: state, now: now, width: 320, height: 220, pruneAnim: .4),
              Bonsai3dCanvas(state: state, now: now, waterAnim: .63),
              BonsaiVectorCanvas(state: state, now: now, width: 108, height: 88, compact: true, waterAnim: .68),
              Bonsai3dCanvas(state: state, now: now, width: 108, height: 88, compact: true, pruneAnim: .45),
            ],
          ),
          AppState(),
        );
        expect(tester.takeException(), isNull);
        expect(find.byType(BonsaiVectorCanvas), findsNWidgets(2));
        expect(find.byType(Bonsai3dCanvas), findsNWidgets(2));
        expect(find.text('Drag to orbit'), findsNothing);
      }
    });

    testWidgets('Bionic ASCII, vector and 3D paint at both sizes throughout the care cycle', (tester) async {
      final sheet = await loadSheet(tester);
      final bionic = mature.copyWith(growthDays: 45);
      for (final state in [
        bionic,
        bionic.copyWith(overgrowth: 8),
        bionic.copyWith(lastWateredDay: '2026-11-30'),
        bionic.copyWith(lastWateredDay: '2026-11-29'),
        bionic.copyWith(lastWateredDay: '2026-11-27'),
        bionic.copyWith(dead: true),
      ]) {
        final form = BonsaiForm(state, state.healthAt(now));
        expect(form.sleeves, isNotEmpty);
        expect(form.shoots.isNotEmpty, state.canPrune);
        await pumpScreen(
          tester,
          sheet,
          Column(
            children: [
              Row(
                children: [
                  SizedBox(
                    width: 320,
                    height: 300,
                    child: BonsaiAsciiView(state: state, now: now),
                  ),
                  SizedBox(
                    width: 108,
                    height: 88,
                    child: BonsaiAsciiView(state: state, now: now, compact: true, showFooter: false),
                  ),
                ],
              ),
              Row(
                children: [
                  BonsaiVectorCanvas(state: state, now: now, width: 320, height: 220, waterAnim: state.dead ? 0 : .4),
                  BonsaiVectorCanvas(
                    state: state,
                    now: now,
                    width: 108,
                    height: 88,
                    compact: true,
                    pruneAnim: state.dead ? 0 : .5,
                  ),
                ],
              ),
              Row(
                children: [
                  Bonsai3dCanvas(state: state, now: now, interactive: true, waterAnim: state.dead ? 0 : .3),
                  Bonsai3dCanvas(
                    state: state,
                    now: now,
                    width: 108,
                    height: 88,
                    compact: true,
                    pruneAnim: state.dead ? 0 : .5,
                  ),
                ],
              ),
            ],
          ),
          AppState(),
          size: const Size(460, 840),
          theme: state.dead ? 'dark' : 'light',
        );
        await tester.drag(find.byType(Bonsai3dCanvas).first, const Offset(95, 34));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(BonsaiAsciiView), findsNWidgets(2));
        expect(find.byType(BonsaiVectorCanvas), findsNWidgets(2));
        expect(find.byType(Bonsai3dCanvas), findsNWidgets(2));
      }
    });

    testWidgets('Bionic stage and offline hints appear on the list card and read-only sheet', (tester) async {
      final sheet = await loadSheet(tester);
      BonsaiStorage.clock = () => now;
      const plugin = BonsaiPlugin();
      final app = AppState();
      final prefs = PluginRegistry([plugin]).prefsOf(plugin, AppStore(app));
      BonsaiStorage.setStyle(prefs, BonsaiStyle.vector);
      const legacy = '{"v":1,"seed":42,"planted":"2026-10-18","growth":44,"watered":"2026-11-30"}';
      prefs.set(BonsaiPrefsKeys.state, legacy);
      await pumpScreen(tester, sheet, BonsaiSheet(prefs: prefs), app);
      expect(prefs.get(BonsaiPrefsKeys.state), legacy);
      expect(find.text('Bionic'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('bonsai-water-button')));
      await tester.pumpAndSettle();
      expect(find.text('Bionic'), findsOneWidget);
      expect(find.textContaining('evolved into a Bionic Bonsai'), findsOneWidget);
      expect(BonsaiStorage.load(prefs).growthDays, 45);

      for (final dead in [false, true]) {
        final state = mature.copyWith(growthDays: 45, dead: dead);
        BonsaiStorage.save(prefs, state);
        for (final view in [BonsaiListCard(prefs: prefs), BonsaiSheet(prefs: prefs)]) {
          await pumpScreen(tester, sheet, view, app);
          expect(find.text('Bionic'), findsOneWidget);
          expect(find.textContaining(dead ? 'Offline' : 'circuits online'), findsOneWidget);
          expect(prefs.get(BonsaiPrefsKeys.state), state.encode());
          expect(tester.takeException(), isNull);
        }
      }
    });

    testWidgets('3D card and previews use the saved style without starting an orbit', (tester) async {
      final sheet = await loadSheet(tester);
      const plugin = BonsaiPlugin();
      final app = AppState();
      final prefs = PluginRegistry([plugin]).prefsOf(plugin, AppStore(app));
      BonsaiStorage.setStyle(prefs, BonsaiStyle.threeD);
      await pumpScreen(
        tester,
        sheet,
        Column(
          children: [
            BonsaiListCard(prefs: prefs),
            BonsaiSettingsPreview(prefs: prefs),
            const BonsaiDiscoverPreview(),
          ],
        ),
        app,
      );
      expect(find.byType(Bonsai3dCanvas), findsNWidgets(3));
      expect(tester.widgetList<Bonsai3dCanvas>(find.byType(Bonsai3dCanvas)).first.compact, isTrue);
      expect(find.text('Drag to orbit'), findsNothing);
      await tester.tap(find.byType(Bonsai3dCanvas).first);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('bonsai-3d-view')), findsOneWidget);
    });
  });

  group('BonsaiPlugin registration and slots', () {
    test('BonsaiPlugin is shipped, opt-in, device-scoped, and inserts composer snapshots', () {
      expect(shippedPlugins.whereType<BonsaiPlugin>(), hasLength(1));
      const plugin = BonsaiPlugin();
      expect(plugin.id, 'bonsai');
      expect(plugin.onByDefault, isFalse);
      expect(plugin.home, FeatureHome.optional);
      expect(plugin.scopes, {PluginScope.device});

      BonsaiStorage.clock = () => DateTime(2026, 11, 1, 10, 0);
      final registry = PluginRegistry([plugin]);
      final store = MemoryStore({'plugin_bonsai': 'on'});
      final prefs = registry.prefsOf(plugin, store);
      BonsaiStorage.water(prefs);

      final actions = registry.actions(Slots.composer, const ComposerPlace(thread: 1, senders: ['alice'], text: 'Check this out'), store);
      expect(actions, hasLength(1));
      expect(actions.single.action.label, 'Share bonsai');

      final host = _RecordingHost(prefs);
      actions.single.action.run(host);
      expect(host.written, hasLength(1));
      expect(host.written.single, startsWith('Check this out\n\n```\n— bonsai '));
      expect(host.written.single, contains('day 1 · alive · 1d streak'));
    });

    testWidgets('BonsaiListCard waters inline and BonsaiSheet switches styles & handles keyboard shortcuts', (tester) async {
      BonsaiStorage.clock = () => DateTime(2026, 12, 1, 9, 0);
      const plugin = BonsaiPlugin();
      final registry = PluginRegistry([plugin]);
      final store = MemoryStore({'plugin_bonsai': 'on'});
      final prefs = registry.prefsOf(plugin, store);

      // Seed a grown, overgrown tree that still needs water today.
      BonsaiStorage.save(
        prefs,
        const BonsaiState(
          seed: 31415,
          plantedDay: '2026-11-20',
          lastWateredDay: '2026-11-30',
          growthDays: 8,
          streak: 5,
          bestStreak: 5,
          overgrowth: 4,
        ),
      );

      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, BonsaiListCard(prefs: prefs), AppState());
      expect(find.byKey(const ValueKey('bonsai-list-card')), findsOneWidget);
      expect(find.byType(BonsaiAsciiView), findsOneWidget);
      expect(find.text('Day 8'), findsOneWidget);

      // Tap inline Water button on the list card.
      await tester.tap(find.byKey(const ValueKey('bonsai-card-water')));
      await tester.pump();
      expect(BonsaiStorage.load(prefs).growthDays, 9);
      expect(BonsaiStorage.load(prefs).streak, 6);

      // Pump the full BonsaiSheet directly and verify style toggle + 'p' prune shortcut.
      await pumpScreen(tester, sheet, BonsaiSheet(prefs: prefs), AppState());
      expect(find.byKey(const ValueKey('bonsai-ascii-view')), findsOneWidget);

      // Switch to Vector style.
      await tester.tap(find.byKey(const ValueKey('bonsai-style-vector')));
      await tester.pump();
      expect(BonsaiStorage.styleOf(prefs), BonsaiStyle.vector);
      expect(find.byKey(const ValueKey('bonsai-vector-view')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('bonsai-style-3d')));
      await tester.pumpAndSettle();
      final view = find.byKey(const ValueKey('bonsai-3d-view'));
      expect(tester.widget<Bonsai3dCanvas>(view).interactive, isTrue);
      expect(BonsaiStorage.styleOf(prefs), BonsaiStyle.threeD);
      expect(find.text('Drag to orbit'), findsOneWidget);
      await tester.drag(view, const Offset(95, 55));
      await tester.pumpAndSettle();
      expect(find.text('Drag to orbit'), findsNothing);
      await tester.drag(view, const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Press 'p' to prune overgrown shoots via keyboard shortcut.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyP);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyP);
      await tester.pump();
      expect(BonsaiStorage.load(prefs).overgrowth, 0);
      expect(BonsaiStorage.load(prefs).pruneCount, 1);

      // Opening BonsaiSheet with a fresh AppState-backed AppStore must never mutate prefs during initState/build.
      final freshApp = AppState();
      final freshPrefs = registry.prefsOf(plugin, AppStore(freshApp));
      await pumpScreen(tester, sheet, BonsaiSheet(prefs: freshPrefs), freshApp);
      expect(tester.takeException(), isNull);
    });

    testWidgets('covers full Bonsai UI interactions, dark palette, animations and SpaceComposer share', (tester) async {
      final day = DateTime(2026, 12, 10, 9, 0);
      BonsaiStorage.clock = () => day;
      const plugin = BonsaiPlugin();
      final registry = PluginRegistry([plugin]);
      final store = MemoryStore({'plugin_bonsai': 'on'});
      final prefs = registry.prefsOf(plugin, store);
      final sheet = await loadSheet(tester);

      // 1. Dark theme ASCII with water/prune animations + Vector with thirsty bionic pulse + 3D idle repeat animation.
      final bionicThirsty = BonsaiState(
        seed: 777,
        plantedDay: '2026-10-01',
        lastWateredDay: '2026-12-09',
        growthDays: 46,
        streak: 12,
        bestStreak: 12,
        overgrowth: 6,
      );
      final darkApp = AppState();
      await pumpScreen(
        tester,
        sheet,
        SingleChildScrollView(
          child: Column(
            children: [
              BonsaiAsciiView(state: bionicThirsty, now: day, waterAnim: 0.4, pruneAnim: 0.4),
              BonsaiVectorCanvas(state: bionicThirsty, now: day, allowTestPulse: true),
              Bonsai3dCanvas(state: bionicThirsty, now: day, interactive: true, allowTestAnimation: true),
            ],
          ),
        ),
        darkApp,
        theme: 'dark',
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
      expect(BonsaiSheet(prefs: prefs).usagePage, 'drawer/bonsai');

      // BonsaiDiscoverPreview with a saved bonsai in AppState (in light theme so light palette branches run too).
      final discoverApp = AppState()..set('theme', 'light');
      final discoverPlugin = PluginRegistry.instance.plugins.firstWhere((p) => p.id == BonsaiPlugin.pluginId);
      BonsaiStorage.save(PluginRegistry.instance.prefsOf(discoverPlugin, AppStore(discoverApp)), bionicThirsty);
      await pumpScreen(tester, sheet, const BonsaiDiscoverPreview(), discoverApp, theme: 'light');
      expect(find.byType(BonsaiAsciiView), findsOneWidget);

      // 2. BonsaiListCard inline prune & replant + BonsaiSettingsPreview Care button.
      BonsaiStorage.save(prefs, bionicThirsty);
      await pumpScreen(
        tester,
        sheet,
        Column(
          children: [
            BonsaiListCard(prefs: prefs),
            BonsaiSettingsPreview(prefs: prefs),
          ],
        ),
        AppState(),
      );
      await tester.tap(find.byKey(const ValueKey('bonsai-card-prune')));
      await tester.pump();
      expect(BonsaiStorage.load(prefs).overgrowth, 0);

      // Open sheet from settings preview Care button and close it via Close button.
      await tester.tap(find.byKey(const ValueKey('bonsai-settings-open')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('bonsai-sheet-close')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('bonsai-sheet-close')));
      await tester.pumpAndSettle();

      // Dead card inline replant.
      BonsaiStorage.save(
        prefs,
        const BonsaiState(
          seed: 777,
          plantedDay: '2026-10-01',
          lastWateredDay: '2026-12-01',
          growthDays: 46,
          dead: true,
        ),
      );
      await pumpScreen(tester, sheet, BonsaiListCard(prefs: prefs), AppState());
      await tester.tap(find.byKey(const ValueKey('bonsai-card-replant')));
      await tester.pump(const Duration(seconds: 5));
      expect(BonsaiStorage.load(prefs).dead, isFalse);

      // 3. BonsaiSheet: all trim states, keyboard w/c/r/Esc, rename, copy, new seed -> confirm replant, dead replant.
      BonsaiStorage.save(
        prefs,
        const BonsaiState(
          seed: 55,
          plantedDay: '2026-11-20',
          lastWateredDay: '2026-12-09',
          growthDays: 10,
          streak: 3,
          bestStreak: 3,
          overgrowth: 2,
        ),
      );
      await pumpScreen(tester, sheet, BonsaiSheet(prefs: prefs), AppState(), size: const Size(900, 900));
      expect(find.text('Light shoots'), findsOneWidget);
      // Key 'w' waters.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyW);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyW);
      await tester.pump();
      expect(BonsaiStorage.load(prefs).growthDays, 11);
      // Key 'c' copies ASCII snapshot.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyC);
      await tester.pump();
      // Rename inline & submit.
      await tester.tap(find.byKey(const ValueKey('bonsai-rename-button')));
      await tester.pump();
      await tester.enterText(find.byKey(const ValueKey('bonsai-rename-field')), 'Matsu');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(BonsaiStorage.load(prefs).name, 'Matsu');
      // New seed -> Confirm replant (danger button).
      final askReplant = find.byKey(const ValueKey('bonsai-ask-replant'));
      await tester.ensureVisible(askReplant);
      await tester.tap(askReplant);
      await tester.pump();
      final confirmReplant = find.byKey(const ValueKey('bonsai-confirm-replant'));
      await tester.ensureVisible(confirmReplant);
      await tester.tap(confirmReplant);
      await tester.pump();
      expect(BonsaiStorage.load(prefs).growthDays, 0);

      // Overgrown trim label & Esc key.
      BonsaiStorage.save(
        prefs,
        const BonsaiState(
          seed: 55,
          plantedDay: '2026-11-20',
          lastWateredDay: '2026-12-10',
          growthDays: 10,
          overgrowth: 7,
        ),
      );
      await pumpScreen(tester, sheet, BonsaiSheet(key: const ValueKey('esc-sheet'), prefs: prefs), AppState(), size: const Size(900, 900));
      expect(find.text('Overgrown'), findsOneWidget);
      // Hover an unselected style toggle and secondary sheet button to exercise hover states.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('bonsai-style-vector'))));
      await tester.pump();
      await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('bonsai-copy-button'))));
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await tester.pump();

      // Dead tree sheet + 'r' shortcut replant.
      BonsaiStorage.save(
        prefs,
        const BonsaiState(
          seed: 55,
          plantedDay: '2026-11-20',
          lastWateredDay: '2026-12-01',
          growthDays: 10,
          dead: true,
        ),
      );
      await pumpScreen(tester, sheet, BonsaiSheet(key: const ValueKey('dead-sheet'), prefs: prefs), AppState(), size: const Size(900, 900));
      expect(find.byKey(const ValueKey('bonsai-replant-button')), findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyR);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyR);
      await tester.pump();
      expect(BonsaiStorage.load(prefs).dead, isFalse);

      // 4. SpaceComposer Share bonsai inserts snapshot into the space draft (covers hangout_screen.dart composerFor callback).
      final spaceHarness = await SpaceHarness.load(tester);
      final room = spaceHarness.room();
      addTearDown(room.close);
      final spaceApp = AppState()..set('plugin_bonsai', 'on');
      await pumpScreen(
        tester,
        spaceHarness.sheet,
        Center(child: SpaceComposer(room: room)),
        spaceApp,
        size: const Size(800, 640),
      );
      final shareBtn = find.bySemanticsLabel('Share bonsai');
      expect(shareBtn, findsOneWidget);
      await tester.tap(shareBtn);
      await tester.pump();
      final field = tester.widget<EditableText>(find.byType(EditableText).first);
      expect(field.controller.text, contains('— bonsai '));
    });
  });
}
