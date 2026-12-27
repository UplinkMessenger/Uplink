import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:uplink_core/uplink_core.dart' show reactionGiven, reactionsOffered;

import '../app_state.dart';

/// The reactions offered first are the ones this person gives most (GMFB-175, kevin, Mac 0.13.63: "it would be cool to
/// set preferred reactions to be under messages rather than just the preset").
///
/// Each reaction given here is counted, kept in the app's choices ([key]) with when it was last given. A row of
/// reactions is the row it always was ([ordered]'s `base`, as many as it had), with the most given put first: the
/// quick row on a message ([quick]) is its first three, ❤️ 👍 👎 until anything has been given. A network that takes
/// only some reactions (Telegram's, Teams') offers only those, the most given of them first. Taking a reaction off
/// counts for nothing.
class ReactionUsage {
  ReactionUsage._();

  /// Where the counts are kept (native/core/src/open_chat/given.rs).
  static const key = 'reactions_used';

  /// How many reactions the quick row on a message has, as it always had.
  static const quickCount = 3;

  /// How many times a row was worked out (a test counts them).
  @visibleForTesting
  static int debugParses = 0;

  /// [emoji] was given as a reaction now.
  static void note(AppState app, String emoji, {DateTime? now}) =>
      // With nothing drawn for it: a message's quick row is read as its bar comes up, a menu's as it opens.
      app.keep(key, reactionGiven(kept: app.choice(key, ''), emoji: emoji, now: (now ?? DateTime.now()).millisecondsSinceEpoch));

  /// The last few rows worked out, by all they were worked out from: every message near the screen asks for its quick row
  /// at each build.
  static final _rows = <(String, String, bool), List<String>>{};

  /// The row [base] (as many as it has), the reactions given most put first and the rest of [base] after them in its
  /// own order. [any]: any emoji can be put on a message there; where not, only those in [base] are offered.
  static List<String> ordered(AppState app, List<String> base, {bool any = true}) {
    final from = (app.choice(key, ''), base.join('\u001f'), any);
    if (_rows.length > 8 && !_rows.containsKey(from)) _rows.clear();
    return [..._rows[from] ??= _offered(from.$1, base, any)];
  }

  static List<String> _offered(String kept, List<String> base, bool any) {
    debugParses++;
    return reactionsOffered(kept: kept, base: base, any: any);
  }

  /// The quick row on a message: the first [quickCount] of [ordered].
  static List<String> quick(AppState app, List<String> base, {bool any = true}) => ordered(app, base, any: any).take(quickCount).toList();
}
