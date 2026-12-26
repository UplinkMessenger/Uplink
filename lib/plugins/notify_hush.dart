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

import 'dart:async';
import 'dart:convert';
import '../platform_info.dart';

import '../app_state.dart';
import 'kinds.dart';
import 'registry.dart';
import 'spam.dart';

/// Writes the choices the phone's side hushes a text's notification by: [export] makes them, [start] keeps them written.
class NotifyHush {
  NotifyHush._();

  /// What they are kept under, in Android's "ui" preferences.
  static const key = 'notify_hush';

  /// Whether the filter shows [s] in Messages: the person's choice, else the kind's own default (ListPlugins.kindShown,
  /// read from the store so a test can hand its own).
  static bool shown(PluginSection s, PluginStore store) {
    final v = store.read('filter_${s.id}');
    return v == null ? !s.section.hidden : v == 'on';
  }

  /// The choices, as the core reads them. Null parts are plugins that are off.
  static Map<String, Object?> export(PluginRegistry registry, PluginStore store) {
    final sections = registry.sections(store);
    final hidden = {for (final s in sections) if (s.section.filter && !shown(s, store)) s.id};
    final ids = {for (final s in sections) s.id};

    Map<String, Object?>? kinds;
    Map<String, Object?>? spam;
    for (final plugin in registry.plugins) {
      if (!registry.isOn(plugin, store)) continue;
      final prefs = registry.prefsOf(plugin, store);
      if (plugin is KindsPlugin) {
        final chosen = KindsPlugin.choicesOf(prefs);
        kinds = {
          'groups': prefs.flag('groups'),
          'networks': prefs.flag('networks'),
          'spamFirst': chosen.spamFirst,
          'weakNeeded': chosen.lesser,
          // Every kind that is on: the first that takes a text has it, and only a hidden one hushes it.
          'list': [for (final k in chosen.on) {'id': k.kind.name, 'hide': hidden.contains(k.kind.name), 'words': k.words}],
        };
      } else if (plugin is SpamPlugin) {
        final chosen = spamChoicesOf(prefs);
        spam = {
          'hide': hidden.contains(SpamPlugin.section),
          'groups': prefs.flag('groups'),
          'networks': prefs.flag('networks'),
          'off': [for (final sign in chosen.off) sign.name],
          'base': chosen.signs,
          'codesLenient': chosen.spareCodes,
          'shortLenient': chosen.spareShortCodes,
          'strongDouble': chosen.strongDouble,
          'alwaysWords': chosen.alwaysWords,
          'neverWords': chosen.neverWords,
          'alwaysSenders': chosen.alwaysSenders,
          'neverSenders': chosen.neverSenders,
        };
      }
    }
    // Filed by hand: hushed where it was filed in a kind the filter hides, let through anywhere else (the main list,
    // "Not …"; or a section that is shown). A filing whose section is gone is left to the rules, as the list leaves it.
    final filed = <String, bool>{
      for (final e in registry.filing(store).all.entries)
        if (e.value == Filing.main || ids.contains(e.value)) '${e.key}': hidden.contains(e.value),
    };
    return {'v': 1, 'kinds': kinds, 'spam': spam, 'filed': filed};
  }

  /// A write is waiting to run: further changes in the same run add nothing.
  static bool _due = false;

  /// Keeps [key] up to date from here on: written now, and again (once for a run of changes) whenever a choice that
  /// changes it does. On Android alone: a computer or an iPhone posts no texts' notifications.
  static void start(AppState app, {PluginRegistry? registry}) {
    if (!PlatformInfo.isAndroid) return;
    void write() {
      _due = false;
      try {
        app.keep(key, jsonEncode(export(registry ?? PluginRegistry.instance, AppStore(app))));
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
