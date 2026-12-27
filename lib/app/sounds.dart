import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../me/call_sign.dart';
import '../desktop/linux_sounds.dart';
import '../platform_info.dart';
import '../web/page_sound.dart';

/// The three stereo mixes of the Orbit instruments. Bounce keeps the original
/// asset paths, which are also used by the Android notification resources.
enum SoundMotion {
  center, bounce, orbit;

  String asset(UiSound sound) => this == bounce ? sound.file : '$name/${sound.file}';
}

/// The 17 Orbit interface sounds in assets/sounds/. File names
/// are also preference keys, shared with Android's system notifications.
enum UiSound {
  // Calls
  ringIn('incoming-call'),
  ringOut('outgoing-call'),
  mute('mute'),
  unmute('unmute'),
  deafen('deafen'),
  undeafen('undeafen'),
  userJoined('user-joined'),
  connected('connected'),
  disconnected('disconnected'),
  userMoved('user-moved'),
  pushToTalkOn('ptt-on'),
  pushToTalkOff('ptt-off'),
  streamStarted('stream-started'),
  streamEnded('stream-ended'),
  // Messages
  messageIn('new-message'),
  messageFailed('error'),
  notification('notification');

  const UiSound(this.file);

  /// Its file's name in assets/sounds/, without the ending.
  final String file;

  String get preference => 'sound_$file';

  /// Incoming calls and messages play at full volume. Ringback is quieter.
  bool get loud => this == messageIn || this == ringIn;
}

/// Plays the interface sounds, and holds the person's choices about them (on or off, how loud the quieter ones are).
class Sounds {
  Sounds._();
  static final Sounds instance = Sounds._();

  static const _channel = MethodChannel('ghost/sound');

  /// The loudness of every sound but ringing and a new message, unless changed: a third.
  static const quietDefault = 33;

  AppState? _app;

  /// The sound files read so far, by name, as they are in the app's assets.
  final Map<String, Uint8List> _files = {};
  final Map<String, List<double>> _peaks = {};

  /// An audition occupies the ring player's slot, but plays just once. A real
  /// ring always takes precedence, even while an asset is still loading.
  final previewing = ValueNotifier<UiSound?>(null);
  Timer? _previewEnd;
  int _generation = 0;
  bool _callsign = false;

  /// The sound playing over and over now, where one is.
  UiSound? _looping;

  /// Given the app's choices, once they are read. Until then every sound is on, at its defaults.
  void start(AppState app) {
    stopPreview();
    stopLoop();
    _app = app;
    _page?.ready();
  }

  /// The page's own player, in a browser (GMFB-168), which has nothing behind the sounds' channel; null elsewhere.
  final PageSound? _page = kIsWeb ? PageSound() : null;

  LinuxSounds? _linux;

  bool get on => _app?.flag('sounds') ?? true;
  void setOn(bool v) {
    if (!v) {
      stopPreview();
      stopLoop();
    }
    _app?.setFlag('sounds', v);
  }

  core.SoundPlan _plan(UiSound sound, [String action = 'play']) => core.soundPlan(
    sound: sound.file, motion: _app?.choice('sound_motion', '') ?? '', quiet: _app?.choice('sound_quiet', '') ?? '',
    on: on, enabled: enabled(sound), previewing: previewing.value?.file, looping: _looping?.file, action: action,
  );

  SoundMotion get motion => SoundMotion.values.byName(_plan(UiSound.messageIn).motion);

  void setMotion(SoundMotion value) {
    if (value == motion || _app == null) return;
    final playing = previewing.value;
    if (playing != null) stopPreview();
    _app!.set('sound_motion', value.name);
    if (playing != null) preview(playing);
  }

  bool enabled(UiSound sound) => _app?.flag(sound.preference) ?? true;

  void setEnabled(UiSound sound, bool value) {
    if (!value) {
      if (previewing.value == sound) stopPreview();
      stopLoop(sound);
    }
    _app?.setFlag(sound.preference, value);
  }

  int get quiet => _plan(UiSound.messageIn).quiet;

  void setQuiet(int v) {
    if (v <= 0) {
      if (_callsign || previewing.value?.loud == false) stopPreview();
      if (_looping?.loud == false) stopLoop();
    }
    _app?.set('sound_quiet', '${v.clamp(0, 100)}');
  }

  double _volume(UiSound sound) => _plan(sound).volume;

  void play(UiSound sound) {
    if (_plan(sound).play) unawaited(_play(sound));
  }

  /// Incoming callsigns use the normal message mix and output. They never
  /// occupy the preview player or stop a ringing call.
  Future<void> playMessage(CallSign sign) async {
    final app = _app;
    if (!_plan(UiSound.messageIn).play) return;
    try {
      final wav = await sign.render();
      if (app != _app || !_plan(UiSound.messageIn).play) return;
      await _dispatch('message-callsign', wav, _volume(UiSound.messageIn), _generation,
          loop: false, preview: false, recording: wav);
    } catch (_) {
      if (app == _app) play(UiSound.messageIn);
    }
  }

  /// An explicit audition works even for a disabled event, without enabling
  /// it or changing the mix. Turning off all sounds silences previews too.
  void preview(UiSound sound) {
    final plan = _plan(sound, 'preview');
    if (plan.stopPreview) stopPreview();
    if (!plan.preview) return;
    previewing.value = sound;
    unawaited(_play(sound, preview: true));
  }

  void stopPreview() {
    if (previewing.value == null && !_callsign) return;
    _callsign = false;
    _previewEnd?.cancel();
    previewing.value = null;
    _stop();
  }

  void loop(UiSound sound) {
    final plan = _plan(sound, 'loop');
    if (plan.stopPreview) stopPreview();
    if (plan.stopLoop) stopLoop();
    if (!plan.startLoop) return;
    _looping = sound;
    unawaited(_play(sound, loop: true));
  }

  void stopLoop([UiSound? only]) {
    if (_looping == null || (only != null && _looping != only)) return;
    _looping = null;
    _stop();
  }

  void _stop() {
    _generation++;
    final page = _page;
    if (page != null) return page.stop();
    if (_linux != null) return _linux!.stop();
    unawaited(_channel.invokeMethod<void>('stop').catchError((_) {}));
  }

  /// The speaker or headset chosen for calls (Settings › Voice and video), which the ring and every other sound play
  /// through too; empty for the system's own. The Mac's player plays through it (Sounds.swift); the others' through
  /// the system's own.
  String get output => _app?.choice('voice_output', '') ?? '';

  Future<Uint8List> _load(String asset) async =>
      _files[asset] ??= Uint8List.sublistView(await rootBundle.load('assets/sounds/$asset.wav'));

  /// Skip metadata when calculating volume, waveform and preview duration.
  static ByteData _pcm(Uint8List wav) {
    final data = ByteData.sublistView(wav);
    var at = 12;
    while (at + 8 <= wav.length) {
      final size = data.getUint32(at + 4, Endian.little);
      final start = at + 8;
      if (size > wav.length - start) break;
      if (data.getUint32(at, Endian.big) == 0x64617461) { // "data"
        return ByteData.sublistView(wav, start, start + size);
      }
      at = start + size + (size & 1);
    }
    throw const FormatException('Missing or truncated WAV data chunk');
  }

  /// Use the WAV byte rate so stereo previews end with the audio.
  @visibleForTesting
  static Duration duration(Uint8List wav) {
    final rate = ByteData.sublistView(wav).getUint32(28, Endian.little);
    return Duration(microseconds: _pcm(wav).lengthInBytes * Duration.microsecondsPerSecond ~/ rate);
  }

  /// Both channels of a stereo frame contribute to the same waveform bar.
  Future<List<double>> waveform(UiSound sound) async {
    final asset = motion.asset(sound);
    if (_peaks.containsKey(asset)) return _peaks[asset]!;
    final data = _pcm(await _load(asset));
    final frames = data.lengthInBytes ~/ 4;
    const count = 36;
    final peaks = List.filled(count, 0);
    var max = 1;
    for (var i = 0; i < frames; i++) {
      final left = data.getInt16(i * 4, Endian.little).abs();
      final right = data.getInt16(i * 4 + 2, Endian.little).abs();
      final sample = left > right ? left : right;
      final bar = i * count ~/ frames;
      if (sample > peaks[bar]) peaks[bar] = sample;
      if (sample > max) max = sample;
    }
    return _peaks[asset] = [for (final p in peaks) p / max];
  }

  /// The callsign shares the audition slot. It can never take over a real ring.
  void playCallsign(Uint8List wav) {
    if (!on || quiet == 0 || _looping != null) return;
    stopPreview();
    _callsign = true;
    final generation = _generation;
    _previewEnd = Timer(duration(wav), () => _callsign = false);
    unawaited(_dispatch('callsign', wav, quiet / 100, generation, loop: false, preview: true, recording: wav)
        .catchError((_) { if (generation == _generation) _callsign = false; }));
  }

  void stopCallsign() {
    if (_callsign) stopPreview();
  }

  Future<void> _dispatch(String name, Uint8List wav, double volume, int generation,
      {required bool loop, required bool preview, Uint8List? recording}) async {
    final linux = _linux, page = _page;
    if (linux != null) {
      await linux.play(name, volume, loop: loop, preview: preview, recording: recording);
    } else if (page != null) {
      await page.play(scaled(wav, volume), loop: loop, preview: preview, output: output);
    } else {
      try {
        await _channel.invokeMethod<void>('play', {
          'name': name, 'bytes': scaled(wav, volume), 'loop': loop, 'preview': preview, 'output': output,
        });
      } on MissingPluginException {
        if (!PlatformInfo.isLinux || generation != _generation) rethrow;
        await (_linux ??= LinuxSounds()).play(name, volume, loop: loop, preview: preview, recording: recording);
      }
    }
  }

  Future<void> _play(UiSound sound, {bool loop = false, bool preview = false}) async {
    final generation = _generation;
    try {
      final asset = motion.asset(sound);
      final wav = await _load(asset);
      if ((loop || preview) && generation != _generation) return;
      if (!on || (!preview && !enabled(sound)) || _volume(sound) == 0) return;
      await _dispatch(asset, wav, _volume(sound), generation, loop: loop, preview: preview);
      if (preview && generation == _generation) {
        _previewEnd = Timer(duration(wav), () => previewing.value = null);
      }
    } catch (_) {
      // No player on this device, or no file: the app goes on quietly.
      if (generation == _generation) {
        if (preview) previewing.value = null;
        if (loop) _looping = null;
      }
    }
  }

  /// [wav] (16-bit PCM) at [volume] of its loudness: the samples multiplied, so every device plays it alike.
  @visibleForTesting
  static Uint8List scaled(Uint8List wav, double volume) {
    if (volume >= 0.999) return wav;
    final out = Uint8List.fromList(wav);
    final data = _pcm(out);
    for (var i = 0; i + 1 < data.lengthInBytes; i += 2) {
      data.setInt16(i, (data.getInt16(i, Endian.little) * volume).round().clamp(-32768, 32767), Endian.little);
    }
    return out;
  }
}
