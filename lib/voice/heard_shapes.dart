/// The shapes of voice messages that came without one (lib/voice/voice_shape.dart), read out of the sound itself by the
/// device's own decoder (ghost/scribe 'decode', as a kept recording is opened: lib/voice/recording_playback.dart).
///
/// Only ever of a sound the person has pressed play on: what someone sent is not opened before that.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:uplink_core/uplink_core.dart' as core;
import '../files/media_inside.dart';
import 'recording_playback.dart' show RecordingPlayback;
import 'voice_shape.dart';

abstract final class HeardShapes {
  /// The shapes read out of sounds on this device since it was opened, by the sound's own name: the newest [_most].
  static final _heard = <String, VoiceShape>{};
  static final _most = VoiceShape.limits.cached;
  static VoiceShape? of(String key) => _heard[key];

  /// [shape] as if it had been read out of the sound [key], for a picture or a test.
  @visibleForTesting
  static void stand(String key, VoiceShape shape) => _heard[key] = shape;

  static const _channel = MethodChannel('ghost/scribe');

  /// The biggest file looked into: some minutes of a voice. A song would be hundreds of megabytes once it is samples.
  static final biggest = VoiceShape.limits.largest;

  /// Reads the shape of the sound in the file at [path], which the person has played, and keeps it as [key]. Null where
  /// this device can't, or there is no reading it.
  static Future<VoiceShape?> hear(String key, String path) async {
    if (_heard[key] case final had?) return had;
    if (!RecordingPlayback.opensHere) return null;
    Directory? dir;
    try {
      if (await File(path).length() > biggest || !(await mediaAt(path)).playable) return null;
      dir = await Directory.systemTemp.createTemp('uplink-shape');
      final raw = '${dir.path}/sound.raw';
      final got = await _channel.invokeMethod<Map>('decode', {'path': path, 'track': 0, 'out': raw});
      final rate = (got?['rate'] as num?)?.toInt() ?? RecordingPlayback.rate, channels = (got?['channels'] as num?)?.toInt() ?? 1;
      final plan = core.spaceWavePlan(rate, channels);
      final sound = await core.waveform(path: raw, header: 0, step: plan.step);
      final wave = core.spaceWaveHeard(peaks: sound.peaks, samples: sound.samples, each: plan.each);
      if (wave == null) return null;
      final shape = VoiceShape.from(wave);
      _heard[key] = shape;
      while (_heard.length > _most) {
        _heard.remove(_heard.keys.first);
      }
      return shape;
    } catch (e) {
      debugPrint('voice shape: ${e.runtimeType}');
      return null;
    } finally {
      try {
        dir?.deleteSync(recursive: true);
      } on FileSystemException {
        // The system clears its own temporary folder.
      }
    }
  }
}
