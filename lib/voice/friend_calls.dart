/// Calling one friend, the way you would a phone (GMFB-28, from the Uplink gap review: "Ring one friend with a voice or
/// video call, the way you would a phone, without making a space first").
///
/// A call between two friends by username is a channel of its own that only the two of them can work out: its seed is
/// made from their two names ([channelWith]), so the call is the existing WebRTC call of a space (packages/uplink_voice/lib/rtc.dart,
/// with the relay's TURN server where the two can't reach each other), with no space made and nothing listed.
///
/// Ringing is said in sealed `voice` envelopes, as a group's ringing is (lib/voice/channels.dart):
///
/// - **call** (`t: call`, its id, whether video): the caller is in the call already and hears it ring out; every device
///   of the friend's rings (one identity, so the relay hands it to each that is connected).
/// - **decline**: the friend said no; the caller's call ends.
/// - **cancel**: the caller hung up, or nobody answered in time; the friend's ringing stops, and a missed call is
///   kept in the chat.
/// - **answered**, to this account's own other devices (Net.mine, GMFB-21): one of them answered or declined, so the
///   rest stop ringing.
///
/// Each side keeps a line in the conversation with the friend ([CallNotes]): a missed call, a declined one, no answer.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../friends/buddies.dart';
import '../me/me.dart';
import 'package:uplink_routes/carrier.dart' show Peer;
import 'package:uplink_core/uplink_core.dart' as core;
import '../app_core.dart';
import '../net/net.dart';
import 'package:uplink_crypto/packet.dart';
import '../net/switchboard.dart';
import '../sms.dart';
import '../app/sounds.dart';
import 'channels.dart';
import 'voice.dart';
import '../analytics/analytics.dart';

/// Where a conversation's call lines are kept (the username chats, lib/standalone/chats.dart, through the app's calls).
abstract class CallNotes {
  /// Keeps [words] ("Missed call") as a line in the conversation with [address]; [out] where this device made the call.
  void note(String address, String words, {required bool out});
}

/// The app's: the line is kept by the native half beside the conversation's messages, timed now.
class _SmsCallNotes implements CallNotes {
  @override
  void note(String address, String words, {required bool out}) =>
      unawaited(Sms.instance.callNote(address, words, DateTime.now().millisecondsSinceEpoch, out: out).catchError((_) {}));
}

/// What [FriendCalls] sends with and through: the routes, this install's name. A test gives its own.
abstract class FriendCallsPort {
  String? get myId;
  Peer? peerOf(String id);

  /// Sends to a friend; true where it went.
  Future<bool> send(Peer peer, Envelope envelope, {bool urgent = false});

  /// Sends to this account's own other devices.
  Future<void> sendMine(Envelope envelope);
}

/// The app's: the routes ([Net]); what goes to this account's own devices goes by the hub and by the account's own room.
class _NetPort implements FriendCallsPort {
  @override
  String? get myId => Net.instance.id;
  @override
  Peer? peerOf(String id) => Net.instance.byId(id);
  @override
  Future<bool> send(Peer peer, Envelope envelope, {bool urgent = false}) async => (await Net.instance.send(peer, envelope, urgent: urgent)).sent;

  /// By the hub, and by the account's own room (lib/net/own_room.dart), kept there for a device that is not in it yet:
  /// a phone woken to ring comes into the room a moment after it rings. By the hub alone, a device of the account on
  /// another relay rang on after the call was answered on this one (found as the account's own room was made,
  /// 2026-12-07).
  @override
  Future<void> sendMine(Envelope envelope) async {
    await Net.instance.sendMine(envelope, hubOnly: true, room: 'kept');
  }
}

/// What is said in place of ringing a friend who lives on another relay (docs/network/open-network.md, section 4): a call's
/// room is on one relay, and rooms don't cross relays yet, so they would ring and never be met in it.
String callElsewhereWords(String name, String relay) =>
    'Calls don\'t reach another relay yet. $name is on ${relay.isEmpty ? 'another one' : relay}${Buddies.instance.relayTalks ? '; you can still write to each other' : ', and your relay doesn\'t pass messages to theirs'}.';

/// The friend a call is with, until they come in.
typedef FriendRung = ({Buddy buddy, VoiceChannel channel, bool video, bool ringing});

/// What the core shows about a friend's call, and the way to ring a friend or a group.
class FriendCalls {
  FriendCalls({FriendCallsPort? port, CallNotes? notes}) : _port = port ?? _NetPort(), _notes = notes ?? _SmsCallNotes();
  static FriendCalls instance = FriendCalls();
  final FriendCallsPort _port;
  final CallNotes _notes;
  static const groupMark = 'call';
  String? ringingOut;
  final ValueNotifier<FriendRung?> rung = ValueNotifier(null);
  final ValueNotifier<String?> ended = ValueNotifier(null);
  final _channels = <String, VoiceChannel>{};
  AppCore? _seat;
  core.CorePart? _part;
  StreamSubscription<core.CallRings>? _watch;
  bool _own = false;
  Voice get _voice => Voice.instance;
  String get _me => _port.myId ?? '';
  String get _name => Me.instance.shownName.isEmpty ? 'Someone' : Me.instance.shownName;
  static VoiceChannel channelWith(String me, String other, String name) =>
      VoiceChannel(seed: core.callFriendSeed(me, other), name: name, group: groupMark);
  static bool isCall(VoiceChannel c) => c.group == groupMark;

  core.Core get host => _core;
  core.Core get _core {
    if (_seat case final seat?) return seat.running;
    final app = _port is _NetPort ? _voice.app : null;
    _own = app == null;
    final seat = _seat = app == null ? AppCore() : AppCore.of(app);
    seat.rings = this;
    seat.running.add(
      _part = core.CorePart(
        kept: {'voice_offers': app?.choice('voice_offers', '[]') ?? '[]'},
        keep: (name, value) => app?.set(name, value),
        begin: (core) {
          core.ringsBegin(_me, [for (final c in _voice.own) c.seed]).ignore();
          if (_voice.session case final call?) core.ringJoining(call.channel.wire).ignore();
        },
      ),
    );
    _watch = seat.running.callRings().listen(_show, onError: (_) {});
    return seat.running;
  }

  Future<void> start() => _core.settled;
  Future<void> close() async {
    if (_seat case final seat?) {
      await _watch?.cancel();
      if (_part case final part?) seat.running.remove(part);
      if (identical(seat.rings, this)) seat.rings = null;
      if (_own) await seat.end();
      _seat = null;
    }
  }

  VoiceChannel _channel(core.CallChannel c) {
    final was = _channels[c.seed];
    if (was != null && was.wire == c) return was;
    return _channels[c.seed] = VoiceChannel.of(c);
  }

  void _show(core.CallRings state) {
    final top = state.top, waiting = state.waiting;
    final buddy = waiting == null ? null : Buddies.instance.byId(waiting.friend);
    ringingOut = waiting != null && waiting.ringing && waiting.number.isNotEmpty ? waiting.number : null;
    rung.value = waiting == null || buddy == null
        ? null
        : (buddy: buddy, channel: _channel(waiting.channel), video: waiting.video, ringing: waiting.ringing);
    VoiceRing ring(core.CallRing it) => VoiceRing(
      _channel(it.channel),
      it.name,
      DateTime.fromMillisecondsSinceEpoch(it.at),
      invite: it.invite,
      offer: it.offer,
      call: it.number,
      video: it.video,
      caller: it.caller,
    );
    _voice.offers = [for (final it in state.offers) ring(it)];
    final before = _voice.ringing;
    final next = top == null ? null : ring(top);
    _channels.removeWhere((key, _) => key != top?.channel.seed && key != waiting?.channel.seed && !state.offers.any((it) => it.channel.seed == key));
    if (before?.callId != next?.callId) {
      if (before?.callId != null) Sms.instance.ringEnded().ignore();
      if (next != null && next.callId != null) Sms.instance.ringIncoming(next.from, video: next.video).ignore();
    }
    _voice.showRing(next);
  }

  Future<void> offer(VoiceChannel c, String from) => _core.ringOffer(c.wire, from);
  Future<void> taken(String seed) => _core.ringTaken(seed);
  Future<void> dismiss(String seed) => _core.ringDismiss(seed);
  Future<void> joining(VoiceChannel c) => _core.ringJoining(c.wire);
  Future<void> answered(VoiceRing r) {
    _channels[r.channel.seed] = r.channel;
    return _core.ringAnswered((
      channel: r.channel.wire,
      name: r.from,
      at: r.at.millisecondsSinceEpoch,
      invite: r.invite,
      offer: r.offer,
      video: r.video,
      caller: r.caller,
      number: r.callId,
    ));
  }

  core.CallFriend _friend(Buddy b) => (id: b.id, name: b.shown, reachable: _port.peerOf(b.id) != null, apart: Buddies.instance.apart(b));
  Future<bool> call(Buddy buddy, {bool video = false, Future<void> Function(VoiceChannel c, bool video)? join}) async {
    bool failed(String reason) {
      Analytics.instance.capture(UsageEvent.callRingFailed, {'kind': 'friend', 'video': video, 'reason': reason});
      return false;
    }

    if (_me.isEmpty) return failed('unavailable');
    final start = await _core.ringFriend(me: _me, friend: _friend(buddy), video: video);
    if (start.why != null) return failed(start.why == core.NoCall.otherRelay ? 'different_relay' : 'unavailable');
    if (start.channel == null) return true;
    final c = _channel(start.channel!);
    try {
      await (join ?? (c, v) => _voice.join(c, video: v))(c, video);
    } catch (_) {
      await left(c);
      rethrow;
    }
    final ask = await _core.ringCameIn(c.room, _name);
    if (ask == null) return _voice.session?.channel.room == c.room;
    final packet = _packet(ask.body);
    final sent = await _send(ask.to, packet, urgent: true);
    await _core.ringSent(packet.body['i'] as String, sent);
    if (!sent) return failed('not_sent');
    Analytics.instance.capture(UsageEvent.callStarted, {'kind': 'friend', 'video': video});
    return true;
  }

  Future<int> group(String id, List<String> members) async {
    final asks = await _core.ringGroup(me: _me, id: id, members: members, name: _name);
    var reached = 0;
    for (final ask in asks) {
      if (await _send(ask.to, _packet(ask.body), urgent: true)) reached++;
    }
    await _core.ringGroupSent(id, reached);
    return reached;
  }

  Future<void> joined(VoiceChannel c) async {
    final was = rung.value;
    final ringing = ringingOut;
    if (_seat == null) return;
    await _core.ringMet(c.room);
    if (ringing != null && was != null && was.channel.room == c.room) {
      Analytics.instance.capture(UsageEvent.callAnswered, {'kind': 'friend', 'video': was.video});
    }
  }

  Future<void> left(VoiceChannel c) async {
    if (_seat != null) await _core.ringLeft(c.room);
  }

  Future<bool> received(Received r, {required bool mine, String? group}) async {
    final b = r.envelope.body;
    if (b['t'] != 'channel' && b['t'] != 'ring' && b['i'] is! String) return false;
    final buddy = Buddies.instance.byId(r.peer.id);
    final friend = buddy != null && buddy.state == 'yes' && (_me.isNotEmpty || b['t'] == 'channel') ? _friend(buddy) : null;
    await _core.ringHeard((me: _me, from: r.peer.id, mine: mine, time: r.envelope.at, packet: jsonEncode(b), friend: friend, group: group));
    return true;
  }

  Envelope _packet(String body) => Envelope(kind: 'voice', body: jsonDecode(body) as Map<String, dynamic>);
  Future<bool> _send(String id, Envelope packet, {bool urgent = false}) async {
    final peer = _port.peerOf(id);
    if (peer == null) return false;
    try {
      return await _port.send(peer, packet, urgent: urgent);
    } catch (_) {
      return false;
    }
  }

  void send(String? to, String body) {
    final packet = _packet(body);
    if (to == null) {
      _port.sendMine(packet).ignore();
    } else {
      _send(to, packet).ignore();
    }
  }

  void leave(String room) {
    if (_voice.session?.channel.room == room) unawaited(_voice.leave());
  }

  void play(bool incoming, bool on) {
    final sound = incoming ? UiSound.ringIn : UiSound.ringOut;
    if (on) {
      Sounds.instance.loop(sound);
    } else {
      Sounds.instance.stopLoop(sound);
    }
  }

  void note(String id, core.CallLine line, bool video) {
    final buddy = Buddies.instance.byId(id);
    if (buddy == null) return;
    final kind = video ? 'video call' : 'call';
    final words = switch (line) {
      core.CallLine.missed => 'Missed $kind',
      core.CallLine.otherRelay => "Missed $kind · calls don't reach another relay yet",
      core.CallLine.noAnswer => 'No answer · $kind',
      core.CallLine.declined => 'Declined · $kind',
      core.CallLine.cancelled => 'Cancelled $kind',
    };
    final out = line != core.CallLine.missed && line != core.CallLine.otherRelay;
    _notes.note('@${buddy.username}', words, out: out);
    if (out) Analytics.instance.capture(UsageEvent.callUnanswered, {'reason': line == core.CallLine.noAnswer ? 'timeout' : line.name, 'video': video});
    if (line == core.CallLine.noAnswer) ended.value = "${buddy.shown} didn't answer";
    if (line == core.CallLine.declined) ended.value = '${buddy.shown} declined';
  }

  void take(core.CallChannel channel) => _voice.takeShared(_channel(channel)).ignore();
}
