/// The one way a file is given to libmpv: looked into first (lib/files/media_inside.dart), and by a
/// player held to it. libmpv opens whatever a file leads to: a playlist's addresses, another file an MKV names, and the
/// subtitles and the cover that lie beside it, each of which may be a playlist too. Every player of media_kit's is made
/// and opened here, for a video, its preview, a voice message and a recording's voices alike
/// (test/files/media_inside_test.dart looks for one that isn't).
library;

import 'package:uplink_core/uplink_core.dart' as rules;
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart' as mk;

import '../voice/mpv_property.dart';
import 'media_inside.dart';

/// A player that reads files of this device alone, until [openHeld] gives it an address.
mk.Player heldPlayer({bool muted = false}) {
  mk.MediaKit.ensureInitialized();
  return mk.Player(configuration: mk.PlayerConfiguration(muted: muted, protocolWhitelist: rules.filesMediaDefaults().protocols));
}

/// Opens [path], a file or an http address of the app's own (lib/files/file_stream.dart), in [player], held to it.
/// Throws [NotPlayable] where it is no video or sound inside, and the player is never given it.
Future<void> openHeld(mk.Player player, String path, {bool play = true}) async {
  final inside = await playableAt(path);
  final plan = rules.filesPlayback(path, inside.index);
  for (final setting in plan.settings) {
    await setMpvProperty(player, setting.key, setting.value);
  }
  await player.open(mk.Media(plan.address ? path : Uri.file(path).toString()), play: play);
}

/// libmpv's settings for playing [path], which is [inside], and nothing else:
///
/// - FFmpeg reads only the allowed single-file formats, only from a file (or only over http, for an address), and never the other file an
///   MP4 may name;
/// - the file is read as what it is, by FFmpeg or by libmpv's own reader of MKV: never by its readers of playlists, of
///   cue sheets and of edit lists, which fetch what they name;
/// - an MKV doesn't bring in the others it names, and the subtitles beside a video are read by FFmpeg, as above;
/// - no cover is looked for beside a sound.
@visibleForTesting
Map<String, String> heldTo(String path, MediaInside inside) => {
  for (final setting in rules.filesPlayback(path, inside.index).settings) setting.key: setting.value,
};
