/// The computer's sound with a shared screen (GMFB-63, Matt, 2026-11-25: "Screen shares should include audio controls
/// but there are none and users can't hear any audio from the share"; GMFB-27: "choose a screen or window, with audio
/// where the OS allows").
///
/// - **Whoever shares** a screen or a window from a PC or a Mac may send what the computer plays with it: everything
///   but this app's own sound (so nobody hears the call back), or the one app whose window is shared. Their 'me' says
///   so ('sa' beside 's'). The sound is taken by the media ([ShareSoundSource], packages/uplink_voice/lib/rtc.dart): on a PC what
///   flutter_webrtc's own capture gives with the screen, on a Mac a Core Audio tap (macos/Runner/ScreenSound.swift).
/// - **It goes** from their device to each viewer's over a connection of its own, asked for by the viewer and made by
///   the sharer, as the music played to a call does (spotify.dart, whose listener's connection this uses): stereo
///   Opus, beside the call's connections and no part of them. The picture goes in the camera's place on the call's
///   own connection, which has one sound and is never worked out again; a second sound on it is something a build
///   from before this would not know what to do with. So the microphone, mute, recordings, captions and Scribe know
///   nothing of a share's sound.
/// - **Whoever views** hears it with a loudness of its own on their device ([volume]; at 0 it is not asked for at
///   all), and deafened hears none of it.
///
/// What is said is in the call's room, sealed as everything said there is ('ss': ask, offer, ans, ice). A build from
/// before this ignores it and shows the picture as it always did.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../app_state.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'channels.dart';
import 'package:uplink_voice/rtc.dart';
import 'spotify_link.dart';
import 'voice.dart';

// How a share's sound is taken and sent (TrackShareSound, MacShareSound): in the uplink_voice package since 2026-12-10,
// and still answered here for the app's own imports.
export 'package:uplink_voice/share_sound.dart';

/// Makes a viewer's connection to [who]'s sound: as the music's ([MakeEar]), and named, so two shares are two sounds.
typedef MakeShareEar = MusicEar Function({
  required String who,
  required List<Map<String, Object>> servers,
  required bool relayOnly,
  required void Function(Map<String, dynamic>) onCandidate,
  required void Function(bool up) onState,
});

class ScreenSound extends ChangeNotifier {
  ScreenSound._();
  static final ScreenSound instance = ScreenSound._();

  @visibleForTesting
  ScreenSound.forTest({required this.source, required this.makeEar, required this.clock, this.ways = _noWays, this.store, this.maySpeak = _anyone});
  static ({List<Map<String, Object>> servers, bool relay}) _noWays() => (servers: const [], relay: false);
  static bool _anyone(String id) => true;

  /// The sound of what this device shares now; null while it shares none.
  ShareSoundSource? Function() source = _sourceHere;
  MakeShareEar makeEar = _rtcEar;
  DateTime Function() clock = DateTime.now;

  /// Where a connection looks for a way through: the call's own servers, and whether the relay is among them.
  ({List<Map<String, Object>> servers, bool relay}) Function() ways = _callWays;

  /// Whether [id]'s share is one to listen to. Everyone's, as the app has it: whether someone may share at all is
  /// held at their own device (VoiceSession.videoLocked).
  bool Function(String id) maySpeak = _anyone;

  /// Where the loudness is kept; the app's own choices where none is given.
  @visibleForTesting
  AppState? store;
  AppState? get _store => store ?? Voice.instance.app;

  static ShareSoundSource? _sourceHere() {
    final m = Voice.instance.media;
    return m is ScreenSoundMedia ? (m as ScreenSoundMedia).screenSound : null;
  }

  static MusicEar _rtcEar({
    required String who,
    required List<Map<String, Object>> servers,
    required bool relayOnly,
    required void Function(Map<String, dynamic>) onCandidate,
    required void Function(bool up) onState,
  }) =>
      RtcMusicEar(servers: servers, relayOnly: relayOnly, onCandidate: onCandidate, onState: onState, onLossless: (_, _) {}, who: 'ghost-share-$who');

  static ({List<Map<String, Object>> servers, bool relay}) _callWays() {
    final m = Voice.instance.media;
    return m == null ? (servers: RtcMedia.defaultIce, relay: false) : (servers: m.iceServers, relay: m.hasRelay);
  }

  /// How often one viewer may ask for a connection, the most viewers sent a share's sound, the most shares listened
  /// to at once, and the longest description and way to connect taken from the room.
  static final _limits = core.shareLimits();
  static final linkEvery = Duration(microseconds: _limits.interval);
  static final viewersMost = _limits.viewers, sharesMost = _limits.shares, sdpMost = _limits.sdp, candidateMost = _limits.candidate;

  // --- the call ----------------------------------------------------------------------------------------------------------

  VoiceSession? _session;

  /// Follows the call [Voice] is in.
  void follow() => followSession(Voice.instance.session);

  void followSession(VoiceSession? s) {
    if (identical(s, _session)) return;
    final was = _session;
    was?.onShareSound = null;
    was?.removeListener(_callChanged);
    unawaited(_endSharing());
    for (final id in _ears.keys.toList()) {
      unawaited(_dropEar(id));
    }
    _session = s;
    _linkAt.clear();
    if (s != null) {
      s.onShareSound = _heard;
      s.addListener(_callChanged);
      _callChanged();
    }
    notifyListeners();
  }

  /// Anything in the call changed: who shares with sound, who is in it, this device deafened or sharing.
  void _callChanged() {
    final s = _session;
    if (s == null) return;
    // This device's own share: its sound's connections are made while it shares with sound, and ended with it.
    final mine = core.shareSounds(screen: s.screen, audio: s.screenSound, allowed: true) ? source() : null;
    if (!identical(mine, _source)) {
      unawaited(_endSharing());
      if (mine != null) _begin(mine);
    }
    if (_source != null) {
      for (final id in _links.keys.toList()) {
        if (!s.members.containsKey(id)) unawaited(_dropLink(id));
      }
    }
    _tune();
  }

  /// Something said of a share's sound by [from].
  void _heard(String from, Map<String, dynamic> m) {
    final s = _session;
    if (s == null) return;
    final step = core.shareControl(jsonEncode(m), (
      me: s.route.me, member: s.members.containsKey(from), source: _source != null,
      link: _links[from], ear: _ears[from]?.mark,
    ));
    if (step == null) return;
    switch (step.task) {
      case core.ShareTask.offer:
        unawaited(_offerTo(from, step.words));
      case core.ShareTask.answer:
        unawaited(_answered(from, step));
      case core.ShareTask.listen:
        unawaited(_offered(from, step));
      case core.ShareTask.source || core.ShareTask.ear:
        final way = jsonDecode(step.words) as Map<String, dynamic>;
        final sent = step.task == core.ShareTask.source
            ? _source?.candidate(from, way)
            : _ears[from]?.ear?.candidate(way);
        unawaited(sent?.catchError((_) {}));
    }
  }

  // --- the connections, the sharer's side -----------------------------------------------------------------------------

  ShareSoundSource? _source;

  /// Each viewer's connection, by its mark: what is said of another is not for it.
  final Map<String, String> _links = {};
  final Map<String, DateTime> _linkAt = {};

  /// How many viewers this device's share's sound is being sent to.
  int get sendingTo => _links.length;

  void _begin(ShareSoundSource source) {
    _source = source;
    source.onCandidate = (id, c) {
      final l = _links[id];
      if (l != null && identical(source, _source)) _session?.audioSignal(core.AudioSignalKind.candidate, screen: true, to: id, mark: l, candidate: c);
    };
    source.onState = (id, state) {
      if (identical(source, _source) && core.shareBroken(state)) unawaited(_dropLink(id));
    };
  }

  Future<void> _endSharing() async {
    final source = _source;
    _source = null;
    _links.clear();
    if (source == null) return;
    source.onCandidate = null;
    source.onState = null;
    await source.end().catchError((_) {});
  }

  Future<void> _offerTo(String id, String packet) async {
    final s = _session, source = _source;
    if (s == null || source == null) return;
    final now = clock();
    final w = ways();
    final plan = core.musicLinkPlan(
      packet: packet, previous: _linkAt[id]?.microsecondsSinceEpoch, now: now.microsecondsSinceEpoch,
      linked: _links.containsKey(id), count: _links.length, relay: w.relay, direct: s.mayGoDirect(id),
    );
    if (plan == null) return;
    _linkAt[id] = now;
    final mark = _links[id] = plan.mark, relay = plan.relay;
    final sdp = await source.offer(id, servers: w.servers, relayOnly: relay).catchError((_) => null);
    if (_links[id] != mark || !identical(source, _source)) return;
    if (sdp == null) {
      _links.remove(id);
      return;
    }
    s.audioSignal(core.AudioSignalKind.offer, screen: true, to: id, mark: mark, value: sdp, relay: relay);
  }

  Future<void> _answered(String from, core.ShareControl step) async {
    final mark = step.mark, sdp = step.words;
    final ok = await _source?.answer(from, sdp).catchError((_) => false) ?? false;
    if (!ok && _links[from] == mark) await _dropLink(from);
  }

  Future<void> _dropLink(String id) async {
    if (_links.remove(id) == null) return;
    await _source?.close(id).catchError((_) {});
  }

  // --- the viewer ----------------------------------------------------------------------------------------------------------

  /// What is heard, or asked for, of each sharer's sound.
  final Map<String, _Hearing> _ears = {};

  static const volumeKey = 'share_volume';

  /// How loud a share's sound is here, 0 to 100. At 0 it is not asked for at all.
  int get volume => core.callVolume(_store?.choice(volumeKey, '') ?? '', 100);

  void setVolume(int to) {
    _store?.keep(volumeKey, core.callVolume('$to', 100).toString());
    _tune();
    notifyListeners();
  }

  /// Whether [id] shares their screen with its sound, as they say.
  bool sounds(String id) {
    final s = _session;
    return core.shareSounds(
      screen: s?.members[id]?.screen ?? false, audio: s?.sharingSound.contains(id) ?? false, allowed: maySpeak(id),
    );
  }

  /// Whether [id]'s share's sound is coming to this device now.
  bool hearing(String id) => _ears[id]?.through ?? false;

  /// Whose sound this device wants now: everyone who shares with sound, while it is not turned all the way down.
  core.ShareMix _mix() => core.shareMix(
    sharing: _session?.members.keys.where(sounds).toList() ?? const [],
    listening: _ears.keys.toList(),
    volume: volume, output: Voice.instance.media?.settings.outputVolume ?? 100,
  );

  void _tune() {
    final plan = _mix();
    for (final id in plan.dropLinks) {
      unawaited(_dropEar(id));
    }
    for (final id in plan.take) {
      final h = _ears.putIfAbsent(id, _Hearing.new);
      if (h.ear == null && h.askTimer == null) _askNow(id);
    }
    _loud(plan);
  }

  void _loud(core.ShareMix plan) {
    final s = _session;
    for (final h in _ears.values) {
      h.ear?.set(volume: plan.gain, silent: s == null || s.deafened);
    }
  }

  /// Asks [id] for a connection, and again, further apart each time, until it is through.
  void _askNow(String id) {
    final s = _session, h = _ears[id];
    if (s == null || h == null || !_mix().take.contains(id)) return;
    final retry = h.step(core.MusicReceiverEvent.request, dj: id);
    s.sayShareSound(jsonDecode(retry.packet!) as Map<String, dynamic>);
    h.askTimer = Timer(Duration(seconds: retry.wait!), () {
      h.askTimer = null;
      if (identical(_ears[id], h) && h.ear == null) _askNow(id);
    });
  }

  /// [from]'s offer, for a connection this device asked for.
  Future<void> _offered(String from, core.ShareControl step) async {
    final s = _session, mark = step.mark, sdp = step.words;
    final h = _ears[from];
    if (s == null || h == null || !_mix().take.contains(from)) return;
    await _closeEar(h);
    if (!identical(s, _session) || !identical(_ears[from], h)) return;
    h.step(core.MusicReceiverEvent.offer, mark: mark);
    late final MusicEar ear;
    ear = h.ear = makeEar(
      who: from,
      servers: ways().servers,
      relayOnly: core.shareRelay(step.relay, s.mayGoDirect(from)),
      onCandidate: (c) {
        if (identical(h.ear, ear)) _session?.audioSignal(core.AudioSignalKind.candidate, screen: true, to: from, mark: mark, candidate: c);
      },
      onState: (up) {
        if (!identical(h.ear, ear)) return;
        final action = h.step(up ? core.MusicReceiverEvent.connected : core.MusicReceiverEvent.lost);
        if (action.reconnect) {
          // Lost, or never through: let go of, and asked for again.
          unawaited(_closeEar(h).then((_) {
            if (identical(_ears[from], h) && h.ear == null && h.askTimer == null) _askNow(from);
          }));
        }
        notifyListeners();
      },
    );
    _loud(_mix());
    unawaited(ear.output(Voice.instance.media?.speaker.value ?? '').catchError((_) {}));
    try {
      final answer = await ear.takeOffer(sdp);
      if (identical(h.ear, ear)) _session?.audioSignal(core.AudioSignalKind.answer, screen: true, to: from, mark: mark, value: answer);
    } catch (e) {
      debugPrint('screen sound: $from\'s offer not taken: $e');
      if (identical(h.ear, ear)) await _closeEar(h);
    }
  }

  /// Lets go of the connection [h] has, keeping its place: it may be asked for again.
  Future<void> _closeEar(_Hearing h) async {
    final ear = h.ear;
    h.ear = null;
    final was = h.through;
    h.step(core.MusicReceiverEvent.close);
    await ear?.close();
    if (was) notifyListeners();
  }

  Future<void> _dropEar(String id) async {
    final h = _ears.remove(id);
    if (h == null) return;
    h.cancel();
    await _closeEar(h);
  }
}

/// One sharer's sound on this device: the connection it comes by, once offered, and the asking for it.
class _Hearing {
  MusicEar? ear;
  Timer? askTimer;
  core.MusicReceiver _state = core.musicReceiver();
  String? get mark => _state.mark;
  bool get through => _state.through;

  core.MusicReaction step(core.MusicReceiverEvent event, {String? dj, String? mark}) {
    final action = core.musicReceive(receiver: _state, event: event, dj: dj, mark: mark, on: false);
    _state = action.receiver;
    if (action.cancel) cancel();
    return action;
  }

  void cancel() {
    askTimer?.cancel();
    askTimer = null;
  }
}
