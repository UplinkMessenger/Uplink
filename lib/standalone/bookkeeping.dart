import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' as core;

/// Which of the choices a computer keeps are only the app's own bookkeeping, and how a change of nothing else is kept
/// without writing all of them again.
///
/// Everything a computer keeps of the person's is one record: `prefs.json` beside a paired phone (lib/desktop/store.dart),
/// `standalone.json`, with the friends and conversations in it, without one (lib/standalone/standalone.dart). It is
/// megabytes for someone who uses the app every day, and a message read in a space moved two marks in it: two whole
/// records written for each. What moves so often is kept in a small file beside the record instead, which holds
/// everything of its kind that has changed since the record was written, and names the record it goes with by its
/// revision. The next change of anything else writes the record whole, with a revision of its own, and the files beside
/// it say nothing from that moment on, even where the app is stopped before they are deleted.
///
/// A version of the app from before the files does not read them: what it sees is the record alone, as it was when it was
/// last written whole. So a choice may be kept beside the record only where being told an older value costs a second
/// asking or a mark, never a message, a friend, a key or a setting.
abstract final class Bookkeeping {
  static bool mark(String key) => core.settingsPlace(key) == 'marks';
  static bool activity(String key) => core.settingsPlace(key) == 'activity';

  static const files = {'marks': mark, 'activity': activity};

  static List<core.Kept> entries(Map<String, String> prefs) => [
    for (final MapEntry(:key, :value) in prefs.entries) (name: key, value: value),
  ];

  static Map<String, String> prefs(List<core.Kept> entries) => {
    for (final row in entries) row.name: row.value,
  };

  /// Only send the differences. The core decides whether the whole record is
  /// due and gives the exact contents of each file to replace, in write order.
  static Future<Map<String, String>?> beside({
    required String revision,
    required Map<String, String> base,
    required Map<String, String> kept,
    required Map<String, String> now,
  }) async {
    final patches = await core.settingsBeside(revision, [
      for (final key in {...now.keys, ...base.keys, ...kept.keys})
        if (base[key] != now[key] || kept[key] != now[key])
          (name: key, base: base[key], kept: kept[key], now: now[key]),
    ]);
    if (patches == null) return null;
    return {'marks': ?patches.marks, 'activity': ?patches.activity};
  }

  /// What a file beside the record says over it: [text], where it names the record's [revision], and of that only what
  /// is kept there ([of]; all of it where that is not said). Null where it goes with another record or makes no sense:
  /// the record stands without it.
  static Map<String, String>? read(String text, String revision, [bool Function(String key)? of]) {
    try {
      final file = jsonDecode(text) as Map;
      if (file['base'] != revision) return null;
      return {
        for (final MapEntry(:key, :value) in (file['changes'] as Map).entries)
          if (key is String && value is String && (of == null || of(key))) key: value,
      };
    } catch (_) {
      return null;
    }
  }

  /// Whether a file of marks this long is too long to be written again at each of them, beside a record of [record]:
  /// written into it instead, it begins anew.
  static bool tooLong(int marks, int record) => core.settingsTooLong(marks, record);
}
