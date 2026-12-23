import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/bonsai/bonsai_model.dart';
import 'package:ghost_messaging/bonsai/bonsai_store.dart';
import 'package:ghost_messaging/bonsai/bonsai_tree.dart';
import 'package:ghost_messaging/plugins/bonsai.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/ui/bonsai_canvas.dart';
import 'package:ghost_messaging/ui/bonsai_ui.dart';

import 'support/list_harness.dart';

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
  });
}
