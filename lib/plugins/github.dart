import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart';

import '../art/app_icon.dart';
import '../ui/inbox/github_settings.dart';

/// Device-only, including inside a circle. The shared link card renderer
/// gives supported links to this plugin before considering generic embeds.
class GitHubPlugin extends UplinkPlugin {
  const GitHubPlugin() : super(id: 'github', name: 'GitHub', home: FeatureHome.optional, shelf: PluginShelf.messages);

  @override
  LucideIcon get icon => Lucide.gitBranch;

  @override
  String get description =>
      'Preview GitHub repositories, issues, pull requests and commits under messages. Connect multiple accounts for private repositories.';

  @override
  String get tagline => 'See what changed without leaving the conversation.';

  @override
  String get pitch => 'Preview public repos right away. Sign in for private ones.';

  @override
  List<String> get adds => const [
    'Repository descriptions, language, stars, forks and last update',
    'Issue and pull request status, authors, comments and commit summaries',
    'Multiple GitHub accounts, checked automatically for access',
  ];

  @override
  List<PluginReach> get reaches => const [
    PluginReach(
      Lucide.globe,
      'Requests go directly to GitHub',
      'When you view a message, GitHub sees your network address and the repository or item you look up. Only the link itself is shared in chat.',
    ),
    PluginReach(
      Lucide.keyRound,
      'Accounts stay on this device',
      'Tokens stay in the device vault. Previews are kept briefly in memory. Sign out of an account to forget its token.',
    ),
  ];

  @override
  PluginSettingsPage get settingsPage => const PluginSettingsPage(
    hue: 'graphite',
    intro: 'Public previews work without signing in. Each person sees only what their own GitHub accounts can read.',
  );

  @override
  List<SlotFill> get slots => [
    Slots.settings.fill((context, place, prefs) => [GitHubAccountsRow(session: prefs as PluginSession)]),
  ];
}
