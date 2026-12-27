import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:uplink_core/uplink_core.dart' as core;

/// Four notes from a stable account identifier and the same four drawn as arcs around a circle. Read
/// round from the top the mark is the tune: further out is higher, longer is longer.
class CallSign {
  CallSign(this.name) {
    score = core.profileScore(name);
    _read();
  }

  final String name;

  /// Only the rhythm and four scale steps travel with a DM. Neither the
  /// account address nor a remote audio file is needed to play it.
  late final String score;
  static String? readScore(Object? value) => value is String && core.profileNotes(value) != null ? value : null;

  static CallSign? fromScore(Object? value) {
    final score = readScore(value);
    return score == null ? null : CallSign._received(score);
  }

  CallSign._received(this.score) : name = '' {
    _read();
  }

  void _read() {
    for (final n in core.profileNotes(score)!) {
      notes.add((at: n.at, long: n.duration, step: n.step));
    }
    length = notes.last.at + notes.last.long;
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
