import 'package:flutter/foundation.dart' show visibleForTesting;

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

  /// Where the counts are kept: `<emoji>␞<count>␞<last given, ms>` items joined by U+001F.
  static const key = 'reactions_used';
  static const _items = '\u001f', _parts = '\u001e';

  /// How many emoji are remembered: the least given go first past it.
  static const most = 40;

  /// How many reactions the quick row on a message has, as it always had.
  static const quickCount = 3;

  /// How many times the kept counts have been read out of their string (a test counts them).
  @visibleForTesting
  static int debugParses = 0;

  static Map<String, ({int count, int at})> _read(AppState app) {
    debugParses++;
    final out = <String, ({int count, int at})>{};
    for (final item in app.choice(key, '').split(_items)) {
      final p = item.split(_parts);
      if (p.length != 3 || p[0].isEmpty) continue;
      final count = int.tryParse(p[1]), at = int.tryParse(p[2]);
      if (count == null || at == null || count <= 0) continue;
      out[p[0]] = (count: count, at: at);
    }
    return out;
  }

  /// [emoji] was given as a reaction now.
  static void note(AppState app, String emoji, {DateTime? now}) {
    if (emoji.trim().isEmpty) return;
    final used = _read(app);
    final had = used[emoji];
    used[emoji] = (count: (had?.count ?? 0) + 1, at: (now ?? DateTime.now()).millisecondsSinceEpoch);
    final kept = _byUse(used).take(most);
    // With nothing drawn for it: a message's quick row is read as its bar comes up, a menu's as it opens.
    app.keep(key, [for (final e in kept) '$e$_parts${used[e]!.count}$_parts${used[e]!.at}'].join(_items));
  }

  /// The emoji given, the most given first; of two given as often, the one given last.
  static List<String> _byUse(Map<String, ({int count, int at})> used) {
    final list = used.keys.toList();
    list.sort((a, b) {
      final c = used[b]!.count.compareTo(used[a]!.count);
      return c != 0 ? c : used[b]!.at.compareTo(used[a]!.at);
    });
    return list;
  }

  /// [_byUse] of what is kept, as last worked out, and the string it was worked out from: every message near the screen
  /// asks for its quick row at each build. By the string and not the [AppState], which there can be more than one of; a
  /// reaction given ([note]) changes the string.
  static String? _givenFrom;
  static List<String> _given = const [];

  static List<String> _mostGiven(AppState app) {
    final kept = app.choice(key, '');
    if (kept != _givenFrom) {
      _given = _byUse(_read(app));
      _givenFrom = kept;
    }
    return _given;
  }

  /// The row [base] (as many as it has), the reactions given most put first and the rest of [base] after them in its
  /// own order. [any]: any emoji can be put on a message there; where not, only those in [base] are offered.
  static List<String> ordered(AppState app, List<String> base, {bool any = true}) {
    final out = <String>[];
    for (final e in _mostGiven(app)) {
      if (out.length >= base.length) break;
      if (any || base.contains(e)) out.add(e);
    }
    for (final e in base) {
      if (out.length >= base.length) break;
      if (!out.contains(e)) out.add(e);
    }
    return out;
  }

  /// The quick row on a message: the first [quickCount] of [ordered].
  static List<String> quick(AppState app, List<String> base, {bool any = true}) => ordered(app, base, any: any).take(quickCount).toList();
}
