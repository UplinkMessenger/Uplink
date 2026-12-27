/// Product placement is independent of enablement, registry order and storage.
/// IDs remain stable for sync, API clients and links from older releases.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'networks.dart';
import 'plugin.dart';

export 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart' show FeatureHome;

final Map<String, FeatureHome> featureHomes = Map.unmodifiable({
  for (final plugin in core.registryHomes()) plugin.id: FeatureHome.values.byName(plugin.area.name),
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

  bool get circleOnly => core.registryCircle(scopes.contains(PluginScope.circle), scopes.contains(PluginScope.device));

  core.RegistryFeature _feature({bool requirement = false}) => core.registryFeature(
    circle: scopes.contains(PluginScope.circle), device: scopes.contains(PluginScope.device),
    connection: this is NetworkPlugin ? (this as NetworkPlugin).connection?.canConnect ?? false : null,
    requirement: requirement,
  );

  bool get availableHere => _feature().available;
  String get addLabel => switch (_feature().add) {
    core.RegistryAdd.unavailable => 'Unavailable',
    core.RegistryAdd.choose => 'Choose circle',
    core.RegistryAdd.connect => 'Connect',
    core.RegistryAdd.add => 'Add',
  };
  String get removeLabel => this is NetworkPlugin ? 'Disconnect' : 'Remove';

  String? get scopeHint {
    final requirements = this is UplinkPlugin ? (this as UplinkPlugin).requirements : null;
    return switch (_feature(requirement: requirements != null).hint) {
      core.RegistryHint.unavailable => 'This build has no supported adapter or sign-in for $name.',
      core.RegistryHint.requirement => requirements,
      core.RegistryHint.circle => 'Choose a circle where you manage plugins. Other circles need an admin.',
      core.RegistryHint.scoped => 'For me outside circles. Each circle controls availability separately.',
      core.RegistryHint.network => 'Connect on this device. Disconnecting signs you out.',
      core.RegistryHint.none => null,
    };
  }
}
