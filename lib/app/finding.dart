/// Finding what was typed: rows of anything at once, and a long list of messages asked again at each letter. Which rows
/// answer, and in what order, is the core's to say (native/core/src/search); which they are stays here.
library;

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

/// Messages given to the core once, to be asked at each letter typed. Those that come after need one of their own.
class MessageSearch {
  MessageSearch(this.length, this.message);

  /// As many as a list of messages shows.
  static const most = 60;

  final int length;
  final core.SearchMessage Function(int place) message;
  late final Future<int> _ready = _give();
  int _asked = 0;
  bool _closed = false;

  /// Some at a time, so that no one step of it keeps the screen from being drawn.
  Future<int> _give() async {
    final search = await core.searchOpen();
    for (var from = 0; from < length && !_closed; from += 1024) {
      final to = from + 1024 < length ? from + 1024 : length;
      await core.searchAdd(search, [for (var place = from; place < to; place++) message(place)]);
    }
    return search;
  }

  /// The best of those that answer [typed]. Null where something else was asked before they were found, or it closed.
  Future<core.SearchFound?> find(String typed) async {
    final ask = ++_asked, search = await _ready;
    if (_closed || ask != _asked) return null;
    final found = await core.searchFind(search: search, typed: typed, ask: ask);
    return ask == _asked ? found : null;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _asked++;
    _ready.then(core.searchClose);
  }
}
