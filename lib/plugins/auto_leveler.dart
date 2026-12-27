/// Auto leveler: everyone in a call heard at about the same loudness on this device. The work is
/// lib/voice/leveler.dart's; this turns it on in a
/// call while the plugin is on, and shows in a person's sheet what it is doing to them.
///
/// A plugin a whole circle can hold: in a circle's spaces it is on when the circle has it on (Circle settings ›
/// Plugins). It changes only what this device plays: nothing is sent, and nobody else hears anything different.
library;

import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart';

import '../art/app_icon.dart';
import 'call_switch.dart';

/// The plugin: what the Marketplace says of it, and whether it is on in the call there is.
class AutoLevelerPlugin extends UplinkPlugin {
  const AutoLevelerPlugin()
      : super(
          id: pluginId,
          name: 'Auto leveler',
          home: FeatureHome.calls,
          settingsOrder: -1,
          scopes: const {PluginScope.device, PluginScope.circle},
        );

  static const pluginId = 'autoleveler';

  @override
  String get description => 'Everyone in a call at about the same loudness: the quiet ones brought up, the loud ones brought down, on this device.';

  @override
  LucideIcon get icon => Lucide.audioLines;

  @override
  String get hue => 'teal';

  @override
  String get tagline => 'Everyone in a call at the same loudness.';

  @override
  String get pitch => 'No more turning one friend up and another down: each voice is brought to the same level as they talk.';

  @override
  List<String> get adds => const [
        'Each person in a call turned up or down to the same loudness, a few seconds after they start talking',
        'At most about 9 dB either way, so a whisper stays a whisper',
        'What it is doing to each person, in their sheet',
      ];

  @override
  List<PluginReach> get reaches => const [
        PluginReach(Lucide.audioLines, 'How loud each person arrives, on this device', 'Read from the call as the talking ripples are. Nothing is sent, kept or told to anyone.'),
      ];

  /// Whether it is on in the call there is now.
  static bool onInCall() => pluginOnInCall<AutoLevelerPlugin>();
}
