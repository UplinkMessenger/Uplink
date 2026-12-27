// Groups of workspace channels (Slack, Discord) a person makes for themselves, with notes, tasks and a quiet switch.
// Kept on this device only. Drawn by lib/ui/workspace/workspace_collections.dart.
import 'package:uplink_core/uplink_core.dart' as core;

import '../app_state.dart';
import '../inbox/inbox.dart';
import 'pack/pack_plugin.dart';
import 'registry.dart';
import 'workspace_access.dart';

Iterable<PackPlugin> spacePacks(AppState app) {
  final registry = PluginRegistry.instance;
  final packs = registry.plugins.whereType<PackPlugin>().toList();
  final store = AppStore(app);
  final indexes = core.workspaceForms([
    for (final p in packs) (form: p.pack.spaces.isNotEmpty, paused: p.paused, enabled: registry.isOn(p, store)),
  ]);
  return indexes.map((i) => packs[i]);
}

/// Local host state, never part of a plugin's synced preferences. Channel
/// handles hash the full provider, member, workspace and conversation tuple.
class WorkspaceCollection {
  WorkspaceCollection(this.name);
  String name;
  int colour = 0;
  String icon = '◆';
  bool quiet = false;
  final channels = <String>{}, pins = <String>{};
  final notes = <String>[];
  final tasks = <(String, bool)>[];

  core.WorkspaceCollection get record => (
    name: name, colour: colour, icon: icon, quiet: quiet, channels: channels.toList(), pins: pins.toList(),
    notes: notes, tasks: [for (final task in tasks) (title: task.$1, done: task.$2)],
  );
  WorkspaceCollection._read(core.WorkspaceCollection data)
      : name = data.name, colour = data.colour, icon = data.icon, quiet = data.quiet {
    channels.addAll(data.channels);
    pins.addAll(data.pins);
    notes.addAll(data.notes);
    tasks.addAll(data.tasks.map((task) => (task.title, task.done)));
  }
  static String key(PackPlugin p) => core.workspaceLocalKey(p.source.name, p.id);
  static List<WorkspaceCollection> read(AppState app, PackPlugin p) =>
      core.workspaceCollections(app.choice(key(p), '[]')).map(WorkspaceCollection._read).toList();
  static String serialize(List<WorkspaceCollection> spaces) =>
      core.workspaceSerialize([for (final s in spaces) s.record]);
}

/// Only user-selected channels are silenced. A quiet space wins on overlap.
bool spaceQuiet(AppState app, InboxNetwork n, String chat) {
  if (!core.workspaceCollectionSources(n.id, true)) return false;
  final ref = WorkspaceRef.capture(n, chat);
  if (ref == null) return false;
  final packs = spacePacks(app).toList();
  final sources = core.pluginQuietSources([for (final p in packs) p.pack.spaces.toList()]);
  return core.pluginSpaceQuiet(ref.handle, [
    for (final i in sources) app.choice(WorkspaceCollection.key(packs[i]), '[]'),
  ]);
}
