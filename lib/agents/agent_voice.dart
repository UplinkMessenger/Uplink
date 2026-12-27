/// Dedicated relay connections for delegated agents.
///
/// Mirrors [ClaudeVoice] (lib/circles/claude_voice.dart): each delegated agent
/// owns its own [NetKeys] identity and connects to the relay with its own
/// [HubCarrier], so messages it writes arrive with `from == agentId`, its own
/// signature seal (`sl`), and its signed [AgentAttribution] (`ag`).
///
/// Production agent rooms share the exact same policy wiring (`facts`,
/// `mayPostMessage`) as ordinary Circle space rooms (H5).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../circles/circles.dart';
import '../circles/claude.dart' show AssistantCircle;
import '../claude/assistant.dart' show Assistant;
import 'package:uplink_crypto/crypto.dart';
import '../net/hub_carrier.dart';
import '../net/net.dart';
import '../voice/hangout.dart';
import '../voice/space_facts.dart';
import '../voice/voice.dart';

/// Applies Circle posting policies (`facts` / `mayPostMessage`) uniformly to
/// both production [AgentVoice] rooms and test speakers.
void wireAgentRoomPolicies(HangoutRoom room, {Circles? circles}) {
  final c = circles ?? Circles.instance;
  room.facts = () => factsFrom(c, room.channel);
  room.mayPostMessage = (m, {bool isHistory = false}) => c.mayPostIn(
        room.channel,
        m.from,
        agent: m.agent,
        messageAt: m.at,
        chatRoom: room.channel.chatRoom,
        messageId: m.id,
        isHistory: isHistory,
        isCircleAssistant: Assistant.hosted.any((a) => AssistantCircle(a).isAnswer(m, room.channel)),
      );
}

/// Opens a space's chat room as a specific delegated agent identity.
/// Replaced in tests by [AgentQuietSpeaker] or a custom implementation.
abstract class AgentSpeaker {
  /// Joins [channel]'s chat as the agent identified by [keys], returning a
  /// connected [HangoutRoom] ready to send, or null if it could not join in time.
  Future<HangoutRoom?> roomFor(VoiceChannel channel, {required NetKeys keys, required String displayName});

  /// Disconnects a single agent's hub and rooms (e.g. on revocation or expiry).
  Future<void> stopAgent(String agentId);

  /// Disconnects all active agent connections.
  Future<void> stopAll();
}

/// Real relay-backed speaker managing one [HubCarrier] per active agent ID.
class AgentVoice implements AgentSpeaker {
  AgentVoice({HubCarrier Function(NetSigner signer)? hubFor, Circles? circles, Duration? joinWithin})
      : _hubFor = hubFor ?? _appHub,
        _joinWithin = joinWithin,
        _circles = circles;

  final HubCarrier Function(NetSigner signer) _hubFor;
  final Circles? _circles;
  final Duration? _joinWithin;
  Duration get joinWithin => _joinWithin ?? Duration(milliseconds: core.agentJoinWithin());

  final Map<String, HubCarrier> _hubs = {};
  final Map<String, Map<String, HangoutRoom>> _rooms = {};

  @override
  Future<HangoutRoom?> roomFor(VoiceChannel channel, {required NetKeys keys, required String displayName}) async {
    final agentId = keys.id;
    final signer = KeysSigner(keys);
    final hub = _hubs.putIfAbsent(agentId, () {
      final created = _hubFor(signer);
      unawaited(created.start());
      return created;
    });
    final agentRooms = _rooms.putIfAbsent(agentId, () => {});
    final room = agentRooms.putIfAbsent(
      channel.seed,
      () {
        final created = HangoutRoom(
          channel: channel,
          route: HubVoiceRoute(hub),
          name: displayName,
          signer: signer,
          store: HangoutStore.passing(),
          bare: true,
        );
        wireAgentRoomPolicies(created, circles: _circles);
        return created;
      },
    );
    if (core.agentRoomRefresh(room.channel == channel, room.channel.web == channel.web)) {
      room.updateChannel(channel);
    }
    if (!room.reached) {
      unawaited(room.open());
      final until = DateTime.now().add(joinWithin);
      while (true) {
        final delay = core.agentJoinDelay(room.reached, until.difference(DateTime.now()).inMicroseconds);
        if (delay == null) break;
        await Future<void>.delayed(Duration(milliseconds: delay));
      }
    }
    return room.reached ? room : null;
  }

  static HubCarrier _appHub(NetSigner signer) {
    final app = Net.instance.hub;
    final hub = HubCarrier(url: app?.url ?? Net.instance.hubUrl, signer: signer, core: app?.core);
    hub.pass = app?.pass;
    return hub;
  }

  @override
  Future<void> stopAgent(String agentId) async {
    final rooms = _rooms.remove(agentId);
    if (rooms != null) {
      for (final r in rooms.values) {
        await r.close();
      }
    }
    final hub = _hubs.remove(agentId);
    await hub?.dispose();
  }

  @override
  Future<void> stopAll() async {
    for (final id in core.agentStopOrder(_hubs.keys.toList(), _rooms.keys.toList())) {
      await stopAgent(id);
    }
  }
}

/// Test speaker that never opens network connections.
@visibleForTesting
class AgentQuietSpeaker implements AgentSpeaker {
  const AgentQuietSpeaker();

  @override
  Future<HangoutRoom?> roomFor(VoiceChannel channel, {required NetKeys keys, required String displayName}) async => null;

  @override
  Future<void> stopAgent(String agentId) async {}

  @override
  Future<void> stopAll() async {}
}
