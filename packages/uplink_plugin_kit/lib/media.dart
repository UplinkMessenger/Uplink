/// Portable call media. A file contains samples or stock sound IDs. It
/// cannot point a player's decoder at a path, container or network URL.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'format.dart';
import 'program.dart';

final class SoundPad {
  const SoundPad.stock(this.label, String sound) : stock = sound, _samples = null;
  SoundPad.pcm(this.label, List<int> samples) : stock = null, _samples = Uint8List.fromList(samples).asUnmodifiableView() {
    if (samples.any((n) => n < 0 || n > 255)) throw const FormatException('Use unsigned 8-bit PCM samples.');
  }

  static const stockIds = {
    'airhorn',
    'applause',
    'tada',
    'rimshot',
    'drumroll',
    'trombone',
    'crickets',
    'ding',
    'buzzer',
    'boing',
    'pew',
    'whoosh',
  };
  static const rate = 16000;
  static const maxSamples = rate * 10;
  static const maxPads = 16;

  final String label;
  final String? stock;
  final Uint8List? _samples;
  int get samples => _samples?.length ?? 0;

  Map<String, Object> toJson() => {'label': label, if (stock != null) 'stock': stock! else 'pcm': base64Encode(_samples!)};

  static List<SoundPad> parse(Object? raw) {
    if (raw is! List || raw.isEmpty || raw.length > maxPads) throw const FormatException('Provide 1 to 16 sound pads.');
    final pads = <SoundPad>[];
    final names = <String>{};
    var total = 0;
    for (final entry in raw) {
      if (entry is! Map || entry.length != 2) throw const FormatException('A pad needs a label and one sound.');
      final name = entry['label'], stock = entry['stock'], pcm = entry['pcm'];
      if (name is! String || name.isEmpty || name.length > 32 || !packTextOk(name) || !names.add(name)) {
        throw const FormatException('Use unique pad labels of 1 to 32 printable characters.');
      }
      if (stock is String && stockIds.contains(stock)) {
        pads.add(SoundPad.stock(name, stock));
      } else if (pcm is String && pcm.length <= 4 * ((maxSamples + 2) ~/ 3)) {
        final bytes = base64Decode(pcm);
        total += bytes.length;
        if (base64Encode(bytes) != pcm || bytes.isEmpty || total > maxSamples) {
          throw const FormatException('Use at most ten seconds of mono 16 kHz unsigned 8-bit PCM per package.');
        }
        pads.add(SoundPad.pcm(name, bytes));
      } else {
        throw const FormatException('Select a stock ID or supply base64 PCM.');
      }
    }
    return List.unmodifiable(pads);
  }

  /// The host writes a fixed, single-chunk RIFF/WAVE header. Padding is
  /// included in the RIFF size but excluded from the audio data size.
  Uint8List wave() {
    final audio = _samples!;
    final bytes = Uint8List(44 + audio.length + (audio.length & 1));
    final view = ByteData.sublistView(bytes);
    void word(int at, int n) => view.setUint32(at, n, Endian.little);
    void short(int at, int n) => view.setUint16(at, n, Endian.little);
    bytes.setAll(0, 'RIFF'.codeUnits);
    word(4, bytes.length - 8);
    bytes.setAll(8, 'WAVEfmt '.codeUnits);
    word(16, 16);
    short(20, 1);
    short(22, 1);
    word(24, rate);
    word(28, rate);
    short(32, 1);
    short(34, 8);
    bytes.setAll(36, 'data'.codeUnits);
    word(40, audio.length);
    bytes.setAll(44, audio);
    return bytes;
  }
}

/// Only the system's own DJ control can start sharing. Nothing in an
/// expression can start capture, read account details or access raw audio.
final class MusicPanel {
  const MusicPanel.spotify({this.host = false});
  final bool host;
  Map<String, Object> toJson() => {'provider': 'spotify', if (host) 'host': true};

  factory MusicPanel.parse(Object? raw) {
    if (raw is! Map ||
        raw['provider'] != 'spotify' ||
        raw.keys.any((k) => k != 'provider' && k != 'host') ||
        (raw.containsKey('host') && raw['host'] is! bool)) {
      throw const FormatException('Choose the spotify provider and an optional boolean host flag.');
    }
    return MusicPanel.spotify(host: raw['host'] == true);
  }

  static const bindings = {
    'music.title': ValueType.text,
    'music.artist': ValueType.text,
    'music.playing': ValueType.flag,
    'music.waiting': ValueType.integer,
    'music.live': ValueType.flag,
  };
}

class MusicSnapshot {
  const MusicSnapshot({this.title = '', this.artist = '', this.playing = false, this.waiting = 0, this.live = false});
  final String title, artist;
  final bool playing, live;
  final int waiting;
  Map<String, Object> get values => {
    'music.title': title,
    'music.artist': artist,
    'music.playing': playing,
    'music.waiting': waiting,
    'music.live': live,
  };
}
