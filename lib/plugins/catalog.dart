/// Product placement is independent of enablement, registry order and storage.
/// IDs remain stable for sync, API clients and links from older releases.
library;

import 'bundled.dart';
import 'networks.dart';
import 'plugin.dart';

export 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart' show FeatureHome;

// The catalog follows the plugin's declaration. Use dispatch order for ties.
final Map<String, FeatureHome> featureHomes = Map.unmodifiable({
  for (final plugin in shippedPlugins)
    if (plugin.home != FeatureHome.connections) plugin.id: plugin.home,
});

extension FeaturePages on FeatureHome {
  Iterable<String> get pages {
    final members = shippedPlugins.where((p) => p.home == this).indexed.toList()
      ..sort((a, b) {
        final order = a.$2.settingsOrder.compareTo(b.$2.settingsOrder);
        return order == 0 ? a.$1.compareTo(b.$1) : order;
      });
    return members.map((e) => 'plugin-${e.$2.id}');
  }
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
