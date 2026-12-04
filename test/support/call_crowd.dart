import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show RoomEvent;
import 'package:ghost_messaging/ui/space_designs/space_design.dart';
import 'package:ghost_messaging/voice/voice.dart';

import 'space_call_harness.dart';

/// A call with a great many people in it, for trying how a call's page holds up (lib/ui/call_layouts.dart): the
/// space's call as its page is told of it ([crowd]), and a friend's or a group's as the app holds it ([crowdSession]).
/// No relay and no WebRTC under either.

/// Sixty names, as varied in length as a real call's.
const crowdNames = [
  'Maya Chen', 'Sam Ortiz', 'Riley', 'Jordan Lee', 'Priya Natarajan', 'Alex Kim', 'Noor Haddad', 'Hana Sato', 'Diego Alvarez', 'Zoe Park',
  'Liam Murphy', 'Aisha Khan', 'Tomás Silva', 'Ingrid Berg', 'Kofi Mensah', 'Yuki Tanaka', 'Elena Rossi', 'Omar Farouk', 'Chloe Martin', 'Ravi Patel',
  'Nina Petrova', 'Lucas Meyer', 'Fatima Zahra', 'Ben Carter', 'Sofia Lopez', 'Kenji Mori', 'Amara Okafor', 'Jonas Weber', 'Leila Haddad', 'Mateo Cruz',
  'Hannah Schmidt', 'Tariq Aziz', 'Mei Lin', 'Oscar Nilsson', 'Zainab Ali', 'Felix Braun', 'Isla Reid', 'Arjun Rao', 'Camille Roy', 'Dmitri Volkov',
  'Grace Wu', 'Hugo Blanc', 'Imani Njeri', 'Jack Doyle', 'Kiara Singh', 'Leo Costa', 'Mina Cho', 'Nico Rossi', 'Olive Hart', 'Pablo Diaz',
  'Quinn Avery', 'Rosa Vega', 'Stefan Ilic', 'Tessa Lund', 'Umar Sheikh', 'Vera Novak', 'Wes Tanner', 'Xena Lowe', 'Yara Saleh', 'Zack Flynn',
];

/// A space's call with [n] in it, this device among them: `me`, then `p0`, `p1`, ... as they came. Every fourth is
/// muted, the first [video] of the others have video on, and `p0` is talking unless [levels] says otherwise. What a
/// press does is written to [log] ("person p3", "invite", "leave", ...).
SpaceCall crowd(SpaceHarness h, int n, {int video = 0, bool myVideo = false, bool chatBelow = false, int coming = 0, ValueNotifier<Map<String, double>>? levels, List<String>? log}) {
  final base = h.call(people: 0, withChat: false);
  void say(String what) => log?.add(what);
  return SpaceCall(
    channel: base.channel,
    levels: levels ?? ValueNotifier(const {'p0': 0.42, 'me': 0.0}),
    changes: base.changes,
    chatBelow: chatBelow,
    video: myVideo,
    coming: coming,
    since: DateTime.now().subtract(const Duration(minutes: 12, seconds: 5)),
    onScreen: (_) => say('screen'),
    onMute: () => say('mute'),
    onDeafen: () => say('deafen'),
    onVideo: () => say('video'),
    onLeave: () => say('leave'),
    onMinimize: chatBelow ? null : () => say('minimize'),
    onInvite: (_) => say('invite'),
    onPerson: (_, p) => say('person ${p.id}'),
    people: [
      SpacePerson(id: 'me', name: 'Me', me: true, video: myVideo),
      for (var i = 0; i < n - 1; i++) SpacePerson(id: 'p$i', name: crowdNames[i % crowdNames.length], muted: i % 4 == 1, video: i < video),
    ],
  );
}

class _NoRoute implements VoiceRoute {
  @override
  String get me => 'me-id';
  @override
  Future<List<String>> join(String room, String token) async => const [];
  @override
  void leave(String room) {}
  @override
  void send(String room, Uint8List bytes) {}
  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => const Stream.empty();
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => const Stream.empty();
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
}

class _NoMedia implements VoiceMedia {
  @override
  final ValueNotifier<Map<String, double>> levels = ValueNotifier(const {'p0': 0.4});
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
  @override
  set muted(bool on) {}
  @override
  set deafened(bool on) {}
  @override
  Future<void> setVideo(bool on) async {}
  @override
  VoicePeer peer(String id, {required void Function(Map<String, dynamic> candidate) onCandidate}) => throw UnimplementedError();
  @override
  void setPeerVolume(String id, double volume) {}
  @override
  void setPeerMuted(String id, bool muted) {}
}

/// A friend's or a group's call with [n] in it, this device among them, as [Voice] would hold it: set it as
/// `Voice.instance.session` and draw VoiceScreen, which draws a group's call itself (a space's is the space's own
/// page). `p0` is talking; every fourth is muted.
VoiceSession crowdSession(int n, {String name = 'Friday hang'}) {
  final s = VoiceSession(channel: VoiceChannel.ofGroup('friday', name), route: _NoRoute(), media: _NoMedia(), name: 'Me');
  for (var i = 0; i < n - 1; i++) {
    s.members['p$i'] = VoiceMember('p$i', name: crowdNames[i % crowdNames.length], muted: i % 4 == 1);
  }
  return s;
}
