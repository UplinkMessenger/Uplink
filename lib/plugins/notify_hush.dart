/// No notification for a text the list hides (GMFB-18, Matt, Android 0.12.3: "Spam messages still sending notifications.
/// If we dont have a specific kind of message enabled like political messages we shouldn't get notified via sms for
/// those messages").
///
/// The phone's side posts a text's notification as it arrives, often with the app closed (android Notifier.incoming),
/// so it cannot ask the plugins. It asks the core (native/core/src/strangers/hush.rs), and hands it what the person has
/// chosen, kept in Android's preferences as one JSON choice, [key]: which kinds are on and which the filter hides (Kinds
/// of text, kinds.dart), and how the Spam filter is set (spam.dart). A conversation filed by hand ("Not political", "Move to Spam") is in it too, so
/// "Not …" lets its notifications through for good and one moved into a hidden kind stays silent.
///
/// A hushed text still arrives and is kept; only the notification is not made. Written again whenever a plugin's
/// choice, a filter choice or a filing changes ([AppState.choicesChanged]), and as the app starts.
library;

import 'package:uplink_core/uplink_core.dart' as core;

import 'dart:async';
import 'dart:convert';
import '../platform_info.dart';

import '../app_state.dart';
import 'registry.dart';

/// Writes the choices the phone's side hushes a text's notification by: [export] makes them, [start] keeps them written.
class NotifyHush {
  NotifyHush._();

  /// What they are kept under, in Android's "ui" preferences.
  static const key = 'notify_hush';

  /// Whether the filter shows [s] in Messages: the person's choice, else the kind's own default (ListPlugins.kindShown,
  /// read from the store so a test can hand its own).
  static bool shown(PluginSection s, PluginStore store) {
    final filter = core.pluginFilter(id: s.id, hidden: s.section.hidden, leaves: s.section.leavesMain);
    return core.hostListVisible(store.read(filter.key), filter.fallback);
  }

  /// The choices, as the core reads them. Null parts are plugins that are off.
  static Map<String, Object?> export(PluginRegistry registry, PluginStore store) =>
      (jsonDecode(_raw(registry, store)) as Map).cast<String, Object?>();

  static String _raw(PluginRegistry registry, PluginStore store) => core.notificationChoices(
      rules: registry.classificationRules(store),
      sections: [for (final s in registry.sections(store)) (id: s.id, filter: s.section.filter, hidden: s.section.hidden)],
      filed: [for (final e in registry.filing(store).all.entries) (thread: e.key, section: e.value)],
    );

  /// A write is waiting to run: further changes in the same run add nothing.
  static bool _due = false;

  /// Keeps [key] up to date from here on: written now, and again (once for a run of changes) whenever a choice that
  /// changes it does. On Android alone: a computer or an iPhone posts no texts' notifications.
  static void start(AppState app, {PluginRegistry? registry}) {
    if (!PlatformInfo.isAndroid) return;
    void write() {
      _due = false;
      try {
        app.keep(key, _raw(registry ?? PluginRegistry.instance, AppStore(app)));
      } catch (_) {}
    }

    AppState.choicesChanged = (_) {
      if (_due) return;
      _due = true;
      scheduleMicrotask(write);
    };
    write();
  }
}
