part of 'account_helper.dart';

/// Read a snapshot without changing the sidebar, read marks or the chat's
/// ordinary scroll cursor. Refuse late results after a sign-out or access change.
extension RecapHistory on AccountHelper {
  bool recapAllowed(String chat) {
    final team = _teamOf(chat);
    final row = _chats[chat];
    return !_disposed &&
        state == InboxState.ready &&
        !accessRevoked(chat) &&
        (team == null || (synced(team) && _workspaces[team]?.connected == true)) &&
        row?['member'] != false &&
        row?['archived'] != true &&
        !localList('deleted').contains(chat) &&
        !localList('archived').contains(chat) &&
        !isBlocked(chat) &&
        !heldIds.contains(chat);
  }

  Stream<Map> _recapPages(String op, Map<String, Object?> args, bool Function() active, {String? chat}) async* {
    final epoch = accessEpoch;
    bool current() => active() && !_disposed && epoch == accessEpoch && state == InboxState.ready && (chat == null || recapAllowed(chat));
    var cursor = '';
    final seen = <String>{};
    do {
      if (!current() || !seen.add(cursor)) throw StateError('History unavailable');
      final r = await _ask(op, {...args, if (cursor.isNotEmpty) 'cursor': cursor});
      if (!current() || r is! Map) throw StateError('History unavailable');
      yield r;
      cursor = '${r['next'] ?? ''}';
      if (r['more'] == true && cursor.isEmpty) throw StateError('Incomplete history');
    } while (cursor.isNotEmpty);
  }

  /// Slack's joined channels, direct messages and group DMs per workspace.
  /// Discord lists private chats once per account and channels per server.
  Stream<InboxChat> recapDirectory(String? team, bool Function() active) async* {
    await for (final page in _recapPages('recap_chats', {'team': ?team}, active)) {
      for (final row in (page['chats'] as List).whereType<Map>()) {
        final chat = '${row['id'] ?? ''}';
        if (chat.isEmpty || _teamOf(chat) != team || !recapAllowed(chat) || row['member'] == false || row['archived'] == true) continue;
        yield _chatRow(chat, row.cast<String, Object?>());
      }
    }
  }

  Stream<(String, String)> recapRoots(String team, DateTime from, bool Function() active) async* {
    await for (final page in _recapPages('recap_roots', {'team': team, 'before_ts': from.millisecondsSinceEpoch}, active)) {
      for (final entry in (page['roots'] as Map).entries) {
        final chat = entry.key as String;
        if (_teamOf(chat) != team || !recapAllowed(chat)) continue;
        for (final root in (entry.value as List).whereType<String>()) {
          if (root.isNotEmpty) yield (chat, root);
        }
      }
    }
  }

  /// Always start at the newest page. A chat may have an older cache of
  /// twenty messages and no live connection during part of the week.
  Stream<InboxMessage> recapHistory(String chat, DateTime from, Set<String> roots, bool Function() active) async* {
    final epoch = accessEpoch;
    bool current() => active() && epoch == accessEpoch && recapAllowed(chat);
    final deleted = localList('deleted_msg_$chat');
    Iterable<InboxMessage> read(Map page) sync* {
      for (final row in (page['messages'] as List).whereType<Map>()) {
        final mid = '${row['id'] ?? ''}';
        if (mid.isEmpty || (row['chat'] != null && row['chat'] != chat) || deleted.contains(mid) || messageDeleted(chat, mid)) continue;
        yield _foundOf(chat, row);
      }
    }

    final cursors = <String>{};
    var before = '';
    while (current()) {
      if (!cursors.add(before)) throw StateError('Repeated history page');
      final page = await _ask('history', {'chat': chat, 'quiet': true, 'paged': true, if (before.isNotEmpty) 'before': before});
      if (!current() || page is! Map) throw StateError('History unavailable');
      final rows = read(page).toList();
      DateTime? oldest;
      String? cursor;
      for (final row in rows) {
        if (row.thread == null && (oldest == null || row.date.isBefore(oldest))) {
          oldest = row.date;
          cursor = row.id;
        }
        if (id == 'slack' && row.thread == null && (row.replyCount > 0 || row.lastReply != null) && row.lastReply?.isBefore(from) != true) {
          roots.add(row.id);
        }
        if (!row.date.isBefore(from)) yield row;
      }
      if (page['more'] != true || oldest?.isBefore(from) == true) break;
      before = '${page['before'] ?? cursor ?? ''}';
      if (before.isEmpty) throw StateError('Incomplete history');
    }
    if (id != 'slack') return;
    for (final root in roots) {
      if (!current()) return;
      await for (final page in _recapPages(
        'thread',
        {'to': chat, 'target': root, 'paged': true, 'around': (from.millisecondsSinceEpoch / 1000).toStringAsFixed(6)},
        current,
        chat: chat,
      )) {
        for (final m in read(page)) {
          if (m.thread == root && !m.date.isBefore(from)) yield m;
        }
      }
    }
  }
}
