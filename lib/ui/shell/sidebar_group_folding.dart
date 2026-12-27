import 'package:uplink_core/uplink_core.dart' as core;
import '../../app_state.dart';

/// The groups a person folds on this device, independent of the shared channel layout.
class SidebarGroupFolding {
  SidebarGroupFolding.workspace(this._app, this._id) : _workspace = true;
  SidebarGroupFolding.circle(this._app, this._id) : _workspace = false;

  final AppState _app;
  final String _id;
  final bool _workspace;

  String _key(String group) => core.windowFolderKey(workspace: _workspace, id: _id, group: group);

  bool isFolded(String group) => _app.flag(_key(group), fallback: false);

  void toggle(String group) => _app.setFlag(_key(group), !isFolded(group));
}
