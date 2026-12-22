import '../app_state.dart';
import '../platform_info.dart';
import '../plugins/pack/pack.dart';
import '../plugins/plugin.dart';
import '../plugins/registry.dart';
import 'provider.dart';

/// InstalledPlugins checks signatures and revocations before registration.
/// Only the exact reviewed install can unlock the provider's host profile.
McpImageProvider? reviewedImageProvider(PackPlugin plugin) {
  final profile = plugin.pack.mcp;
  final approval = plugin.approval;
  if (profile == null ||
      plugin.pack.id != profile.provider ||
      plugin.pack.icon == null ||
      plugin.source != PluginSource.reviewed ||
      plugin.paused ||
      approval == null ||
      approval.plugin != plugin.pack.id ||
      approval.version != plugin.pack.version ||
      approval.sha256 != plugin.digest) {
    return null;
  }
  return McpImageProvider(plugin.pack);
}

Iterable<({PackPlugin plugin, McpImageProvider provider})> imagePlugins(AppState app) sync* {
  if (PlatformInfo.isWeb || packAppStoreBuild) return;
  final registry = PluginRegistry.instance;
  for (final plugin in registry.plugins.whereType<PackPlugin>()) {
    final provider = reviewedImageProvider(plugin);
    if (provider != null && registry.isOn(plugin, AppStore(app))) yield (plugin: plugin, provider: provider);
  }
}

typedef ImageAccess = ({McpImageProvider provider, bool Function() current});

ImageAccess? authorizeMcpImages(AppState app, {McpImageProvider? requested}) {
  final entry = imagePlugins(app).where((e) => requested == null || requested == e.provider).firstOrNull;
  if (entry == null) return null;
  final owner = app.choice('acct_address', '');
  final granted = PluginRegistry.instance.authorize(entry.plugin, AppStore(app));
  return (
    provider: entry.provider,
    current: () => granted() && reviewedImageProvider(entry.plugin) == entry.provider && app.choice('acct_address', '') == owner,
  );
}
