import 'package:flutter/services.dart';

import '../platform_info.dart';
import 'music_sink.dart';

/// Matches whisper_set in native/whispers/whisper.h. A gate change purges
/// the private buffer. The platform channel orders changes and reads FIFO.
enum MicRoute { room, closed, private }

abstract interface class WhisperAudio {
  bool get needsLiveMic;
  Future<bool> gate(MicRoute route);
  Future<Uint8List?> read();
  Future<bool> listen();
  Future<bool> play(Uint8List pcm, double volume);
  Future<void> close();
}

class NativeWhisperAudio implements WhisperAudio {
  NativeWhisperAudio(this.output);

  static bool get supported => PlatformInfo.isMacOS || PlatformInfo.isIOS || PlatformInfo.isAndroid;
  @override
  bool get needsLiveMic => PlatformInfo.isMacOS || PlatformInfo.isIOS;
  final String Function() output;
  static const _mic = MethodChannel('ghost/voicefx');

  // A separate output-only player. Never add it to RtcMedia.sounds, the
  // music stream, or any WebRTC sender or recorder.
  static const _output = MethodChannel('ghost/whisper');
  final _player = ChannelSink(_output);

  @override
  Future<bool> gate(MicRoute route) async {
    try {
      return await _mic.invokeMethod<bool>('whisperGate', route.index) == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<Uint8List?> read() => _mic.invokeMethod<Uint8List>('whisperRead');

  @override
  Future<bool> listen() => _player.open(output());

  @override
  Future<bool> play(Uint8List pcm, double volume) async {
    // The independent sink expects interleaved 48 kHz stereo. The wire
    // format is 16 kHz mono, signed little-endian 16-bit samples.
    final out = Uint8List(pcm.length * 6);
    var at = 0;
    for (var i = 0; i < pcm.length; i += 2) {
      for (var j = 0; j < 6; j++) {
        out[at++] = pcm[i];
        out[at++] = pcm[i + 1];
      }
    }
    // Queue both platform messages before yielding. A late write must
    // never land on the next person's player after a close/open.
    final gain = _player.set(volume: volume, silent: false);
    final now = await _player.write(out);
    await gain;
    return now != null && now.waiting <= 48000 ~/ 3;
  }

  @override
  Future<void> close() async {
    // Unlike the music player's best-effort close, this acknowledgement
    // must reach the mic gate before any public samples can pass.
    await _output.invokeMethod<void>('close');
  }
}
