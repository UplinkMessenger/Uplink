/// Persistence helpers, shared clock hook, and custom Lucide icons for Bonsai.
library;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart';

import 'bonsai_model.dart';

/// Custom 24-unit Lucide-style icons for the Bonsai plugin.
abstract final class BonsaiIcons {
  /// A delicate twin-leaf sprout rising from a small base.
  static const sprout = LucideIcon(
    'bonsai-sprout',
    [
      'M7 20h10',
      'M10 20c5.5-2.5.8-6.4 3-10',
      'M9.5 9.4c1.1.8 1.8 2.2 2.3 3.7-2 .4-3.5.4-4.8-.3-1.2-.6-2.3-1.9-3-4.2 2.8-.5 4.4 0 5.5.8z',
      'M14.1 6a7 7 0 0 0-1.1 4c1.9-.1 3.3-.6 4.3-1.4 1-1 1.6-2.3 1.7-4.6-2.7.1-4 1-4.9 2z',
    ],
    [2, 3],
  );

  /// A single water droplet.
  static const droplet = LucideIcon(
    'bonsai-droplet',
    [
      'M12 2.69l5.66 5.66a8 8 0 1 1-11.31 0z',
    ],
    [0],
  );
}

/// Preference keys stored under `plugin_bonsai_<key>` via [PluginPrefs].
abstract final class BonsaiPrefsKeys {
  static const state = 'state';
  static const style = 'style';
  static const showCard = 'show_card';
}

/// Reads and mutates the local bonsai state inside a plugin's [PluginPrefs].
abstract final class BonsaiStorage {
  /// Injectable clock for tests; defaults to [DateTime.now].
  @visibleForTesting
  static DateTime Function()? clock;

  static DateTime now() => clock?.call() ?? DateTime.now();

  /// Loads and evaluates today's bonsai state without writing if unchanged.
  static BonsaiState load(PluginPrefs prefs, {DateTime? at}) {
    final time = at ?? now();
    final decoded = BonsaiState.decode(prefs.get(BonsaiPrefsKeys.state));
    if (decoded == null) {
      // Deterministic initial seed per day if none persisted yet; saved on first action.
      return BonsaiState.fresh(time, seed: 104729);
    }
    return decoded.evaluate(time);
  }

  /// Ensures a freshly planted tree is persisted and returns the evaluated state.
  static BonsaiState ensureLoaded(PluginPrefs prefs, {DateTime? at}) {
    final time = at ?? now();
    final raw = prefs.get(BonsaiPrefsKeys.state);
    final decoded = BonsaiState.decode(raw);
    final current = (decoded ?? BonsaiState.fresh(time)).evaluate(time);
    final encoded = current.encode();
    if (raw != encoded) {
      prefs.set(BonsaiPrefsKeys.state, encoded);
    }
    return current;
  }

  /// Persists [state] into [prefs].
  static void save(PluginPrefs prefs, BonsaiState state) {
    prefs.set(BonsaiPrefsKeys.state, state.encode());
  }

  /// Reads the selected visual style (`ascii` or `vector`).
  static BonsaiStyle styleOf(PluginPrefs prefs) => BonsaiStyle.fromId(prefs.get(BonsaiPrefsKeys.style));

  /// Saves the selected visual style.
  static void setStyle(PluginPrefs prefs, BonsaiStyle style) {
    prefs.set(BonsaiPrefsKeys.style, style.id);
  }

  /// Whether the compact card should appear above the conversation list.
  static bool showCardOf(PluginPrefs prefs) => prefs.flag(BonsaiPrefsKeys.showCard, fallback: true);

  /// Performs a daily watering and persists the updated state.
  static BonsaiActionResult water(PluginPrefs prefs, {DateTime? at}) {
    final time = at ?? now();
    final current = ensureLoaded(prefs, at: time);
    final result = current.water(time);
    save(prefs, result.state);
    return result;
  }

  /// Trims overgrown shoots and persists the updated state.
  static BonsaiActionResult prune(PluginPrefs prefs, {DateTime? at}) {
    final time = at ?? now();
    final current = ensureLoaded(prefs, at: time);
    final result = current.prune(time);
    save(prefs, result.state);
    return result;
  }

  /// Plants a new sapling and persists it.
  static BonsaiActionResult replant(PluginPrefs prefs, {DateTime? at, int? seed}) {
    final time = at ?? now();
    final current = ensureLoaded(prefs, at: time);
    final result = current.replant(time, seed: seed);
    save(prefs, result.state);
    return result;
  }

  /// Renames the bonsai and persists it.
  static BonsaiState rename(PluginPrefs prefs, String name, {DateTime? at}) {
    final time = at ?? now();
    final current = ensureLoaded(prefs, at: time);
    final next = current.rename(name);
    save(prefs, next);
    return next;
  }
}
