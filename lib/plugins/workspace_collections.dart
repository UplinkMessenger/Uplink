// Groups of workspace channels (Slack, Discord) a person makes for themselves, with notes, tasks and a quiet switch.
// Kept on this device only. Drawn by lib/ui/workspace/workspace_collections.dart.
import 'dart:convert';

import '../app_state.dart';
import '../inbox/inbox.dart';
import 'pack/pack_plugin.dart';
import 'registry.dart';
import 'workspace_access.dart';

Iterable<PackPlugin> spacePacks(AppState app) {
  final registry = PluginRegistry.instance;
  return registry.plugins.whereType<PackPlugin>().where(
    (p) =>
        p.pack.spaces.isNotEmpty &&
        !p.paused &&
        registry.isOn(p, AppStore(app)),
  );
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

  Map<String, Object> encode() => {
    'name': name,
    'colour': colour,
    'icon': icon,
    'quiet': quiet,
    'channels': channels.toList(),
    'pins': pins.toList(),
    'notes': notes,
    'tasks': [
      for (final task in tasks) [task.$1, task.$2],
    ],
  };
  WorkspaceCollection.decode(Map data)
    : name = data['name'],
      colour = data['colour'],
      icon = data['icon'],
      quiet = data['quiet'] {
    channels.addAll(List<String>.from(data['channels']));
    pins.addAll(List<String>.from(data['pins']));
    notes.addAll(List<String>.from(data['notes']));
    for (final task in data['tasks']) {
      tasks.add((task[0], task[1]));
    }
  }
  static String key(PackPlugin p) => 'local_spaces_${p.source.name}_${p.id}';
  static List<WorkspaceCollection> read(AppState app, PackPlugin p) {
    final items = <WorkspaceCollection>[];
    try {
      for (final value in jsonDecode(app.choice(key(p), '[]')) as List) {
        try {
          items.add(WorkspaceCollection.decode(value));
        } catch (_) {
          continue;
        }
      }
    } catch (_) {
      return [];
    }
    return items;
  }

  static String serialize(List<WorkspaceCollection> spaces) =>
      jsonEncode([for (final s in spaces) s.encode()]);
}

/// Only user-selected channels are silenced. A quiet space wins on overlap.
bool spaceQuiet(AppState app, InboxNetwork n, String chat) {
  if (n.id != 'discord' && n.id != 'slack') return false;
  final ref = WorkspaceRef.capture(n, chat);
  if (ref == null) return false;
  final handle = ref.handle;
  return spacePacks(app)
      .where((p) => p.pack.spaces.contains('quiet'))
      .any(
        (p) => WorkspaceCollection.read(
          app,
          p,
        ).any((s) => s.quiet && s.channels.contains(handle)),
      );
}
