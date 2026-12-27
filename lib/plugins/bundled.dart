/// The distribution's trusted entry points, in dispatch order. Earlier
/// classifiers get first choice of a section (Codes before Kinds before Spam).
/// Installable plugins never need an entry here.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart';

import '../circles/claude.dart' show ClaudePlugin, CodexPlugin;
import 'actions.dart';
import 'auto_leveler.dart';
import 'cleaner.dart';
import 'codes.dart';
import 'discord_cloner.dart';
import 'embeds.dart';
import 'game_activity.dart';
import 'github.dart';
import 'human_check.dart';
import 'kinds.dart';
import 'live_captions.dart';
import 'music_activity.dart';
import 'networks.dart';
import 'notion.dart';
import 'performance.dart';
import 'quiet.dart';
import 'record_call.dart';
import 'replies.dart';
import 'scribe.dart';
import 'soundboard.dart';
import 'spam.dart';
import 'spotify.dart';
import 'strangers.dart';
import 'translate.dart';
import 'voice_changer.dart';
import 'wallet.dart';
import 'watch_together.dart';

const _faces = <UplinkPlugin>[
  CodesPlugin(),
  KindsPlugin(),
  SpamPlugin(),
  EmbedsPlugin(),
  ActionsPlugin(),
  RepliesPlugin(),
  QuietPlugin(),
  StrangersPlugin(),
  HumanCheckPlugin(),
  CleanerPlugin(),
  TranslatePlugin(),
  RecordCallPlugin(),
  ScribePlugin(),
  LiveCaptionsPlugin(),
  WatchTogetherPlugin(),
  SoundboardPlugin(),
  AutoLevelerPlugin(),
  VoiceChangerPlugin(),
  GameActivityPlugin(),
  MusicActivityPlugin(),
  PerformancePlugin(),
  GitHubPlugin(),
  NotionPlugin(),
  ClaudePlugin(),
  CodexPlugin(),
  SpotifyPlugin(),
  WalletPlugin(),
  DiscordClonerPlugin(),
  ...networkPlugins,
];

final _byId = {for (final plugin in _faces) plugin.id: plugin};

/// Dispatch order and which plugins ship in a store build come from the core.
List<UplinkPlugin> shippedFor(bool store) => List.unmodifiable([
  for (final item in core.pluginCatalog(store)) _byId[item.id]!,
]);

final List<UplinkPlugin> shippedPlugins = shippedFor(false);
