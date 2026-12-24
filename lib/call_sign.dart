import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;

/// Four notes from a stable account identifier and the same four drawn as arcs around a circle. Read
/// round from the top the mark is the tune: further out is higher, longer is longer.
class CallSign {
  CallSign(this.name) {
    final r = _Seeded('sign $name');
    final rhythm = (r.next() * 3.99).floor();
    var step = (r.next() * 5).floor() + 1;
    final pitches = <int>[];
    for (var i = 0; i < 4; i++) {
      pitches.add(step);
      var by = const [-5, -4, -3, -2, 2, 3, 4, 5][(r.next() * 7.99).floor()];
      if (step + by < 0 || step + by > 7) by = -by;
      step = (step + by).clamp(0, 7);
    }
    score = '$rhythm${pitches.join()}';
    _read();
  }

  final String name;

  /// Only the rhythm and four scale steps travel with a DM. Neither the
  /// account address nor a remote audio file is needed to play it.
  late final String score;
  static const _beats = [[.14, .14, .14, .5], [.24, .12, .24, .46], [.12, .24, .12, .56], [.2, .2, .1, .5]];
  static final _valid = RegExp(r'^[0-3][0-7]{4}$');
  static String? readScore(Object? value) => value is String && value.length == 5 && _valid.hasMatch(value) ? value : null;

  static CallSign? fromScore(Object? value) {
    final score = readScore(value);
    return score == null ? null : CallSign._received(score);
  }

  CallSign._received(this.score) : name = '' {
    _read();
  }

  void _read() {
    final beats = _beats[int.parse(score[0])];
    var at = 0.0;
    for (final (i, duration) in beats.indexed) {
      notes.add((at: at, long: duration, step: int.parse(score[i + 1])));
      at += duration;
    }
    length = at;
  }

  /// The film also previews the mark on banners and QR codes. Those remain an experiment.
  static bool on = false;

  final notes = <({double at, double long, int step})>[];
  late final double length;

  /// Eight notes of the A major pentatonic scale in the Orbit sample bank.
  static double hertz(int step) => 440 * math.pow(2, const [0, 2, 4, 7, 9, 12, 14, 16][step] / 12).toDouble();

  static const pitchNames = ['A4', 'B4', 'C♯5', 'E5', 'F♯5', 'A5', 'B5', 'C♯6'];
  static const _frames = 14112, _header = 44;
  static ByteData? _bank;
  static final _strikes = <int, Uint8List>{};

  static Uint8List _blank(ByteData bank, int frames) {
    final wav = Uint8List(_header + frames * 4);
    wav.setRange(0, _header, Uint8List.sublistView(bank, 0, _header));
    final data = ByteData.sublistView(wav);
    data.setUint32(4, wav.length - 8, Endian.little);
    data.setUint32(40, frames * 4, Endian.little);
    return wav;
  }

  /// Stereo placement belongs to the note's position in the phrase. The
  /// fourth note uses the second set of eight strikes, with take 249's decay.
  static Uint8List _strike(ByteData bank, int step, int i) {
    final slot = step + (i == 3 ? 8 : 0);
    return _strikes.putIfAbsent(slot * 2 + (i % 2), () {
      final wav = _blank(bank, _frames);
      final data = ByteData.sublistView(wav);
      final source = _header + slot * _frames * 4;
      for (var j = 0; j < _frames * 4; j += 2) {
        final sample = bank.getInt16(source + (i.isOdd ? j ^ 2 : j), Endian.little);
        data.setInt16(_header + j, sample, Endian.little);
      }
      return wav;
    });
  }

  /// Prepare all four playable keys before the popup becomes interactive.
  /// The mixed phrase uses the very same buffers, including overlapping tails.
  Future<({Uint8List phrase, List<Uint8List> strikes})> prepare() async {
    final bank = _bank ??= await rootBundle.load('assets/callsign/orbit.wav');
    final strikes = [for (final (i, n) in notes.indexed) _strike(bank, n.step, i)];
    final wav = _blank(bank, (notes.last.at * 44100).round() + _frames);
    final data = ByteData.sublistView(wav);
    for (final (i, note) in notes.indexed) {
      final start = _header + (note.at * 44100).round() * 4;
      final strike = ByteData.sublistView(strikes[i]);
      for (var j = 0; j < _frames * 4; j += 2) {
        final mixed = strike.getInt16(_header + j, Endian.little) + data.getInt16(start + j, Endian.little);
        data.setInt16(start + j, mixed.clamp(-32768, 32767), Endian.little);
      }
    }
    return (phrase: wav, strikes: strikes);
  }

  Future<Uint8List> render() async => (await prepare()).phrase;
}

/// The same numbers for the same words on every device, so a sign is the same wherever it is heard.
class _Seeded {
  _Seeded(String seed) : _at = _of(seed);
  int _at;
  static int _of(String s) {
    var h = 0x811c9dc5;
    for (final c in s.codeUnits) {
      // Split the multiply to stay exact on web, where numbers use 53 bits.
      final x = h ^ c;
      h = ((x << 24) + x * 403) & 0xffffffff;
    }
    return h | 1;
  }

  double next() {
    _at ^= (_at << 13) & 0xffffffff;
    _at ^= _at >> 17;
    _at ^= (_at << 5) & 0xffffffff;
    return _at / 0xffffffff;
  }
}
