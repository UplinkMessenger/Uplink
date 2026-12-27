/// How the person likes links to the apps they work in drawn, and what may be done from there. Kept with the app's other
/// choices, and the same on every device of theirs (lib/account/shared_parts.dart); the accounts are not (lib/work/work.dart).
library;

import 'package:uplink_core/uplink_core.dart' as core;
import '../../app_state.dart';
import '../../work/work_link.dart';

/// The two ways a page, an issue or a build is drawn in a chat.
enum WorkLook {
  /// A line of a list, which opens in place; a run of bots' posts is one list.
  ledger,

  /// A card each, with everything on it at once.
  card;

  static const key = 'work_look';
  static WorkLook of(AppState app) => values.byName(core.workPagePreferences(look: app.choice(key, ledger.name), skipped: '', service: '').look);
}

abstract final class WorkPrefs {
  /// Bots' own posts (Notion's in Slack) drawn as the thing they are about. On until switched off.
  static const posts = 'work_posts';

  /// Statuses changed, issues taken and comments written from a chat. On until switched off.
  static const edits = 'work_edits';

  /// The apps the person said "not for this one" to: not offered again, and their links drawn as any other's.
  static const skipped = 'work_skipped';

  static core.WorkPagePrefs _prefs(AppState app, WorkService service, [bool? skip]) =>
      core.workPagePreferences(look: app.choice(WorkLook.key, ''), skipped: app.choice(skipped, ''), service: service.name, skip: skip);
  static bool skips(AppState app, WorkService s) => _prefs(app, s).skips;
  static void skip(AppState app, WorkService s, bool on) => app.set(skipped, _prefs(app, s, on).skipped);
}
