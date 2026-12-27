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

  static final _limits = core.musicThresholds();
  static final start = _limits.start, most = _limits.most, proving = _limits.proving;
  static final gapMost = _limits.gap, driftMost = _limits.driftMost, driftNear = _limits.driftNear;
  static final low = _limits.low, strikes = _limits.strikes, strikeWindow = Duration(microseconds: _limits.window);

  core.MusicBuffer _buffer = core.musicBuffer();
  final List<Int16List> _held = [];
  Timer? _lowTimer;

  bool get playing => _buffer.playing;
  set playing(bool on) => _step(on ? core.MusicBufferEvent.play : core.MusicBufferEvent.pause);
  bool get heard => _buffer.heard;

  /// What the player was given and what the connection skipped or corrected.
  int written = 0;
  int get broken => _buffer.broken;
  int get gaps => _buffer.gaps;
  int get repeats => _buffer.repeats;
  int get evened => _buffer.evened;

  final List<({int to, double peak})> _peaks = [];

  /// How loud what plays now is, 0 to 1.
  double level() {
    final at = written - (_buffer.waiting + _buffer.flying);
    while (_peaks.length > 1 && _peaks.first.to < at) {
      _peaks.removeAt(0);
    }
    return _buffer.priming || _peaks.isEmpty ? 0 : _peaks.first.peak;
  }

  /// A message of the channel's. Decode the PCM locally, leaving its timing to the core.
  void take(Uint8List bytes) {
    if (_buffer.closed) return;
    final c = MusicChunk.read(bytes);
    if (c == null) {
      final v = MusicChunk.version(bytes);
      return _step(v != null && v != MusicChunk.now ? core.MusicBufferEvent.unsupported : core.MusicBufferEvent.broken);
    }
    final lr = c.samples();
    _step(lr == null ? core.MusicBufferEvent.corrupt : core.MusicBufferEvent.data, at: c.at, frames: c.frames, samples: lr);
  }

  /// The PCM stays here until the core asks for it to be written or let go.
  void _step(core.MusicBufferEvent event, {int at = 0, int frames = 0, Int16List? samples, SinkNow? report}) {
    final action = core.musicPlayout(
      buffer: _buffer, event: event, now: clock().microsecondsSinceEpoch, at: at,
      frames: frames, waiting: report?.waiting ?? 0, dry: report?.dry ?? 0,
    );
    _buffer = action.buffer;
    if (action.restart || _buffer.closed) {
      _lowTimer?.cancel();
      _held.clear();
    }
    // Overflow discards the old buffer immediately. When a new batch replaces
    // it after a gap, silence the player first, then clear it before queuing.
    if (action.clear && !action.hold) unawaited(sink.clear().catchError((_) {}));
    if (action.hear case final on?) {
      onHeard(on);
      _tune(closing: action.close);
    }
    if (action.close) unawaited(sink.close().catchError((_) {}));
    if (action.why case final word?) onGiveUp(LosslessWhy.values.byName(word));
    if (_buffer.closed) return;
    if (action.hold) {
      if (action.clear) unawaited(sink.clear().catchError((_) {}));
      _held.add(samples!);
    }
    if (action.open) unawaited(_open());
    if (action.silence) unawaited(_silence());
    if (action.flush) {
      final held = _held.toList();
      _held.clear();
      held.forEach(_give);
    }
    if (action.gap != 0) _give(Int16List(action.gap * 2));
    if (action.write) {
      _give(switch (_buffer.adjust) {
        1 => Drift.fewer(samples!),
        -1 => Drift.more(samples!),
        _ => samples!,
      });
    }
    if (action.watch case final ms?) {
      _lowTimer?.cancel();
      _lowTimer = Timer(Duration(milliseconds: ms), () => _step(core.MusicBufferEvent.low));
    }
  }

  Future<void> _open() async {
    final ok = await sink.open(device).catchError((_) => false);
    _step(ok ? core.MusicBufferEvent.opened : core.MusicBufferEvent.failed);
  }

  Future<void> _silence() async {
    await sink.set(volume: _volume, silent: true).catchError((_) {});
    _step(core.MusicBufferEvent.ready);
  }

  void _give(Int16List lr) {
    final n = lr.length ~/ 2;
    written += n;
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
    unawaited(sink.write(bytes.buffer.asUint8List()).then<void>((now) {
      _step(now == null ? core.MusicBufferEvent.failed : core.MusicBufferEvent.report, frames: n, report: now);
    }, onError: (Object _) => _step(core.MusicBufferEvent.failed)));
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

  void _tune({bool closing = false}) {
    if (_buffer.opened && (!_buffer.closed || closing)) unawaited(sink.set(volume: _volume, silent: _silent || !heard).catchError((_) {}));
  }

  void output(String to) {
    if (to == device) return;
    device = to;
    if (_buffer.opened && !_buffer.closed) unawaited(sink.output(to).catchError((_) {}));
  }

  /// Ends it: the Opus is heard, and the player is let go of.
  void close() => _step(core.MusicBufferEvent.close);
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

  static final mostChunks = LosslessEar._limits.chunks, mostWaiting = LosslessEar._limits.bytes;

  /// The channel is open; and it is known that the connection goes through no relay.
  bool isOpen = false, allowed = false;
  core.MusicOutbox? _outbox;
  int get sent => _outbox?.sent ?? 0;
  int get bytes => _outbox?.bytes ?? 0;
  int get dropped => _outbox?.dropped ?? 0;
  final List<Uint8List> _held = [];

  void push(Uint8List chunk) {
    _held.add(chunk);
    _batch(push: true);
  }

  void _batch({required bool push, int? waiting}) {
    final plan = core.musicBatch(
      previous: _outbox, sizes: [for (final chunk in _held) chunk.length],
      open: isOpen, allowed: allowed, push: push, buffered: waiting,
    );
    _outbox = plan.outbox;
    final sending = _held.take(plan.send).toList();
    _held.removeRange(0, plan.send + plan.discard);
    for (final c in sending) {
      unawaited(send(c).catchError((_) {}));
    }
    if (plan.ask) unawaited(_ask());
  }

  Future<void> _ask() async {
    int? waiting;
    try {
      waiting = await buffered();
    } catch (_) {}
    _batch(push: false, waiting: waiting);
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
