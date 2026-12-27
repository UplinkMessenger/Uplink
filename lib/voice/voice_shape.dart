/// How loud a voice message is from its start to its end, which is what it is drawn as (lib/ui/calls/voice_strands.dart).
///
/// Whoever records one sends its shape with it (`wf` on the message, lib/voice/hangout.dart): the microphone's own
/// readings, so nothing has to be opened to draw it. One that came without, from an app before this or as a text, has
/// its shape read out of the sound once it is played (lib/voice/heard_shapes.dart), and lies quiet until then.
library;

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

@immutable
class VoiceShape {
  VoiceShape.from(core.SpaceWave wave) : levels = List.unmodifiable(wave.levels), seconds = wave.seconds, said = wave.said;

  /// [readings] of any number, each 0 to 1, over [length].
  factory VoiceShape.of(List<double> readings, Duration length) => VoiceShape.from(core.spaceWave(readings, length.inMicroseconds));

  static final limits = core.spaceWaveLimits();
  static final many = limits.levels, longest = limits.longest;
  static final quiet = VoiceShape.of(const [], Duration.zero);

  /// Each 0 to 1, from the start of the sound to its end.
  final List<double> levels;

  /// How long it runs; 0 where nobody said.
  final int seconds;
  Duration get length => Duration(seconds: seconds);

  /// As it travels, `12:0137…`, the seconds followed by a hexadecimal digit for each level.
  final String said;

  static VoiceShape? read(Object? said) {
    if (said is! String) return null;
    final wave = core.spaceWaveRead(said);
    return wave == null ? null : VoiceShape.from(wave);
  }

  @override
  bool operator ==(Object other) => other is VoiceShape && other.seconds == seconds && listEquals(other.levels, levels);
  @override
  int get hashCode => Object.hash(seconds, Object.hashAll(levels));
}
