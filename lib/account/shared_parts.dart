/// Storage and effect adapters for the parts that the account shares between devices.
/// The core owns their on-disk keys, validation and wire format.
library;

import 'dart:async';
import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' as core;

import '../app/keys.dart';
import '../app_state.dart';
import '../appearance/custom_theme.dart';
import '../inbox/inbox.dart';
import '../inbox/workspace_layout.dart';
import '../inbox/workspaces.dart';
import '../me/me.dart';
import '../topics/followed_topics.dart';
import '../voice/channels.dart';
import '../voice/voice.dart';
import '../voice/space_groups.dart';
import 'shared_choices.dart';

List<SharedPart> sharedParts(AppState app) => [
  SpaceGroupsPart(SpaceGroups.instance),
  AudiencePart(app),
  ListsKeyPart(Me.instance),
  BlockedNamesPart(app),
  WorkspacesPart(app, 'off', (w, id, on) => w.setSynced(id, on)),
  WorkspacesPart(app, 'hidden', (w, id, on) => w.setHidden(id, on)),
  SharedNames(
    'archived_spaces',
    names: () => Voice.instance.archivedSeeds,
    put: Voice.instance.archiveSeed,
    isReady: () => Voice.instance.started,
    isDamaged: () => Voice.instance.unread.contains('voice_archived'),
  ),
  SharedNames(
    'silenced',
    names: () => Voice.instance.silencedIds,
    put: Voice.instance.setSilenced,
    isReady: () => Voice.instance.started,
    isDamaged: () => Voice.instance.unread.contains('voice_people'),
  ),
];

List<SharedPart> sharedLook(AppState app) => [
  _StoredPart('look', app),
  _StoredPart('css', app),
  SharedNames(
    'themes',
    names: () => [for (final t in CustomTheme.saved(app)) t.code],
    put: (code, on) => CustomTheme.keepSaved(app, code, on),
    isDamaged: () => core.partSavedDamaged(app.choice(CustomTheme.savedPref, '')),
  ),
  _StoredPart('set', app),
  _StoredPart('keys', app, after: Keys.instance.reread),
  _StoredPart('front', app),
  _StoredPart('channels', app, changed: (key) => WorkspaceLayouts.of(app).reread(key)),
  AssistantReadPart(app),
  ShopSavedPart(app),
  BookmarksPart(app),
  FollowedTopicsPart(app),
];

List<SharedPart> sharedPeople() => [SpacesPart(Voice.instance)];

/// Only the store entries named by the core cross the binding. A missing entry and a choice of '' differ.
class _StoredPart extends SharedPart {
  const _StoredPart(this.id, this.app, {this.after, this.changed});
  @override
  final String id;
  final AppState app;
  final void Function()? after;
  final void Function(String)? changed;
  String get owner => '';
  core.PartStore get _spec => core.partStore(id, owner);
  @override
  Iterable<String>? get covers => _spec.covers;
  @override
  Iterable<String> get keptUnder => _spec.quiet;
  @override
  bool get ready => _spec.ready;
  String get _kept {
    final spec = _spec, missing = core.partMissing(const []);
    return jsonEncode({
      for (final key in spec.keys)
        if (app.choice(key, missing) case final value when value != missing) key: value,
      if (spec.prefixes.isNotEmpty)
        for (final key in core.partKeys(id, [for (final prefix in spec.prefixes) ...app.withPrefix(prefix).keys])) key: app.choice(key, ''),
    });
  }

  @override
  core.PartSnapshot get snapshot => core.partRead(id, _kept);
  @override
  bool get damaged => snapshot.damaged;
  @override
  Map<String, Object?> read() => jsonDecode(snapshot.lines) as Map<String, Object?>;
  @override
  void apply(Map<String, Object?> lines) {
    final updates = core.partApply(part: id, kept: _kept, lines: jsonEncode(lines));
    for (final step in updates) {
      put(step);
      changed?.call(step.key);
    }
    if (updates.isNotEmpty) after?.call();
  }

  void put(core.PartWrite step) => app.set(step.key, step.value);
}

class WorkspacesPart extends _StoredPart {
  const WorkspacesPart(AppState app, String what, this._put) : super('workspaces_$what', app);
  final void Function(InboxWorkspaces network, String workspace, bool on) _put;
  @override
  void put(core.PartWrite step) {
    final n = Inbox.instance.networks.where((n) => n.id == step.network).firstOrNull;
    final w = n == null ? null : workspacesOf(n);
    if (w != null) _put(w, step.workspace!, step.active);
    // An unloaded network will read the same choice on its next start.
    if (core.partWorkspaceNeeded(app.choice(step.key, ''), step)) super.put(step);
  }
}

class BlockedNamesPart extends _StoredPart {
  const BlockedNamesPart(AppState app) : super('blocked_names', app);
}

class AssistantReadPart extends _StoredPart {
  const AssistantReadPart(AppState app) : super('assistant_read', app);
}

class ShopSavedPart extends _StoredPart {
  const ShopSavedPart(AppState app) : super('shop_saved', app);
  @override
  String get owner => Me.instance.username ?? '';
  @override
  String get _kept {
    final key = _spec.keys.single;
    return jsonEncode({key: app.choice(key, '')});
  }
}

class BookmarksPart extends _StoredPart {
  const BookmarksPart(AppState app) : super('bookmarks', app);
}

abstract class _LivePart extends SharedPart {
  const _LivePart(this.id);
  @override
  final String id;
  Object get local;
  @override
  core.PartSnapshot get snapshot => (lines: core.partLines(id, jsonEncode(local)), damaged: damaged);
  @override
  Map<String, Object?> read() => jsonDecode(snapshot.lines) as Map<String, Object?>;
  Map<String, dynamic> take(Map<String, Object?> lines, [Object? here]) =>
      jsonDecode(core.partTake(part: id, incoming: jsonEncode(lines), local: jsonEncode(here))) as Map<String, dynamic>;
}

class FollowedTopicsPart extends _LivePart {
  const FollowedTopicsPart(this._app) : super('topics');
  final AppState _app;
  @override
  bool get ready => core.partTopicsReady(FollowedTopics.owner, FollowedTopics(_app).readable);
  @override
  Object get local => FollowedTopics(_app).all;
  @override
  void apply(Map<String, Object?> lines) {
    final next = take(lines);
    final gone = (next['gone'] as List).cast<String>();
    FollowedTopics(_app).take(
      {for (final e in (next['refs'] as Map).entries) e.key as String: (e.value as List).map(TopicRef.from).toList()},
      (next['suggest'] as Map).cast(),
      (name, ref) => core.partGone(gone: gone, name: name, id: ref.id),
    );
  }
}

class AudiencePart extends _LivePart {
  const AudiencePart(this._app) : super('audience');
  final AppState _app;
  @override
  Iterable<String>? get covers => core.partStore(id, '').covers;
  @override
  Object get local => {
    'chosen': Me.instance.listedChosen,
    'listed': Me.instance.listed,
    'raw': _app.choice('me_presence', ''),
    'presence': Me.instance.presenceMode,
    'modes': Me.presenceModes,
  };
  @override
  void apply(Map<String, Object?> lines) {
    final next = take(lines, local);
    if (next['listed'] case final bool on) Me.instance.takeListed(on);
    if (next['presence'] case final String mode) Me.instance.setPresenceMode(mode);
  }
}

class ListsKeyPart extends _LivePart {
  const ListsKeyPart(this._me) : super('lists');
  final Me _me;
  @override
  Object get local => _me.goodListsKey;
  @override
  void apply(Map<String, Object?> lines) {
    if (take(lines)['key'] case final String key) unawaited(_me.takeListsKey(key));
  }
}

class SpacesPart extends _LivePart {
  const SpacesPart(this._voice) : super('spaces_own');
  final Voice _voice;
  @override
  bool get ready => _voice.started;
  @override
  Object get local => {
    'said': _voice.standings.said,
    'own': [
      for (final c in _voice.own) {'seed': c.seed, 'at': _voice.cameAt(c.seed), 'c': c.toJson(), 'group': c.group, 'circle': c.circle},
    ],
  };
  @override
  void apply(Map<String, Object?> lines) {
    final next = take(lines);
    unawaited(
      _voice.takeStandings(left: (next['left'] as Map).cast(), held: [for (final held in next['held'] as List) (space: VoiceChannel.fromJson(held['c'])!, at: held['at'] as int)]),
    );
  }
}

class SpaceGroupsPart extends _LivePart {
  const SpaceGroupsPart(this._groups) : super('spaces');
  final SpaceGroups _groups;
  @override
  bool get ready => _groups.started;
  @override
  bool get damaged => _groups.unread;
  @override
  Object get local => {
    'groups': [
      for (final g in _groups.groups) {'id': g.id, 'name': g.name},
    ],
    'filed': _groups.filed,
  };
  @override
  void apply(Map<String, Object?> lines) {
    final next = take(lines);
    _groups.take([for (final g in next['groups'] as List) SpaceGroup(g['id'] as String, g['name'] as String)], (next['filed'] as Map).cast());
  }
}
