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

  // Pure registry decisions have four scope combinations and at most
  // 24 placement combinations. Never retain a plugin or its connection.
  static final _circles = <(bool, bool), bool>{};
  static final _features = <(bool, bool, bool?, bool), core.RegistryFeature>{};

  bool get circleOnly {
    final circle = scopes.contains(PluginScope.circle), device = scopes.contains(PluginScope.device);
    return _circles[(circle, device)] ??= core.registryCircle(circle, device);
  }

  core.RegistryFeature _feature({bool requirement = false}) {
    final circle = scopes.contains(PluginScope.circle), device = scopes.contains(PluginScope.device);
    final connection = this is NetworkPlugin ? (this as NetworkPlugin).connection?.canConnect ?? false : null;
    return _features[(circle, device, connection, requirement)] ??= core.registryFeature(
      circle: circle, device: device, connection: connection, requirement: requirement,
    );
  }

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
