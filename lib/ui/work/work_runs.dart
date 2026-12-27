/// Which of a chat's messages are one bot's post after another, so the Ledger draws them as one list (WorkRun) in their
/// place: a channel that only alerts write in reads as the state of things, not as a page of cards.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import '../../inbox/inbox.dart';
import '../../work/work_from_card.dart';
import '../../work/work_item.dart';
import 'work_watch.dart';

/// A run of posts, oldest first.
typedef WorkPosts = List<(InboxMessage, WorkItem)>;

class WorkRuns {
  /// What each post came to, kept while it says the same: a network makes a chat's messages anew at each event.
  final _read = <String, (InboxMessage, WorkItem?)>{};

  WorkItem? _post(InboxMessage m) {
    if (m.cards.isEmpty) return null;
    final had = _read[m.rowId];
    if (had != null && (identical(had.$1, m) || sameInboxMessage(had.$1, m))) return had.$2;
    final item = workPostOf(m);
    _read[m.rowId] = (m, item);
    return item;
  }

  /// The runs in [newest], a chat's messages newest first, by the row of each message in one. Two make a run. A new day,
  /// the message [from] on (where New messages begins), and one that is [alone] end it, as anything a person wrote does.
  Map<String, WorkPosts> of(List<InboxMessage> newest, {String? from, required bool Function(InboxMessage) alone}) {
    if (_read.length > newest.length + 64) _read.clear();
    final items = [for (final m in newest) alone(m) ? null : _post(m)];
    final runs = core.workPostRuns([
      for (final (i, m) in newest.indexed)
        (day: DateTime.utc(m.date.year, m.date.month, m.date.day).millisecondsSinceEpoch, post: items[i] != null, boundary: m.id == from),
    ]);
    final out = <String, WorkPosts>{};
    for (final group in runs) {
      final posts = [for (var i = group.oldest; i >= group.newest; i--) (newest[i], items[i]!)];
      for (final (message, _) in posts) {
        out[message.rowId] = posts;
      }
    }
    return out;
  }
}

/// [posts] as the lines of the list. [menu] opens the menu of the message a line came in.
List<WorkEntry> workEntriesOf(WorkPosts posts, {required void Function(InboxMessage) menu, String? focused}) => [
      for (final (m, item) in posts)
        WorkEntry(item.link, copy: item, said: core.workPostSaid(m.shownText), at: m.date, onMenu: () => menu(m), focused: focused == m.id),
    ];
