/// How loud a voice message is from its start to its end, which is what it is drawn as (lib/ui/calls/voice_strands.dart).
///
/// Whoever records one sends its shape with it (`wf` on the message, lib/voice/hangout.dart): the microphone's own
/// readings, so nothing has to be opened to draw it. One that came without, from an app before this or as a text, has
/// its shape read out of the sound once it is played (lib/voice/heard_shapes.dart), and lies quiet until then.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

@immutable
class VoiceShape {
  const VoiceShape._(this.levels, this.seconds);

  /// [readings] of any number, each 0 to 1, over [length]: the loudest of them is as loud as it is drawn.
  factory VoiceShape.of(List<double> readings, Duration length) {
    // Whole seconds gone by, as the clock over a recording counts them.
    final seconds = length > Duration.zero ? length.inSeconds.clamp(1, longest) : 0;
    final loudest = readings.fold<double>(0, math.max);
    // Nothing but the room: not made to look like speech.
    if (readings.isEmpty || loudest < .012) return VoiceShape._(quiet.levels, seconds);
    final levels = <double>[
      for (var i = 0; i < many; i++)
        () {
          final from = i * readings.length / many, to = (i + 1) * readings.length / many;
          // Fewer readings than places: between the two nearest. More: half the loudest of its stretch, half the whole.
          if (readings.length <= many) {
            final at = math.min((from + to) / 2, readings.length - 1.0), a = at.floor(), b = math.min(a + 1, readings.length - 1);
            return readings[a] + (readings[b] - readings[a]) * (at - a);
          }
          final part = readings.sublist(from.floor(), math.max(from.floor() + 1, math.min(to.ceil(), readings.length)));
          return (part.fold<double>(0, math.max) + part.fold<double>(0, (n, v) => n + v) / part.length) / 2;
        }(),
    ];
    final most = levels.fold<double>(1e-6, math.max);
    return VoiceShape._(List.unmodifiable([for (final v in levels) ((v / most).clamp(0.0, 1.0) * 15).round() / 15]), seconds);
  }

  /// How many levels, and the most seconds one says it runs.
  static const many = 48, longest = 9999;

  /// One whose sound nobody has said anything of yet.
  static final quiet = VoiceShape._(List.filled(many, 1 / 15), 0);

  /// Each 0 to 1, from the start of the sound to its end.
  final List<double> levels;

  /// How long it runs; 0 where nobody said.
  final int seconds;
  Duration get length => Duration(seconds: seconds);

  static final _written = RegExp(r'^(\d{1,4}):([0-9a-f]{48})$');

  /// As it travels, `12:0137…`: the seconds, then a hexadecimal digit for each level.
  String get said => '$seconds:${[for (final v in levels) (v * 15).round().toRadixString(16)].join()}';

  /// From what a message said; null where it is not a shape.
  static VoiceShape? read(Object? said) {
    if (said is! String || said.length > 5 + many) return null;
    final m = _written.firstMatch(said);
    if (m == null) return null;
    return VoiceShape._(List.unmodifiable([for (final c in m[2]!.split('')) int.parse(c, radix: 16) / 15]), int.parse(m[1]!));
  }

  @override
  bool operator ==(Object other) => other is VoiceShape && other.seconds == seconds && listEquals(other.levels, levels);
  @override
  int get hashCode => Object.hash(seconds, Object.hashAll(levels));
}
