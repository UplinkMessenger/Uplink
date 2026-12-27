/// Watching a file together in a call: a video or a song from a Files space,
/// played on every device in the call from its own sealed copy, in step. Nothing is streamed from one device to the
/// others and nothing goes through a server but the file itself, which each device reads from the Files space as it
/// always does (lib/files/file_stream.dart); only what is done with it is said in the call ('wt' in its room).
///
/// - Whoever starts it says the file (as a Files space's entry carries it, with its key, sealed as everything said in
///   the call is) and where it is; each device in the call shows a line to watch it too.
/// - Anyone watching may play, pause or move it: they say where it is and whether it plays, and everyone's player goes
///   there. Whoever started it says where it is every few seconds while it plays, so a late joiner and a slow player
///   catch up.
/// - A player more than a second and a half away from where it should be is moved; closer is left alone.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../files/files_model.dart';
import '../ui/calls/video_engine.dart';
import 'channels.dart';
import 'voice.dart';

/// What is being watched together.
@immutable
class Watching {
  const Watching({required this.file, required this.space, required this.by, required this.position, required this.playing, required this.at});

  final SpaceFile file;

  /// The Files space it is in, by its seed.
  final String space;

  /// Who started it.
  final String by;

  /// Where it was, and whether it played, when [at] was.
  final Duration position;
  final bool playing;
  final DateTime at;

  /// Where it is now, by the clock.
  Duration now([DateTime? when]) => Duration(microseconds: core.spaceWatchPosition(_state, (when ?? DateTime.now()).microsecondsSinceEpoch));

  core.SpaceWatch get _state => (id: file.id, space: space, by: by, position: position.inMicroseconds, playing: playing, at: at.microsecondsSinceEpoch);

  factory Watching._of(SpaceFile file, core.SpaceWatch state, [DateTime? stamp]) => Watching(
    file: file, space: state.space, by: state.by, position: Duration(microseconds: state.position),
    playing: state.playing, at: stamp ?? DateTime.fromMicrosecondsSinceEpoch(state.at),
  );

  /// The same watch at a new place, stamped with now.
  Watching moved({required Duration position, required bool playing}) => Watching(file: file, space: space, by: by, position: position, playing: playing, at: DateTime.now());

  /// As said in the call ('wt'): the file, its space, the place in milliseconds and whether it plays. Who and when
  /// are not sent; the listener takes them from the sender and its own clock.
  Map<String, Object?> toWire() => jsonDecode(core.spaceWatchPacket(jsonEncode(file.toJson()), _state)) as Map<String, dynamic>;

  static Watching? fromWire(String from, Map<String, dynamic> m, {DateTime? at}) {
    final news = _read(from, m, at ?? DateTime.now(), null);
    return news == null ? null : _watch(from, news, at);
  }

  static core.SpaceWatchNews? _read(String from, Map<String, dynamic> m, DateTime stamp, Watching? previous) {
    try {
      return core.spaceWatchNews(from: from, raw: jsonEncode(m), at: stamp.microsecondsSinceEpoch, previous: previous?._state);
    } on JsonUnsupportedObjectError {
      return null;
    }
  }

  static Watching? _watch(String from, core.SpaceWatchNews news, DateTime? at) {
    final raw = news.file;
    if (raw == null) return null;
    final file = SpaceFile.fromJson(jsonDecode(raw), by: from);
    return file == null ? null : Watching._of(file, news.watch!, at);
  }
}

/// What the call this device is in is watching, and the player's link to it: says what this device's person does to
/// the player, and moves the player to what others say.
class WatchTogether extends ChangeNotifier implements VideoSync {
  WatchTogether._();
  static final WatchTogether instance = WatchTogether._();

  VoiceSession? _session;

  /// What the call is watching; null for nothing.
  Watching? watching;

  VideoEngine? _engine;
  Timer? _beat;

  /// This device is watching it now (its player open).
  bool get here => _engine != null;

  /// Follows the call [Voice] is in.
  void follow() {
    final s = Voice.instance.session;
    if (identical(s, _session)) return;
    _session?.onWatch = null;
    _session = s;
    watching = null;
    _beat?.cancel();
    s?.onWatch = _heard;
    notifyListeners();
  }

  @visibleForTesting
  void followSession(VoiceSession? s) {
    _session?.onWatch = null;
    _session = s;
    watching = null;
    s?.onWatch = _heard;
  }

  /// Starts watching [file] of the Files space [space] with the call, from the start.
  void start(SpaceFile file, VoiceChannel space) {
    final s = _session;
    if (s == null) return;
    final start = core.spaceWatchStart(id: file.id, space: space.seed, now: DateTime.now().microsecondsSinceEpoch);
    watching = Watching._of(file, start.watch);
    s.sayWatch(watching!.toWire());
    _beat?.cancel();
    _beat = Timer.periodic(Duration(milliseconds: start.beatMs), (_) => _heartbeat());
    notifyListeners();
  }

  /// Stops it for everyone.
  void stop() {
    _session?.sayWatch(jsonDecode(core.spaceWatchPacket('', null)) as Map<String, dynamic>);
    watching = null;
    _beat?.cancel();
    notifyListeners();
  }

  /// Every five seconds on the device that started it: says where its player is while it plays, and stops itself once
  /// the watch is over or someone else's.
  void _heartbeat() {
    final w = watching, e = _engine, s = _session;
    final plan = core.spaceWatchBeat(watch: w?._state, session: s != null,
        player: e == null ? null : _player(e), now: DateTime.now().microsecondsSinceEpoch);
    if (plan.cancel) _beat?.cancel();
    if (plan.update case final updated?) {
      watching = Watching._of(w!.file, updated);
      s!.sayWatch(watching!.toWire());
    }
  }

  void _heard(String from, Map<String, dynamic> m) {
    final news = Watching._read(from, m, DateTime.now(), watching);
    if (news == null) return;
    if (news.watch == null) {
      watching = null;
    } else {
      final next = Watching._watch(from, news, null);
      if (next == null) return;
      watching = next;
      _apply();
    }
    notifyListeners();
  }

  core.SpacePlayer _player(VideoEngine engine) {
    final v = engine.value;
    return (ready: v.ready, playing: v.playing, position: v.position.inMicroseconds);
  }

  void _apply() {
    final e = _engine;
    if (e == null) return;
    final plan = core.spaceWatchPlayer(watch: watching?._state, player: _player(e), now: DateTime.now().microsecondsSinceEpoch);
    if (plan.seek case final target?) unawaited(e.seek(Duration(microseconds: target)));
    if (plan.playing case final playing?) unawaited(playing ? e.play() : e.pause());
  }

  // --- the player ---------------------------------------------------------------------------------------------------

  @override
  void attach(VideoEngine engine) {
    _engine = engine;
    _apply();
    notifyListeners();
  }

  @override
  void user({required bool playing, required Duration position}) {
    final w = watching, s = _session;
    if (w == null || s == null) return;
    watching = w.moved(position: position, playing: playing);
    s.sayWatch(watching!.toWire());
    notifyListeners();
  }

  @override
  void detach(VideoEngine engine) {
    if (!identical(_engine, engine)) return;
    _engine = null;
    // VideoScreen detaches while the route is being unmounted. Its caller's
    // Watch button can rebuild once Flutter has unlocked the widget tree.
    scheduleMicrotask(notifyListeners);
  }
}
