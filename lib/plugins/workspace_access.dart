/// Host-owned workspace objects. A pack receives neither message content nor
/// provider handles. The UI gives it one revocable, single-use draft operation.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../inbox/inbox.dart';
import '../inbox/workspaces.dart';

enum WorkspaceResult { completed, denied, stale, unavailable, full, cancelled }

enum WorkspaceEffect { openSource, save, follow, draft }

enum SelectedChange { saved, following, edited, reaction, reply, deleted, gap }

/// Available only on workspace action hosts. IDs are opaque and cannot
/// address the phone's numeric message API. Collections are private to the
/// calling tool, current signed-in member and workspace.
typedef WorkspaceItem = ({String handle, String label, SelectedChange change});

abstract interface class WorkspaceActions {
  String? get selectedHandle;
  List<WorkspaceItem> get savedSources;
  Future<WorkspaceResult> saveSelected(String label, {bool follow = false});
  Future<WorkspaceResult> openSource(String handle);
  WorkspaceResult removeSource(String handle);
  Future<WorkspaceResult> previewDraft(String text);
}

/// Typed stable IDs. Never resolve by position, title, URL or inbox row hash.
final class WorkspaceRef {
  const WorkspaceRef._(this.provider, this.account, this.team, this.chat, this.parent, this.root, this.message);
  final String provider, account, team, chat, parent, root, message;
  List<String> get _parts => [provider, account, team, chat, parent, root, message];
  String get handle => sha256.convert(utf8.encode(jsonEncode(_parts))).toString();

  static WorkspaceRef? capture(InboxNetwork n, String chat, {String? root, InboxMessage? message}) {
    final w = workspacesOf(n);
    final team = w?.workspaceOf(chat);
    final channel = w?.channelOf(chat);
    if (w == null ||
        team == null ||
        team.me.isEmpty ||
        team.network != n.id ||
        channel == null ||
        channel.chatId != chat ||
        !channel.member ||
        !w.synced(team.id) ||
        w.hidden(team.id) ||
        (channel.thread && channel.parent.isEmpty) ||
        message?.state == 'sending') {
      return null;
    }
    final thread = root ?? message?.thread ?? '';
    if (thread.isNotEmpty && !n.threadsIn(chat)) return null;
    return WorkspaceRef._(n.id, team.me, team.id, chat, channel.parent, thread, message?.id ?? '');
  }

  WorkspaceResult check(InboxNetwork n, WorkspaceEffect effect, {DateTime? now}) {
    if (n.id != provider) return WorkspaceResult.denied;
    final w = workspacesOf(n);
    final ws = w?.workspaceOf(chat);
    if (w == null || ws == null || ws.id != team || ws.me != account || !w.synced(team) || w.hidden(team)) {
      return WorkspaceResult.denied;
    }
    if (n.state != InboxState.ready || !ws.connected) return WorkspaceResult.unavailable;
    final channel = w.channelOf(chat);
    if (channel == null || channel.chatId != chat || !channel.member || channel.parent != parent) return WorkspaceResult.denied;
    if (effect == WorkspaceEffect.follow && (ws.mutedNow || channel.muted)) return WorkspaceResult.denied;
    if (effect == WorkspaceEffect.draft && (!channel.canSend || channel.archived)) return WorkspaceResult.denied;
    final messages = n.messagesOf(chat);
    if (root.isNotEmpty && (!n.threadsIn(chat) || !messages.any((m) => m.id == root))) return WorkspaceResult.stale;
    if (message.isNotEmpty && !messages.any((m) => m.id == message && (m.thread ?? '') == root && m.state != 'sending')) {
      return WorkspaceResult.stale;
    }
    if (effect == WorkspaceEffect.draft && channel.slowmode > 0) {
      final cutoff = (now ?? DateTime.now()).subtract(Duration(seconds: channel.slowmode));
      if (messages.any((m) => m.mine && m.date.isAfter(cutoff))) return WorkspaceResult.unavailable;
    }
    return WorkspaceResult.completed;
  }
}

class WorkspaceGrant {
  WorkspaceGrant({required this.plugin, required this.target, required this.effect, required this.active, DateTime? now})
    : expires = (now ?? DateTime.now()).add(const Duration(minutes: 15));
  final String plugin;
  final WorkspaceRef target;
  final WorkspaceEffect effect;
  final DateTime expires;
  final bool Function() active;
  bool _spent = false;
  void revoke() => _spent = true;

  /// Resolve and apply in one synchronous turn, after the user's final tap.
  WorkspaceResult use(
    InboxNetwork n,
    String caller,
    WorkspaceEffect operation,
    WorkspaceRef destination,
    bool Function() apply, {
    DateTime? now,
  }) {
    if (_spent ||
        caller != plugin ||
        operation != effect ||
        !active() ||
        target.handle != destination.handle ||
        !(now ?? DateTime.now()).isBefore(expires)) {
      return WorkspaceResult.denied;
    }
    final result = target.check(n, effect, now: now);
    if (result != WorkspaceResult.completed) return result;
    _spent = true;
    return apply() ? WorkspaceResult.completed : WorkspaceResult.cancelled;
  }
}

class SavedSource {
  SavedSource(this.plugin, this.ref, this.label, this.expires, this.change, this._seen);
  final String plugin;
  final WorkspaceRef ref;
  final String label;
  final DateTime expires;
  SelectedChange change;
  final List<String> _seen;
  bool get watching => change != SelectedChange.saved && change != SelectedChange.deleted;
  Map<String, Object> _json() => {
    'plugin': plugin,
    'ref': ref._parts,
    'label': label,
    'expires': expires.millisecondsSinceEpoch,
    'change': change.name,
    'seen': _seen,
  };
}

/// Lives inside this provider's existing local cache. No content or access
/// grants are stored. Clearing a session clears its references as well.
class WorkspaceVault {
  WorkspaceVault(this.changed, {DateTime Function()? clock}) : _now = clock ?? DateTime.now;
  final void Function() changed;
  final DateTime Function() _now;
  static const limit = 50;
  static const personal = 'uplink.saved';
  final _items = <SavedSource>[];
  bool get isEmpty => _items.isEmpty;

  /// The chats that what is saved is in.
  Set<String> get chats => {for (final it in _items) it.ref.chat};
  void _expire() => _items.removeWhere((i) => !i.expires.isAfter(_now()));
  List<SavedSource> list(String plugin, String provider, String account, String team) {
    _expire();
    return List.unmodifiable(
      _items.where((i) => i.plugin == plugin && i.ref.provider == provider && i.ref.account == account && i.ref.team == team),
    );
  }

  /// For the person's management page only. Plugin hosts always call list
  /// with the authenticated tool's own ID.
  List<SavedSource> forOwner(String provider, String account, String team) {
    _expire();
    return List.unmodifiable(_items.where((i) => i.ref.provider == provider && i.ref.account == account && i.ref.team == team));
  }

  WorkspaceResult save(String plugin, WorkspaceRef ref, String label, {bool watch = false}) {
    _expire();
    if (label.trim().isEmpty || label.length > 80 || ref.message.isEmpty) return WorkspaceResult.denied;
    final group = _items.where((i) => i.plugin == plugin && i.ref.account == ref.account && i.ref.provider == ref.provider);
    final old = group.where((i) => i.ref.handle == ref.handle).firstOrNull;
    if (old != null) {
      if (old.change == SelectedChange.deleted) return WorkspaceResult.stale;
      _items.remove(old);
    } else if (group.length >= limit) {
      return WorkspaceResult.full;
    }
    _items.insert(
      0,
      SavedSource(
        plugin,
        ref,
        label.trim(),
        _now().add(const Duration(days: 90)),
        watch ? SelectedChange.following : SelectedChange.saved,
        [],
      ),
    );
    changed();
    return WorkspaceResult.completed;
  }

  void remove(SavedSource item) {
    if (_items.remove(item)) changed();
  }

  void purge({String? team, String? chat, String? plugin}) {
    final size = _items.length;
    _items.removeWhere(
      (i) => (team == null || team == i.ref.team) && (chat == null || chat == i.ref.chat) && (plugin == null || plugin == i.plugin),
    );
    if (_items.length != size) changed();
  }

  /// Events are obtained from the existing helper stream, never a new
  /// subscription. Edits signal change only. A deletion is terminal.
  void observe(
    String chat,
    String message, {
    required String account,
    required String team,
    required bool allowed,
    bool deleted = false,
    SelectedChange change = SelectedChange.edited,
    Object? revision,
  }) {
    _expire();
    for (final item in _items) {
      final ref = item.ref;
      if (ref.chat != chat ||
          ref.message != message ||
          ref.account != account ||
          ref.team != team ||
          item.change == SelectedChange.deleted) {
        continue;
      }
      if (deleted) {
        item.change = SelectedChange.deleted;
        item._seen.clear();
      } else if (!item.watching) {
        continue;
      } else if (!allowed || revision == null) {
        if (item.change == SelectedChange.gap) continue;
        item.change = SelectedChange.gap;
      } else {
        final sig = sha256.convert(utf8.encode(jsonEncode(revision))).toString();
        if (item._seen.contains(sig)) continue;
        item._seen.add(sig);
        if (item._seen.length > 8) item._seen.removeAt(0);
        item.change = change;
      }
      changed();
    }
  }

  void gap([String? team]) {
    for (final i in _items) {
      if (i.watching && (team == null || i.ref.team == team)) i.change = SelectedChange.gap;
    }
  }

  List<Map<String, Object>> encode() {
    _expire();
    return [for (final item in _items) item._json()];
  }

  void restore(Object? raw, String provider) {
    _items.clear();
    if (raw is! List) return;
    for (final data in raw) {
      try {
        final p = List<String>.from(data['ref'] as List);
        if (p.length != 7 || p.first != provider || p[1].isEmpty || p.last.isEmpty) continue;
        final ref = WorkspaceRef._(p[0], p[1], p[2], p[3], p[4], p[5], p[6]);
        final item = SavedSource(
          data['plugin'],
          ref,
          data['label'],
          DateTime.fromMillisecondsSinceEpoch(data['expires']),
          SelectedChange.values.byName(data['change']),
          List<String>.from(data['seen'] as List),
        );
        if (item.label.length > 80 || item._seen.length > 8 || !item.expires.isAfter(_now())) continue;
        if (_items.where((i) => i.plugin == item.plugin && i.ref.account == ref.account).length >= limit) continue;
        if (item.watching) item.change = SelectedChange.gap;
        _items.add(item);
      } catch (_) {
        // One malformed entry does not prevent loading the inbox.
      }
    }
  }
}
