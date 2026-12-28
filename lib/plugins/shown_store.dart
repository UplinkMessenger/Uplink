/// What the plugins' text rules said of the messages on the screen ([TextRule], [ShownText]), kept while the app is
/// open so a bubble scrolled past and back is not asked about again.
///
/// A rule is a future (a translation takes the phone a moment), and a bubble is drawn now: [of] answers at once with
/// what is held, starts asking where nothing is, and says ([notifyListeners]) when an answer lands. A message is held by
/// its id; its words, which plugins are on and the plugins' choices are what the answer was worked out from, and a
/// change in any of them asks again, the old answer standing until the new one comes so nothing flickers. Which way
/// round the person has swapped a message (the words as they came in the bubble) is held here too, for the session.
library;

import 'package:uplink_core/uplink_core.dart' as core;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../app_core.dart';
import 'plugin.dart';
import 'registry.dart';

/// Keeps each message's answer from the text rules, which are asked off the build: a bubble reads what is held and is
/// drawn again, through this notifier, when the answer comes or changes.
class ShownStore extends ChangeNotifier {
  ShownStore({PluginRegistry? registry, int? most}) : _registry = registry, most = most ?? core.hostListLimits().shown;

  /// The app's own, for every conversation's bubbles. A test puts its own here.
  static ShownStore instance = ShownStore();

  final PluginRegistry? _registry;
  PluginRegistry get registry => _registry ?? PluginRegistry.instance;

  /// The most messages held: past it, the one looked at longest ago goes.
  final int most;

  final _held = <String, ({String text, ShownText? shown})>{};
  final _flipped = <String>{};
  final _due = <String>{};
  core.Core? _running, _local;
  StreamSubscription<List<core.ShownChange>>? _watch;
  int _generation = 0;

  core.Core _connect(PluginStore store) {
    // A bubble can be drawn before account startup. Local text rules need
    // the device's tickets and watches, without attaching relay services
    // during layout. Account startup later reuses this same device core.
    final running = store is AppStore ? AppCore.beforeStart(store.app).running : (_local ??= AppCore().running);
    if (!identical(running, _running)) {
      unawaited(_watch?.cancel());
      _running = running;
      forget();
      _watch = running.shownChanges().listen(_changes);
    }
    return running;
  }

  void _changes(List<core.ShownChange> changes) {
    final patch = core.hostShownPatch(changes, _due.toList());
    for (final key in patch.forget) {
      _held.remove(key);
    }
    _due
      ..removeAll(patch.current)
      ..addAll(patch.due);
    _flipped
      ..removeAll(patch.plain)
      ..addAll(patch.flipped);
    if (patch.refresh) _refresh();
  }

  void _refresh() {
    version++;
    notifyListeners();
  }

  /// Goes up whenever some message's answer changes.
  int version = 0;

  /// What a message is held under: its id, or its conversation and words where it has none.
  static String keyOf(MessageFacts facts) => core.shownKey(id: facts.id, thread: facts.thread, text: facts.text);

  /// What the plugins that are on show in place of [facts]' words, as far as they have said; null for the words as
  /// they are. Asks them where they have not been asked about these words with these choices.
  ShownText? of(MessageFacts facts, PluginStore store) {
    if (!core.shownIncoming(facts.outgoing, facts.text)) return null;
    final rules = registry.textRules(store);
    // Most bubbles have no enabled text rules. A cold store has no tickets
    // to cancel or answers to clear, so leave the device and its watch idle.
    // Once connected, still tell the core when the last rule is disabled.
    if (rules.isEmpty && _running == null) return null;
    final running = _connect(store);
    final key = keyOf(facts);
    final had = _held[key];
    final keep = core.shownPreview(enabled: rules.isNotEmpty, previous: had?.text, text: facts.text);
    if (keep == null) return null;
    unawaited(_ask(running, _generation, key, facts, rules, registry.textMark(store)));
    return keep ? had?.shown : null;
  }

  ShownText? held(String id) => _held[id]?.shown;
  bool due(String id) => _due.contains(id);

  /// The core holds the most recent requests and owns their tickets and retry times.
  Future<void> _ask(core.Core running, int generation, String key, MessageFacts facts, List<BoundText> rules, String mark) async {
    final request = await running.shownRequest(id: key, text: facts.text, mark: mark, enabled: rules.isNotEmpty, most: most);
    if (request == null || generation != _generation) return;
    final keep = request.keep ? _held[key]?.shown : null;
    _held[key] = (text: facts.text, shown: keep);
    ShownText? answer;
    // The soonest a plugin that answered "later" ([ShownText.later]) wants to be asked again.
    int? again;
    for (final r in rules) {
      try {
        answer = await r.rule(facts, r.prefs, PluginRegistry.textHost);
      } catch (error) {
        registry.failed(r.plugin, error);
        answer = null;
      }
      final step = core.shownRule(
        present: answer != null, later: answer?.later ?? false,
        again: answer?.again?.inMilliseconds, previous: again,
      );
      again = step.again;
      if (step.useAnswer) break;
      answer = null;
    }
    if (generation != _generation) return;
    final current = await running.shownAnswer(id: key, ticket: request.ticket, again: again);
    if (!current || generation != _generation) return;
    _held[key] = (text: facts.text, shown: answer);
    if (!(answer?.same(keep) ?? keep == null)) _refresh();
  }

  void again(String id) {
    _due.addAll(core.hostShownAgain(id, _held.keys.toList()));
    unawaited(_running?.shownAgain(id));
    _refresh();
  }

  void askAll() {
    _due.addAll(core.hostShownAgain(null, _held.keys.toList()));
    unawaited(_running?.shownAgain(null));
    _refresh();
  }

  bool flipped(String id) => _flipped.contains(id);

  void flip(String id) {
    if (core.hostShownFlip(_flipped.contains(id))) {
      _flipped.add(id);
    } else {
      _flipped.remove(id);
    }
    unawaited(_running?.shownFlip(id));
    _refresh();
  }

  void forget() {
    _generation++;
    _held.clear();
    _flipped.clear();
    _due.clear();
    unawaited(_running?.shownBegin());
    version++;
  }

  @override
  void dispose() {
    _generation++;
    unawaited(_watch?.cancel());
    unawaited(_local?.end());
    super.dispose();
  }
}
