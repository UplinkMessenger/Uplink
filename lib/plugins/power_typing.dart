import '../art/app_icon.dart';
import '../art/lucide.g.dart';
import 'plugin.dart';

class PowerTypingPlugin extends GhostPlugin {
  const PowerTypingPlugin();

  @override
  String get id => 'powertyping';

  @override
  String get name => 'Power Typing';

  @override
  String get description =>
      'Send sparks flying from the cursor and give the window a little shake as you type a message. Only you see the effect.';

  @override
  String get tagline => 'Make every keystroke explode with color.';

  @override
  LucideIcon get icon => Lucide.sparkles;

  @override
  PluginShelf get shelf => PluginShelf.messages;

  @override
  bool get onByDefault => false;

  @override
  List<PluginSetting> get settings => const [
    PluginSetting.toggle(key: 'sparks', label: 'Colorful sparks'),
    PluginSetting.toggle(key: 'shake', label: 'Screen shake'),
    PluginSetting.choice(
      key: 'intensity',
      label: 'Intensity',
      icon: Lucide.slidersHorizontal,
      choice: 'normal',
      options: [SettingOption('subtle', 'Subtle'), SettingOption('normal', 'Normal'), SettingOption('extreme', 'Extreme')],
    ),
    PluginSetting.choice(
      key: 'palette',
      label: 'Color palette',
      icon: Lucide.palette,
      choice: 'rainbow',
      options: [SettingOption('rainbow', 'Rainbow'), SettingOption('accent', 'Theme accent')],
    ),
    PluginSetting.note(label: 'Motion', hint: 'Both effects pause when animations are turned off or reduced.'),
  ];
}
