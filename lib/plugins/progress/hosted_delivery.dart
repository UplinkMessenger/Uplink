import 'dart:async';
import 'dart:typed_data';

import 'package:uplink_crypto/signer.dart';

import '../../agents/agent.dart';
import '../../voice/channels.dart' show Voice;
import '../../voice/voice.dart';
import 'mailbox.dart';
import 'space_delivery.dart';
import 'tracker.dart';

class HostedDelivery extends SpaceDelivery implements JobDelivery {
  HostedDelivery(super.manager, super.title, {this.request = BotNetwork.call, this.announce = _announce});

  final BotCall request;
  final Future<bool> Function(VoiceChannel channel, Uint8List invitation) announce;
  BotMailbox? _pending;

  static Future<bool> _announce(VoiceChannel channel, Uint8List invitation) async {
    final held = Voice.instance.beginHold(channel);
    if (held == null) return false;
    try {
      await held.opening.timeout(const Duration(seconds: 12));
      return await held.room.announceMailbox(invitation);
    } finally {
      await Voice.instance.release(channel);
    }
  }

  VoiceChannel? _channel(String circle, String space) {
    for (final c in manager.circles.all) {
      if (AgentDelegation.circleHandle(c.seed) != circle) continue;
      for (final s in c.spaces) {
        if (AgentDelegation.spaceHandle(s.seed) == space) return c.channelOf(s);
      }
    }
    return null;
  }

  NetSigner _owner(String? owner) {
    final signer = manager.circles.signer;
    if (signer == null || signer.id != owner) throw TrackIssue.denied;
    return signer;
  }

  @override
  Future<Grant> prepare(Destination target, bool Function() authorized) async {
    final signer = _owner(account);
    final channel = _channel(target.circle, target.space);
    if (channel == null || channel.adminsOnlyBy != null || !options.contains(target) || !authorized()) throw TrackIssue.denied;
    final epoch = manager.circles.keys.known(channel.circle!);
    if (manager.circles.keys.lacking(channel.circle!)) throw TrackIssue.denied;
    final draft = await BotNetwork.command(signer, 'prepare', {}, send: request);
    if (!authorized()) throw TrackIssue.denied;
    final box = await BotMailbox.issue(signer, draft['agent'], channel.chatRoom, target.space, epoch);
    final record = (circle: target.circle, space: target.space, owner: signer.id, agent: 'hosted:${box.id}:${box.expires}:$epoch');
    final invitation = await box.invitation(signer);
    try {
      if (!authorized() || !allowed(record) || !await announce(channel, invitation)) throw TrackIssue.host;
    } catch (_) {
      try {
        await revoke(record);
      } catch (_) {
        // An unattached draft has no roster and expires after ten minutes.
      }
      rethrow;
    }
    _pending = box;
    return record;
  }

  @override
  bool allowed(Grant grant) {
    if (!isHosted(grant)) return super.allowed(grant);
    final channel = _channel(grant.circle, grant.space);
    if (channel == null || channel.adminsOnlyBy != null || grant.owner != account) return false;
    final parts = grant.agent.split(':');
    return parts.length == 4 &&
        (int.tryParse(parts[2]) ?? 0) > DateTime.now().millisecondsSinceEpoch &&
        int.tryParse(parts[3]) == manager.circles.keys.known(channel.circle!) &&
        !manager.circles.keys.lacking(channel.circle!) &&
        !manager.isRevoked(parts[1], principalId: grant.owner) &&
        options.any((d) => d.circle == grant.circle && d.space == grant.space);
  }

  @override
  Future<void> syncRoster(Grant grant, List<String> players) async {
    if (!allowed(grant)) throw TrackIssue.denied;
    final signer = _owner(grant.owner);
    final id = grant.agent.split(':')[1];
    final box = _pending;
    final fresh = box != null && box.id == id;
    try {
      final result = await BotNetwork.command(signer, fresh ? 'attach' : 'roster', {
        'id': id,
        'players': players,
        if (fresh) ...{'grant': box.grant.toJson(), 'room': box.room, 'recipient': box.public},
      }, send: request);
      if (result['ok'] != true) throw TrackIssue.host;
      if (fresh) _pending = null;
    } catch (_) {
      throw TrackIssue.host;
    }
  }

  @override
  Future<void> revoke(Grant grant) async {
    if (!isHosted(grant)) return super.revoke(grant);
    final signer = _owner(grant.owner);
    final id = grant.agent.split(':')[1];
    try {
      final result = await BotNetwork.command(signer, 'stop', {'id': id}, send: request);
      if (result['ok'] != true) throw TrackIssue.host;
      if (_pending?.id == id) _pending = null;
    } catch (_) {
      throw TrackIssue.stop;
    }
  }
}
