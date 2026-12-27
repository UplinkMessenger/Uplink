import 'package:uplink_core/uplink_core.dart' show threadPositions;
import 'package:meta/meta.dart' show visibleForTesting;

import 'inbox.dart';

/// A chat's messages told apart: the
/// chat's own, and each thread's replies under the message it hangs from ([InboxMessage.thread]). Slack and Google
/// Chat keep a thread's replies off the channel; here they are off the chat too, in the thread's aside
/// (lib/ui/inbox/inbox_thread.dart), with a line under the message saying how many and who wrote last.
///
/// Nothing is ever left out of both: a reply whose thread's first message is not held (it is further back than what
/// has been brought down, or was deleted) stays in the chat, quoting what it answers as it did before there were
/// threads here, and is counted among [strays].
class InboxThreads {
  InboxThreads._(this.timeline, this._replies, this.strays, this._lines);

  /// How often a chat's messages were told apart, for a test to count (test/inbox/perf_audit6_inbox3_test.dart); counted in
  /// asserts only.
  @visibleForTesting
  static int debugMade = 0;

  /// [messages] in the order they are shown in, oldest first.
  factory InboxThreads.of(List<InboxMessage> messages) => InboxThreads._index(messages);

  factory InboxThreads._index(List<InboxMessage> messages, {bool snapshot = false}) {
    assert(() {
      debugMade++;
      return true;
    }());
    if (!messages.any((m) => m.thread != null || m.replyCount > 0)) {
      return InboxThreads._(snapshot ? messages : List.of(messages, growable: false), const {}, const {}, const {});
    }
    final positions = threadPositions([
      for (final m in messages) (
        id: m.id, at: m.date.microsecondsSinceEpoch, sender: m.senderId, root: m.thread,
        broadcast: m.broadcast, replies: m.replyCount, latest: m.lastReply?.microsecondsSinceEpoch, who: m.replyUsers.lastOrNull,
      ),
    ]);
    return InboxThreads._(
      [for (final index in positions.timeline) messages[index]],
      {for (final line in positions.threads) messages[line.root].id: [for (final index in line.replies) messages[index]]},
      {for (final index in positions.strays) messages[index].id},
      {for (final line in positions.threads) messages[line.root].id: (
        count: line.count,
        last: line.last == null
          ? InboxMessage(id: '', text: '', date: DateTime.fromMicrosecondsSinceEpoch(line.at), senderId: line.who, mine: false)
          : messages[line.last!],
      )},
    );
  }

  /// The chat itself, oldest first: every message but those shown in a thread.
  final List<InboxMessage> timeline;
  final Map<String, List<InboxMessage>> _replies;

  /// Replies shown in the chat because the message their thread hangs from is not held, by their ids.
  final Set<String> strays;

  /// Whether any message here is in a thread.
  final Map<String, ({int count, InboxMessage last})> _lines;
  bool get any => _lines.isNotEmpty;

  /// The replies in the thread that hangs from [root], oldest first; none where it has no thread.
  List<InboxMessage> repliesOf(String root) => _replies[root] ?? const [];

  /// How many are in [root]'s thread and the newest of them, for the line under it; null where it has none.
  ({int count, InboxMessage last})? lineOf(String root) => _lines[root];

  /// The messages threads hang from, by id.
  Iterable<String> get roots => _lines.keys;
}

/// One open conversation's last projection. Network lists can be mutated in
/// place, so keep our own ordered snapshot of the immutable messages.
class InboxTimeline {
  InboxTimeline._(this._snapshot);

  final List<InboxMessage> _snapshot;
  late final threads = InboxThreads._index(_snapshot, snapshot: true);
  late final newest = threads.timeline.reversed.toList(growable: false);
  late final places = {for (final (i, m) in newest.indexed) m.rowId: i};

  factory InboxTimeline(List<InboxMessage> messages, {InboxTimeline? previous}) {
    if (previous != null && previous._unchanged(messages)) return previous;
    return InboxTimeline._(List.unmodifiable(messages));
  }

  bool _unchanged(List<InboxMessage> messages) {
    if (_snapshot.length != messages.length) return false;
    for (var i = 0; i < messages.length; i++) {
      if (!identical(_snapshot[i], messages[i])) return false;
    }
    return true;
  }
}
