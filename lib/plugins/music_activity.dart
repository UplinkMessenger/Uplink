/// Music activity: the song you're listening to, beside your name, for friends and the spaces you are in (GMFB-124,
/// tintin, Windows 0.13.7: "For spotify, deezer, ... add widget (if user enables it) display playing, song name,
/// artist, 00:00 ------- 02:46 (time and progress bar)"; Matt: beside your name, like games).
///
/// Off until added. On, a Mac or Windows computer looks at what its music player is playing (lib/games/music_sense.dart)
/// and says the song, its artist and where it is, on the Game activity's own wire (lib/games/game_activity.dart): a
/// game found outranks a song. A profile card shows it with the song's place and length under it. A phone says nothing
/// of its own, and shows what friends are listening to whether or not this is added.
library;

import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart';

import '../art/lucide.g.dart';
import '../art/lucide_more.dart';

class MusicActivityPlugin extends UplinkPlugin {
  const MusicActivityPlugin()
      : super(
          id: 'musicactivity',
          name: 'Music activity',
          home: FeatureHome.presence,
          shelf: PluginShelf.tools,
          requirements: 'Sharing requires a Mac or Windows PC. Other devices can display activity.',
        );

  @override
  String get description => 'Shows friends and the spaces you\'re in the song you\'re listening to on this computer, in Spotify, Deezer, Apple Music and other players.';

  @override
  LucideIcon get icon => LucideMore.music;

  @override
  String get hue => 'rose';

  @override
  String get tagline => 'Friends see what you\'re listening to.';

  @override
  List<String> get adds => const ['"Listening to …" on your profile, with the song\'s time', 'The same in spaces and circles you\'re in', 'What friends are listening to, on their profiles'];

  @override
  List<PluginReach> get reaches => const [
        PluginReach(LucideMore.music, 'What your music player is playing', 'Read on this computer every half minute. Only the song, its artist and its time are ever sent, and nothing while it is paused.'),
        PluginReach(Lucide.users, 'Your friends by username, and people in your spaces', 'Told what you\'re listening to, sealed as your messages to them are. Each has a switch.'),
      ];

  @override
  List<PluginSetting> get settings => const [
        PluginSetting.toggle(key: 'friends', label: 'Tell friends', hint: 'Friends by username see it on your profile.', icon: Lucide.users),
        PluginSetting.toggle(key: 'spaces', label: 'Tell spaces and circles', hint: 'People in a space you\'re in see it on your profile there.', icon: Lucide.hash),
        PluginSetting.note(label: 'On a Mac or Windows computer', hint: 'On Windows, any music player that shows in Windows\' media controls. On a Mac, the Spotify app, which macOS asks you about once. A game you\'re playing is shown instead, where Game activity is on.', icon: Lucide.laptop),
      ];
}
