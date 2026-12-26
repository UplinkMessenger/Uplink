/// Finding what was typed among rows of anything. Which rows answer, and in what order, is the core's to say
/// (native/core/src/search/rows.rs); which they are stays here. Messages are searched by lib/app/searches.dart.
library;

import 'package:flutter/foundation.dart' show immutable;
import 'package:uplink_core/uplink_core.dart' as core;

export 'package:uplink_core/uplink_core.dart' show Matching;

/// The words of what was typed.
List<String> wordsOf(String typed) => [
      for (final word in typed.toLowerCase().split(RegExp(r'\s+')))
        if (word.isNotEmpty) word,
    ];

/// What a row is found by: its [text], and what is said [about] it, both folded as what was typed is. Of two that answer
/// alike the lower [group] comes first, then the newer, then by [title].
core.SearchRow foundBy(String text, {String about = '', String title = '', int group = 0, int at = 0}) => (group: group, at: at, title: title, text: text, about: about);

/// The rows that answer [query], and how many do. No more than [limit] of them; 0 for all.
({List<T> items, int total}) select<T>(Iterable<T> rows, core.Matching matching, String query, core.SearchRow Function(T) by, {List<String>? words, int limit = 0}) {
  final all = rows is List<T> ? rows : rows.toList(growable: false);
  final found = core.searchRows(rows: [for (final row in all) by(row)], matching: matching, query: query, words: words ?? wordsOf(query), limit: limit);
  return (items: [for (final place in found.places) all[place]], total: found.total);
}

/// The rows of a list with a search field over it: all of them where nothing is typed. Three [digits] or more find a
/// number by its row's title.
List<T> filterInbox<T>(Iterable<T> rows, String query, core.SearchRow Function(T) by, {String digits = ''}) {
  if (query.isEmpty) return rows is List<T> ? rows : rows.toList();
  return select(rows, digits.isEmpty ? core.Matching.phrase : core.Matching.chats, query, by, words: [digits]).items;
}

/// What is being written where the cursor is, that someone or an emoji can be offered for: where its "@" or ":" is, and what
/// is written after that.
@immutable
class Writing {
  const Writing(this.start, this.text);
  static Writing? _from(String words, int cursor, int? Function(int cursor) find) {
    final start = cursor < 0 ? null : find(cursor);
    return start == null ? null : Writing(start, words.substring(start + 1, cursor));
  }

  /// A name, which may be of several words, outside the mentions already [made].
  static Writing? name(String words, int cursor, {Iterable<core.SearchMade> made = const []}) =>
      _from(words, cursor, (cursor) => core.searchNameAt(words: words, cursor: cursor, made: made.toList()));

  /// Two letters or more of an emoji's code.
  static Writing? code(String words, int cursor) => _from(words, cursor, (cursor) => core.searchCodeAt(words, cursor));

  final int start;
  final String text;

  /// Where the cursor is: the end of what a pick replaces.
  int get end => start + 1 + text.length;

  @override
  bool operator ==(Object other) => other is Writing && other.start == start && other.text == text;
  @override
  int get hashCode => Object.hash(start, text);
  @override
  String toString() => 'Writing($start "$text")';
}
