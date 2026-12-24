/// Every emoji, for the app's own emoji picker: Ghost Keyboard's emoji plugin's data and search
/// (ghost-kbd: android/.../Emoji.kt), ported. assets/emoji/emoji.tsv is emojibase-data's list (MIT,
/// assets/emoji/LICENSE-emojibase), a line each: the emoji, its group, the Emoji version it came in, its name, its CLDR
/// keywords, its five skin tones (where it has them) and its shortcodes.
///
/// Emoji newer than [newest] are left out, so nothing is drawn as an empty box by a font or a phone that doesn't have
/// them yet.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../app_state.dart';

@immutable
class EmojiEntry {
  const EmojiEntry(this.emoji, this.group, this.version, this.label, this.tags, this.skins, this.codes);
  final String emoji;
  final int group;
  final double version;
  final String label;
  final List<String> tags;

  /// Its five skin tones, light to dark; empty where it has none.
  final List<String> skins;
  final List<String> codes;

  /// In skin tone [tone] (1 to 5), where it has tones; itself otherwise.
  String toned(int tone) => tone >= 1 && tone <= 5 && skins.length == 5 ? skins[tone - 1] : emoji;
}

class EmojiData {
  EmojiData._(this.all) {
    final byGroup = <int, List<EmojiEntry>>{};
    for (final entry in all) {
      (byGroup[entry.group] ??= []).add(entry);
    }
    _byGroup = byGroup.map((id, entries) => MapEntry(id, List<EmojiEntry>.unmodifiable(entries)));
  }

  late final Map<int, List<EmojiEntry>> _byGroup;

  /// The newest Emoji version shown.
  static const newest = 15.0;

  /// The groups in order (2, the parts skin tones are made of, is not picked from), each with the emoji its tab shows
  /// and its name.
  static const groups = [
    (0, '😀', 'Smileys'),
    (1, '👋', 'People'),
    (3, '🐻', 'Animals & nature'),
    (4, '🍔', 'Food & drink'),
    (5, '✈️', 'Travel & places'),
    (6, '⚽', 'Activities'),
    (7, '💡', 'Objects'),
    (8, '💟', 'Symbols'),
    (9, '🏳️', 'Flags'),
  ];

  final List<EmojiEntry> all;

  static EmojiData? _loaded;
  static Future<EmojiData>? _loading;

  /// The list, read once from the app's assets.
  static Future<EmojiData> load() {
    final had = _loaded;
    if (had != null) return SynchronousFuture(had);
    return _loading ??= rootBundle.loadString('assets/emoji/emoji.tsv', cache: false).then((tsv) => _loaded = parse(tsv));
  }

  /// What is loaded already, where it is.
  static EmojiData? get loaded => _loaded;

  /// [tsv] read, newer than [newest] left out.
  static EmojiData parse(String tsv) {
    final out = <EmojiEntry>[];
    for (final line in tsv.split('\n')) {
      final f = line.split('\t');
      if (f.length < 7 || f[0].isEmpty) continue;
      final version = double.tryParse(f[2]) ?? 0;
      if (version > newest) continue;
      List<String> words(String s) => [for (final w in s.split(' ')) if (w.isNotEmpty) w];
      out.add(EmojiEntry(f[0], int.tryParse(f[1]) ?? 0, version, f[3], [for (final w in words(f[4])) w.replaceAll('_', ' ')], words(f[5]), words(f[6].trim())));
    }
    return EmojiData._(List.unmodifiable(out));
  }

  /// Shared read-only groups in asset order, indexed once when the data loads.
  List<EmojiEntry> inGroup(int group) => _byGroup[group] ?? const [];

  static final _colons = RegExp(r'^:|:$'), _spaces = RegExp(r'\s+'), _between = RegExp(r'[ :-]');

  /// Each emoji's name in lower case, and the words it is made of, in [all]'s order: worked out at the first search
  /// and kept, where every search worked them out again for every emoji (some 1,900 names cut up at each letter typed).
  late final List<String> _lower = [for (final e in all) e.label.toLowerCase()];
  late final List<List<String>> _parts = () {
    debugSplits += _lower.length;
    return [for (final label in _lower) label.split(_between)];
  }();

  /// How many searches have been run, and how many names have been cut into their words for one (a test counts them).
  @visibleForTesting
  static int debugSearches = 0;
  @visibleForTesting
  static int debugSplits = 0;

  /// Emoji for a search, best first: a shortcode or name that is the query, then ones that start with it, then
  /// keywords that do, then names that contain it. Every word of a query of several must match.
  List<EmojiEntry> search(String query, {int limit = 80}) {
    debugSearches++;
    final q = query.trim().toLowerCase().replaceAll(_colons, '');
    if (q.isEmpty) return const [];
    final words = [for (final w in q.split(_spaces)) if (w.isNotEmpty) w];
    final scored = <(EmojiEntry, int, int)>[];
    for (final (i, e) in all.indexed) {
      final label = _lower[i];
      final parts = _parts[i];
      var total = 0;
      var ok = true;
      for (final w in words) {
        final s = e.codes.contains(w) || label == w
            ? 100
            : e.codes.any((c) => c.startsWith(w))
                ? 60
                : parts.any((p) => p.startsWith(w))
                    ? 50
                    : e.tags.any((t) => t.toLowerCase() == w)
                        ? 45
                        : e.tags.any((t) => t.toLowerCase().startsWith(w))
                            ? 30
                            : label.contains(w)
                                ? 15
                                : 0;
        if (s == 0) {
          ok = false;
          break;
        }
        total += s;
      }
      if (ok) scored.add((e, total, i));
    }
    scored.sort((a, b) => a.$2 != b.$2 ? b.$2.compareTo(a.$2) : a.$3.compareTo(b.$3));
    return [for (final s in scored.take(limit)) s.$1];
  }
}

/// The emoji this person picked lately, newest first, and their skin tone: kept with their choices.
class EmojiChoices {
  EmojiChoices(this.app);
  final AppState app;

  static const _recentKey = 'emoji_recent';
  static const _toneKey = 'emoji_tone';
  static const recentKept = 32;

  List<String> get recent => [for (final e in app.choice(_recentKey, '').split(' ')) if (e.isNotEmpty) e];

  /// [emoji] picked. Kept with nothing drawn for it: the sheet it is picked in draws itself again, and whatever else
  /// offers [recent] reads them as it opens.
  void used(String emoji) => app.keep(_recentKey, [emoji, ...recent.where((e) => e != emoji)].take(recentKept).join(' '));

  /// 0 for none (the yellow ones), 1 to 5 light to dark.
  int get tone => int.tryParse(app.choice(_toneKey, '0')) ?? 0;
  set tone(int t) => app.set(_toneKey, '${t.clamp(0, 5)}');
}
