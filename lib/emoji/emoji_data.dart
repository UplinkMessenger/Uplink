/// Every emoji, for the app's own emoji picker and the codes written for them. assets/emoji/emoji.tsv is emojibase-data's list
/// (MIT, assets/emoji/LICENSE-emojibase), which the core reads and searches (native/core/src/search/emoji.rs). It leaves out
/// those too new to be drawn everywhere.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_core/uplink_core.dart' show EmojiShown;

import '../app_state.dart';

export 'package:uplink_core/uplink_core.dart' show EmojiShown;

extension EmojiTone on EmojiShown {
  /// In skin tone [tone] (1 to 5, light to dark), where it has tones; itself otherwise.
  String toned(int tone) => tone >= 1 && tone <= 5 && tones.length == 5 ? tones[tone - 1] : emoji;
}

class EmojiData {
  EmojiData._(this.all) {
    final byGroup = <int, List<EmojiShown>>{};
    for (final entry in all) {
      (byGroup[entry.group] ??= []).add(entry);
    }
    _byGroup = byGroup.map((id, entries) => MapEntry(id, List<EmojiShown>.unmodifiable(entries)));
  }

  late final Map<int, List<EmojiShown>> _byGroup;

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

  final List<EmojiShown> all;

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

  static EmojiData parse(String tsv) => EmojiData._(List.unmodifiable(core.emojiRead(tsv)));

  /// Shared read-only groups in asset order, indexed once when the data loads.
  List<EmojiShown> inGroup(int group) => _byGroup[group] ?? const [];

  /// Emoji for a search, best first. Every word of a query of several must match.
  List<EmojiShown> search(String query, {int limit = 80}) => [for (final at in core.emojiFind(query, limit)) all[at]];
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
