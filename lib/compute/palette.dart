// Filters and ranks rows of anything by a typed query, for the inbox, the command palette and saved search rules.
// The matching is done by lib/compute/native_search.dart. This file turns rows into its packets and back.
import 'message_search.dart' show splitTerms;
import 'palette_types.dart';
import 'native_search.dart' as engine;

export 'palette_types.dart';
export 'native_search.dart' show intersectPostings, countValues;

typedef Selection<T> = ({List<T> items, int total});

/// A passive inbox list can never expose unfiltered rows on a failed query.
/// Rules use selectRows directly so an unavailable engine cannot consume a run.
List<T> filterInbox<T>(Iterable<T> rows, String query, MatchFields Function(T) fields, {String? digits}) {
  // The ordinary inbox build already assembled its visible rows. Reuse them
  // without copying, normalizing fields or loading the native library.
  if (query.isEmpty) return rows is List<T> ? rows : rows.toList();
  try {
    return selectRows(
      rows,
      digits == null ? MatchMode.phrase : MatchMode.conversation,
      query,
      fields,
      terms: digits == null || digits.isEmpty ? const [] : [digits],
    ).items;
  } on SearchUnavailable {
    return [];
  }
}

/// Re-rank only the previous winners with the next batch. They precede all
/// new rows in encounter order. Uncapped filters can concatenate their hits.
/// A rule gets either its complete result or an error, never a partial run.
Selection<T> selectRows<T>(
  Iterable<T> input,
  MatchMode mode,
  String query,
  MatchFields Function(T) fields, {
  int limit = 0,
  List<String>? terms,
}) {
  final words =
      terms ??
      switch (mode) {
        MatchMode.ranked || MatchMode.allMatches || MatchMode.terms => splitTerms(query),
        _ => const <String>[],
      };
  // Uncapped ordered results need one global sort. Display lists use a
  // limit, and unbounded rule matches keep their original encounter order.
  final globalSort = limit == 0 && (mode == MatchMode.ranked || mode == MatchMode.options || mode == MatchMode.classic);
  final found = <T>[];
  var total = 0;
  final rows = <T>[];
  final packet = <MatchFields>[];
  var units = 0;
  void add(T row) {
    final value = fields(row);
    rows.add(row);
    packet.add(value);
    units += value.units;
  }

  void flush() {
    final result = engine.selectBatch(packet, mode, query, words, limit);
    if (limit > 0) {
      total -= found.length;
      found.clear();
    }
    total += result.total;
    for (final i in result.slots) {
      found.add(rows[i]);
    }
    rows.clear();
    packet.clear();
    units = 0;
  }

  for (final row in input) {
    if (rows.isEmpty && limit > 0) {
      for (final winner in found) {
        add(winner);
      }
    }
    add(row);
    if (!globalSort && (rows.length >= 1024 || units >= 65536)) flush();
  }
  if (rows.isNotEmpty) flush();
  return (items: found, total: total);
}
