part of 'installed.dart';

/// Files, app choices and notices asked for by the plugin registry in the core.
mixin PacksHost implements core.Host {
  InstalledPlugins? packs;

  @override
  void marketDue() => packs?._refresh?.call();

  @override
  void packWrite(String path, Uint8List bytes) => packs?._save(path, bytes);
  @override
  void packDelete(String folder) => packs?._deleteFolder(folder);
  @override
  void packKeep(String name, String value) => packs?._put(name, value);
  @override
  void packClear(String prefix, bool onlyOn) {
    final owner = packs;
    if (owner == null) return;
    final keys = core.pluginClearKeys([
      for (final e in owner._app!.withPrefix(prefix).entries) (name: e.key, value: e.value),
    ], onlyOn);
    for (final key in keys) {
      owner._put(key, '');
    }
  }

  @override
  void packSwitch(String id, bool on) {
    final owner = packs;
    final plugin = owner?._reg.plugins.where((p) => p.id == id).firstOrNull;
    if (owner != null && plugin is PackPlugin) owner._reg.setOn(plugin, AppStore(owner._app!), on);
  }

  @override
  void packTell(String what, String id) => packs?._tell(what, id);
  @override
  void packSort() => packs?._bumpTuned();
}
