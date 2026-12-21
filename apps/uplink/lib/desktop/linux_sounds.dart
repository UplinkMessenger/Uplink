import 'dart:async';
import 'dart:io';

import 'package:media_kit/media_kit.dart' as mk;

import '../files/held_player.dart';
import '../platform_info.dart';

/// Linux bundles the WAVs beside its executable. Reuse the audio engine
/// already shipped for voice messages, with a separate player for rings.
class LinuxSounds {
  mk.Player? _ring;

  void stop() {
    final player = _ring;
    _ring = null;
    if (player != null) unawaited(player.dispose().catchError((_) {}));
  }

  Future<void> play(String name, double volume, {required bool loop, required bool preview}) async {
    final root = File(PlatformInfo.resolvedExecutable).parent;
    final path = '${root.path}/data/flutter_assets/assets/sounds/$name.wav';
    if (!File(path).existsSync()) return;
    final player = heldPlayer();
    final managed = loop || preview;
    if (managed) {
      stop();
      _ring = player;
    }
    var released = false;
    void release() {
      if (released || (managed && _ring != player)) return;
      released = true;
      if (managed) _ring = null;
      unawaited(player.dispose().catchError((_) {}));
    }

    try {
      player.stream.error.listen((_) => release());
      if (!loop) {
        player.stream.completed.listen((done) {
          if (done) release();
        });
      }
      await player.setVolume(100 * volume);
      if (loop) await player.setPlaylistMode(mk.PlaylistMode.single);
      if (released || (managed && _ring != player)) return;
      await openHeld(player, path);
    } catch (_) {
      release();
    }
  }
}
