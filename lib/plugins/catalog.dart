/// Product placement is independent of enablement, registry order and storage.
/// IDs remain stable for sync, API clients and links from older releases.
library;

import 'networks.dart';
import 'plugin.dart';

enum FeatureHome {
  messages('conversations', 'Messages'),
  safety('security', 'Privacy & security'),
  notifications('alerts', 'Notifications & sounds'),
  calls('voice', 'Voice & video'),
  presence('presence', 'Presence'),
  wallet('wallet', 'Wallet'),
  storage('storage', 'Storage'),
  developer('developer', 'Developer'),
  connections('connections', 'Connections'),
  optional('plugins', 'Plugins');

  const FeatureHome(this.section, this.label);
  final String section;
  final String label;

  bool get inSettings => this != connections && this != optional;
  Iterable<String> get pages => [
    for (final e in featureHomes.entries)
      if (e.value == this) 'plugin-${e.key}',
  ];
}

// Account for each built-in explicitly. The inventory test rejects omissions.
const featureHomes = <String, FeatureHome>{
  'codes': FeatureHome.messages,
  'kinds': FeatureHome.messages,
  'embeds': FeatureHome.messages,
  'actions': FeatureHome.messages,
  'replies': FeatureHome.messages,
  'translate': FeatureHome.messages,
  'spam': FeatureHome.safety,
  'strangers': FeatureHome.safety,
  'quiet': FeatureHome.notifications,
  'autoleveler': FeatureHome.calls,
  'recordcall': FeatureHome.calls,
  'scribe': FeatureHome.calls,
  'gameactivity': FeatureHome.presence,
  'musicactivity': FeatureHome.presence,
  'wallet': FeatureHome.wallet,
  'cleaner': FeatureHome.storage,
  'performance': FeatureHome.developer,
  'powertyping': FeatureHome.optional,
  'captions': FeatureHome.optional,
  'humancheck': FeatureHome.optional,
  'watch': FeatureHome.optional,
  'soundboard': FeatureHome.optional,
  'spotify': FeatureHome.optional,
  'voicechanger': FeatureHome.optional,
  'notion': FeatureHome.optional,
  'claude': FeatureHome.optional,
  'codex': FeatureHome.optional,
  'discordcloner': FeatureHome.optional,
};

extension FeaturePlacement on GhostPlugin {
  FeatureHome get home {
    if (this is NetworkPlugin) return FeatureHome.connections;
    if (source != PluginSource.builtIn) return FeatureHome.optional;
    return featureHomes[id] ?? FeatureHome.optional;
  }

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
    if (id == 'gameactivity' || id == 'musicactivity') return 'Sharing requires a Mac or Windows PC. Other devices can display activity.';
    if (id == 'spotify') return 'Requires a circle admin and a supported desktop Spotify player.';
    if (id == 'voicechanger') return 'Requires your own ElevenLabs key.';
    if (id == 'humancheck') return 'Choose connected accounts. Discord requests are reviewed locally.';
    if (circleOnly) return 'Choose a circle where you manage plugins. Other circles need an admin.';
    if (id == 'scribe') return 'Requires a recording. Each circle controls availability in its own calls.';
    if (scopes.contains(PluginScope.circle)) return 'For me outside circles. Each circle controls availability separately.';
    if (this is NetworkPlugin) return 'Connect on this device. Disconnecting signs you out.';
    return null;
  }
}
