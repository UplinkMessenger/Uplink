/// A circle's music without loss: what Spotify plays on the DJ's
/// computer, 48 kHz stereo 16-bit as it was captured, packed without loss (FLAC) and sent on a data channel beside the
/// Opus, on the same connection. The Opus goes on all the while and is what is heard until this has played cleanly for a
/// second, and at once when it stops.
///
/// Here, with nothing of the screen or of WebRTC in it: what a chunk is ([MusicChunk]), the listener's side ([LosslessEar]:
/// what waits, clock drift, when it may be heard), and the DJ's ([LosslessWay]: what is dropped for one listener;
/// [LosslessDesk]: who has it at all).
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:uplink_voice/flac.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'music_sink.dart';

/// The label of the channel it goes on.
const losslessLabel = 'music';

/// Frames a second.
const losslessRate = 48000;

/// Some frames of it, as they come: version, flags, count, running number, length, payload (native/voicefx
/// music_pack.h). Read within bounds, and unpacked only where it says nothing that can't be.
class MusicChunk {
  const MusicChunk._(this.at, this.frames, this.flac, this.payload);

  static const head = 12, now = 1;

  /// The longest there may be.
  static const most = head + Flac.most * 4 + 64;

  /// The number of its first frame since the DJ's sound began, and how many there are.
  final int at, frames;
  final bool flac;
  final Uint8List payload;

  /// What version made [bytes]: one that isn't known is not guessed at, and the channel is done with.
  static int? version(Uint8List bytes) => bytes.isEmpty ? null : bytes[0];

  static MusicChunk? read(Uint8List bytes) {
    if (bytes.length > most) return null;
    final chunk = core.musicHeader(bytes, Flac.most);
    return chunk == null ? null : MusicChunk._(chunk.at, chunk.frames, chunk.flac, Uint8List.sublistView(bytes, head));
  }

  /// Its samples, interleaved; null where they are broken.
  Int16List? samples() {
    if (flac) return Flac.read(payload, frames);
    final d = ByteData.sublistView(payload);
    return Int16List.fromList([for (var i = 0; i < frames * 2; i++) d.getInt16(i * 2, Endian.little)]);
  }
}

/// Takes one frame out of [lr], or puts one in, where it is heard least: at the smallest step between neighbours. The
/// DJ's clock and this device's are never quite the same, and this is all that is ever done about it.
abstract final class Drift {
  static Int16List fewer(Int16List x) => core.musicDrift(x, false) as Int16List;
  static Int16List more(Int16List x) => core.musicDrift(x, true) as Int16List;
}

/// The listener's side: chunks in ([take]), the player fed, and said when it may be heard in the Opus's place ([onHeard])
/// and when it isn't to be tried any more for now ([onGiveUp]).
class LosslessEar {
  LosslessEar({required this.sink, required this.onHeard, required this.onGiveUp, DateTime Function()? clock}) : clock = clock ?? DateTime.now;
  final MusicSink sink;

  /// The music is heard from here now (the Opus is to be silent), or it isn't (the Opus is to be heard, at once).
  final void Function(bool on) onHeard;

  /// Nothing more is taken: the connection can't keep up, or what comes is nothing this build knows.
  final void Function(LosslessWhy why) onGiveUp;
  final DateTime Function() clock;

  /// What waits before any of it is played: 600 ms. Past [most] of it waiting, what comes is let go of.
  static const start = losslessRate * 6 ~/ 10, most = losslessRate * 2;

  /// How long it plays, unheard, before it is heard in the Opus's place.
  static const proving = losslessRate;

  /// A gap no longer than this is played as silence, so what comes after keeps its time; past it everything starts again.
  static const gapMost = losslessRate;

  /// How far what waits may be from [start], and how near it is brought back to, before the clocks are evened out.
  static const driftMost = losslessRate ~/ 12, driftNear = losslessRate ~/ 50;

  /// Left waiting when nothing has come: the Opus is heard from here, before the player runs out.
  static const low = losslessRate * 12 ~/ 100;

  /// This many times in trouble within [strikeWindow], and it isn't tried any more for now.
  static const strikes = 3, strikeWindow = Duration(seconds: 60);

  bool _opened = false, _opening = false, _closed = false, _priming = true, _heard = false;
  int? _next;
  final List<Int16List> _held = [];
  int _heldFrames = 0;

  /// What the player had waiting when it last said, what has been given to it since, and how often it had run out (-1:
  /// not known since it last began).
  int _waiting = 0, _flying = 0, _dry = -1;

  /// What was written to it since it last began, for the second it has to prove.
  int _given = 0;
  double? _fill;
  int _evening = 0;
  Timer? _lowTimer;
  final List<DateTime> _troubles = [];

  /// Whether the DJ plays: while they don't, nothing coming is no trouble.
  bool get playing => _playing;
  bool _playing = true, _paused = false;
  set playing(bool on) {
    _playing = on;
    if (!on) _paused = true;
  }

  bool get heard => _heard;

  /// For whoever wants to know: the frames written, the chunks that were broken, gaps, repeats, and frames put in or out.
  int written = 0, broken = 0, gaps = 0, repeats = 0, evened = 0;

  final List<({int to, double peak})> _peaks = [];

  /// How loud what plays now is, 0 to 1.
  double level() {
    final at = written - (_waiting + _flying);
    while (_peaks.length > 1 && _peaks.first.to < at) {
      _peaks.removeAt(0);
    }
    return _priming || _peaks.isEmpty ? 0 : _peaks.first.peak;
  }

  /// A message of the channel's.
  void take(Uint8List bytes) {
    if (_closed) return;
    final c = MusicChunk.read(bytes);
    if (c == null) {
      final v = MusicChunk.version(bytes);
      if (v != null && v != MusicChunk.now) return _giveUp(LosslessWhy.version);
      return _bad();
    }
    if (_playing) _paused = false;
    final next = _next;
    if (next != null && c.at < next) {
      // Come before, or come late: what is played is never gone back on.
      repeats++;
      return;
    }
    // More than the player may hold: someone sends faster than it plays, or it does not play.
    if (_waiting + _flying + _heldFrames + c.frames > most) {
      _reset();
      _trouble();
      return;
    }
    final lr = c.samples();
    if (lr == null) return _bad();
    if (next != null && c.at > next) {
      gaps++;
      final gap = c.at - next;
      _trouble();
      if (_closed) return;
      if (gap > gapMost) {
        _reset();
      } else if (!_priming) {
        _give(Int16List(gap * 2));
      }
    }
    _next = c.at + c.frames;
    if (_priming) {
      _held.add(lr);
      _heldFrames += c.frames;
      unawaited(_begin());
      return;
    }
    _give(_even(lr));
  }

  void _bad() {
    broken++;
    _trouble();
  }

  Future<void> _begin() async {
    if (_heldFrames < start || _opening) return;
    if (!_opened) {
      _opening = true;
      final ok = await sink.open(device).catchError((_) => false);
      _opening = false;
      if (_closed) {
        if (ok) unawaited(sink.close().catchError((_) {}));
        return;
      }
      if (!ok) return _giveUp(LosslessWhy.sink);
      _opened = true;
      await sink.set(volume: _volume, silent: true).catchError((_) {});
      if (_closed || _heldFrames < start) return;
    }
    _priming = false;
    _given = 0;
    _fill = null;
    _dry = -1;
    _paused = !_playing;
    final held = _held.toList();
    _held.clear();
    _heldFrames = 0;
    for (final lr in held) {
      _give(lr);
    }
  }

  Int16List _even(Int16List lr) {
    final fill = _fill;
    if (fill == null) return lr;
    _evening = core.musicAdjust(_evening, fill - start);
    if (_evening == 0) return lr;
    evened++;
    return _evening > 0 ? Drift.fewer(lr) : Drift.more(lr);
  }

  void _give(Int16List lr) {
    final n = lr.length ~/ 2;
    written += n;
    _given += n;
    _flying += n;
    var peak = 0;
    for (final v in lr) {
      peak = math.max(peak, v.abs());
    }
    _peaks.add((to: written, peak: peak / 32768));
    if (_peaks.length > 200) _peaks.removeAt(0);
    final bytes = ByteData(lr.length * 2);
    for (var i = 0; i < lr.length; i++) {
      bytes.setInt16(i * 2, lr[i], Endian.little);
    }
    unawaited(sink.write(bytes.buffer.asUint8List()).then((now) => _said(n, now)).catchError((_) => _said(n, null)));
  }

  void _said(int frames, SinkNow? now) {
    _flying = math.max(0, _flying - frames);
    if (_closed) return;
    if (now == null) return _giveUp(LosslessWhy.sink);
    // What ran out while it waited to begin is no trouble.
    final ran = _dry >= 0 && now.dry > _dry;
    if (_priming) return;
    _dry = now.dry;
    _waiting = now.waiting;
    if (ran) {
      // It ran out though it was not foreseen ([_runLow]): begun again.
      _restart();
      _trouble(quiet: _paused);
      return;
    }
    // Smoothed over some seconds, as what comes does not come evenly; with what was given and not answered for yet.
    final f = _fill, fill = (_waiting + _flying).toDouble();
    _fill = f == null ? fill : f + (fill - f) * 0.02;
    _watchLow();
    if (!_heard && _given - _waiting - _flying >= proving) _hear(true);
  }

  /// Told when no more has come and little is left: [low] frames before the player runs out.
  void _watchLow() {
    _lowTimer?.cancel();
    final ms = (_waiting + _flying - low) * 1000 ~/ losslessRate;
    _lowTimer = Timer(Duration(milliseconds: math.max(0, ms)), _runLow);
  }

  void _runLow() {
    if (_closed || _priming) return;
    _restart();
    // Nothing coming is trouble only where something should be: paused, the Opus has nothing in it either.
    _trouble(quiet: _paused || !_playing);
  }

  /// Waits for [start] again, with what the player has left played out.
  void _restart() {
    _lowTimer?.cancel();
    _priming = true;
    _given = 0;
    _fill = null;
    _evening = 0;
    _held.clear();
    _heldFrames = 0;
  }

  /// Everything from the beginning: nothing that came is kept.
  void _reset() {
    _restart();
    _next = null;
    _waiting = 0;
    unawaited(sink.clear().catchError((_) {}));
  }

  /// Not clean: the Opus is heard at once, and the second to prove begins again. [quiet]: it counts for nothing more.
  void _trouble({bool quiet = false}) {
    _hear(false);
    _given = 0;
    if (quiet) return;
    final now = clock();
    _troubles.removeWhere((t) => now.difference(t) >= strikeWindow);
    _troubles.add(now);
    if (_troubles.length >= strikes) _giveUp(LosslessWhy.slow);
  }

  void _hear(bool on) {
    if (_heard == on) return;
    _heard = on;
    onHeard(on);
    _tune();
  }

  // --- how loud, and where ---------------------------------------------------------------------------------------------

  double _volume = 1;
  bool _silent = false;
  String device = '';

  void set({required double volume, required bool silent}) {
    if (volume == _volume && silent == _silent) return;
    _volume = volume;
    _silent = silent;
    _tune();
  }

  void _tune() {
    if (_opened && !_closed) unawaited(sink.set(volume: _volume, silent: _silent || !_heard).catchError((_) {}));
  }

  void output(String to) {
    if (to == device) return;
    device = to;
    if (_opened && !_closed) unawaited(sink.output(to).catchError((_) {}));
  }

  void _giveUp(LosslessWhy why) {
    if (_closed) return;
    close();
    onGiveUp(why);
  }

  /// Ends it: the Opus is heard, and the player is let go of.
  void close() {
    if (_closed) return;
    _hear(false);
    _closed = true;
    _lowTimer?.cancel();
    _held.clear();
    _heldFrames = 0;
    if (_opened) unawaited(sink.close().catchError((_) {}));
  }
}

/// Why a listener has the Opus and not the music without loss; [word] is what is said of it between devices.
enum LosslessWhy {
  /// Switched off on this device.
  off(''),

  /// The DJ's build is from before it.
  old(''),

  /// This device has no player for it.
  device(''),

  /// The sound comes out of a speaker, and the microphone would send it back ([MusicTo.speakers]).
  speakers(''),

  /// The system doesn't say whether it is worn, and neither has this device's person ([MusicTo.unknown]).
  unknown(''),

  /// A Bluetooth headset in a call.
  callHeadset(''),

  /// The connection goes through the relay, which is never sent it.
  relay('relay'),

  /// The connection, or the DJ's, can't keep up: tried again later.
  slow('slow'),

  /// As many as the DJ's connection can send it to have it already.
  full('full'),

  /// The player could not be opened, or stopped.
  sink(''),

  /// The DJ's build sends it in a way this one doesn't know.
  version('');

  const LosslessWhy(this.word);
  final String word;

  static LosslessWhy? said(Object? word) => word is! String || word.isEmpty ? null : values.where((w) => w.word == word).firstOrNull;

  /// In plain words, for this device's person.
  String get words => switch (this) {
        off => 'Lossless music is off on this device.',
        old => 'The DJ\'s version of Uplink doesn\'t send it.',
        device => 'This device can\'t play it without loss: it hears the high quality stream.',
        speakers => 'On speakers your microphone would send the music back to the call. Wear headphones for lossless.',
        unknown => 'This device can\'t tell whether you wear headphones. On speakers your microphone would send the music back to the call.',
        callHeadset => 'Your Bluetooth headset is in a call, and plays everything at a call\'s quality until its microphone is let go of. Choose another microphone, or wired headphones.',
        relay => 'Your connection to the DJ goes through the relay, which isn\'t sent lossless music.',
        slow => 'The connection to the DJ can\'t keep up with lossless right now. It is tried again by itself.',
        full => 'As many people as the DJ\'s connection can send lossless to have it already.',
        sink => 'The player on this device couldn\'t be opened.',
        version => 'The DJ\'s version sends lossless in a way this one doesn\'t know. Update Uplink.',
      };
}

/// One listener's chunks on their way out of the DJ's device, where Dart sends them (a PC; a Mac's are sent natively,
/// LosslessWay in macos/Runner/MusicLink.swift, and by the same rule): what can't be sent in time is dropped, whole
/// chunks and the oldest first, rather than queued.
class LosslessWay {
  LosslessWay({required this.send, required this.buffered});

  /// Gives WebRTC a chunk; and what it has not sent, in bytes.
  final Future<void> Function(Uint8List chunk) send;
  final Future<int> Function() buffered;

  static const mostChunks = 5, mostWaiting = 48 * 1024;

  /// The channel is open; and it is known that the connection goes through no relay.
  bool isOpen = false, allowed = false;
  int sent = 0, bytes = 0, dropped = 0;
  final List<Uint8List> _held = [];
  int _waiting = 0;
  bool _asking = false;

  void push(Uint8List chunk) {
    if (!isOpen || !allowed) {
      _held.clear();
      return;
    }
    _held.add(chunk);
    _drain();
    while (_held.length > mostChunks) {
      _held.removeAt(0);
      dropped++;
    }
    unawaited(_ask());
  }

  void _drain() {
    while (_held.isNotEmpty && _waiting + _held.first.length <= mostWaiting) {
      final c = _held.removeAt(0);
      _waiting += c.length;
      sent++;
      bytes += c.length;
      unawaited(send(c).catchError((_) {}));
    }
  }

  Future<void> _ask() async {
    if (_asking) return;
    _asking = true;
    try {
      _waiting = await buffered();
      if (isOpen && allowed) _drain();
    } catch (_) {
    } finally {
      _asking = false;
    }
  }
}

/// How it goes for one listener, as the DJ's device has it: [relay] null until it is known.
typedef LosslessState = ({bool open, int bytes, int dropped, bool? relay});

/// What the DJ's device is to do for [id]: begin ([LosslessBegin]), end, with why ([LosslessEnd]), or only tell them how it
/// stands ([LosslessTell]).
sealed class LosslessDo {
  const LosslessDo(this.id);
  final String id;
}

class LosslessBegin extends LosslessDo {
  const LosslessBegin(super.id);
}

class LosslessEnd extends LosslessDo {
  const LosslessEnd(super.id, this.why);
  final LosslessWhy why;
}

class LosslessTell extends LosslessDo {
  const LosslessTell(super.id, this.why);
  final LosslessWhy? why;
}

/// Who has the music without loss, at the DJ's: those who asked, as many as the connection out of here takes, never
/// through a relay (each way is shut natively until it is known to go through none), and again after a while for whoever
/// could not keep up.
class LosslessDesk {
  LosslessDesk({required this.clock});
  final DateTime Function() clock;

  /// How many it begins with, and never more.
  static const begins = 6;

  /// This many chunks dropped within [dropWindow], and the listener has the Opus for a while: [rests], and longer each time.
  static const dropsMost = 10, dropWindow = Duration(seconds: 10);
  static const rests = [Duration(minutes: 1), Duration(minutes: 2), Duration(minutes: 4), Duration(minutes: 8)];

  /// Kept up with for this long and the next rest is a short one again.
  static const wellAfter = Duration(minutes: 10);

  /// With no such trouble for this long, one more may have it than the last left.
  static const growsEvery = Duration(minutes: 5);

  /// A connection often begins through the relay and goes on directly a moment later: said only past this.
  static const relayedFor = Duration(seconds: 10);

  core.MusicDistribution? _state;
  bool get isEmpty => _state?.listeners.isEmpty ?? true;
  int get cap => _state?.cap ?? begins;
  int get having => _state?.having ?? 0;
  double get bitsPerSecond => _state?.bits ?? 0;

  void _update(String action, {String id = '', bool on = false, bool slow = false,
      Map<String, LosslessState> reports = const {}}) {
    _state = core.musicDistribute(state: _state, action: action, id: id, on: on, slow: slow,
      now: clock().millisecondsSinceEpoch, reports: [
        for (final entry in reports.entries)
          (id: entry.key, bytes: entry.value.bytes, dropped: entry.value.dropped, open: entry.value.open, relay: entry.value.relay),
      ]);
  }

  void asked(String id, {required bool wants}) => _update('ask', id: id, on: wants);
  void offered(String id, {required bool channel}) => _update('offer', id: id, on: channel);
  void said(String id, {required bool wants, bool slow = false}) => _update('say', id: id, on: wants, slow: slow);
  void gone(String id) => _update('leave', id: id);
  void clear() => _state = null;

  List<LosslessDo> look(Map<String, LosslessState> now) {
    _update('look', reports: now);
    return [
      for (final command in _state!.instructions)
        switch (command.action) {
          'begin' => LosslessBegin(command.id),
          'end' => LosslessEnd(command.id, LosslessWhy.values.byName(command.why!)),
          _ => LosslessTell(command.id, LosslessWhy.said(command.why)),
        },
    ];
  }
}
