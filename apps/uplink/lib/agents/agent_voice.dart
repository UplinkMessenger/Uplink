/// Dedicated relay connections for delegated agents.
///
/// Mirrors [ClaudeVoice] (lib/circles/claude_voice.dart): each delegated agent
/// owns its own [NetKeys] identity and connects to the relay with its own
/// [HubCarrier], so messages it writes arrive with `from == agentId`, its own
/// signature seal (`sl`), and its signed [AgentAttribution] (`ag`).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../net/crypto.dart';
import '../net/hub_carrier.dart';
import '../net/net.dart';
import '../voice/hangout.dart';
import '../voice/voice.dart';

/// Opens a space's chat room as a specific delegated agent identity.
/// Replaced in tests by [AgentQuietSpeaker] or a custom implementation.
abstract class AgentSpeaker {
  /// Joins [channel]'s chat as the agent identified by [keys], returning a
  /// connected [HangoutRoom] ready to send, or null if it could not join in time.
  Future<HangoutRoom?> roomFor(VoiceChannel channel, {required NetKeys keys, required String displayName});

  /// Disconnects a single agent's hub and rooms (e.g. on revocation).
  Future<void> stopAgent(String agentId);

  /// Disconnects all active agent connections.
  Future<void> stopAll();
}

/// Real relay-backed speaker managing one [HubCarrier] per active agent ID.
class AgentVoice implements AgentSpeaker {
  AgentVoice({HubCarrier Function(NetSigner signer)? hubFor, this.joinWithin = const Duration(seconds: 15)}) : _hubFor = hubFor ?? _appHub;

  final HubCarrier Function(NetSigner signer) _hubFor;
  final Duration joinWithin;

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
      () => HangoutRoom(
        channel: channel,
        route: HubVoiceRoute(hub),
        name: displayName,
        signer: signer,
        store: MemoryHangoutStore(),
        bare: true,
      ),
    );
    if (room.channel != channel || room.channel.web != channel.web) {
      room.updateChannel(channel);
    }
    if (!room.reached) {
      unawaited(room.open());
      final until = DateTime.now().add(joinWithin);
      while (!room.reached && DateTime.now().isBefore(until)) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
    }
    return room.reached ? room : null;
  }

  static HubCarrier _appHub(NetSigner signer) {
    final app = Net.instance.hub;
    final hub = HubCarrier(url: app?.url ?? Net.instance.hubUrl, signer: signer);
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
    await hub?.stop();
  }

  @override
  Future<void> stopAll() async {
    for (final id in {..._hubs.keys, ..._rooms.keys}) {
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
