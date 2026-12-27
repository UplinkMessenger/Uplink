/// Resolve the device's current channel or the space where a recording was made.
library;

import '../circles/circles.dart';
import '../voice/channels.dart';
import '../voice/voice.dart' show VoiceChannel;
import 'plugin.dart';
import 'registry.dart';

bool pluginOnInCall<T extends GhostPlugin>() {
  final session = Voice.instance.session;
  return session != null && pluginOnInSpace<T>(session.channel);
}

bool pluginOnInSpace<T extends GhostPlugin>(VoiceChannel? space) {
  final app = Voice.instance.app;
  final registry = PluginRegistry.instance;
  final plugin = registry.plugins.whereType<T>().firstOrNull;
  if (app == null || plugin == null) return false;
  return registry.isOnIn(
    plugin, AppStore(app), inCircle: space?.circle != null,
    circleOn: space == null ? null : Circles.instance.pluginOnIn(space, plugin.id),
  );
}
