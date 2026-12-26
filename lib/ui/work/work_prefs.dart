/// How the person likes links to the apps they work in drawn, and what may be done from there. Kept with the app's other
/// choices, and the same on every device of theirs (lib/account/shared_parts.dart); the accounts are not (lib/work/work.dart).
library;

import '../../app_state.dart';
import '../../work/work_link.dart';

/// The two ways a page, an issue or a build is drawn in a chat.
enum WorkLook {
  /// A line of a list, which opens in place; a run of bots' posts is one list.
  ledger,

  /// A card each, with everything on it at once.
  card;

  static const key = 'work_look';
  static WorkLook of(AppState app) => app.choice(key, ledger.name) == card.name ? card : ledger;
}

abstract final class WorkPrefs {
  /// Bots' own posts (Notion's in Slack) drawn as the thing they are about. On until switched off.
  static const posts = 'work_posts';

  /// Statuses changed, issues taken and comments written from a chat. On until switched off.
  static const edits = 'work_edits';

  /// The apps the person said "not for this one" to: not offered again, and their links drawn as any other's.
  static const skipped = 'work_skipped';

  static Set<String> _skips(AppState app) => {for (final s in app.choice(skipped, '').split(',')) if (WorkService.named(s) != null) s};
  static bool skips(AppState app, WorkService s) => _skips(app).contains(s.name);
  static void skip(AppState app, WorkService s, bool on) {
    final now = _skips(app);
    on ? now.add(s.name) : now.remove(s.name);
    app.set(skipped, (now.toList()..sort()).join(','));
  }
}
