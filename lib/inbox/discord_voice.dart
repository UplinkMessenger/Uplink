/// Discord's voice channels, joined as the person themselves through the Discord helper (sidecar/discord/voice.go;
/// Matt, 2026-12-13: "is there a more reliable way we can join voice chats in discord from our app? the bot is kinda
/// combersome it'd be better if we could just inspect how the web app does it and proxy through a bridge").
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

import '../net/crypto.dart';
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
  const DiscordVoicer({required this.id, this.name = '', this.avatar, this.muted = false, this.deafened = false, this.video = false, this.streaming = false, this.speaking = false});
  final String id;
  final String name;
  final String? avatar;

  /// Muted by themselves or by the server; deafened likewise.
  final bool muted;
  final bool deafened;
  final bool video;
  final bool streaming;
  final bool speaking;

  factory DiscordVoicer.fromJson(Map<String, Object?> m) => DiscordVoicer(
    id: '${m['id'] ?? ''}',
    name: '${m['name'] ?? ''}',
    avatar: m['avatar'] is String && (m['avatar'] as String).isNotEmpty ? m['avatar'] as String : null,
    muted: m['muted'] == true,
    deafened: m['deafened'] == true,
    video: m['video'] == true,
    streaming: m['streaming'] == true,
    speaking: m['speaking'] == true,
  );

  DiscordVoicer copyWith({bool? speaking}) =>
      DiscordVoicer(id: id, name: name, avatar: avatar, muted: muted, deafened: deafened, video: video, streaming: streaming, speaking: speaking ?? this.speaking);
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

  factory DiscordVoiceChannel.fromJson(Map<String, Object?> m) => DiscordVoiceChannel(
    id: '${m['id'] ?? ''}',
    name: '${m['name'] ?? ''}',
    category: '${m['category'] ?? ''}',
    categoryId: '${m['category_id'] ?? ''}',
    categoryPosition: (m['category_position'] as num?)?.toInt() ?? -1,
    position: (m['position'] as num?)?.toInt() ?? 0,
    stage: m['stage'] == true,
    canConnect: m['can_connect'] != false,
    canSpeak: m['can_speak'] != false,
    limit: (m['limit'] as num?)?.toInt() ?? 0,
    bitrate: (m['bitrate'] as num?)?.toInt() ?? 64000,
    people: [
      for (final p in (m['people'] is List ? m['people'] as List : const []))
        if (p is Map) DiscordVoicer.fromJson(p.cast<String, Object?>()),
    ],
  );

  /// Full: as many in it as may be, and not oneself among them.
  bool fullFor(String me) => limit > 0 && people.length >= limit && !people.any((p) => p.id == me);
}

/// The id a Discord user is a member of the call under: theirs, marked so it is never taken for an Uplink id.
String discordMember(String userId) => 'discord:$userId';

/// The Discord user id of a call member's id, or null where it is not one ([discordMember]).
String? discordUserOf(String memberId) => memberId.startsWith('discord:') ? memberId.substring(8) : null;

/// The call's channel for a Discord voice channel: a group's channel (so it is no space, has no chat room on the
/// relay and is never shared), its seed made from the ids so the same channel is the same call each time.
VoiceChannel discordCallChannel({required String guild, required String channel, required String name}) {
  final seed = NetCrypto.hex(NetCrypto.derive(Uint8List.fromList(utf8.encode('discord voice $guild $channel')), 'discord call seed'));
  return VoiceChannel(seed: seed, name: name, group: 'discord:$guild:$channel');
}

/// Whether [c] is a Discord voice channel's call ([discordCallChannel]).
bool isDiscordVoice(VoiceChannel c) => c.group?.startsWith('discord:') ?? false;

/// The route a Discord voice channel's call goes by: the helper in the hub's place.
///
/// What the call says to the room is opened here (it is sealed with the call channel's own key, which this side made)
/// and passed to the helper: an offer to someone is answered by the helper for them, an answer and a way to connect go
/// to their connection. What the helper says of the channel is said to the call as its members would say it: who is
/// there and who came and went (as [RoomEvent]s), and each one's name and whether they are muted (as their `me`).
class DiscordVoiceRoute implements VoiceRoute, SessionRoute {
  DiscordVoiceRoute({required this.link, required this.channel, required this.guild, required this.channelId, required String myUserId, this.stage = false}) : me = discordMember(myUserId) {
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
  bool _videoSupported = false;
  bool _sendingVideoState = false;
  ({bool video, bool screen}) _videoSent = (video: false, screen: false);

  late final StreamSubscription<Map<String, Object?>> _sub;
  final _events = StreamController<RoomEvent>.broadcast();
  final _packets = StreamController<({String room, String from, Uint8List bytes})>.broadcast();
  bool _joined = false;

  // setLocalDescription can produce ICE before makeOffer/takeOffer returns.
  // The helper handles requests concurrently and can't accept ICE until it
  // has applied our SDP. Each new connection owns its own queue, even on retry.
  final _pendingIce = <String, List<Map<String, dynamic>>>{};

  @override
  void beginPeer(String id) => _pendingIce[id] = [];

  @override
  Future<List<String>> join(String room, String token) async {
    final r = await link.askVoice('voice_join', {'team': guild, 'channel': channelId});
    // Older helpers and listen-only channels keep capture disabled.
    _videoSupported = r is Map && r['video'] == true;
    _session?.videoLocked = !_videoSupported || r is! Map || r['can_video'] != true;
    final list = r is Map ? r['people'] : null;
    people.clear();
    for (final p in (list is List ? list : const [])) {
      if (p is! Map) continue;
      final v = DiscordVoicer.fromJson(p.cast<String, Object?>());
      if (v.id.isEmpty || discordMember(v.id) == me) continue;
      people[discordMember(v.id)] = v;
    }
    _joined = true;
    // Who each one is, said once the call has come in (it takes nothing said before its join is done).
    Timer.run(() {
      for (final e in people.entries) {
        _sayAs(e.key, _meOf(e.value));
      }
    });
    return people.keys.toList();
  }

  @override
  void leave(String room) {
    if (!_joined) return;
    _joined = false;
    _pendingIce.clear();
    people.clear();
    speaking.value = const {};
    unawaited(link.askVoice('voice_leave', const {}).catchError((Object _) => null));
  }

  /// Muted or deafened in the call: Discord is told, as its own buttons tell it.
  Future<void> setMuted({required bool muted, required bool deafened}) async {
    if (!_joined) return;
    await link.askVoice('voice_mute', {'mute': muted, 'deaf': deafened});
  }

  /// Lets go of what this route listens to. The call has left by then.
  Future<void> close() async {
    _pendingIce.clear();
    await _sub.cancel();
    await _events.close();
    await _packets.close();
  }

  VoiceSession? _session;
  ({bool muted, bool deafened})? _told;

  /// Hold capture until the helper has negotiated video and checked channel permissions.
  @override
  void attach(VoiceSession session) {
    _session = session;
    // Joined unmuted and hearing (the helper's op 4 says so): only a change from that is told.
    _told = (muted: false, deafened: false);
    session.videoLocked = true;
    session.addListener(_follow);
  }

  @override
  void detach() {
    _session?.removeListener(_follow);
    _session = null;
    unawaited(close());
  }

  void _follow() {
    final s = _session;
    if (s == null || !s.joined || !_joined) return;
    if (!s.videoLocked && !_sendingVideoState && (video: s.video, screen: s.screen) != _videoSent) {
      unawaited(_syncVideo(s));
    }
    final now = (muted: s.muted, deafened: s.deafened);
    if (now == _told) return;
    _told = now;
    unawaited(setMuted(muted: now.muted, deafened: now.deafened).catchError((Object e) => debugPrint('discord voice: mute not said: $e')));
  }

  // Camera and screen share use one WebRTC sender. Serialize changes and
  // read the latest state again after each reply, including a pending stop.
  Future<void> _syncVideo(VoiceSession s) async {
    _sendingVideoState = true;
    try {
      while (_joined && _session == s && !s.videoLocked) {
        final next = (video: s.video, screen: s.screen);
        if (next == _videoSent) break;
        await link.askVoice('voice_video', {'channel': channelId, 'video': next.video, 'screen': next.screen});
        _videoSent = next;
      }
    } catch (e) {
      if (_session == s && _joined) await _stopVideo('Discord video stopped. $e');
    } finally {
      _sendingVideoState = false;
    }
  }

  Future<void> _stopVideo(String why) async {
    final s = _session;
    if (s == null || s.videoLocked) return;
    s.videoLocked = true;
    if (s.video || s.screen) onVideoError?.call(why);
    if (s.video) await s.setVideo(false);
    if (s.screen && _session == s) await s.setScreen(false);
  }

  @override
  void send(String room, Uint8List bytes) {
    if (!_joined || room != channel.room) return;
    final clear = NetCrypto.open(channel.key, bytes);
    if (clear == null) return;
    Map<String, dynamic> m;
    try {
      m = (jsonDecode(utf8.decode(clear)) as Map).cast<String, dynamic>();
    } catch (_) {
      return;
    }
    final to = m['to'];
    if (to is! String || !people.containsKey(to)) return;
    final user = discordUserOf(to)!;
    switch (m['t']) {
      case 'offer':
      case 'answer':
        unawaited(_describe(to, user, 'voice_${m['t']}', m['sdp']));
      case 'ice':
        final candidate = m['c'];
        if (candidate is! Map<String, dynamic>) return;
        final pending = _pendingIce[to];
        if (pending == null) {
          _ice(user, candidate);
        } else if (pending.length < 64) {
          pending.add(candidate);
        }
    }
  }

  Future<void> _describe(String id, String user, String op, Object? sdp) async {
    final pending = _pendingIce.putIfAbsent(id, () => []);
    try {
      final result = await link.askVoice(op, {'who': user, 'sdp': sdp});
      // A departure or a newer attempt invalidates both the reply and its ICE.
      if (!identical(_pendingIce[id], pending)) return;
      if (op == 'voice_offer') {
        if (result is! Map || result['sdp'] is! String) throw StateError('Missing Discord voice answer');
        _sayAs(id, {'t': 'answer', 'to': me, 'sdp': result['sdp']});
      }
      _pendingIce.remove(id);
      for (final candidate in pending) {
        _ice(user, candidate);
      }
    } catch (e) {
      if (identical(_pendingIce[id], pending)) debugPrint('discord voice: $op failed (${e.runtimeType})');
    }
  }

  void _ice(String user, Map<String, dynamic> candidate) {
    unawaited(link.askVoice('voice_ice', {'who': user, 'candidate': candidate}).catchError((Object _) => null));
  }

  void _heard(Map<String, Object?> m) {
    if (!_joined) return;
    switch (m['ev']) {
      case 'voice_member':
        final p = m['person'];
        if (p is! Map) return;
        final v = DiscordVoicer.fromJson(p.cast<String, Object?>());
        final id = discordMember(v.id);
        if (id == me) return;
        if (m['gone'] == true) {
          people.remove(id);
          _pendingIce.remove(id);
          speaking.value = {...speaking.value}..remove(id);
          _events.add(RoomEvent(channel.room, went: id));
          return;
        }
        final came = !people.containsKey(id);
        people[id] = v;
        if (came) {
          final pending = _pendingIce[id] = [];
          _events.add(RoomEvent(channel.room, came: id));
          // One who comes in offers, as in any call: the helper makes their connection's offer.
          unawaited(() async {
            try {
              final r = await link.askVoice('voice_connect', {'who': v.id});
              if (!identical(_pendingIce[id], pending)) return;
              final sdp = r is Map ? r['sdp'] : null;
              if (sdp is String) _sayAs(id, {'t': 'offer', 'to': me, 'sdp': sdp});
            } catch (e) {
              debugPrint('discord voice: no offer for ${v.id}: $e');
            }
          }());
        }
        _sayAs(id, _meOf(v));
      case 'voice_speaking':
        final id = discordMember('${m['who'] ?? ''}');
        final now = {...speaking.value};
        m['speaking'] == true ? now.add(id) : now.remove(id);
        speaking.value = now;
      case 'voice_video_state':
        if (m['channel'] != channelId) return;
        _videoSupported = m['video'] == true;
        if (!_videoSupported || m['can_video'] != true) {
          _videoSent = (video: false, screen: false);
          unawaited(_stopVideo('Discord video is unavailable. Audio is still connected.'));
        } else {
          _session?.videoLocked = false;
        }
        for (final e in people.entries) {
          _sayAs(e.key, _meOf(e.value));
        }
      case 'voice_ended':
        final why = '${m['error'] ?? ''}';
        _joined = false;
        _pendingIce.clear();
        people.clear();
        speaking.value = const {};
        onEnded?.call(why);
        // Out of the call as when the relay puts one out of a room: Voice leaves it (VoiceSession.onPutOut).
        _events.add(RoomEvent(channel.room, putOut: true));
    }
  }

  /// A member's `me`, as their app would say it: their name, and muted (deafened counts).
  Map<String, Object?> _meOf(DiscordVoicer v) => {'t': 'me', 'n': v.name, 'm': v.muted || v.deafened, 'v': _videoSupported && v.video};

  /// Says [what] to the call as [from] said it, sealed as the call's own are.
  void _sayAs(String from, Map<String, Object?> what) {
    if (_packets.isClosed) return;
    _packets.add((room: channel.room, from: from, bytes: NetCrypto.seal(channel.key, utf8.encode(jsonEncode(what)))));
  }

  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => _events.stream;
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => _packets.stream;
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
}
