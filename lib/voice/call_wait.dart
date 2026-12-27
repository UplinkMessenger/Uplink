/// What a call is waiting for before everyone in it can be heard, in the words the screens say it in. Coming into a
/// call is several waits one after another, each of which can take seconds: the
/// chat's room on the relay server, the microphone (about three seconds on a Mac, where Apple's audio engine starts
/// slowly: docs/reports/performance-audit.md), the call's own room, and then a way through to each person. Until now the call
/// stood on the screen through all of them looking as it does once connected, with nobody in it.
///
/// [CallWait.of] reads it from the call as it stands; lib/ui/network/connecting_banner.dart draws it.
library;

import 'package:flutter/foundation.dart';

import '../inbox/discord_voice.dart' show DiscordVoiceRoute;
import 'package:uplink_voice/rtc.dart' show PeerLink;
import 'package:uplink_core/uplink_core.dart' as core;
import 'voice.dart';

@immutable
class CallWait {
  const CallWait(this.title, this.detail);

  /// `Connecting…` or `Reconnecting…`.
  final String title;

  /// What exactly is being waited for: `Starting the microphone`.
  final String detail;

  /// Both, for a place with one line and for reading aloud.
  String get line => '$title $detail';

  /// How long after coming in the microphone is still said to be starting where nothing has been heard from it. Its
  /// level is not read while the app is out of sight, so it may never be said to have started: the line goes anyway.
  static final micPatience = Duration(milliseconds: core.callPatience());

  /// What [s] is waiting for now; null when it is through, and for a call nothing is bringing in.
  ///
  /// [joining]: this call is being come into (Voice.joining), which is what makes a call not yet joined one that is
  /// connecting. [links]: how the way through to each person stands (RtcMedia.links). [micLive]: the microphone has
  /// been heard (RtcMedia.micLive). [nameOf] names the one person still being reached.
  static CallWait? of(
    VoiceSession s, {
    required bool joining,
    Map<String, PeerLink> links = const {},
    bool micLive = true,
    DateTime? now,
    String Function(String id)? nameOf,
  }) {
    final stage = s.joined
        ? core.CallStage.joined
        : !joining
        ? core.CallStage.left
        : switch (s.step) {
            JoinStep.room => core.CallStage.before,
            JoinStep.microphone => core.CallStage.microphone,
            JoinStep.relay || JoinStep.done => core.CallStage.relay,
          };
    final it = core.callWait(
      stage: stage,
      lost: s.reconnecting,
      discord: s.route is DiscordVoiceRoute,
      mic: micLive || s.since == null ? null : (now ?? DateTime.now()).difference(s.since!).inMilliseconds,
      people: [for (final id in s.members.keys) (id: id, way: links[id] == null ? null : core.WaitLink.values.byName(links[id]!.name))],
    );
    if (it == null) return null;
    final who = it.who.length == 1 ? (nameOf?.call(it.who.single) ?? '').trim() : '';
    final detail = switch (it.what) {
      core.WaitFor.space => 'Reaching the relay server',
      core.WaitFor.microphone => 'Starting the microphone',
      core.WaitFor.relay => 'Joining the call',
      core.WaitFor.back => 'The relay server was lost',
      core.WaitFor.discord => 'Joining Discord voice',
      core.WaitFor.discordAudio => it.again ? 'Retrying Discord audio' : 'Setting up Discord audio',
      core.WaitFor.people => it.who.length > 1 ? 'Reaching ${it.who.length} people' : (who.isEmpty ? 'Reaching the other person' : 'Reaching $who'),
    };
    return CallWait(it.again ? 'Reconnecting…' : 'Connecting…', detail);
  }

  @override
  bool operator ==(Object other) => other is CallWait && other.title == title && other.detail == detail;

  @override
  int get hashCode => Object.hash(title, detail);

  @override
  String toString() => line;
}
