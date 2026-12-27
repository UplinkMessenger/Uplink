import 'package:uplink_core/uplink_core.dart' as rust;

import 'package:flutter/foundation.dart';

import '../app_state.dart';

/// Groups of spaces in the Spaces tab, named by the person: each a heading the spaces under it can be folded away
/// beneath. Spaces in no group stand at the top, as before. A linked Discord server is a group of its own
/// (lib/voice/discord.dart),
/// not one of these.
///
/// Kept with the device's choices (`space_groups`): the groups in order, which space is in which (by its seed), and which
/// are folded. The account's devices have the same groups with the same spaces in them (lib/account/shared_parts.dart);
/// which are folded is each one's own.
@immutable
class SpaceGroup {
  const SpaceGroup(this.id, this.name);
  final String id;
  final String name;

  Map<String, String> toJson() => {'id': id, 'n': name};
}

/// This device's groups of spaces: makes, renames, deletes and folds them, puts spaces in them, and saves each change.
class SpaceGroups extends ChangeNotifier {
  SpaceGroups._();
  static final instance = SpaceGroups._();

  AppState? _app;
  List<SpaceGroup> _groups = const [];

  /// Which group each space is in: a space's seed to its group's id.
  final Map<String, String> _of = {};
  final Set<String> _folded = {};

  List<SpaceGroup> get groups => _groups;

  /// Which group each space filed in one is in, by its seed; and whether what was kept has been read ([start]).
  Map<String, String> get filed => Map.unmodifiable(_of);
  bool get started => _app != null;

  /// Whether what was kept could not be read as the app started, so that the groups there were are not here.
  bool unread = false;

  /// Takes the groups as the account's other devices have them (lib/account/shared_parts.dart); what is folded here
  /// stays folded.
  String _kept = '';

  /// Apply each edit immediately. A drag may use a newly created group's id in the same frame.
  String? _edit(String action, {String id = '', String name = '', String? folder, List<SpaceGroup> groups = const [], Map<String, String> of = const {}}) {
    final next = rust.spaceFolders(
      kept: _kept,
      action: action,
      id: id,
      name: name,
      folder: folder,
      groups: [for (final g in groups) (id: g.id, name: g.name)],
      filed: [for (final e in of.entries) (seed: e.key, folder: e.value)],
    );
    if (action != 'begin' && next.kept == _kept) return next.created;
    _kept = next.kept;
    if (action == 'begin') unread = next.unread;
    _groups = [for (final g in next.groups) SpaceGroup(g.id, g.name)];
    _of
      ..clear()
      ..addEntries(next.filed.map((e) => MapEntry(e.seed, e.folder)));
    _folded
      ..clear()
      ..addAll(next.folded);
    if (action != 'begin') _app?.set('space_groups', _kept);
    notifyListeners();
    return next.created;
  }

  void take(List<SpaceGroup> groups, Map<String, String> of) => _edit('take', groups: groups, of: of);
  void start(AppState app) {
    if (_app != null) return;
    _app = app;
    _kept = app.choice('space_groups', '{}');
    _edit('begin');
  }

  @visibleForTesting
  void reset() {
    _app = null;
    unread = false;
    _kept = '';
    _groups = const [];
    _of.clear();
    _folded.clear();
  }

  String? groupOf(String seed) => _of[seed];
  SpaceGroup? byId(String id) => _groups.where((g) => g.id == id).firstOrNull;
  String make(String name) => _edit('make', name: name)!;
  void rename(String id, String name) => _edit('rename', id: id, name: name);
  void delete(String id) => _edit('delete', id: id);
  void move(String seed, String? groupId) => _edit('file', id: seed, folder: groupId);
  bool folded(String id) => _folded.contains(id);
  void fold(String id, bool on) => _edit(on ? 'fold' : 'unfold', id: id);
}
