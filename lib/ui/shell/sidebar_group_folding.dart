import '../../app_state.dart';

/// The groups a person folds on this device, independent of the shared channel layout.
class SidebarGroupFolding {
  SidebarGroupFolding.workspace(this._app, String key)
    : _scope = 'workspace:${Uri.encodeComponent(key)}';
  SidebarGroupFolding.circle(this._app, String seed)
    : _scope = 'circle:${Uri.encodeComponent(seed)}';

  final AppState _app;
  final String _scope;

  String _key(String group) =>
      'sidebar_folded:$_scope:${Uri.encodeComponent(group)}';

  bool isFolded(String group) => _app.flag(_key(group), fallback: false);

  void toggle(String group) => _app.setFlag(_key(group), !isFolded(group));
}
