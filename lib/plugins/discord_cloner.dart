/// Discord cloner: a Discord server the person is in copied into a new circle of theirs, with its categories, channels,
/// roles and permissions, and its messages from a time they pick kept as the circle's archive.
///
/// The work is lib/discord_clone/ (the run, the mapping, the archive), the screens lib/ui/inbox/discord_cloner_screen.dart
/// and lib/ui/inbox/discord_archive_view.dart, and the Discord helper's two ops (native/bridges/discord/clone.go). It needs the
/// Discord plugin signed in, and says so where it isn't. Off until added: it reads a whole server through an account
/// Discord doesn't allow other apps on.
///
/// The archive belongs to the circle, not to this plugin: every member reads it from the circle's own page, whether
/// or not they have the cloner.
library;

import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart';

import '../art/app_icon.dart';
import '../ui/inbox/discord_cloner_screen.dart' show DiscordClonerRow;

class DiscordClonerPlugin extends UplinkPlugin {
  const DiscordClonerPlugin()
      : super(
          id: pluginId,
          name: 'Discord cloner',
          home: FeatureHome.optional,
          shelf: PluginShelf.tools,
        );

  static const pluginId = 'discordcloner';

  @override
  String get description => 'Copies a Discord server you\'re in into a new circle of yours: its categories, channels, roles and permissions, and its messages from a time you pick, kept as a read-only archive in each space.';

  @override
  LucideIcon get icon => Lucide.copy;

  @override
  String get hue => 'indigo';

  @override
  String get tagline => 'A Discord server, copied into a circle of your own.';

  @override
  String get pitch => 'Bring a Discord server into Uplink: its channels, roles and permissions, and its messages from the time you pick, kept as an archive everyone in the circle can read.';

  @override
  List<String> get adds => const [
        'Clone a server, in this plugin\'s settings',
        'Categories as groupings, channels as spaces, roles with their colours and permissions',
        'Earlier messages from Discord at the top of each space\'s chat, read-only',
      ];

  @override
  List<PluginReach> get reaches => const [
        PluginReach(Lucide.messageSquare, 'The server, through your Discord sign-in', 'Its layout and the messages you pick are read as you could read them in Discord. Nothing is changed or sent there.'),
        PluginReach(Lucide.lock, 'The archive, sealed on your relay', 'Kept with the circle, where every member can read it. The relay can\'t. It lasts while someone opens it at least every 90 days.'),
        PluginReach(Lucide.info, 'Not an official Discord app', 'Discord doesn\'t allow other apps and may limit or close an account that uses one. Cloning a big server asks a lot of Discord at once.'),
      ];

  @override
  List<SlotFill> get slots => [
        Slots.settings.fill((context, place, prefs) => const [DiscordClonerRow()]),
      ];
}
