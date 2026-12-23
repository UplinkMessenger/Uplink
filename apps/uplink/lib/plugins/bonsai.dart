/// Bonsai: a daily-care desktop & mobile bonsai inspired by late.sh.
///
/// Water it once each day to help it grow and keep your streak alive, and prune
/// unruly shoots whenever the canopy gets overgrown. Choose between late.sh
/// monospace ASCII art and a custom illustrated vector canvas in Settings, and
/// share an ASCII snapshot straight into any chat from the composer.
///
/// Purely local on this device: state is kept in plugin preferences and nothing
/// is sent over the network unless you explicitly share a snapshot in chat.
library;

import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart';

import '../art/app_icon.dart';
import '../bonsai/bonsai_store.dart';
import '../bonsai/bonsai_tree.dart';
import '../ui/bonsai_ui.dart';

class BonsaiPlugin extends UplinkPlugin {
  const BonsaiPlugin()
      : super(
          id: pluginId,
          name: 'Bonsai',
          home: FeatureHome.optional,
          shelf: PluginShelf.tools,
        );

  static const pluginId = 'bonsai';

  @override
  String get description =>
      'Grow a personal bonsai tree inspired by late.sh: water it every day to keep it thriving, prune overgrown shoots, switch between ASCII art and vector illustration, and share ASCII snapshots in chat.';

  @override
  LucideIcon get icon => BonsaiIcons.sprout;

  @override
  String get hue => 'green';

  @override
  String get tagline => 'Water daily, prune shoots, and watch your bonsai grow.';

  @override
  String get pitch =>
      'A calm daily ritual inspired by late.sh. Give your bonsai water each day, trim wild shoots when it gets overgrown, switch between terminal ASCII and illustrated styles, and drop snapshots into chat.';

  @override
  List<String> get adds => const [
        'A compact bonsai card above your chat list with quick Water and Prune buttons',
        'An interactive care sheet with w/p/c shortcuts, renaming and replanting',
        'Both late.sh ASCII art and painted vector illustration, selectable in settings',
        'A composer button to insert an ASCII snapshot of your bonsai into any chat',
      ];

  @override
  List<PluginReach> get reaches => const [
        PluginReach(
          Lucide.hardDrive,
          'Kept only on this device',
          'Your bonsai\'s seed, growth days, watering streak and style preference stay in local preferences. Nothing is read from your messages or sent anywhere.',
        ),
        PluginReach(
          Lucide.messageSquare,
          'Only inserts a snapshot when you press Share bonsai',
          'Adds a fenced ASCII snapshot to your current draft so you can review and send it yourself.',
        ),
      ];

  @override
  PluginSettingsPage? get settingsPage => PluginSettingsPage(
        hue: 'green',
        intro: 'Tend your bonsai once a day and trim overgrown shoots to keep its silhouette balanced.',
        summary: (prefs) {
          final now = BonsaiStorage.now();
          final state = BonsaiStorage.load(prefs, at: now);
          final style = BonsaiStorage.styleOf(prefs);
          return 'Day ${state.growthDays} · ${state.statusWord(now)} · ${style.label}';
        },
      );

  @override
  List<PluginSetting> get settings => const [
        PluginSetting.choice(
          key: BonsaiPrefsKeys.style,
          label: 'Appearance',
          hint: 'Switch between classic late.sh monospace ASCII art and a painted vector illustration.',
          icon: Lucide.palette,
          choice: 'ascii',
          options: [
            SettingOption('ascii', 'ASCII (late.sh)', 'Monospace terminal frame with w/p keyboard shortcuts'),
            SettingOption('vector', 'Illustrated', 'Custom painted vector bonsai canvas'),
          ],
        ),
        PluginSetting.toggle(
          key: BonsaiPrefsKeys.showCard,
          label: 'Show above chat list',
          hint: 'Keep a compact bonsai card above your conversations. You can always open it from the header button too.',
          fallback: true,
          icon: Lucide.panelLeft,
        ),
      ];

  @override
  List<SlotFill> get slots => [
        Slots.aboveList.fill((context, place, prefs) => [
              if (place.section == null && BonsaiStorage.showCardOf(prefs))
                BonsaiListCard(prefs: prefs),
            ]),
        Slots.listHeader.fill((place, prefs) => [
              if (place.section == null)
                PluginAction(
                  label: 'Bonsai',
                  icon: BonsaiIcons.sprout,
                  quiet: true,
                  run: (host) => host.present((_) => BonsaiSheet(prefs: host.prefs)),
                ),
            ]),
        Slots.composer.fill((place, prefs) => [
              PluginAction(
                label: 'Share bonsai',
                icon: BonsaiIcons.sprout,
                run: (host) {
                  final now = BonsaiStorage.now();
                  final state = BonsaiStorage.ensureLoaded(host.prefs, at: now);
                  final snapshot = BonsaiGenerator.chatSnapshot(state, now);
                  final prefix = place.text.trim().isEmpty ? '' : '${place.text.trimRight()}\n\n';
                  host.write('$prefix$snapshot');
                  host.say('Bonsai snapshot added to draft');
                },
              ),
            ]),
        Slots.settings.fill((context, place, prefs) => [
              BonsaiSettingsPreview(prefs: prefs),
            ]),
      ];
}
