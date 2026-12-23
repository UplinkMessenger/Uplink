// Wire order shared with native/uplink_compute/src/palette.rs.
enum MatchMode { ranked, allMatches, phrase, terms, classic, options, exact, conversation }

/// Only normalized strings and ordering keys cross the boundary. The original
/// title supplies the UTF-16 tie break, or the digits in a phone search.
class MatchFields {
  const MatchFields(this.text, {this.other = '', this.title = '', this.group = 0, this.date = 0});
  final String text, other, title;
  final int group, date;
  int get units => 12 + title.length + text.length + other.length;
}

typedef MatchBatch = ({List<int> slots, int total, Set<int> keywords});

class SearchUnavailable implements Exception {
  const SearchUnavailable();
}
