/// Product placement is independent of enablement, registry order and storage.
/// IDs remain stable for sync, API clients and links from older releases.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'networks.dart';
import 'plugin.dart';

export 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart' show FeatureHome;

final Map<String, FeatureHome> featureHomes = Map.unmodifiable({
  for (final plugin in core.pluginCatalog(false))
    if (plugin.area != core.PluginArea.connections) plugin.id: FeatureHome.values.byName(plugin.area.name),
});

extension FeaturePages on FeatureHome {
  core.PluginArea get area => core.PluginArea.values.byName(name);
  Iterable<String> get pages => core.pluginPages(area);
}

extension FeaturePlacement on GhostPlugin {
  FeatureHome get home => switch (this) {
    UplinkPlugin(:final home) => home,
    _ => FeatureHome.optional,
  };

  bool get circleOnly => scopes.contains(PluginScope.circle) && !scopes.contains(PluginScope.device);

  bool get availableHere => this is! NetworkPlugin || (this as NetworkPlugin).connection?.canConnect == true;
  String get addLabel => !availableHere
      ? 'Unavailable'
      : circleOnly
      ? 'Choose circle'
      : this is NetworkPlugin
      ? 'Connect'
      : 'Add';
  String get removeLabel => this is NetworkPlugin ? 'Disconnect' : 'Remove';

  String? get scopeHint {
    if (!availableHere) return 'This build has no supported adapter or sign-in for $name.';
    if (this case UplinkPlugin(requirements: final hint?)) return hint;
    if (circleOnly) return 'Choose a circle where you manage plugins. Other circles need an admin.';
    if (scopes.contains(PluginScope.circle)) return 'For me outside circles. Each circle controls availability separately.';
    if (this is NetworkPlugin) return 'Connect on this device. Disconnecting signs you out.';
    return null;
  }
}
