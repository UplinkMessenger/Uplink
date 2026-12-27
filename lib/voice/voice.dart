import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;
import 'package:uplink_core/uplink_core.dart' as rust;
import 'package:uplink_voice/media.dart' hide highestOpus, videoFor;
import 'package:uplink_voice/recording_video.dart' show RecordedMember;

import '../analytics/analytics.dart';
import '../app/sounds.dart';
import '../app_core.dart';
import '../circles/blend.dart' show BlendKeys;
import '../circles/circle_keys.dart';
import '../invites/link_relay.dart';
import '../net/hub_carrier.dart';
import '../net/net.dart';
import 'whisper_audio.dart';

export 'package:uplink_voice/media.dart' hide highestOpus, videoFor;

part 'whispers.dart';

/// Sound for a call, or for its separate music connection.
String highestOpus(String sdp, {int kbps = 510, bool stereo = true, bool fec = true}) =>
    rust.callOpus(sdp: sdp, kbps: kbps, stereo: stereo, fec: fec);

/// The picture sent to each of the others, based on a 1080p camera.
({double scale, int bitrate, String preference}) videoFor(int others) {
  final picture = rust.callPicture(1080, others);
  return (scale: picture.smaller, bitrate: picture.bits, preference: 'balanced');
}

/// What a space is for. Every space has its chat room; only a [voice] one has a call, so a [text] or [files] one
/// never shows Join and never asks the relay who is in a call room it does not have.
///
/// Carried as `k` wherever a space goes (its JSON, its link, the invite, the phone and computer in step), left out for
/// [voice], so a space from before kinds is a voice one and an older build reading a newer space just sees a voice
/// space.
enum SpaceKind {
  voice('Chat and voice', 'Talk any time, with a chat beside it'),
  text('Texting', 'A chat, no voice'),
  files('Files', 'Share files, with a chat beside them'),

  /// A call you walk around in (lib/voice/open_space.dart): everyone has a place on a floor seen from above, and is
  /// heard louder or quieter by how near they are. A build from before this kind takes it for a voice space where it
  /// stands alone (everyone heard, nobody placed) and for a chat in a circle ([of], CircleSpace.fromJson).
  open('Open space', 'Walk around, and hear who is near you');

  const SpaceKind(this.label, this.hint);
  final String label;
  final String hint;

  /// Its word on the wire: `voice`, `text`, `files`, `open`.
  String get wire => name;

  bool get hasVoice => this == voice || this == open;

  /// From its word; voice for anything else (missing, or a kind from a newer build).
  static SpaceKind of(Object? wire) {
    for (final k in values) {
      if (k.name == wire) return k;
    }
    return voice;
  }
}

/// Voice and video channels.
///
/// **A channel** is a room on the relay server's hub, named and opened by a seed only its members hold: a group's
/// is made from the group's id (16 random bytes the members alone were given), one you make has a seed of its own,
/// given to the friends you share it with. From the seed come the room's name, its token (to join or look at it) and
/// the key what is said in it is sealed with ([VoiceChannel]). The hub sees that some installs are in a room, never
/// who they are or what they say.
///
/// **Who is connected** is shown without joining: the hub is asked to say who is in each channel ([VoiceRoute.look]).
/// Names come from the members themselves, sealed, as they join ([VoiceSession]).
///
/// **The sound and picture** go between the phones directly (WebRTC; packages/uplink_voice/lib/rtc.dart), each to each: the hub
/// carries only how to connect. Sound is Opus at its highest: 48 kHz, stereo, 510 kb/s, no discontinuous
/// transmission ([highestOpus]); video is sent at up to 1080p and 12 Mb/s, holding resolution over frame rate.
/// That is as close to lossless as a live call carries: Opus at 510 kb/s is beyond what people hear as different
/// from the source, and no browser or phone engine sends uncompressed sound or picture.
@immutable
class VoiceChannel {
  const VoiceChannel({
    required this.seed,
    required this.name,
    this.group,
    this.mine = false,
    this.owner = '',
    this.kind = SpaceKind.voice,
    this.circle,
    this.blend = false,
    this.adminsOnlyBy,
    this.web,
  });

  /// 32 bytes in hex: everything else comes from it.
  final String seed;
  final String name;

  /// The group whose channel this is; null for one made by someone.
  final String? group;

  /// Made on this phone.
  final bool mine;

  /// The public key (33 bytes in hex) of the install that made it: the hangout's owner, who decides its roles
  /// (lib/voice/roles.dart). Empty for a group's channel and for hangouts made before roles.
  final String owner;

  /// What it is for: chat and voice, texting, or files ([SpaceKind]). A group's channel is always voice.
  final SpaceKind kind;

  /// The circle it is a space of (its seed, lib/circles/circle.dart), or null for a space of its own. A circle's spaces
  /// are listed in the circle, not in Messages; this is not kept in the space's JSON, since the circle's list of spaces
  /// is what says which are its.
  final String? circle;

  /// A blend: a circle's space shared with other circles (lib/circles/blend.dart). Its chat and call are sealed under
  /// the blend's own key, never a circle's ([circle] is the circle this device came into it by), and its [owner] is the
  /// host circle's owner in every circle, so everyone believes the same roster. Not kept in the space's JSON either.
  final bool blend;

  /// A circle's admins-only space (CircleSpace.adminsOnly): the circle owner's public key (33 bytes in hex), whose
  /// signed admin list the relay lets into its call; null for any other. Its call's [room] is then bound to that key
  /// (services/relay/lib/hub.dart Hub.adminsOnlyName), so the relay keeps everyone else out. Not kept in the space's JSON: the
  /// circle's list says it.
  final String? adminsOnlyBy;

  /// Where a circle's space is open to websites (CircleSpace.webOpen): above 0 while it is, and its chat
  /// is sealed with the space's own [key], as a standalone space's is, so a page holding its [link] can read and write it.
  /// 0 where it was once: its link is about, so nothing is ever sealed with that key again. Null for every other space.
  /// Not kept in the space's JSON: the circle's list says it.
  final int? web;
  bool get webOpen => (web ?? 0) > 0;

  /// Whether it has a call: a [SpaceKind.voice] space, or a group's channel.
  bool get hasVoice => kind.hasVoice;

  rust.CallChannel get wire => (
    seed: seed,
    name: name,
    group: group,
    mine: mine,
    owner: owner,
    kind: rust.SpaceKind.values.byName(kind.name),
    circle: circle,
    blend: blend,
    adminsOnlyBy: adminsOnlyBy,
  );

  factory VoiceChannel.of(rust.CallChannel it) => VoiceChannel(
    seed: it.seed,
    name: it.name,
    group: it.group,
    mine: it.mine,
    owner: it.owner,
    kind: SpaceKind.of(it.kind.name),
    circle: it.circle,
    blend: it.blend,
    adminsOnlyBy: it.adminsOnlyBy,
  );

  static final _derived = <(String, String?), rust.CallNames>{};
  rust.CallNames get _names => _derived[(seed, adminsOnlyBy)] ??= rust.callNames(wire);
  String get room => _names.room;
  String get adminsOnlyBase => _names.adminsOnlyBase;
  String get token => _names.token;
  Uint8List get key => Uint8List.fromList(_names.key);
  String get chatRoom => _names.chatRoom;
  String get chatToken => _names.chatToken;

  /// A group's channel, from the group's id.
  factory VoiceChannel.ofGroup(String groupId, String name) => VoiceChannel(seed: _seedOf(groupId), name: name, group: groupId);

  /// Hashed once for each group: the list of channels ([Voice.channels]) asks for every group's at each look at it.
  static String _seedOf(String groupId) => _groupSeeds.putIfAbsent(groupId, () {
    assert(++groupSeedsMade > 0);
    return rust.callGroupSeed(groupId);
  });
  static final Map<String, String> _groupSeeds = {};

  /// How many groups' seeds were hashed, for a test to count (test/circles/perf_audit6_circles2_test.dart).
  @visibleForTesting
  static int groupSeedsMade = 0;

  /// A new channel of this phone's.
  factory VoiceChannel.make(String name, {String owner = '', SpaceKind kind = SpaceKind.voice}) =>
      VoiceChannel.of(rust.callNew(name: name, owner: owner, kind: rust.SpaceKind.values.byName(kind.name)));

  bool get hangout => group == null;

  VoiceChannel copyWith({bool? mine, String? name, SpaceKind? kind}) => VoiceChannel(
    seed: seed,
    name: name ?? this.name,
    group: group,
    mine: mine ?? this.mine,
    owner: owner,
    kind: kind ?? this.kind,
    circle: circle,
    blend: blend,
    adminsOnlyBy: adminsOnlyBy,
    web: web,
  );

  Map<String, Object> toJson() => (jsonDecode(rust.callJson(wire, false)) as Map).cast<String, Object>();
  String get link => rust.callLink(wire, LinkRelay.here?.call());
  static VoiceChannel? fromLink(String link) {
    final channel = rust.callFromLink(link);
    return channel == null ? null : VoiceChannel.of(channel);
  }

  static VoiceChannel? fromJson(Object? j) {
    if (j is! Map) return null;
    try {
      final channel = rust.callRead(jsonEncode(j), false);
      return channel == null ? null : VoiceChannel.of(channel);
    } on JsonUnsupportedObjectError {
      return null;
    }
  }
}

/// What a voice channel stands on: the hub's rooms. The app's is the hub carrier ([HubVoiceRoute]); a test gives
/// one that passes packets between sessions.
abstract class VoiceRoute {
  /// This device's id on the hub.
  String get me;

  /// Joins [room]; the ids of those already in it.
  Future<List<String>> join(String room, String token);
  void leave(String room);
  void send(String room, Uint8List bytes);

  /// Asks to be told who is in [room] without joining it ([looks]), until [unlook].
  void look(String room, String token);
  void unlook(String room);
  Stream<RoomEvent> get events;
  Stream<({String room, String from, Uint8List bytes})> get packets;
  Stream<({String room, List<String> members})> get looks;
}

/// A route that follows the call it carries, not only its room: a Discord voice channel's (lib/inbox/discord_voice.dart),
/// which tells Discord when the call mutes and ends the call when Discord does. [Voice] attaches the session as it is
/// made and detaches it once it has left.
abstract class SessionRoute {
  void attach(VoiceSession session);

  /// A fresh connection, before WebRTC can emit its first ICE candidate.
  void beginPeer(String id);

  void detach();
}

/// A route that knows read-only rooms (services/relay/lib/hub.dart): joined with what binds the room to its circle owner's key and
/// the circle's admin list (`ro`), and told when that list changes. The hub's route is one; a test's may be.
abstract class ReadOnlyRoute {
  Future<List<String>> joinReadOnly(String room, String token, Map<String, Object?> ro);
  void anchor(String room, Map<String, Object?> grants);
}

/// A route whose relay hands a room's packet to one in it alone (services/relay/lib/hub.dart `toRoomOne`), as `takesOne` says:
/// what a newcomer is told of who is here goes to them alone, not to the whole room from everyone in it.
abstract class OneRoute {
  bool get takesOne;
  void sendTo(String room, String to, Uint8List bytes);
}

/// A route whose relay keeps admins-only rooms (services/relay/lib/hub.dart: a circle's admins-only call, which only the owner
/// and the admins they signed come into). Where it doesn't (a relay from before), such a call is joined as any other.
abstract class AdminsOnlyRoute {
  bool get takesAdminsOnly;
}

/// A route with reactions as packets of their own (services/relay/lib/hub.dart toRoomReaction): anyone in a room may send one,
/// even where only some may post (a read-only space), and nothing but a reaction is taken from one.
abstract class ReactionRoute {
  /// Whether the relay takes them now; where not, a reaction goes as an ordinary kept packet.
  bool get takesReactions;
  void sendReaction(String room, Uint8List bytes);
  Stream<({String room, String from, Uint8List bytes})> get reactionPackets;
}

/// The app's route: every call passed straight to the relay's hub through its carrier.
class HubVoiceRoute implements VoiceRoute, ReadOnlyRoute, ReactionRoute, AdminsOnlyRoute, OneRoute {
  HubVoiceRoute(this.hub);
  final HubCarrier hub;
  @override
  String get me => hub.signer.id;
  @override
  Future<List<String>> join(String room, String token) => hub.join(room, token);
  @override
  Future<List<String>> joinReadOnly(String room, String token, Map<String, Object?> ro) => hub.join(room, token, ro: ro);
  @override
  void anchor(String room, Map<String, Object?> grants) => hub.anchorRoom(room, grants);
  @override
  bool get takesReactions => hub.takesReactions;
  @override
  bool get takesAdminsOnly => hub.takesAdminsOnly;
  @override
  void sendReaction(String room, Uint8List bytes) => hub.sendReaction(room, bytes);
  @override
  Stream<({String room, String from, Uint8List bytes})> get reactionPackets => hub.roomReactions;
  @override
  void leave(String room) => hub.leave(room);
  @override
  void send(String room, Uint8List bytes) => hub.sendRoom(room, bytes);

  @override
  bool get takesOne => hub.takesRoomOne;
  @override
  void sendTo(String room, String to, Uint8List bytes) => hub.sendRoomTo(room, to, bytes);

  /// Sends [bytes] to the room and has the hub keep them for whoever joins later (HubCarrier.sendRoom's keep).
  void sendKept(String room, Uint8List bytes) => hub.sendRoom(room, bytes, keep: true);

  /// Has the next join of [room] handed all the hub keeps of it, not only what came since this device last joined: a
  /// space holding nothing here (a new install, its file gone; HubCarrier.forgetJoinedAt).
  void askAllKept(String room) => hub.forgetJoinedAt(room);
  @override
  void look(String room, String token) => hub.look(room, token);
  @override
  void unlook(String room) => hub.unlook(room);
  @override
  Stream<RoomEvent> get events => hub.roomEvents;
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => hub.roomPackets;
  @override
  Stream<({String room, List<String> members})> get looks => hub.looks;
}

/// How far coming into a call has got ([VoiceSession.join], Voice.join): its chat's room being opened, the microphone
/// being started, the call's own room being joined on the relay server, and in.
enum JoinStep { room, microphone, relay, done }

/// Someone in the call, as they said they are.
@immutable
class VoiceMember implements RecordedMember {
  const VoiceMember(
    this.id, {
    this.name = '',
    this.muted = false,
    this.video = false,
    this.screen = false,
    this.guest = false,
    this.username,
    this.notices = false,
    this.recording,
    this.agreed = const {},
    this.declined = const {},
    this.captions = false,
    this.hand = false,
    this.recordsVideo = false,
    this.pictured = const {},
    this.recordingDestination,
    this.shareApproved = const {},
  });
  @override
  final String id;
  final String name;

  /// Listening on a stage, they raised their hand to speak ('h' in their 'me', GMFB-29).
  final bool hand;

  /// Their app shows that a call is being recorded and asks before their voice is in it ('rs' in their 'me'). One that
  /// doesn't (an older build, the browser page) is never recorded: it can't have agreed.
  final bool notices;

  /// The recording they are making of this call, by its id; null while they make none ('r').
  final String? recording;

  /// Empty means local only. Older recorders do not announce a destination.
  final String? recordingDestination;
  final Set<String> shareApproved;

  /// The recordings of this call they said their voice may be in ('ry'), and those they said it may not ('rn').
  @override
  final Set<String> agreed, declined;

  /// The recording they are making takes the call's pictures too, cameras and shared screens ('rv' beside 'r';
  /// GMFB-42: "capture the webcams and screenshares in the call, not just the audio tracks").
  final bool recordsVideo;

  /// The recordings they said their picture may be in as well as their voice ('rp'): only ever ones they were asked
  /// about as "voice and video". A build from before GMFB-42 asked about the voice alone and says no 'rp', so its
  /// person is never in the picture.
  final Set<String> pictured;

  /// Whether their picture may be in the recording [id]: they said yes to voice and video, and haven't taken it back.
  @override
  bool picturedIn(String id) => pictured.contains(id) && agreed.contains(id) && !declined.contains(id);

  /// They want the call's words as captions ('cw'): each device that can then writes out its own voice.
  final bool captions;

  /// Their username on Uplink, where they have one and said it: to add them as a friend.
  final String? username;
  final bool muted;
  @override
  final bool video;

  /// What their picture shows is their screen, not their camera ('s' in their 'me', GMFB-27): drawn whole and large,
  /// never cropped or mirrored. [video] is said too while they share, so an older build still shows the picture.
  @override
  final bool screen;

  /// Joined from a browser by the link, with no username: a guest.
  final bool guest;
  VoiceMember copyWith({String? name, bool? muted, bool? video, bool? screen, bool? guest, String? username, bool? hand}) => VoiceMember(
    id,
    name: name ?? this.name,
    muted: muted ?? this.muted,
    video: video ?? this.video,
    screen: screen ?? this.screen,
    guest: guest ?? this.guest,
    username: username ?? this.username,
    notices: notices,
    recording: recording,
    agreed: agreed,
    declined: declined,
    captions: captions,
    hand: hand ?? this.hand,
    recordsVideo: recordsVideo,
    pictured: pictured,
    recordingDestination: recordingDestination,
    shareApproved: shareApproved,
  );

  /// With the recording and caption fields replaced whole (anything not given goes back to none).
  VoiceMember withRecording({
    required bool notices,
    String? recording,
    Set<String> agreed = const {},
    Set<String> declined = const {},
    bool captions = false,
    bool recordsVideo = false,
    Set<String> pictured = const {},
    String? recordingDestination,
    Set<String> shareApproved = const {},
  }) => VoiceMember(
    id,
    name: name,
    muted: muted,
    video: video,
    screen: screen,
    guest: guest,
    username: username,
    notices: notices,
    recording: recording,
    agreed: agreed,
    declined: declined,
    captions: captions,
    hand: hand,
    recordsVideo: recordsVideo && recording != null,
    pictured: pictured,
    recordingDestination: recordingDestination,
    shareApproved: shareApproved,
  );
}

/// Media that can say how its connection to someone stands, so a call can mend one that broke ([VoiceSession] looks
/// How long a call waits before it mends a connection ([VoiceSession]'s `mend`): short in a test.
@immutable
class MendTimes {
  const MendTimes({
    this.every = const Duration(seconds: 2),
    this.first = const Duration(seconds: 3),
    this.second = const Duration(seconds: 10),
    this.finding = const Duration(seconds: 15),
  });

  /// How often every connection is looked at.
  final Duration every;

  /// How long the one of two with the lower id leaves a missing connection before offering a new one, and how long the
  /// other does: the first has the first go, so the two don't offer each other at once; the second is for when the
  /// first never does (an older build, which only starts over once).
  final Duration first, second;

  /// How long a connection may be finding its way (or have lost it) before it is let go of and made again.
  final Duration finding;
}

/// What the running core shows of one call, and the relay and media it uses on this device.
class VoiceSession extends ChangeNotifier {
  VoiceSession({
    required this.channel,
    required this.route,
    required this.media,
    required this.name,
    this.username,
    this.kbps = 510,
    this.stereo = true,
    this.mend = const MendTimes(),
    this.adminsOnly,
    this.directWith,
    this.whisperSigner,
    this.whisperAudio,
    this.whisperVolume,
  });

  final NetSigner? whisperSigner;
  final WhisperAudio? whisperAudio;
  final double Function(String id)? whisperVolume;
  late final whispers = Whispers._(this);
  bool get roomMicOff => rust.callMicOff(preview: _preview, locked: locked, blocked: whispers.blocked);

  rust.CallPreview get _preview => (muted: muted, deafened: deafened, video: video, hand: hand, captions: wantsCaptions);

  /// What an admins-only call is joined with ([VoiceChannel.adminsOnlyBy]): its base, the owner's key, `only` and the
  /// circle's signed admin list, for the relay to check this device is one of them. Null for any other call.
  final Map<String, Object?>? adminsOnly;

  /// Put out of an admins-only call by the relay (an admin taken away): the call is left.
  VoidCallback? onPutOut;

  /// How patiently connections are mended.
  final MendTimes mend;

  /// Whether the connection to member [id] may go straight to their device (GMFB-123): where it says no, every
  /// connection to them is made through the relay alone ([FallbackMedia.peerWith]'s relayOnly), first try and every
  /// try after, so they never learn this device's network address. The app says yes for a friend's install while Direct
  /// is on (Net.callDirectWith); null (a test, a bridge) lets every connection go every way, as before.
  final bool Function(String id)? directWith;

  /// Whether a connection to [id] may go any way but the relay alone ([directWith]): the call's own, and the shared
  /// screen's sound and the music's, which follow it (lib/voice/screen_sound.dart, lib/voice/spotify.dart).
  bool mayGoDirect(String id) => directWith?.call(id) ?? true;

  /// Opus as the settings ask (packages/uplink_voice/lib/voice_settings.dart).
  final int kbps;
  final bool stereo;

  /// This device's username, said to the others so they can add it as a friend.
  final String? username;

  final VoiceChannel channel;
  final VoiceRoute route;
  final VoiceMedia media;

  /// This device's name, as the others see it.
  final String name;

  final Map<String, VoiceMember> members = {};
  final Set<String> sharingSound = {}, _silent = {};
  bool Function(String id)? refuse, listens;
  CircleKeys? get circleKeys => _circleKeys ?? CircleKeys.app;
  set circleKeys(CircleKeys? k) => _circleKeys = k;
  CircleKeys? _circleKeys;
  BlendKeys get blendKeys => _blendKeys ?? BlendKeys.app;
  set blendKeys(BlendKeys k) => _blendKeys = k;
  BlendKeys? _blendKeys;

  UiSound joinSound = UiSound.connected;
  bool quietLeave = false;
  Future<void> Function()? onMovedAway;
  @visibleForTesting
  static const cameMost = 25;

  bool hand = false, muted = false, deafened = false, video = false, joined = false, reconnecting = false;
  bool screen = false, screenSound = false, wantsCaptions = false;
  DateTime? since;
  JoinStep step = JoinStep.room;
  bool _locked = false, _videoLocked = false;
  bool get locked => _locked;
  bool get videoLocked => _videoLocked;
  set locked(bool on) => rights(on, videoLocked);
  set videoLocked(bool on) => rights(locked, on);

  String? recording, _recordingDestination;
  bool recordingVideo = false;
  final Set<String> agreed = {}, declined = {}, pictured = {};
  List<String> unanswered = const [];
  String? destinationOf(String id) =>
      id == recording ? _recordingDestination : members.values.where((m) => m.recording == id).firstOrNull?.recordingDestination;
  Map<String, String> get recordingsByOthers => {
    for (final m in members.values)
      if (m.recording != null) m.recording!: m.id,
  };
  bool takesVideo(String id) => recording == id ? recordingVideo : members.values.any((m) => m.recording == id && m.recordsVideo);
  bool get anyoneWantsCaptions => wantsCaptions || members.values.any((m) => m.captions);

  void Function(String from, Map<String, dynamic> what)? onWatch, onMusic, onPlace, onShareSound;
  void Function(String from, String words, bool done)? onCaption;
  void Function(String from, String sound)? onSound;

  void _show(rust.CallNews news) {
    if (_gone) return;
    if (news.state case final state?) {
      final m = state.mine;
      step = switch (state.stage) {
        rust.CallStage.before || rust.CallStage.left => JoinStep.room,
        rust.CallStage.microphone => JoinStep.microphone,
        rust.CallStage.relay => JoinStep.relay,
        rust.CallStage.joined => JoinStep.done,
      };
      joined = state.stage == rust.CallStage.joined;
      reconnecting = state.lost;
      if (joined) since = DateTime.fromMillisecondsSinceEpoch(state.since);
      _locked = state.locked;
      _videoLocked = state.videoLocked;
      hand = m.hand;
      muted = m.muted;
      deafened = state.deafened;
      video = m.video;
      screen = m.screen;
      screenSound = m.screenSound;
      wantsCaptions = m.captions;
      recording = m.recording?.id;
      _recordingDestination = m.recording?.destination;
      recordingVideo = m.recording?.video ?? false;
      agreed
        ..clear()
        ..addAll(m.agreed);
      declined
        ..clear()
        ..addAll(m.declined);
      pictured
        ..clear()
        ..addAll(m.pictured);
      unanswered = state.unanswered;
    }
    for (final id in news.gone) {
      members.remove(id);
      sharingSound.remove(id);
      _silent.remove(id);
      _known.remove(id);
    }
    for (final person in news.changed) {
      final id = person.id, it = person.says;
      members[id] = VoiceMember(
        id,
        name: it.name,
        username: it.username,
        guest: it.guest,
        muted: it.muted,
        video: it.video,
        screen: it.screen,
        hand: it.hand,
        captions: it.captions,
        notices: it.asks,
        recording: it.recording?.id,
        recordingDestination: it.recording?.destination,
        recordsVideo: it.recording?.video ?? false,
        agreed: it.agreed.toSet(),
        declined: it.declined.toSet(),
        pictured: it.pictured.toSet(),
        shareApproved: it.shared.toSet(),
      );
      it.screenSound ? sharingSound.add(id) : sharingSound.remove(id);
      person.silent ? _silent.add(id) : _silent.remove(id);
    }
    if (news.whispers case final state?) whispers._show(state);
    notifyListeners();
  }

  AppCore? _seat;
  rust.Core get _core => _seat!.running;
  late int _number;
  ({rust.Core core, int number}) get deckHost => (core: _core, number: _number);
  bool _own = false, _gone = false;
  final _subs = <StreamSubscription<Object?>>[];
  final _known = <String>{};
  rust.CallRights? _told;
  Completer<void>? _joining;
  Future<void>? _leaving, _camera, _started, _stopping;
  rust.CorePart? _part;

  Future<void> join({bool withVideo = false}) async {
    if (_leaving case final leaving?) {
      await leaving;
      // This same media must not be reused until a late start has let go of it.
      await _started;
    }
    _leaving = _stopping = _started = _camera = null;
    _gone = false;
    final app = Net.instance.app;
    final seat = circleKeys?.callSeat ?? (app == null ? null : AppCore.of(app));
    _own = seat == null;
    _seat = seat ?? AppCore();
    _number = _seat!.takeCall(this);
    final joined = _joining = Completer<void>();
    if (media case final QuietMedia m) m.quiet = (id) => route is! SessionRoute && _silent.contains(id);
    bool begun = false;
    _core.add(
      _part = rust.CorePart(
        begin: (core) {
          // A restarted core no longer knows the active connections. Let the devices go before another call.
          if (begun) {
            // Finish reopening the other parts before removing this one.
            final call = _number;
            scheduleMicrotask(() {
              if (call == _number) _reset();
            });
            return;
          }
          begun = true;
          final m = media;
          final times = identical(mend, const MendTimes())
              ? null
              : (
                  every: mend.every.inMilliseconds,
                  first: mend.first.inMilliseconds,
                  second: mend.second.inMilliseconds,
                  finding: mend.finding.inMilliseconds,
                );
          core
              .callBegin(
                call: _number,
                channel: channel.wire,
                seat: (
                  me: route.me,
                  key: whisperSigner?.publicKey ?? Uint8List(0),
                  name: name,
                  username: username,
                  relay: m is FallbackMedia && m.hasRelay,
                  able: whispers._able,
                  liveMic: whisperAudio?.needsLiveMic ?? false,
                  kbps: kbps,
                  stereo: stereo,
                  times: times,
                ),
              )
              .catchError(_error);
        },
      ),
    );
    _blend();
    _tell();
    final plan = rust.callAdmission(_preview, withVideo);
    for (final action in plan.commands) {
      _change(action, true).ignore();
    }
    _core.callEnter(call: _number, video: plan.video, moving: joinSound == UiSound.userMoved).catchError(_error);
    // The first snapshot should show the microphone starting, with all the preview
    // choices applied. The room was already shown before this session began.
    _subs.add(_core.callNews(_number).listen(_show, onError: _error));
    try {
      await joined.future;
    } catch (_) {
      await leave();
      rethrow;
    }
  }

  void _error(Object error, [StackTrace? trace]) {
    final joining = _joining;
    if (joining != null && !joining.isCompleted) joining.completeError(error, trace);
  }

  Future<void> _start(int call) async {
    try {
      await media.start();
      if (_gone) {
        // The microphone can open after Leave already stopped the devices.
        // Serialize the two stops, without making Leave wait for permission.
        if (_stopping case final stopping?) {
          await stopping;
          await media.stop();
        }
      } else if (call == _number) {
        await _core.callStarted(call);
      }
    } catch (error, trace) {
      _error(error, trace);
    }
  }

  void _blend() {
    if (!channel.blend) return;
    final keys = blendKeys.forCall(channel.seed);
    _core.callBlend(call: _number, epochs: keys.epochs, keys: keys.keys, newestAt: keys.newestAt).ignore();
  }

  bool _askedRoom = false;

  void _exit() {
    if (!_askedRoom) return;
    _askedRoom = false;
    route.leave(channel.room);
  }

  Future<void> _enter(int call) async {
    final joining = _joining!;
    bool current() => !_gone && identical(_joining, joining) && !joining.isCompleted;
    try {
      await _camera;
      if (!current()) return;
      final room = channel.room;
      _subs.add(
        route.packets.where((p) => p.room == room).listen((p) {
          if (_gone) return;
          if (_known.add(p.from)) _tell();
          _core.callPacket(call: call, from: p.from, sealed: p.bytes).ignore();
        }),
      );
      _subs.add(route.events.where((e) => e.room == room).listen(_event));
      final circle = channel.circle, keys = circleKeys;
      if (circle != null && keys != null && !channel.blend) {
        _subs.add(keys.taken.where((it) => it == circle && !keys.lacking(circle)).listen((_) => _room(rust.CallEvent.keyCame)));
      }
      if (channel.blend) {
        _subs.add(
          blendKeys.taken.where((it) => it == channel.seed).listen((_) {
            if (_gone) return;
            _blend();
            _room(rust.CallEvent.keyCame);
          }),
        );
      }
      final r = route, only = adminsOnly;
      _askedRoom = true;
      final there = await (only != null && r is ReadOnlyRoute && r is AdminsOnlyRoute && (r as AdminsOnlyRoute).takesAdminsOnly
          ? (r as ReadOnlyRoute).joinReadOnly(room, channel.token, only)
          : r.join(room, channel.token));
      // A later attempt may already have asked for the same room.
      if (!current() || !_askedRoom) return;
      _known.addAll(there);
      _tell();
      whispers._observe();
      await _core.callEntered(call, there);
      if (current()) joining.complete();
    } catch (error, trace) {
      if (current()) joining.completeError(error, trace);
    }
  }

  void _event(RoomEvent e) {
    if (_gone) return;
    if (e.putOut) return _room(rust.CallEvent.putOut);
    if (e.closed) return _room(e.replaced ? rust.CallEvent.replaced : rust.CallEvent.lost);
    if (e.members case final ids?) {
      _known
        ..clear()
        ..addAll(ids);
      _tell();
      return _room(rust.CallEvent.back, there: ids);
    }
    if (e.came case final id?) {
      _known.add(id);
      _tell();
      _room(rust.CallEvent.came, person: id);
    } else if (e.went case final id?) {
      _known.remove(id);
      _room(rust.CallEvent.went, person: id);
    }
  }

  void _room(rust.CallEvent event, {String person = '', List<String> there = const []}) {
    if (!_gone) _core.callEvent(call: _number, event: event, person: person, there: there).ignore();
  }

  void rights(bool mic, bool camera) {
    _locked = mic;
    _videoLocked = camera;
    relink();
  }

  void relink() {
    _tell();
    _paths();
  }

  void _tell() {
    if (_gone || _seat == null) return;
    final next = (
      refused: _known.where((id) => refuse?.call(id) ?? false).toList(),
      listening: {route.me, ..._known}.where((id) => listens?.call(id) ?? false).toList(),
      direct: _known.where(mayGoDirect).toList(),
      unheard: _known.where((id) => (whisperVolume?.call(id) ?? 1) <= 0).toList(),
      locked: locked,
      videoLocked: videoLocked,
    );
    final was = _told;
    if (was != null &&
        was.locked == next.locked &&
        was.videoLocked == next.videoLocked &&
        listEquals(was.direct, next.direct) &&
        listEquals(was.refused, next.refused) &&
        listEquals(was.listening, next.listening) &&
        listEquals(was.unheard, next.unheard)) {
      return;
    }
    _told = next;
    _core.callRights(_number, next).ignore();
  }

  void act(rust.MediaStep what) {
    switch (what) {
      case rust.MediaStep.start:
        if (!_gone) _started = _start(_number);
      case rust.MediaStep.stop:
        _stopping ??= _stop();
      case rust.MediaStep.enter:
        unawaited(_enter(_number));
      case rust.MediaStep.exit:
        _exit();
      case rust.MediaStep.check:
        _paths(checked: true);
      case rust.MediaStep.missing:
        if (!channel.blend && channel.circle != null) circleKeys?.missing(channel.circle!);
      case rust.MediaStep.mute:
        media.muted = true;
      case rust.MediaStep.unmute:
        media.muted = false;
      case rust.MediaStep.deafen:
        media.deafened = true;
      case rust.MediaStep.undeafen:
        media.deafened = false;
      case rust.MediaStep.camera || rust.MediaStep.noCamera:
        _camera = media.setVideo(what == rust.MediaStep.camera);
      case rust.MediaStep.stopSharing:
        setScreen(false).ignore();
    }
  }

  void over(rust.CallEnded why) {
    switch (why) {
      case rust.CallEnded.unanswered:
        _error(StateError('the relay server did not answer'));
      case rust.CallEnded.putOut:
        onPutOut?.call();
      case rust.CallEnded.moved:
        unawaited(onMovedAway?.call() ?? leave());
    }
  }

  void play(rust.CallSound sound) => Sounds.instance.play(sound == rust.CallSound.moved ? UiSound.userMoved : UiSound.values.byName(sound.name));
  Future<Uint8List> sign(Uint8List words) async => Uint8List.fromList(await whisperSigner!.sign(words));

  void send(String? to, Uint8List sealed) {
    try {
      if (to == null) {
        route.send(channel.room, sealed);
      } else if (route case final OneRoute one when one.takesOne) {
        one.sendTo(channel.room, to, sealed);
      }
    } catch (_) {}
  }

  void heard(String from, String packet) {
    final m = jsonDecode(packet) as Map<String, dynamic>;
    switch (m['t']) {
      case 'wt':
        onWatch?.call(from, m);
      case 'sb':
        onSound?.call(from, m['s'] as String);
      case 'mu':
        onMusic?.call(from, m);
      case 'ss':
        onShareSound?.call(from, m);
      case 'os' || 'osg':
        onPlace?.call(from, m);
      case 'cap':
        onCaption?.call(from, m['x'] as String, m['f'] == true);
    }
  }

  // Connection commands for one person wait for the previous command, including close.
  final _lines = <int, String>{};
  final _peers = <int, VoicePeer>{};
  final _early = <int, List<Map<String, dynamic>>>{};
  final _ways = <int, rust.CallLink>{};
  final _after = <String, Future<void>>{};

  void peer(int line, rust.PeerStep step, String words) {
    if (step == rust.PeerStep.direct || step == rust.PeerStep.relay) _lines[line] = words;
    final id = _lines[line];
    if (id == null) return;
    if (step == rust.PeerStep.close) {
      _lines.remove(line);
      _ways.remove(line);
      _early.remove(line);
    }
    final before = _after[id];
    late final Future<void> done;
    _after[id] = done =
        () async {
          try {
            if (before != null) await before;
            if (step == rust.PeerStep.close) return await _peers.remove(line)?.close();
            if (_gone || !_lines.containsKey(line)) return;
            await _act(line, id, step, words);
          } catch (_) {
            if (step != rust.PeerStep.candidate) _way(line, rust.CallLink.failed);
          }
        }().whenComplete(() {
          if (identical(_after[id], done)) _after.remove(id);
        });
  }

  Future<void> _act(int line, String id, rust.PeerStep step, String words) async {
    final call = _number, m = media;
    void candidate(Map<String, dynamic> way) {
      // WebRTC can report candidates before makeOffer has returned the description they belong to.
      if (_early[line] case final pending?) {
        pending.add(way);
        return;
      }
      if (!_gone && call == _number && _lines.containsKey(line)) _core.callCandidate(call: call, line: line, candidate: jsonEncode(way)).ignore();
    }

    void failed() {
      if (call == _number) _way(line, rust.CallLink.failed);
    }

    switch (step) {
      case rust.PeerStep.direct || rust.PeerStep.relay:
        if (route case final SessionRoute local) local.beginPeer(id);
        _early[line] = [];
        _peers[line] = m is FallbackMedia
            ? m.peerWith(id, onCandidate: candidate, onFailed: failed, relayOnly: step == rust.PeerStep.relay)
            : m.peer(id, onCandidate: candidate);
      case rust.PeerStep.offer || rust.PeerStep.answer:
        final peer = _peers[line]!;
        final description = await (step == rust.PeerStep.offer ? peer.makeOffer() : peer.takeOffer(words));
        if (!_gone && _lines.containsKey(line)) {
          await _core.callDescribed(call: call, line: line, words: description);
          _early.remove(line)?.forEach(candidate);
        }
      case rust.PeerStep.take:
        await _peers[line]?.takeAnswer(words);
      case rust.PeerStep.candidate:
        await _peers[line]?.addCandidate(jsonDecode(words) as Map<String, dynamic>);
      case rust.PeerStep.close:
        return;
    }
    _paths();
  }

  void _way(int line, rust.CallLink way) {
    if (_gone || !_lines.containsKey(line) || _ways[line] == way) return;
    _ways[line] = way;
    _core.callPaths(call: _number, paths: [(line: line, way: way)], checked: false).ignore();
  }

  void _paths({bool checked = false}) {
    if (_gone || _seat == null) return;
    final m = media, changes = <rust.CallPath>[];
    for (final MapEntry(key: line, value: id) in _lines.entries) {
      if (!_peers.containsKey(line)) continue;
      final up = m is LinkedMedia ? (m as LinkedMedia).linkUp(id) : true;
      final way = switch (up) {
        true => rust.CallLink.through,
        false => rust.CallLink.finding,
        null => rust.CallLink.failed,
      };
      if (_ways[line] != way) {
        _ways[line] = way;
        changes.add((line: line, way: way));
      }
    }
    // The periodic check makes its repair decision once the current sample is in, including
    // when all the connections are still in the same state.
    if (checked || changes.isNotEmpty) _core.callPaths(call: _number, paths: changes, checked: checked).ignore();
  }

  void _reset() {
    if (_gone) return;
    media.muted = true;
    _stopping ??= _stopLocally();
    _error(StateError('The call ended'));
    onPutOut?.call();
    unawaited(leave());
  }

  Future<void> _stop() async {
    for (final line in _lines.keys.toList()) {
      peer(line, rust.PeerStep.close, '');
    }
    try {
      await Future.wait([..._after.values]);
    } finally {
      await media.stop();
    }
  }

  /// A restarted core has no commands left for this call.
  Future<void> _stopLocally() async {
    try {
      _exit();
    } finally {
      await _stop();
      if (whisperAudio != null) {
        await whispers.player(false);
        await whispers.gate(rust.WhisperGate.room);
      }
    }
  }

  Future<void> _close(int call) async {
    try {
      await _core.callLeave(call, quietLeave);
    } on rust.CoreFault {
      // Finish locally if the core could not send the stop command.
    } finally {
      try {
        await (_stopping ??= _stopLocally());
      } finally {
        await whispers._closed();
      }
    }
  }

  Future<void> leave() => _leaving ??= _leave();
  Future<void> _leave() async {
    _gone = true;
    // Invalidate outstanding device prompts before waiting for media to stop,
    // including a local preview which has no running core seat yet.
    joined = reconnecting = screenSound = false;
    final seat = _seat;
    if (seat == null) {
      try {
        await media.stop();
      } finally {
        if (hasListeners) notifyListeners();
      }
      return;
    }
    final call = _number;
    if (_part case final part?) _core.remove(part);
    whispers._detach();
    // Detach the listeners before the core asks the route and the media to close.
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    _subs.clear();
    try {
      await _close(call);
    } finally {
      seat.forgetCall(call);
      if (_own) await seat.end();
      _seat = null;
      _told = null;
      _known.clear();
      _silent.clear();
      members.clear();
      sharingSound.clear();
      if (_joining case final done? when !done.isCompleted) done.complete(_started);
      if (hasListeners) notifyListeners();
    }
  }

  Future<void> _change(rust.CallAction action, bool on) async {
    if (_gone) return;
    if (_seat != null) return _core.callChange(call: _number, action: action, on: on);
    final setup = rust.callPrepare(preview: _preview, action: action, on: on, locked: locked, noVideo: videoLocked, blocked: whispers.blocked);
    if (setup == null) return;
    final next = setup.preview;
    muted = next.muted;
    deafened = next.deafened;
    video = next.video;
    hand = next.hand;
    wantsCaptions = next.captions;
    if (setup.deafen case final on?) media.deafened = on;
    if (setup.mute case final on?) media.muted = on;
    if (setup.camera case final on?) await media.setVideo(on);
    notifyListeners();
  }

  Future<void> setMuted(bool on, {bool quiet = false}) => _change(quiet ? rust.CallAction.quietMute : rust.CallAction.mute, on);
  Future<void> setDeafened(bool on) => _change(rust.CallAction.deafen, on);
  Future<void> raiseHand(bool on) => _change(rust.CallAction.raiseHand, on);
  Future<void> setWantsCaptions(bool on) => _change(rust.CallAction.captions, on);
  Future<void> setVideo(bool on) async {
    await _change(rust.CallAction.camera, on);
    await _camera;
  }

  bool get backCamera => media is CameraMedia && (media as CameraMedia).backCamera;
  bool get canFlipCamera => video && !screen && media is CameraMedia && (media as CameraMedia).canFlipCamera;
  Future<void> flipCamera() async {
    if (!canFlipCamera) return;
    try {
      await (media as CameraMedia).flipCamera();
    } catch (_) {}
    notifyListeners();
  }

  bool get canShareScreen => media is ScreenMedia && (media as ScreenMedia).screenSupported;
  Future<bool> setScreen(bool on, {String? source, bool sound = false}) async {
    final m = media is ScreenMedia ? media as ScreenMedia : null;
    if (m == null || _gone) return false;
    final plan = rust.callSharePlan(on: on, current: screen, sound: sound, seated: _seat != null, locked: videoLocked);
    if (plan.done case final result?) return result;
    if (plan.check && (!await _core.callShare(_number, sound) || _gone)) return false;
    final withSound = media is ScreenSoundMedia ? media as ScreenSoundMedia : null;
    withSound?.screenWithSound = plan.capture;
    var started = false, ended = false;
    try {
      started = await m.setScreen(
        on,
        source: source,
        onEnded: () {
          ended = true;
          if (screen) _sharing(false, false).ignore();
        },
      );
      return started;
    } finally {
      final result = rust.callShareResult(on: on, started: started, ended: ended, audio: withSound?.screenSound != null, current: screen);
      if (result.announce) Analytics.instance.capture(UsageEvent.screenShared, {'sound': result.audio});
      await _sharing(result.sharing, result.audio);
    }
  }

  Future<void> _sharing(bool on, bool sound) async {
    if (_gone) return;
    if (_seat != null) return _core.callSharing(call: _number, on: on, sound: sound);
    screen = on;
    screenSound = sound;
    notifyListeners();
  }

  Future<void> setRecording(String? id, {bool video = false, String destination = ''}) async {
    if (_seat != null) return _core.callRecord(_number, id == null ? null : (id: id, video: video, destination: destination));
  }

  Future<void> answerRecording(String id, bool yes) async {
    if (_seat != null) return _core.callConsent(call: _number, id: id, yes: yes);
  }

  void sayCaption(String words, {required bool done}) {
    if (joined && _seat != null) _core.callCaption(call: _number, words: words, done: done).ignore();
  }

  void sayShareSound(Map<String, Object?> what) => _say({'t': 'ss', ...what});
  void sayWatch(Map<String, Object?> what) => _say({'t': 'wt', ...what});
  void saySound(String sound) => _say({'t': 'sb', 's': sound});
  void sayMusic(Map<String, Object?> what) => _say({'t': 'mu', ...what});
  void sayPlace(Map<String, Object?> what) => _say(what);
  void _say(Map<String, Object?> what) {
    if (!joined || _seat == null) return;
    try {
      _core.callSay(_number, jsonEncode(what)).ignore();
    } on JsonUnsupportedObjectError {
      // A non-finite coordinate, for example, cannot go on the wire.
    }
  }

  @override
  void dispose() {
    unawaited(leave());
    super.dispose();
  }
}
