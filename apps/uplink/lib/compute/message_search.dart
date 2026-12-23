import '../kit/best_matches.dart';
import '../kit/fold.dart';

/// The same policy applies to mixed palette results, saved rules and workers.
/// Leave the combined text lazy for rows that match by title alone.
mixin SearchableText {
  String get foldedTitle;
  String get foldedSearch;

  int rank(String query, List<String> terms) {
    if (query.isEmpty) return 0;
    if (foldedTitle == query) return 4;
    if (foldedTitle.startsWith(query)) return 3;
    if (foldedTitle.contains(query)) return 2;
    return terms.every(foldedSearch.contains) ? 1 : -1;
  }
}

const messageLimit = 60;
typedef Snapshot = ({int epoch, int revision});
typedef SearchRow = ({String title, String detail, String keywords, int date});
typedef SearchInput = ({Snapshot snapshot, int length, SearchRow Function(int) row});
typedef WorkerFactory = MessageWorker Function(SearchInput input, {required bool native});

class MessageQuery {
  MessageQuery(this.snapshot, this.id, String typed) : text = fold(typed.trim());
  final Snapshot snapshot;
  final int id;
  final String text;
  late final terms = splitTerms(text);
}

List<String> splitTerms(String query) => [
  for (final t in query.toLowerCase().split(RegExp(r'\s+')))
    if (t.isNotEmpty) t,
];

class MessageReply {
  const MessageReply(this.snapshot, this.id, this.total, this.slots, {required this.native});
  final Snapshot snapshot;
  final int id, total;
  final List<int> slots;
  final bool native;

  bool validFor(MessageQuery q, int length) =>
      snapshot == q.snapshot &&
      id == q.id &&
      total >= 0 &&
      total <= length &&
      slots.length == total.clamp(0, messageLimit) &&
      slots.toSet().length == slots.length &&
      slots.every((i) => i >= 0 && i < length);
}

/// Each instance serves a single immutable snapshot on a background isolate.
/// Superseded and failed requests complete with null.
abstract interface class MessageWorker {
  Future<MessageReply?> find(MessageQuery query);
  void cancel();
  void close();
}

class PreparedMessage with SearchableText {
  PreparedMessage(SearchRow row)
    : title = row.title,
      date = row.date,
      foldedTitle = fold(row.title),
      foldedSearch = fold('${row.title}\n${row.detail}\n${row.keywords}');

  final String title;
  final int date;
  @override
  final String foldedTitle;
  @override
  final String foldedSearch;
}

MessageReply dartMatches(List<PreparedMessage> rows, MessageQuery query) {
  final top = BestMatches<(int, int)>(messageLimit, (a, b) {
    if (a.$2 != b.$2) return b.$2.compareTo(a.$2);
    final x = rows[a.$1], y = rows[b.$1];
    final time = y.date.compareTo(x.date);
    return time != 0 ? time : x.title.compareTo(y.title);
  });
  for (final (i, row) in rows.indexed) {
    final score = row.rank(query.text, query.terms);
    if (score >= 0) top.add((i, score));
  }
  return MessageReply(query.snapshot, query.id, top.total, [for (final hit in top.items) hit.$1], native: false);
}
