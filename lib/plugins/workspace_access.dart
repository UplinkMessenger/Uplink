/// Host-owned workspace objects. A pack receives neither message content nor
/// provider handles. The UI gives it one revocable, single-use draft operation.
library;

import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' as core;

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
  factory WorkspaceRef._from(core.WorkspaceAddress a) => WorkspaceRef._(a.provider, a.account, a.team, a.chat, a.parent, a.root, a.message);
  core.WorkspaceAddress get _address => (provider: provider, account: account, team: team, chat: chat, parent: parent, root: root, message: message);
  String get handle => core.workspaceHandle(_address);

  static core.WorkspaceAccess? _access(InboxNetwork n, String chat) {
    final w = workspacesOf(n);
    final team = w?.workspaceOf(chat);
    if (w == null || team == null) return null;
    final ch = w.channelOf(chat);
    return (
      provider: team.network, account: team.me, team: team.id, chat: ch?.chatId ?? '', parent: ch?.parent ?? '',
      synced: w.synced(team.id), hidden: w.hidden(team.id), ready: n.state == InboxState.ready,
      connected: team.connected, member: ch?.member ?? false, thread: ch?.thread ?? false,
      threads: n.threadsIn(chat), muted: team.mutedNow, channelMuted: ch?.muted ?? false,
      archived: ch?.archived ?? false, canSend: ch?.canSend ?? false, slowmode: ch?.slowmode ?? 0,
    );
  }

  static WorkspaceRef? capture(InboxNetwork n, String chat, {String? root, InboxMessage? message}) {
    final state = _access(n, chat);
    if (state == null) return null;
    final address = core.workspaceCapture(state: state, network: n.id, chat: chat, root: root ?? message?.thread ?? '',
      message: message?.id ?? '', sending: message?.state == 'sending');
    return address == null ? null : WorkspaceRef._from(address);
  }

  WorkspaceResult check(InboxNetwork n, WorkspaceEffect effect, {DateTime? now}) {
    final state = _access(n, chat);
    if (state == null || n.id != provider) return WorkspaceResult.denied;
    var rootPresent = false;
    InboxMessage? selected;
    int? latestMine;
    for (final item in n.messagesOf(chat)) {
      if (item.id == root) rootPresent = true;
      if (item.id == message) selected = item;
      if (item.mine && (latestMine == null || item.date.millisecondsSinceEpoch > latestMine)) {
        latestMine = item.date.millisecondsSinceEpoch;
      }
    }
    final result = core.workspaceCheck(
      address: _address, effect: core.WorkspaceEffect.values.byName(effect.name), state: state,
      found: (rootPresent: rootPresent, messageRoot: selected == null ? null : selected.thread ?? '',
        sending: selected?.state == 'sending', latestMine: latestMine),
      now: (now ?? DateTime.now()).millisecondsSinceEpoch,
    );
    return WorkspaceResult.values.byName(result.name);
  }
}

class WorkspaceGrant {
  WorkspaceGrant({required this.plugin, required this.target, required this.effect, required this.active, DateTime? now})
    : _issued = now ?? DateTime.now();
  final String plugin;
  final WorkspaceRef target;
  final WorkspaceEffect effect;
  final DateTime _issued;
  DateTime get expires => _issued.add(const Duration(minutes: 15));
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
    final permitted = core.workspacePermit(
      plugin: plugin, address: target._address, effect: core.WorkspaceEffect.values.byName(effect.name),
      issued: _issued.millisecondsSinceEpoch, caller: caller, destination: destination._address,
      operation: core.WorkspaceEffect.values.byName(operation.name), now: (now ?? DateTime.now()).millisecondsSinceEpoch,
      active: !_spent && active(),
    );
    if (!permitted) return WorkspaceResult.denied;
    final result = target.check(n, effect, now: now);
    if (result != WorkspaceResult.completed) return result;
    _spent = true;
    return apply() ? WorkspaceResult.completed : WorkspaceResult.cancelled;
  }
}

class SavedSource {
  SavedSource(this.plugin, this.ref, this.label, this.expires, this.change);
  final String plugin;
  final WorkspaceRef ref;
  final String label;
  final DateTime expires;
  SelectedChange change;
  bool get watching => change != SelectedChange.saved && change != SelectedChange.deleted;
}

/// Lives inside this provider's existing local cache. No content or access
/// grants are stored. Clearing a session clears its references as well.
class WorkspaceVault {
  WorkspaceVault(this.changed, {DateTime Function()? clock}) : _now = clock ?? DateTime.now;
  final void Function() changed;
  final DateTime Function() _now;
  static const limit = 50;
  static const personal = 'uplink.saved';
  String? _provider;
  String _saved = '[]';
  bool get isEmpty => _saved == '[]';

  /// Keep the chats of current sources open in the linked account's message feed.
  Set<String> get chats => {for (final item in _project(core.WorkspaceUpdate.list).items) item.address.chat};

  // Preserve the identity of cards already on screen while applying a helper event.
  final _cards = <(String, String, int), SavedSource>{};
  SavedSource _card(core.WorkspaceSource source) {
    final key = (source.plugin, source.handle, source.expires);
    final card = _cards.putIfAbsent(key, () => SavedSource(
      source.plugin, WorkspaceRef._from(source.address), source.label,
      DateTime.fromMillisecondsSinceEpoch(source.expires), SelectedChange.values.byName(source.change.name),
    ));
    card.change = SelectedChange.values.byName(source.change.name);
    return card;
  }

  core.WorkspaceProjection _project(core.WorkspaceUpdate update, {
    String? plugin, String? account, String? team, String? chat, String? message, String? handle,
    WorkspaceRef? address, String? label, bool follow = false, bool allowed = false,
    SelectedChange? change, Object? revision,
  }) {
    final next = core.workspaceProjection(
      provider: _provider ?? '', saved: _saved, now: _now().millisecondsSinceEpoch, update: update,
      plugin: plugin, account: account, team: team, chat: chat, message: message, handle: handle,
      address: address?._address, label: label, follow: follow, allowed: allowed,
      change: change == null ? null : core.WorkspaceChange.values.byName(change.name),
      revision: revision == null ? null : jsonEncode(revision),
    );
    final dirty = _saved != next.kept;
    _saved = next.kept;
    if (update != core.WorkspaceUpdate.list) {
      final keys = <(String, String, int)>{};
      for (final source in next.items) {
        keys.add((source.plugin, source.handle, source.expires));
        _card(source);
      }
      _cards.removeWhere((key, _) => !keys.contains(key));
      if (dirty && update != core.WorkspaceUpdate.restore && update != core.WorkspaceUpdate.gap) changed();
    }
    return next;
  }

  List<SavedSource> _read(String provider, String account, String team, String? plugin) {
    if (_provider != provider) return const [];
    final next = _project(core.WorkspaceUpdate.list, account: account, team: team, plugin: plugin);
    return List.unmodifiable(next.items.map(_card));
  }

  List<SavedSource> list(String plugin, String provider, String account, String team) => _read(provider, account, team, plugin);
  List<SavedSource> forOwner(String provider, String account, String team) => _read(provider, account, team, null);

  WorkspaceResult save(String plugin, WorkspaceRef ref, String label, {bool watch = false}) {
    _provider ??= ref.provider;
    final saved = _project(core.WorkspaceUpdate.save, plugin: plugin, address: ref, label: label, follow: watch);
    return WorkspaceResult.values.byName(saved.result.name);
  }

  void remove(SavedSource item) {
    if (!_cards.containsValue(item)) return;
    _project(core.WorkspaceUpdate.purge, plugin: item.plugin, handle: item.ref.handle);
  }

  void purge({String? team, String? chat, String? plugin}) {
    _project(core.WorkspaceUpdate.purge, team: team, chat: chat, plugin: plugin);
  }

  void observe(String chat, String message, {
    required String account, required String team, required bool allowed,
    bool deleted = false, SelectedChange change = SelectedChange.edited, Object? revision,
  }) {
    _project(core.WorkspaceUpdate.observe, chat: chat, message: message, account: account, team: team,
      allowed: allowed, change: deleted ? SelectedChange.deleted : change, revision: revision);
  }

  void gap([String? team]) {
    _project(core.WorkspaceUpdate.gap, team: team);
  }

  List<Map<String, Object>> encode() {
    _project(core.WorkspaceUpdate.list);
    return [for (final data in jsonDecode(_saved) as List) Map<String, Object>.from(data)];
  }

  void restore(Object? raw, String provider) {
    _cards.clear();
    _provider = provider;
    _saved = raw is List ? jsonEncode(raw) : '[]';
    _project(core.WorkspaceUpdate.restore);
  }
}
