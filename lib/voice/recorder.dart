/// Recording a call: one MP4 per recording, its first track everyone mixed (what a player plays by
/// itself), then one track per person, each named for them.
///
/// **Whose voice.** A call is a mesh, so each other person's sound already comes to this device on its own; the native
/// half (android CallRecorder.kt, macos and ios CallRecorder.swift, windows/runner/call_recorder.cpp) taps it after WebRTC has decoded it, before this
/// device's volume for them. Only someone whose own device said yes to this recording is tapped ('ry' in their state,
/// VoiceSession): an older build, the browser page or the Discord bridge can't say yes and is never recorded. This
/// device's own voice is in it as sent (after the noise removal), silence while muted.
///
/// **Everyone is told.** The recording's id goes in this device's state ('r'), so every member's app shows that the
/// call is being recorded and asks whether their voice may be in it; a line in the space's chat says it too, for the
/// builds that show nothing else.
///
/// **On the device.** While the call runs each voice goes to a file of its own, kept in step with the others by the
/// clock (silence where someone came late, left or dropped out), so a crash loses only the file at the end. Stopping
/// mixes them, has the platform encode each as AAC into one MP4, and names the tracks (packages/uplink_voice/lib/mp4_names.dart). The
/// recording stays on the device unless everyone agreed to the announced circle destination.
///
/// **With video** (GMFB-42, packages/uplink_voice/lib/recording_video.dart), on a Mac or a Windows PC, where its maker chose so at the start: one track
/// of video after the voices, the cameras and shared screens of those who said yes to voice and video. The native half
/// encodes it to a file of its own while the call runs (the frames can't be kept as they are, as the voices are), and
/// the stop copies it into the MP4 beside the voices without encoding it again.
library;

import 'dart:async';
import 'dart:io';
import 'recording_controls.dart';
import '../analytics/analytics.dart';
import '../platform_info.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:uplink_voice/recording.dart';

import '../desktop/profile.dart' show DeskProfile;
import '../desktop/private_files.dart' show PrivateFiles;
import 'channels.dart';
import '../plugins/record_call.dart' show RecordCallPlugin, RecordDestination;
import '../plugins/scribe.dart' show ScribePlugin;
import 'package:uplink_voice/mp4_merge.dart';
import 'package:uplink_voice/mp4_names.dart';
import 'package:uplink_plugin_sdk/plugin_note.dart';
import 'package:uplink_voice/recording_video.dart';
import 'scribe.dart';
import 'voice.dart';

// What a recording is, its meter and its mixer (Recording, RecordingMeter, RecordingMix, RecordingDesk): in the
// uplink_voice package, and answered here for the app's own imports. The core makes the mix (native/core/src/recording.rs).
export 'package:uplink_voice/recording.dart';

/// What is being recorded now.
class _Taking {
  _Taking(this.id, this.dir, this.space, this.seed, this.started);
  final String id;
  final String seed;
  final String dir;
  final String space;
  final DateTime started;
  RecordDestination? approved;
  List<String> participants = const [];
  void checkConsent(VoiceSession session) {
    if (approved == null) return;
    final plan = core.recordingPermit(participants, [
      for (final m in session.members.values)
        (id: m.id, yes: m.agreed.contains(id), no: m.declined.contains(id), share: m.shareApproved.contains(id)),
    ]);
    participants = plan.people;
    if (!plan.allowed) approved = null;
  }

  /// Each voice's file key (`me`, or a member's id) and the name to give its track.
  final Map<String, String> names = {};

  /// The members tapped now.
  final Set<String> tapped = {};

  /// The track each is tapped on: a connection started over (through the relay, or again directly) brings their
  /// sound on a new one, which is tapped in its place.
  final Map<String, String> trackOf = {};

  /// The moments marked, in seconds from the start.
  final List<double> markers = [];

  /// It takes video too (GMFB-42): the native half is encoding the call's picture beside the voices.
  bool video = false;

  /// The picture's file while it is made: video alone, put into the MP4 at the stop. An MP4 on Windows, where Media
  /// Foundation's writer goes by the name's ending and packages/uplink_voice/lib/mp4_merge.dart reads it.
  String get videoPart => !kIsWeb && PlatformInfo.isWindows ? '$dir/video.mp4' : '$dir/video.mov';

  /// What the native half was last told to draw ([VideoLayout.signature]), and the telling still on its way.
  String pictureSaid = '';
  Future<void> picturing = Future.value();
}

class CallRecorder extends ChangeNotifier implements RecordingDesk {
  CallRecorder._();
  static final CallRecorder instance = CallRecorder._();

  /// Recording as given, for a picture of the recording's panel: [names] by key ('me' first), those in [left] no
  /// longer taken. It takes nothing and writes nothing.
  @visibleForTesting
  CallRecorder.standing({required Map<String, String> names, required DateTime since, Set<String> left = const {}, List<double> markers = const []}) {
    final t = _now = _Taking('rec-standing', kIsWeb ? '' : Directory.systemTemp.path, 'general', 'standing', since);
    t.names.addAll(names);
    t.tapped.addAll(names.keys.where((k) => k != 'me' && !left.contains(k)));
    t.markers.addAll(markers);
  }

  /// For a test: the standing recording over, as a Stop or the call's end leaves it.
  @visibleForTesting
  void endForTest() {
    _now = null;
    notifyListeners();
  }

  static const _channel = MethodChannel('ghost/recorder');
  static final _timing = core.recordingTiming();

  /// Whether this platform records calls: a phone, a Mac or iPhone, and Windows (windows/runner/call_recorder.cpp);
  /// not a browser.
  static bool get supported => !kIsWeb && (PlatformInfo.isAndroid || PlatformInfo.isMacOS || PlatformInfo.isIOS || PlatformInfo.isWindows);

  /// Whether this device can put the call's cameras and shared screens in a recording: a Mac (GMFB-42,
  /// packages/uplink_voice/lib/recording_video.dart). Everywhere else a recording is the voices, as before.
  static bool get videoSupported => supported && RecordingVideo.supported;

  /// Whether the recording being made takes video.
  bool get recordingVideo => _now?.video ?? false;

  _Taking? _now;

  /// Each voice's loudness as it is recorded (RecordingMeter), read every tenth of a second while recording.
  @override
  final RecordingMeter meter = RecordingMeter();
  Timer? _metering;

  /// The recording's mixer: each voice's fader, mute and solo in the mix (RecordingMix).
  @override
  final RecordingMix mix = RecordingControls();

  /// Where the recording is now, in samples from its start (the voices' files are kept in step by the clock).
  int get position {
    final t = _now;
    // 48 samples a millisecond (48 kHz).
    return t == null ? 0 : core.recordingSample(DateTime.now().difference(t.started).inMicroseconds);
  }

  /// The keys of the voices there are, for a solo, which moves every one of them.
  Iterable<String> get _keys => _now?.names.keys ?? const <String>[];

  @override
  void setFader(String key, double value) => mix.setFader(key, value, position);
  @override
  void setMuted(String key, bool on) => mix.setMuted(key, on, position, among: _keys);
  @override
  void setSolo(String key, bool on) => mix.setSolo(key, on, position, among: _keys);

  /// The moments marked so far, in seconds from the start.
  @override
  List<double> get markers => List.unmodifiable(_now?.markers ?? const <double>[]);

  /// Marks this moment of the recording, to find again afterwards; the second marked, or null where nothing records.
  double? mark() {
    final t = _now;
    if (t == null) return null;
    final at = DateTime.now().difference(t.started).inMilliseconds / 1000;
    t.markers.add(at);
    notifyListeners();
    return at;
  }

  /// The tracks being recorded, 'me' first: each voice's key, its name, and whether it is being taken now (false for
  /// someone who left or took back their yes; their track keeps what it has).
  @override
  List<({String key, String name, bool live})> get tracks {
    final t = _now;
    if (t == null) return const [];
    return core.studioTracks([
      for (final entry in t.names.entries)
        (id: entry.key, name: entry.value, live: t.tapped.contains(entry.key), recorded: meter.levels.containsKey(entry.key)),
    ]);
  }

  /// Each voice's key and the raw sound file the native half writes for it.
  Map<String, String> _files(_Taking t) => {for (final k in t.names.keys) k: '${t.dir}/${_safe(k)}.pcm'};

  /// Being made into a file after stopping.
  bool finishing = false;

  /// Where the last recording went beyond this device, or why it didn't: a circle's Files space (Record call's choice,
  /// lib/plugins/record_call.dart); null outside a circle.
  String? savedTo;

  /// The recording being made now, by its id.
  String? get recording => _now?.id;
  DateTime? get since => _now?.started;

  /// Whose voices are being recorded now, by name ('You' first).
  List<String> get recordedNames {
    final t = _now;
    if (t == null) return [];
    return [for (final k in core.recordingPeople(t.names.keys.toList(), t.tapped.toList())) t.names[k]!];
  }

  /// For a test: where recordings are kept instead, so one that records writes nothing in the app's own folder.
  @visibleForTesting
  static Directory? folderForTest;

  /// Where recordings are kept: the app's own folder (a phone's is cleared only with the app).
  static Directory folder() {
    final given = folderForTest;
    if (given != null) return given;
    if (!kIsWeb && PlatformInfo.isAndroid) return Directory('${Directory.systemTemp.parent.path}/files/recordings');
    return DeskProfile.current.subdir('recordings');
  }

  // Keep raw media in temporary storage under an application-private directory.
  static Directory get _scratch {
    final given = folderForTest;
    if (given != null) return Directory('${given.path}/uplink-recording-work');
    final profile = DeskProfile.current;
    final base = profile.isolated ? profile.cacheDir : Directory.systemTemp;
    return Directory('${base.path}/uplink-recording-work');
  }
  static bool _partsName(String name) => core.recordingName(name, true);
  static final _active = <String, RandomAccessFile>{};

  static void _closeLease(RandomAccessFile? file) {
    try {
      file?.closeSync();
    } on FileSystemException {
      // A later launch retries cleanup.
    }
  }

  static RandomAccessFile _lease(Directory dir) {
    final f = File('${dir.path}/.active');
    if (FileSystemEntity.isLinkSync(f.path)) throw const FileSystemException('Invalid recording lock');
    final handle = f.openSync(mode: FileMode.append);
    try {
      handle.lockSync(FileLock.exclusive);
      return handle;
    } catch (_) {
      _closeLease(handle);
      rethrow;
    }
  }

  static void _beginWork(Directory dir) {
    if (PlatformInfo.isAndroid || PlatformInfo.isIOS) {
      // The system temp directory is already inside the mobile app sandbox.
      _scratch.createSync(recursive: true);
    } else {
      PrivateFiles.closeDirSync(_scratch);
    }
    dir.createSync();
    _active[dir.path] = _lease(dir);
  }

  static void _discard(Directory dir, {bool finished = false}) {
    if (!_partsName(dir.uri.pathSegments.where((s) => s.isNotEmpty).last)) return;
    if (_active.containsKey(dir.path) && !finished) return;
    try {
      if (finished) _closeLease(_active.remove(dir.path));
      if (FileSystemEntity.typeSync(dir.path, followLinks: false) != FileSystemEntityType.directory) return;
      // Never remove a live take owned by another running copy of Uplink.
      if (!finished) _closeLease(_lease(dir));
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Busy on another instance or removal failed. Try again at launch.
    }
  }

  /// Reconcile unindexed, interrupted work, including the old location beside saved recordings.
  static void reconcileWork() {
    if (!supported && folderForTest == null) return;
    for (final root in [_scratch, folder()]) {
      try {
        if (FileSystemEntity.typeSync(root.path, followLinks: false) != FileSystemEntityType.directory) continue;
        for (final dir in root.listSync(followLinks: false).whereType<Directory>()) {
          _discard(dir);
        }
      } on FileSystemException {
        // A cleanup failure must not prevent opening the app.
      }
    }
  }

  final List<Recording> _kept = [];
  bool _read = false;

  /// The recordings kept here, the newest first.
  List<Recording> get kept {
    _readKept();
    return List.unmodifiable(_kept);
  }

  /// The list of kept recordings, as JSON in the recordings folder.
  File get _index => File('${folder().path}/recordings.json');

  /// Reads the list once, leaving out any recording whose MP4 is gone.
  void _readKept() {
    if (_read) return;
    _read = true;
    try {
      final list = core.recordingReadIndex(_index.readAsStringSync());
      if (list == null) return;
      _kept
        ..clear()
        ..addAll([
          for (final r in list)
            if (File(r.path).existsSync())
              Recording(
                id: r.id, path: r.path, space: r.space, at: DateTime.fromMillisecondsSinceEpoch(r.at),
                seconds: r.seconds, people: r.people, by: r.by, seed: r.seed, markers: r.markers,
                mixedFrom: r.mixedFrom, video: r.video,
              ),
        ]);
    } catch (_) {}
  }

  static core.RecordingEntry _entry(Recording r) => (
    id: r.id, path: r.path, space: r.space, at: r.at.millisecondsSinceEpoch, seconds: r.seconds,
    people: r.people, by: r.by, seed: r.seed, markers: r.markers, mixedFrom: r.mixedFrom, video: r.video,
  );

  String _updateKept({Recording? add, String? remove}) {
    _readKept();
    final plan = core.recordingIndex(
      current: [for (final r in _kept) _entry(r)], add: add == null ? null : _entry(add), remove: remove,
    );
    final handles = [..._kept, ?add];
    _kept
      ..clear()
      ..addAll([for (final i in plan.order) handles[i]]);
    return plan.body;
  }

  void _writeKept(String body) {
    try {
      folder().createSync(recursive: true);
      _index.writeAsStringSync(body);
    } catch (_) {}
  }

  /// Deletes [r] from this device.
  void delete(Recording r) {
    CallScribe.instance.forget(r);
    if (_partsName('${r.id}.parts')) {
      for (final root in [_scratch, folder()]) {
        _discard(Directory('${root.path}/${r.id}.parts'));
      }
    }
    final body = _updateKept(remove: r.id);
    try {
      File(r.path).deleteSync();
    } catch (_) {}
    // Its voices as the mixer decoded them (lib/voice/recording_playback.dart).
    try {
      Directory('${folder().path}/opened/${r.id}').deleteSync(recursive: true);
    } catch (_) {}
    _writeKept(body);
    notifyListeners();
  }

  StreamSubscription<void>? _watch;

  /// Starts recording the call [Voice] is in; the reason in words where it can't. [video]: with the call's cameras
  /// and shared screens too, where this device can ([videoSupported]) and the picture's file can be begun; otherwise
  /// the voices alone, and [recordingVideo] says which it was.
  Future<String?> start({bool video = false}) async {
    if (starting) return 'A recording is already starting.';
    _starting = true;
    notifyListeners();
    try {
      return await _begin(video);
    } finally {
      _starting = false;
      notifyListeners();
    }
  }

  bool _starting = false;
  bool get starting => _starting;

  Future<String?> _begin(bool video) async {
    final v = Voice.instance;
    final session = v.session;
    final admission = core.recordingBegin(
      call: session != null, supported: supported, active: _now != null,
      finishing: finishing, video: video, camera: videoSupported,
    );
    switch (admission) {
      case core.RecordingAdmission.missing:
        return 'There is no call to record.';
      case core.RecordingAdmission.unsupported:
        return 'Calls can\'t be recorded on this device yet.';
      case core.RecordingAdmission.busy:
        return 'A recording is already being made.';
      case core.RecordingAdmission.audio:
      case core.RecordingAdmission.video:
        break;
    }
    final s = session!;
    final id = _hexId();
    final dir = Directory('${_scratch.path}/$id.parts');
    try {
      _beginWork(dir);
      await _channel.invokeMethod('start', {'mic': '${dir.path}/me.pcm', 'muted': s.roomMicOff});
    } catch (e) {
      if (_active.containsKey(dir.path)) {
        try {
          await _channel.invokeMethod('stop');
        } catch (_) {}
        _discard(dir, finished: true);
      }
      return 'The recording couldn\'t start: $e';
    }
    final t = _now = _Taking(id, dir.path, s.channel.name, s.channel.seed, DateTime.now());
    t.names['me'] = s.name.isEmpty ? 'You' : s.name;
    // The picture's file begun before anyone is asked: what they are asked ("voice and video", or the voice alone) is
    // what is then taken, for the recording's whole length.
    if (admission == core.RecordingAdmission.video) {
      try {
        t.video = await _channel.invokeMethod<bool>('video.start', {'path': t.videoPart, 'width': RecordingVideo.width, 'height': RecordingVideo.height, 'fps': RecordingVideo.fps, 'bitrate': RecordingVideo.bitrate}) ?? false;
      } catch (e) {
        debugPrint('recorder: no video: $e');
      }
    }
    t.approved = RecordCallPlugin.destinationFor(s.channel);
    await s.setRecording(id, video: t.video, destination: t.approved?.label ?? '');
    await s.answerRecording(id, true);
    // A line every build shows, the browser page and older apps among them.
    // With Record call's note, which draws it as a card with its icon (lib/plugins/record_call.dart); the words are what
    // a build without it shows.
    v.hangoutFor(s.channel)?.sendWith(
      text: t.video
          ? '🔴 ${t.names['me']} started recording this call, with video. Only people who say yes are in it.'
          : '🔴 ${t.names['me']} started recording this call. Only the voices of people who say yes are in it.',
      note: PluginChatNote('recordcall', 'started', {'by': t.names['me']!, if (t.video) 'video': '1'}),
    );
    _watch = _changes(s).listen((_) => _follow(s));
    _follow(s);
    meter.clear();
    mix.clear();
    // Twenty times a second: the meters move as the voices do without blocking the UI isolate.
    _metering = Timer.periodic(Duration(milliseconds: _timing.meter), (_) {
      final now = _now;
      if (now != null) unawaited(meter.readAsync(_files(now)));
    });
    return null;
  }

  /// Ticks whenever the session changes (someone's answer, mute, coming or going) or someone's sound arrives or goes.
  Stream<void> _changes(VoiceSession s) {
    final c = StreamController<void>();
    void tell() => c.add(null);
    s.addListener(tell);
    final media = s.media;
    final sounds = media is SoundMedia ? (media as SoundMedia).sounds : null;
    sounds?.addListener(tell);
    // And whenever a picture comes, goes or changes, for a recording that draws them (GMFB-42).
    final pictures = media is PictureMedia ? (media as PictureMedia).pictureChanges : null;
    pictures?.addListener(tell);
    c.onCancel = () {
      s.removeListener(tell);
      sounds?.removeListener(tell);
      pictures?.removeListener(tell);
    };
    return c.stream;
  }

  /// Follows once more in a second, where someone's sound was announced before the native half held it.
  Timer? _again;

  void _retry(VoiceSession s, int milliseconds) {
    _again?.cancel();
    _again = Timer(Duration(milliseconds: milliseconds), () => unawaited(_follow(s)));
  }

  void _remove(_Taking t, String id) {
    t.tapped.remove(id);
    t.trackOf.remove(id);
    unawaited(_channel.invokeMethod('remove', {'key': id}).catchError((_) {}));
  }

  /// Taps whoever has said yes and whose sound has come; lets go of whoever has said no or gone; says this device's mute.
  Future<void> _follow(VoiceSession s) async {
    final t = _now;
    if (t == null) return;
    t.checkConsent(s);
    // The call ended or was left: the recording ends with it.
    if (core.recordingWatch(
      current: Voice.instance.session == s, joined: s.joined, id: t.id, announced: s.recording,
    ).stop) {
      unawaited(stop());
      return;
    }
    unawaited(_channel.invokeMethod('muted', {'on': s.roomMicOff}).catchError((_) {}));
    // Each one's sound as the call's media says it (GMFB-52: "After a user says include me I expect them to show up in
    // the mixer and their audio to be recorded"). It was looked for in the streams the tiles draw, which have held
    // pictures only since video was mended, so nobody who said yes was ever tapped.
    final media = s.media;
    final sounds = media is SoundMedia ? (media as SoundMedia).sounds.value : const <String, VoiceSound>{};
    for (final m in s.members.values.toList()) {
      final sound = sounds[m.id];
      // Which track on which connection: a connection made again mid-call (VoiceSession mends a broken one) brings
      // their sound under the same track id, and it is the new one that has to be tapped.
      final mark = sound == null ? null : '${sound.link}/${sound.track}';
      // Tapped where they said yes and their sound has come, and again whenever it comes on another track (Matt,
      // 2026-11-21: "recording is only recording my audio and not everyones audio tracks": since calls start through
      // the relay and may start over, a voice's first track can end while the call goes on). The native half keeps
      // writing the same file.
      final tap = core.recordingTap(
        yes: m.agreed.contains(t.id), no: m.declined.contains(t.id), tapped: t.tapped.contains(m.id),
        previous: t.trackOf[m.id], mark: mark,
      );
      if (tap.add && sound != null) {
        final id = sound.track;
        t.tapped.add(m.id);
        t.trackOf[m.id] = mark!;
        t.names[m.id] = Voice.instance.nameOf(m.id);
        bool? result;
        var failed = false;
        try {
          result = await _channel.invokeMethod<bool>('add', {'key': m.id, 'track': id, 'path': '${t.dir}/${_safe(m.id)}.pcm'});
        } catch (_) {
          failed = true;
        }
        final done = core.recordingAttached(result: result, same: t.trackOf[m.id] == mark, failed: failed);
        if (done.detach) t.tapped.remove(m.id);
        if (done.clear) t.trackOf.remove(m.id);
        if (done.retry case final delay?) _retry(s, delay);
      } else if (tap.remove) {
        _remove(t, m.id);
      }
      if (tap.name) t.names[m.id] = Voice.instance.nameOf(m.id);
    }
    for (final gone in core.recordingGone(t.tapped.toList(), s.members.keys.toList())) {
      _remove(t, gone);
    }
    if (t.video) _picture(s, t);
    notifyListeners();
  }

  /// Tells the native half what the recording's picture is made of now, where that has changed: who has a tile, whose
  /// camera or screen may be drawn in it (only with their yes to voice and video), and where each goes
  /// (packages/uplink_voice/lib/recording_video.dart). The tiles' backs and names go as a picture painted here.
  void _picture(VoiceSession s, _Taking t) {
    final media = s.media;
    final pictures = media is PictureMedia ? media as PictureMedia : null;
    final layout = RecordingVideo.layout(RecordingVideo.faces(
      recording: t.id,
      myName: t.names['me']!,
      members: s.members.values,
      nameOf: Voice.instance.nameOf,
      own: pictures?.ownPicture,
      pictures: pictures?.pictures ?? const {},
    ));
    final said = layout.signature;
    if (said == t.pictureSaid) return;
    t.pictureSaid = said;
    // One at a time, in order; one that a newer has overtaken while it waited is not sent.
    t.picturing = t.picturing.then((_) async {
      if (_now != t || t.pictureSaid != said) return;
      try {
        final plate = await RecordingVideo.plate(layout);
        if (_now != t) return;
        final missing = await _channel.invokeMethod<Object?>('video.layout', {'plate': plate, 'width': layout.width, 'height': layout.height, 'tiles': layout.toNative()});
        // A track said here before the native half holds it: told again in a second, as a voice's is.
        final delay = core.recordingPicture(missing: missing is List && missing.isNotEmpty, active: _now == t, current: t.pictureSaid == said);
        if (delay != null) {
          t.pictureSaid = '';
          _retry(s, delay);
        }
      } catch (e) {
        debugPrint('recorder: the picture was not laid out: $e');
      }
    });
  }

  /// Stops the recording and makes its MP4; the recording, or null where nothing could be made.
  Future<Recording?> stop() async {
    final t = _now;
    if (t == null) return null;
    _now = null;
    try {
      return await _finish(t);
    } finally {
      _discard(Directory(t.dir), finished: true);
    }
  }

  Future<Recording?> _finish(_Taking t) async {
    _again?.cancel();
    savedTo = null;
    _metering?.cancel();
    _metering = null;
    await meter.clearAsync();
    await _watch?.cancel();
    _watch = null;
    final s = Voice.instance.session;
    if (s != null && core.recordingWatch(
      current: true, joined: s.joined, id: t.id, announced: s.recording,
    ).release) {
      t.checkConsent(s);
      await s.setRecording(null);
    } else {
      t.approved = null;
    }
    finishing = true;
    notifyListeners();
    // What the "stopped" card says (lib/plugins/record_call.dart): how long, how many voices, where it went.
    var seconds = DateTime.now().difference(t.started).inSeconds;
    Analytics.instance.capture(UsageEvent.recordingStopped, {'seconds': seconds, 'video': t.video});
    var voices = 0;
    var pictured = false;
    try {
      // The picture's file is closed first, where one was made and has any frames.
      String? picture;
      if (t.video) {
        try {
          await t.picturing;
          final got = await _channel.invokeMethod<Object?>('video.stop');
          if (got is Map && ((got['frames'] as num?)?.toInt() ?? 0) > 0) picture = t.videoPart;
        } catch (e) {
          debugPrint('recorder: the video was not closed: $e');
        }
      }
      final counts = ((await _channel.invokeMethod<Map>('stop')) ?? const {}).map((k, v) => MapEntry('$k', (v as num).toInt()));
      // Every voice that has any sound, 'me' first, in the order they came.
      final plan = core.recordingTracks(t.names.keys.toList(), [
        for (final count in counts.entries) (id: count.key, samples: count.value),
      ]);
      final keys = plan.keys;
      if (keys.isEmpty) return null;
      final paths = [for (final k in keys) '${t.dir}/${_safe(k)}.pcm'];
      final mix = '${t.dir}/mix.pcm';
      // The mix as its faders, mutes and solos were moved while it recorded; each voice's own track as recorded.
      await core.mixVoices(voices: [for (final (i, k) in keys.indexed) (path: paths[i], gains: this.mix.points(k), alone: null)], header: 0, out: mix);
      folder().createSync(recursive: true);
      final out = '${folder().path}/${t.id}.mp4';
      final names = ['Everyone', for (final k in keys) t.names[k]!];
      try {
        pictured = await makeMp4([mix, ...paths], out, names, work: t.dir, video: picture);
      } catch (_) {
        try {
          File(out).deleteSync();
        } on FileSystemException {
          // The encoder may not have created a file.
        }
        rethrow;
      }
      seconds = plan.seconds;
      voices = keys.length;
      final r = Recording(id: t.id, path: out, space: t.space, at: t.started, seconds: seconds, people: names.skip(1).toList(), by: t.names['me']!, seed: t.seed, markers: List.of(t.markers), video: pictured);
      _writeKept(_updateKept(add: r));
      // Into its circle's Files space, in the folder the circle chose (lib/plugins/record_call.dart).
      try {
        savedTo = RecordCallPlugin.saveInCircle(r, t.approved);
      } catch (e) {
        savedTo = 'Kept on this device: it couldn\'t be saved to the circle ($e)';
      }
      // Written out at once where Scribe is on for it and says so (lib/plugins/scribe.dart).
      if (ScribePlugin.autoFor(r)) unawaited(CallScribe.instance.transcribe(r));
      return r;
    } catch (e) {
      debugPrint('recorder: $e');
      return null;
    } finally {
      finishing = false;
      mix.clear();
      notifyListeners();
      final room = s == null ? null : Voice.instance.hangoutFor(s.channel);
      room?.sendWith(
        text: '⏹ ${t.names['me']} stopped recording.',
        note: PluginChatNote('recordcall', 'stopped', {
          'by': t.names['me']!,
          'seconds': '$seconds',
          if (voices > 0) 'voices': '$voices',
          if (pictured) 'video': '1',
          'savedTo': ?savedTo,
        }),
      );
    }
  }

  /// Makes [out], an MP4 with a track of AAC for each of [inputs] (48 kHz mono 16-bit files, the mix first), named
  /// [names]; [work] is a folder for what is made on the way. Also what a recording mixed again in the mixer is saved
  /// as (lib/voice/recording_playback.dart).
  ///
  /// [video] is a file of video alone to put in as the last track, as it is (GMFB-42; made on a Mac and on Windows). After the voices, so every voice keeps its place in the file and a reader that counts tracks finds them
  /// where they were. True where the file made has it.
  static Future<bool> makeMp4(List<String> inputs, String out, List<String> names, {required String work, String? video}) async {
    var pictured = false;
    if (!kIsWeb && PlatformInfo.isWindows) {
      // Windows makes each voice an AAC file of its own; they are put together here (packages/uplink_voice/lib/mp4_merge.dart).
      final parts = <String>[];
      for (final (i, p) in inputs.indexed) {
        final part = '$work/track$i.m4a';
        await _channel.invokeMethod('encode', {'in': p, 'out': part});
        parts.add(part);
      }
      // The picture's file, where one was made (windows/runner/call_video.cpp), goes in after them as it is.
      pictured = await Mp4Merge.merge(parts, out, video: video);
    } else {
      // With a picture asked for, the answer says whether it went in; without, it is the file's path, as it was.
      final made = await _channel.invokeMethod<Object?>('mux', {'out': out, 'inputs': inputs, 'video': ?video});
      pictured = made is Map && made['video'] == true;
    }
    await Mp4Names.apply(out, names);
    return pictured;
  }

  /// Keeps [r] in the list of recordings on this device, the newest first (a recording mixed again in the mixer).
  void keep(Recording r) {
    _writeKept(_updateKept(add: r));
    notifyListeners();
  }

  /// A file name for a member's key: their id is hex already; 'me' is 'me'.
  static String _safe(String key) => core.recordingKey(key);

  /// A new recording's id: `rec` and the time now in hex.
  static String _hexId() => core.recordingId(DateTime.now().microsecondsSinceEpoch);
}
