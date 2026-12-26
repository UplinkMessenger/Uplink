import 'dart:convert';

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
///
/// What is half written in a conversation ([drafts]) is kept there too, on a device of its own: it is said every half a
/// second while someone writes, and the version before finds what was half written when the record was last whole.
abstract final class Bookkeeping {
  static const _marks = {
    // What was read, here and on the account's other devices, and what they are still to be told of it.
    'voice_read', 'voice_seen', 'read_out',
    // The messages held already, by name, and the askings of what was missed (lib/friends/friends.dart): a row is kept
    // once by its name whatever this says, and what is asked for again is passed over. Not `since_again` and
    // `since_reset`, which say that everything is to be asked for anew, nor `friends_out` and `copies_out`, which hold
    // words not sent yet.
    'friends_in', 'since_last', 'since_by', 'since_asks', 'since_done',
    // The sealed packets handed on to the account's other devices.
    'fs_passed',
    'relay_host_activity', 'analytics_queue',
  };

  /// What of each room the relay has handed over already (lib/net/net.dart).
  static const _cursor = 'hub_room_at|';

  /// A room's votes, reactions and tips, as the relay handed them over (lib/voice/hangout.dart): beside the cursor they
  /// came with, so an older cursor brings the rest of them again. And the names and cosmetics people there said of
  /// themselves, which they say again as they come. Not its other lists, which only this device has or which are not
  /// said again: words not sent or signed yet (`:u`, `:o`, `:s`), what was deleted (`:d`), who was let in (`:i`, `:p`),
  /// a page's own marks (`:w`).
  static final _journal = RegExp(r'^hangout_[^:]+(?::(?:vs|rs?|n|cx|t))?_v$');

  static final _summary = RegExp(r'^summary_[0-9]+$');

  /// Small marks, one or two of them moved by nearly every message.
  static bool mark(String key) => _marks.contains(key) || key.startsWith(_cursor) || _journal.hasMatch(key);

  /// Long lists and caches: the sealed packets seen, and summaries made here. These, and no others: `prefs.activity.json`
  /// is read by versions that do not start where it names a choice they don't expect there.
  static bool activity(String key) =>
      key == 'fs_seen' || key.startsWith('seen_env_') ||
      key.startsWith('map_summaries_') || key.startsWith('tldr_summaries_') ||
      key.startsWith('tldr_week_') || key.startsWith('summary_outbox_') ||
      key.startsWith('summary_inbox_') || _summary.hasMatch(key);

  /// The files beside the record, by name, and what each keeps; in the order they are written, so that a packet is
  /// never kept as seen before what it said was read or held.
  static const files = {'marks': mark, 'activity': activity};

  /// The file of what is half written, by the conversation's id; empty where nothing is any more. Not one of the
  /// choices, so not in [files]: a computer beside a paired phone has none.
  static const drafts = 'drafts';

  /// What is written for the choices [now], where the record holds [base] and the record with the files beside it
  /// [kept]: for each file that no longer says what it should, all it has to say over the record. Null for the record
  /// itself, whole: something else changed, a choice is gone, or a mark went back ([_wentBack]).
  static Map<String, Map<String, String>>? beside({
    required Map<String, String> base,
    required Map<String, String> kept,
    required Map<String, String> now,
  }) {
    if (!base.keys.every(now.containsKey) || !kept.keys.every(now.containsKey)) return null;
    final changes = {for (final name in files.keys) name: <String, String>{}};
    final moved = <String>{};
    for (final MapEntry(:key, :value) in now.entries) {
      final was = base[key], stands = kept[key] == value;
      if (stands && was == value) continue;
      final file = mark(key) ? 'marks' : activity(key) ? 'activity' : null;
      if (file == null || _wentBack(key, was, value)) return null;
      if (was != value) changes[file]![key] = value;
      if (!stands) moved.add(file);
    }
    return {for (final MapEntry(:key, :value) in changes.entries) if (moved.contains(key)) key: value};
  }

  /// Whether [now] says less than the record's [was]: that something held is not held after all, or that what was
  /// handed over is to be handed over again. An older version, which sees only the record, would go on by it and never
  /// ask, so such a mark is written into the record.
  static bool _wentBack(String key, String? was, String now) {
    if (was == null || was.isEmpty || was == now) return false;
    if (key == 'since_last' || key.startsWith(_cursor)) return (int.tryParse(now) ?? 0) < (int.tryParse(was) ?? 0);
    if (key != 'friends_in') return false;
    // The newest names at the end, the oldest dropped from the front: [now] starts with what is left of [was].
    final end = now.indexOf(','), first = end < 0 ? now : now.substring(0, end);
    final at = ',$was,'.indexOf(',$first,');
    return first.isEmpty || at < 0 || !'$now,'.startsWith('${was.substring(at)},');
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

  /// The file [read] reads.
  static String write(String revision, Map<String, String> changes) => jsonEncode({'base': revision, 'changes': changes});

  /// Whether a file of marks this long is too long to be written again at each of them, beside a record of [record]:
  /// written into it instead, it begins anew.
  static bool tooLong(int marks, int record) => marks * 4 > record;
}
