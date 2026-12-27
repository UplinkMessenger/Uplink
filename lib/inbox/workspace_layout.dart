/// A workspace's channels arranged as the person likes them. Nothing is written to the service: Discord's order stays the
/// server's (changing it there needs Manage Channels and changes it for everyone), and Slack's own sidebar sections are
/// not read or written.
///
/// The person may put a channel in another group or another place in its group, put the groups in another order, and make
/// groups of their own (Slack's sections, as its sidebar has them; Discord may have them too). How that goes over the
/// service's own order is the core's.
///
/// Kept per workspace with the app's choices (`workspace_layout:<network>:<id>`), and the same on every device of the
/// account (lib/account/shared_parts.dart).
library;

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart';

import '../app_state.dart';

/// The channels in no group, where there are none.
const ChannelGroup noChannelGroup = (id: '', name: '', own: false, channels: []);

/// What the person changed of one workspace's list, as it is [kept]: empty for nothing.
class WorkspaceLayout {
  WorkspaceLayout([this.kept = '']);
  String kept;

  bool get isEmpty => kept.isEmpty;

  /// [channels] in their groups, in order: the service's arrangement with the person's changes over it.
  List<ChannelGroup> arrange(List<PlacedChannel> channels) => channelGroups(kept, channels);

  /// Puts channel [id] into group [group] ([group] as drawn now in [drawn]), before [before] (null: at its end).
  void move(List<ChannelGroup> drawn, String id, String group, {String? before}) =>
      kept = channelMoved(kept: kept, drawn: drawn, channel: id, group: group, before: before);

  /// Puts group [group] at [index] among the groups as drawn now in [drawn].
  void moveGroup(List<ChannelGroup> drawn, String group, int index) => kept = channelGroupMoved(kept: kept, drawn: drawn, group: group, to: index);

  /// A move in the list as one column of rows (lib/ui/workspace/arrange_channels.dart): row [from] taken out and put back at
  /// [to] (counted with it out).
  void reorderRows(List<ChannelGroup> drawn, int from, int to) => kept = channelRowMoved(kept: kept, drawn: drawn, from: from, to: to);

  /// Makes a group of the person's called [name], placed at the end; gives its id.
  String addGroup(List<ChannelGroup> drawn, String name) {
    final id = channelGroupId(DateTime.now().microsecondsSinceEpoch);
    kept = channelGroupMade(kept: kept, drawn: drawn, id: id, name: name);
    return id;
  }

  void renameGroup(String group, String name) => kept = channelGroupNamed(kept: kept, group: group, name: name);

  /// Takes away a group the person made: its channels go back to where the service has them.
  void removeGroup(String group) => kept = channelGroupDropped(kept, group);

  /// Back to the service's order.
  void reset() => kept = '';
}

/// Every workspace's layout, kept with [AppState]'s choices; tells its listeners when one changes.
class WorkspaceLayouts extends ChangeNotifier {
  WorkspaceLayouts(this._app);
  final AppState _app;
  final Map<String, WorkspaceLayout> _read = {};

  static final _of = Expando<WorkspaceLayouts>();

  /// The layouts kept with [app]'s choices.
  static WorkspaceLayouts of(AppState app) => _of[app] ??= WorkspaceLayouts(app);

  /// The choice a workspace's layout is kept under; [workspace] is its key ("discord:100").
  static String pref(String workspace) => channelLayoutKey(workspace);

  /// [workspace]'s layout, to read or to change and then [save].
  WorkspaceLayout layoutOf(String workspace) => _read[workspace] ??= WorkspaceLayout(_app.choice(pref(workspace), ''));

  /// How many times a layout has been changed: what was arranged by them stands while this is the same.
  int get version => _version;
  int _version = 0;

  /// The choice [key] ([pref]) was changed by another device of the account: read anew.
  void reread(String key) {
    final workspace = channelLayoutWorkspace(key);
    if (workspace == null) return;
    _read.remove(workspace);
    _version++;
    notifyListeners();
  }

  /// Keeps [workspace]'s layout as changed and tells the listeners.
  void save(String workspace) {
    _version++;
    _app.set(pref(workspace), layoutOf(workspace).kept);
    notifyListeners();
  }
}
