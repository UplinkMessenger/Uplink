// The words the command palette and its message search share: a query, a row, an answer and the worker that finds it.
// The worker itself is lib/compute/search_io.dart.
import 'dart:async';

import '../kit/fold.dart';

const messageLimit = 60;
typedef Snapshot = ({int epoch, int revision});
typedef SearchRow = ({String title, String detail, String keywords, int date});
typedef SearchInput = ({Snapshot snapshot, int length, SearchRow Function(int) row});
typedef WorkerFactory = MessageWorker Function(SearchInput input);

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
  const MessageReply(this.snapshot, this.id, this.total, this.slots);
  final Snapshot snapshot;
  final int id, total;
  final List<int> slots;

  bool validFor(MessageQuery q, int length) =>
      snapshot == q.snapshot &&
      id == q.id &&
      total >= 0 &&
      total <= length &&
      slots.length == total.clamp(0, messageLimit) &&
      slots.toSet().length == slots.length &&
      slots.every((i) => i >= 0 && i < length);
}

/// One immutable snapshot. Only bounded small requests may run synchronously.
/// Superseded and failed requests complete with null.
abstract interface class MessageWorker {
  FutureOr<MessageReply?> find(MessageQuery query);
  void cancel();
  void close();
}
