part of 'account_helper.dart';

/// Read a snapshot without changing the sidebar, read marks or the chat's
/// ordinary scroll cursor. Refuse late results after a sign-out or access change.
extension RecapHistory on AccountHelper {
  bool recapAllowed(String chat) {
    final team = _teamOf(chat), channel = _joined[chat];
    return !isDisposed &&
        state == InboxState.ready &&
        !accessRevoked(chat) &&
        (team == null || (synced(team) && _workspaces[team]?.connected == true)) &&
        channel?.member != false &&
        channel?.archived != true &&
        !localList('deleted').contains(chat) &&
        !localList('archived').contains(chat) &&
        !isBlocked(chat) &&
        !heldIds.contains(chat);
  }

  Stream<Map> _recapPages(String op, Map<String, Object?> args, bool Function() active, {String? chat}) async* {
    final epoch = accessEpoch;
    bool current() => active() && !isDisposed && epoch == accessEpoch && state == InboxState.ready && (chat == null || recapAllowed(chat));
    var cursor = '';
    final seen = <String>{};
    do {
      if (!current() || !seen.add(cursor)) throw StateError('History unavailable');
      final r = await ask(op, {...args, if (cursor.isNotEmpty) 'cursor': cursor});
      if (!current() || r is! Map) throw StateError('History unavailable');
      yield r;
      cursor = '${r['next'] ?? ''}';
      if (!linkedMore(next: cursor, more: r['more'] == true, repeated: cursor.isNotEmpty && seen.contains(cursor))) {
        throw StateError(cursor.isNotEmpty ? 'History unavailable' : 'Incomplete history');
      }
    } while (cursor.isNotEmpty);
  }

  /// Slack's joined channels, direct messages and group DMs per workspace.
  /// Discord lists private chats once per account and channels per server.
  Stream<InboxChat> recapDirectory(String? team, bool Function() active) async* {
    await for (final page in _recapPages('recap_chats', {'team': ?team}, active)) {
      final rows = [
        for (final row in (page['chats'] as List).whereType<Map>())
          if ('${row['id'] ?? ''}' case final chat when chat.isNotEmpty && _teamOf(chat) == team && recapAllowed(chat))
            if (row['member'] != false && row['archived'] != true) row,
      ];
      for (final row in await core.linkedDrawChats(there!, jsonEncode(rows))) {
        if (recapAllowed(row.id)) yield chatOf(row);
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
    Future<List<InboxMessage>> read(Map page) async {
      final rows = [
        for (final row in (page['messages'] as List).whereType<Map>())
          if ('${row['id'] ?? ''}' case final mid when mid.isNotEmpty && !deleted.contains(mid) && !messageDeleted(chat, mid))
            if (row['chat'] == null || row['chat'] == chat) row,
      ];
      final drawn = await core.linkedDraw(network: there!, chat: chat, messages: jsonEncode(rows));
      if (!current()) throw StateError('History unavailable');
      return [for (final m in drawn) messageOf(chat, m)];
    }

    final cursors = <String>{};
    var before = '';
    while (current()) {
      if (!cursors.add(before)) throw StateError('Repeated history page');
      final page = await ask('history', {'chat': chat, 'quiet': true, 'paged': true, if (before.isNotEmpty) 'before': before});
      if (!current() || page is! Map) throw StateError('History unavailable');
      final rows = await read(page);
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
      if (!linkedMore(next: before, more: true, repeated: cursors.contains(before))) {
        throw StateError(before.isEmpty ? 'Incomplete history' : 'Repeated history page');
      }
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
        for (final m in await read(page)) {
          if (m.thread == root && !m.date.isBefore(from)) yield m;
        }
      }
    }
  }
}
