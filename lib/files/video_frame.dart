/// A frame of a video, for its preview in a Files space: a tenth of
/// the way in, at least a second (past a black opening), never past the first minute.
///
/// Each platform's own reader where it has one: Android's MediaMetadataRetriever (the sms channel), AVFoundation on a
/// Mac and an iPhone (the desktop system channel), libmpv on a Mac for what AVFoundation can't read (an MKV); on Windows, libmpv through media_kit, the player the app plays
/// videos with there (lib/ui/calls/video_engine.dart).
library;

import 'dart:async';
import '../app/native_client.dart';
import '../platform_info.dart';

import 'package:uplink_core/uplink_core.dart' as rules;
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart' as mkv;

import 'held_player.dart';
import 'media_inside.dart';

/// The frame as an encoded picture (a PNG), or null where this device can't read the video. Never longer than
/// [frameLimit]: an upload waits on its preview, and a video no reader can open must not hold it up.
Future<Uint8List?> videoFrame(String path) => _videoFrame(path).timeout(frameLimit, onTimeout: () => null);

/// The longest [videoFrame] waits: a little over libmpv's three steps at their limit ([mediaKitFrame]).
final frameLimit = Duration(milliseconds: _timing.limitMs);
final _timing = rules.filesMediaDefaults();

/// The frame by this platform's reader, with no time limit of its own; null where there is none or it failed.
Future<Uint8List?> _videoFrame(String path) async {
  try {
    // Made without being asked for, so looked into before any reader is given it (lib/files/media_inside.dart).
    await playableAt(path);
    final readers = rules.filesFrameReaders(
      android: NativeClient.current == NativeClient.android,
      mac: PlatformInfo.isMacOS,
      ios: PlatformInfo.isIOS,
      windows: PlatformInfo.isWindows,
      linux: PlatformInfo.isLinux,
    );
    for (final reader in readers) {
      final picture = switch (reader) {
        rules.FileFrameReader.android => await const MethodChannel('ghost_messaging/sms').invokeMethod<Uint8List>('videoFrame', {'path': path}),
        rules.FileFrameReader.apple => await const MethodChannel('ghost_desktop/system').invokeMethod<Uint8List>('videoFrame', {'path': path}),
        rules.FileFrameReader.player => await mediaKitFrame(path),
      };
      if (picture != null) return picture;
    }
  } catch (_) {}
  return null;
}

/// Where in a video of [length] its frame is taken: a tenth of the way, at least a second (half of a shorter one), at
/// most a minute.
Duration frameAt(Duration length) => Duration(microseconds: rules.filesFrameAt(length.inMicroseconds));

/// The frame by libmpv: the video opened silent and paused, sought to [frameAt], and that frame taken. Each step has a
/// time limit, and [log] hears each as it is passed (for finding which one a video stops at).
Future<Uint8List?> mediaKitFrame(String path, {void Function(String step)? log}) async {
  final step = Duration(milliseconds: _timing.stepMs);
  try {
    await playableAt(path);
  } catch (e) {
    log?.call('failed $e');
    return null;
  }
  final player = heldPlayer(muted: true);
  try {
    final controller = mkv.VideoController(player);
    log?.call('made');
    final length = Completer<Duration>();
    final sub = player.stream.duration.listen((d) {
      if (d > Duration.zero && !length.isCompleted) length.complete(d);
    });
    await openHeld(player, path, play: false).timeout(step);
    log?.call('opened');
    final d = await length.future.timeout(step, onTimeout: () => Duration.zero);
    await sub.cancel();
    log?.call('length $d');
    final seek = frameAt(d);
    await player.seek(seek).timeout(step);
    log?.call('sought $seek');
    await controller.waitUntilFirstFrameRendered.timeout(step, onTimeout: () {});
    log?.call('drawn');
    // The seek's frame drawn before it is taken.
    await Future<void>.delayed(Duration(milliseconds: _timing.settleMs));
    final shot = await player.screenshot(format: 'image/png').timeout(step, onTimeout: () => null);
    log?.call('shot ${shot?.length}');
    return shot;
  } catch (e) {
    log?.call('failed $e');
    return null;
  } finally {
    await player.dispose().timeout(step, onTimeout: () {});
  }
}
