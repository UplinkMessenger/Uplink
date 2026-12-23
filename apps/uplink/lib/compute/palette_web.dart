// Imported by the web build only. Native builds use the Rust implementation.
import 'palette_types.dart';

MatchBatch selectBatch(List<MatchFields> rows, MatchMode mode, String query, List<String> terms, int limit) {
  int score(MatchFields r) {
    switch (mode) {
      case MatchMode.ranked:
      case MatchMode.allMatches:
        if (query.isEmpty) return 0;
        if (r.text == query) return 4;
        if (r.text.startsWith(query)) return 3;
        if (r.text.contains(query)) return 2;
        return terms.every(r.other.contains) ? 1 : -1;
      case MatchMode.phrase:
        return r.group != 0 || r.text.contains(query) || r.other.contains(query) ? 0 : -1;
      case MatchMode.terms:
        if (!terms.every((t) => r.text.contains(t) || r.other.contains(t))) return -1;
        return terms.isNotEmpty && r.text.startsWith(terms.first) ? 1 : 0;
      case MatchMode.options:
        return r.text.contains(query) || r.other == query ? 0 : -1;
      case MatchMode.exact:
        return r.text == query || r.other == query ? 0 : -1;
      case MatchMode.conversation:
        return r.text.contains(query) ||
                r.other.contains(query) ||
                (terms.isNotEmpty && terms.first.length >= 3 && r.title.contains(terms.first))
            ? 0
            : -1;
      case MatchMode.classic:
        throw UnsupportedError('Web uses the Glacier command matcher.');
    }
  }

  final scores = rows.map(score).toList();
  final slots = [
    for (var i = 0; i < rows.length; i++)
      if (scores[i] >= 0) i,
  ];
  final total = slots.length;
  if (mode == MatchMode.ranked || mode == MatchMode.options || (mode == MatchMode.terms && limit > 0 && total > limit)) {
    slots.sort((i, j) {
      final a = rows[i], b = rows[j];
      if (scores[i] != scores[j]) return scores[j].compareTo(scores[i]);
      if (mode == MatchMode.terms) return i.compareTo(j);
      if (a.group != b.group) return a.group.compareTo(b.group);
      if (a.date != b.date) return b.date.compareTo(a.date);
      final title = a.title.compareTo(b.title);
      return title == 0 ? i.compareTo(j) : title;
    });
  }
  if (limit > 0 && total > limit) slots.length = limit;
  return (slots: slots, total: total, keywords: const <int>{});
}

List<int> intersectPostings(int length, List<List<Set<int>>> groups) {
  final sets = groups.map((g) => g.length == 1 ? g.first : g.expand((s) => s).toSet()).toList()
    ..sort((a, b) => a.length.compareTo(b.length));
  return [
    for (final id in sets.first)
      if (sets.skip(1).every((s) => s.contains(id))) id,
  ];
}

List<int> countValues(List<int> pairs, int length) {
  final out = List.filled(length * 5, 0);
  for (var i = 0; i < pairs.length; i += 2) {
    final at = pairs[i] * 5;
    final count = ++out[at];
    if (count <= 4) out[at + count] = pairs[i + 1];
  }
  return out;
}
