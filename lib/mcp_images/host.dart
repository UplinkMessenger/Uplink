import 'package:uplink_core/uplink_core.dart' as core;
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
  final allowed = core.pictureReviewed((
    provider: profile?.provider,
    id: plugin.pack.id,
    version: plugin.pack.version,
    digest: plugin.digest,
    icon: plugin.pack.icon != null,
    reviewed: plugin.source == PluginSource.reviewed,
    paused: plugin.paused,
    approvedId: approval?.plugin,
    approvedVersion: approval?.version,
    approvedDigest: approval?.sha256,
  ));
  if (!allowed) return null;
  return McpImageProvider(plugin.pack);
}

Iterable<({PackPlugin plugin, McpImageProvider provider})> imagePlugins(AppState app) sync* {
  if (!core.pictureEnabled(web: PlatformInfo.isWeb, store: packAppStoreBuild, active: true)) return;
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
    current: () => core.pictureCurrent(
      granted: granted(),
      sameInstall: reviewedImageProvider(entry.plugin) == entry.provider,
      owner: owner,
      current: app.choice('acct_address', ''),
    ),
  );
}
