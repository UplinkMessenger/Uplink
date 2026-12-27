import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:media_kit/media_kit.dart' as mk;
import 'package:uplink_core/uplink_core.dart' as core;

import '../files/held_player.dart';
import '../platform_info.dart';

/// Linux bundles the WAVs beside its executable. Reuse the audio engine
/// already shipped for voice messages, with a separate player for rings.
class LinuxSounds {
  void Function()? _releaseRing;

  void stop() {
    _releaseRing?.call();
  }

  Future<void> play(String name, double volume, {required bool loop, required bool preview, Uint8List? recording}) async {
    final root = File(PlatformInfo.resolvedExecutable).parent;
    final plan = core.deskSoundPlan(root: root.path, name: name, volume: volume, preview: preview, repeat: loop);
    var path = plan.bundled;
    if (recording == null && !File(path).existsSync()) return;
    final player = heldPlayer();
    Directory? temporary;
    var released = false;
    void release() {
      if (released) return;
      released = true;
      if (plan.manage) _releaseRing = null;
      final dir = temporary;
      if (dir != null) {
        unawaited(dir.delete(recursive: true).then<void>((_) {}, onError: (_) {}));
      }
      unawaited(player.dispose().catchError((_) {}));
    }

    try {
      if (plan.manage) {
        stop();
        _releaseRing = release;
      }
      // Generated WAVs use the same file-only player as the bundled sounds.
      if (recording != null) {
        temporary = Directory.systemTemp.createTempSync('uplink-sound-');
        path = '${temporary.path}/preview.wav';
        await File(path).writeAsBytes(recording);
        if (released) return;
      }
      player.stream.error.listen((_) => release());
      if (!plan.repeat) {
        player.stream.completed.listen((done) {
          if (done) release();
        });
      }
      await player.setVolume(plan.volume);
      if (plan.repeat) await player.setPlaylistMode(mk.PlaylistMode.single);
      if (released) return;
      await openHeld(player, path);
    } catch (_) {
      release();
    }
  }
}
