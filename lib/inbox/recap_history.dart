part of 'account_helper.dart';

/// A read-only snapshot. Recheck the account and access epoch on both sides of each trip to the helper.
extension RecapHistory on AccountHelper {
  bool recapAllowed(String chat) {
    final team = _teamOf(chat), channel = _joined[chat];
    return linkedSnapshotAllowed((
      ready: !isDisposed && state == InboxState.ready,
      lost: accessRevoked(chat),
      synced: team == null || synced(team),
      connected: team == null || _workspaces[team]?.connected == true,
      member: channel?.member,
      archived: channel?.archived ?? false,
      deleted: localList('deleted').contains(chat),
      hidden: localList('archived').contains(chat),
      blocked: isBlocked(chat),
      held: heldIds.contains(chat),
    ));
  }

  Stream<SnapshotPage> _recapPages(SnapshotKind kind, bool Function() active, {String? team, String? chat, DateTime? from, Set<String>? roots}) async* {
    final epoch = accessEpoch;
    bool current() => linkedSnapshotCurrent((
      active: active() && !isDisposed, original: epoch, current: accessEpoch, ready: state == InboxState.ready, allowed: chat == null || recapAllowed(chat),
    ));
    final deleted = chat == null ? const <String>[] : localList('deleted_msg_$chat').toList();
    SnapshotPlan? plan = (kind: kind, team: team, chat: chat ?? '', since: from?.millisecondsSinceEpoch ?? 0, roots: roots?.toList() ?? const [], cursors: const []);
    while (plan != null) {
      if (!current()) throw StateError('History unavailable');
      final line = await _snapshotReply(plan);
      if (!current()) throw StateError('History unavailable');
      final page = await core.linkedSnapshot(network: there!, plan: plan, line: line, deleted: deleted);
      if (!current() || page == null) throw StateError('History unavailable');
      yield page;
      switch (page.fault) {
        case .incomplete:
          throw StateError('Incomplete history');
        case .repeated:
          throw StateError('Repeated history page');
        case .unavailable:
          throw StateError('History unavailable');
        case null:
          plan = page.next;
      }
    }
  }

  Stream<InboxChat> recapDirectory(String? team, bool Function() active) async* {
    await for (final page in _recapPages(.directory, active, team: team)) {
      for (final row in page.chats) {
        if (recapAllowed(row.id)) yield chatOf(row);
      }
    }
  }

  Stream<(String, String)> recapRoots(String team, DateTime from, bool Function() active) async* {
    await for (final page in _recapPages(.roots, active, team: team, from: from)) {
      for (final root in page.roots) {
        if (recapAllowed(root.chat)) yield (root.chat, root.id);
      }
    }
  }

  Stream<InboxMessage> recapHistory(String chat, DateTime from, Set<String> roots, bool Function() active) async* {
    await for (final page in _recapPages(.history, active, chat: chat, from: from, roots: roots)) {
      roots.addAll(page.roots.map((it) => it.id));
      for (final row in page.messages) {
        yield messageOf(chat, row);
      }
    }
  }
}
