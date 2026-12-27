/// Discord's voice channels, joined as the person themselves through the Discord helper (native/bridges/discord/voice.go).
///
/// The helper joins the channel as Discord's website does and is a WebRTC peer, on this computer, for each
/// person in it. So a Discord channel is one of the app's own calls (lib/voice/voice.dart VoiceSession, drawn by the
/// same call screen): [DiscordVoiceRoute] stands where the relay's hub stands for a space's call, saying who is in
/// the channel as the hub says who is in a room, and passing the offers, answers and ways to connect between the call
/// and the helper. The helper relays Opus audio and VP8 video without transcoding. The app sends its screen
/// on the camera track while sharing.
///
/// Discord's terms forbid this (automating a person's account), as they forbid the rest of what the helper does; the
/// helper's sign-in says so first.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:uplink_core/uplink_core.dart' as core;
import '../net/hub_carrier.dart' show RoomEvent;
import '../voice/voice.dart';

/// What the route asks of the helper and hears from it: AccountHelper (lib/inbox/account_helper.dart) is one; a test's
/// stand-in may be.
abstract class DiscordVoiceLink {
  Future<Object?> askVoice(String op, Map<String, Object?> args);

  /// The helper's voice events (`voice_member`, `voice_states`, `voice_speaking`, `voice_link`, `voice_ended`).
  Stream<Map<String, Object?>> get voiceEvents;
}

/// Someone in a Discord voice channel, as the helper says them (`voice_channels`, `voice_member`).
@immutable
class DiscordVoicer {
  const DiscordVoicer({
    required this.id,
    this.name = '',
    this.avatar,
    this.muted = false,
    this.deafened = false,
    this.video = false,
    this.streaming = false,
    this.speaking = false,
  });
  final String id;
  final String name;
  final String? avatar;

  /// Muted by themselves or by the server; deafened likewise.
  final bool muted;
  final bool deafened;
  final bool video;
  final bool streaming;
  final bool speaking;

  factory DiscordVoicer.fromJson(Map<String, Object?> m) =>
      DiscordVoicer.fromCore(core.discordPerson(jsonEncode(m)));

  factory DiscordVoicer.fromCore(core.DiscordPerson v) => DiscordVoicer(
    id: v.id,
    name: v.name,
    avatar: v.avatar,
    muted: v.muted,
    deafened: v.deafened,
    video: v.video,
    streaming: v.streaming,
    speaking: v.speaking,
  );

  DiscordVoicer copyWith({bool? speaking}) => DiscordVoicer(
    id: id,
    name: name,
    avatar: avatar,
    muted: muted,
    deafened: deafened,
    video: video,
    streaming: streaming,
    speaking: speaking ?? this.speaking,
  );
}

/// A Discord server's voice or stage channel, with who is in it (`voice_channels`).
@immutable
class DiscordVoiceChannel {
  const DiscordVoiceChannel({
    required this.id,
    required this.name,
    this.category = '',
    this.categoryId = '',
    this.categoryPosition = -1,
    this.position = 0,
    this.stage = false,
    this.canConnect = true,
    this.canSpeak = true,
    this.limit = 0,
    this.bitrate = 64000,
    this.people = const [],
  });
  final String id;
  final String name;
  final String category;
  final String categoryId;
  final int categoryPosition;
  final int position;
  final bool stage;
  final bool canConnect;
  final bool canSpeak;

  /// How many may be in it at once; 0 for no limit.
  final int limit;
  final int bitrate;
  final List<DiscordVoicer> people;

  factory DiscordVoiceChannel.fromJson(Map<String, Object?> m) =>
      DiscordVoiceChannel.fromCore(
        core.discordChannels(jsonEncode([m])).single,
      );

  factory DiscordVoiceChannel.fromCore(core.DiscordChannel c) =>
      DiscordVoiceChannel(
        id: c.id,
        name: c.name,
        category: c.category,
        categoryId: c.categoryId,
        categoryPosition: c.categoryPosition,
        position: c.position,
        stage: c.stage,
        canConnect: c.canConnect,
        canSpeak: c.canSpeak,
        limit: c.limit,
        bitrate: c.bitrate,
        people: c.people.map(DiscordVoicer.fromCore).toList(),
      );

  /// Full: as many in it as may be, and not oneself among them.
  bool fullFor(String me) => core.discordFull(
    limit: limit,
    users: people.map((p) => p.id).toList(),
    me: me,
  );
}

/// The id a Discord user is a member of the call under: theirs, marked so it is never taken for an Uplink id.
String discordMember(String userId) => core.discordMember(userId);

/// The Discord user id of a call member's id, or null where it is not one ([discordMember]).
String? discordUserOf(String memberId) => core.discordUser(memberId);

/// The call's channel for a Discord voice channel: a group's channel (so it is no space, has no chat room on the
/// relay and is never shared), its seed made from the ids so the same channel is the same call each time.
VoiceChannel discordCallChannel({
  required String guild,
  required String channel,
  required String name,
}) {
  final plan = core.discordCall(guild, channel);
  return VoiceChannel(seed: plan.seed, name: name, group: plan.group);
}

/// Whether [c] is a Discord voice channel's call ([discordCallChannel]).
bool isDiscordVoice(VoiceChannel c) => core.discordUser(c.group ?? '') != null;

/// The route a Discord voice channel's call goes by: the helper in the hub's place.
///
/// What the call says to the room is opened in Rust (it is sealed with the call channel's own key, which this side made)
/// and passed to the helper: an offer to someone is answered by the helper for them, an answer and a way to connect go
/// to their connection. What the helper says of the channel is said to the call as its members would say it: who is
/// there and who came and went (as [RoomEvent]s), and each one's name and whether they are muted (as their `me`).
class DiscordVoiceRoute implements VoiceRoute, SessionRoute {
  DiscordVoiceRoute({
    required this.link,
    required this.channel,
    required this.guild,
    required this.channelId,
    required String myUserId,
    this.stage = false,
  }) : me = discordMember(myUserId) {
    _sub = link.voiceEvents.listen(_heard);
  }

  final DiscordVoiceLink link;
  final VoiceChannel channel;
  final String guild;
  final String channelId;
  final bool stage;

  @override
  final String me;

  /// Who is in the channel now, by their call member id.
  final Map<String, DiscordVoicer> people = {};

  /// Told when Discord ended the call (the channel deleted, the person moved or put out, the connection lost for good),
  /// with its words.
  void Function(String why)? onEnded;

  /// Told when someone starts or stops speaking, as Discord says.
  final speaking = ValueNotifier<Set<String>>(const {});

  void Function(String why)? onVideoError;

  late final StreamSubscription<Map<String, Object?>> _sub;
  final _events = StreamController<RoomEvent>.broadcast();
  final _packets =
      StreamController<
        ({String room, String from, Uint8List bytes})
      >.broadcast();
  VoiceSession? _session;
  bool _closed = false;

  // Rust owns the opaque negotiation state. Only the device, live helper and
  // Flutter projection of the people here have to follow the route in Dart.
  static final _empty = Uint8List(0);
  Uint8List _memory = _empty;

  Future<void> _step(
    String op, {
    Object? payload,
    String peer = '',
    int serial = 0,
    String destination = '',
    Uint8List? bytes,
    String? failure,
    bool? muted,
    bool? deafened,
  }) async {
    if (_closed) return;
    final s = _session;
    final result = core.discordSignal((
      memory: _memory,
      op: op,
      payload: jsonEncode(payload),
      peer: peer,
      serial: serial,
      room: channel.room,
      destination: destination,
      channel: channelId,
      me: me,
      key: channel.key,
      packet: bytes ?? _empty,
      active: s?.joined == true,
      locked: s?.videoLocked ?? true,
      muted: muted ?? s?.muted ?? false,
      deafened: deafened ?? s?.deafened ?? false,
      video: s?.video ?? false,
      screen: s?.screen ?? false,
      failure: failure,
    ));
    _memory = result.memory;
    if (result.people case final all?) {
      people
        ..clear()
        ..addEntries(
          all.map((v) => MapEntry(v.member, DiscordVoicer.fromCore(v))),
        );
    }
    if (result.speaking case final now?) speaking.value = now.toSet();
    for (final a in result.actions) {
      switch (a.op) {
        case 'packet':
          _packets.add((room: channel.room, from: a.peer, bytes: a.packet));
        case 'came':
          _events.add(RoomEvent(channel.room, came: a.peer));
        case 'went':
          _events.add(RoomEvent(channel.room, went: a.peer));
        case 'ended':
          onEnded?.call(a.peer);
          _events.add(RoomEvent(channel.room, putOut: true));
        case 'lock':
        case 'unlock':
          s?.videoLocked = a.op == 'lock';
        case 'defer':
          Timer.run(() => _step('announce'));
        case 'stop':
          unawaited(
            _stopVideo(
              'Discord video is unavailable. Audio is still connected.',
            ),
          );
        case 'failed':
          unawaited(_stopVideo('Discord video stopped. ${a.peer}'));
        case 'voice_mute' when op == 'mute':
          await link.askVoice(a.op, _arguments(a));
        default:
          unawaited(_ask(a));
      }
    }
  }

  Map<String, Object?> _arguments(core.DiscordAction a) =>
      jsonDecode(a.args) as Map<String, Object?>;

  Future<void> _ask(core.DiscordAction a) async {
    Object? answer;
    try {
      answer = await link.askVoice(a.op, _arguments(a));
    } catch (e) {
      await _step(a.op, peer: a.peer, serial: a.serial, failure: '$e');
      return;
    }
    await _step(a.op, peer: a.peer, serial: a.serial, payload: answer);
  }

  @override
  void beginPeer(String id) => unawaited(_step('peer', peer: id));

  @override
  Future<List<String>> join(String room, String token) async {
    final join = core.discordJoin(guild, channelId);
    final r = await link.askVoice(join.op, _arguments(join));
    await _step('joined', payload: r);
    return people.keys.toList();
  }

  @override
  void leave(String room) => unawaited(_step('leave'));

  Future<void> setMuted({required bool muted, required bool deafened}) =>
      _step('mute', muted: muted, deafened: deafened);

  Future<void> close() async {
    _closed = true;
    _memory = _empty;
    await _sub.cancel();
    await _events.close();
    await _packets.close();
  }

  @override
  void attach(VoiceSession session) {
    _session = session;
    session.videoLocked = true;
    session.addListener(_follow);
  }

  @override
  void detach() {
    _session?.removeListener(_follow);
    _session = null;
    unawaited(close());
  }

  void _follow() => unawaited(_step('media'));

  @override
  void send(String room, Uint8List bytes) =>
      unawaited(_step('send', destination: room, bytes: bytes));

  void _heard(Map<String, Object?> m) => unawaited(_step('event', payload: m));

  Future<void> _stopVideo(String why) async {
    final s = _session;
    if (s == null || s.videoLocked) return;
    s.videoLocked = true;
    if (s.video || s.screen) onVideoError?.call(why);
    if (s.video) await s.setVideo(false);
    if (s.screen && _session == s) await s.setScreen(false);
  }

  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => _events.stream;
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets =>
      _packets.stream;
  @override
  Stream<({String room, List<String> members})> get looks =>
      const Stream.empty();
}
