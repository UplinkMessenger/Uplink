import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../../agents/agents.dart';
import '../../app/app_seen.dart';
import '../../circles/circles.dart';
import '../../sms.dart';
import '../../voice/space_keys.dart';
import '../../voice/voice.dart';
import 'mailbox.dart';

/// Created only for a native Circle text Space. Only a room that has received
/// an encrypted, member-signed invitation makes requests to the hosted service.
class HostedInbox {
  HostedInbox(this.keys, this.accept, {this.read = BotNetwork.call, Circles? circles}) : circles = circles ?? Circles.instance;
  final SpaceKeys keys;
  final Circles circles;
  final BotCall read;
  final void Function(String from, Map<String, dynamic> packet) accept;
  final _boxes = <String, BotMailbox>{};
  final _packets = <String, String>{};
  final _after = <String, int>{};
  PacedTimer? _timer;
  bool _open = false, _busy = false;
  String get _cache => 'bot_boxes_${keys.space.chatRoom}';
  VoiceChannel get channel => keys.space;
  int get epoch => keys.circles?.known(channel.circle!) ?? 0;

  bool permits(BotMailbox box) {
    final c = circles.circleOf(channel);
    if (c == null ||
        keys.isMissing ||
        epoch != box.epoch ||
        channel.blend ||
        channel.webOpen ||
        channel.adminsOnlyBy != null ||
        c.manifest.asksPay ||
        c.manifest.payBroken ||
        c.space(channel.seed) == null ||
        circles.isReadOnly(channel) ||
        circles.agentModeOf(channel) != SpaceAgentMode.mixed ||
        box.grant.isExpired() ||
        circles.isOut(c, box.id) ||
        circles.isOut(c, box.grant.principalId)) {
      return false;
    }
    final rights = c.manifest.permsOf(box.grant.principalId);
    return rights.contains(CirclePerm.write) &&
        rights.contains(CirclePerm.delegate) &&
        !AgentsManager.instance.isRevoked(box.id, principalId: box.grant.principalId);
  }

  Future<void> start() async {
    _open = true;
    if (_boxes.isNotEmpty) _schedule();
    await restore();
  }

  Future<void> restore() async {
    if (!_open || keys.isMissing) return;
    try {
      final stored = await Sms.instance.secretRead(_cache);
      if (!_open || stored == null || stored.isEmpty || stored.length > 32768) return;
      for (final text in (jsonDecode(stored) as List).take(8)) {
        final packet = base64Decode(text as String);
        final clear = keys.open(packet).words;
        if (clear != null) receive(clear, packet, cache: false);
      }
    } catch (_) {
      // The original invitation is also a retained relay packet.
    }
  }

  bool receive(Uint8List clear, Uint8List packet, {bool cache = true}) {
    if (!_open || keys.isMissing || channel.circle == null || packet.length > 3072) return false;
    final box = BotMailbox.fromInvitation(
      clear,
      room: channel.chatRoom,
      space: channel.seed,
      circle: channel.circle!,
      epoch: epoch,
      now: DateTime.now().millisecondsSinceEpoch,
    );
    if (box == null || !permits(box)) return false;
    if (_boxes[box.id] case final existing?) {
      return existing.public == box.public && existing.grant.sig == box.grant.sig;
    }
    _boxes.removeWhere((_, b) => !permits(b));
    _packets.removeWhere((id, _) => !_boxes.containsKey(id));
    _after.removeWhere((id, _) => !_boxes.containsKey(id));
    if (_boxes.length >= 8) return false;
    _boxes[box.id] = box;
    _packets[box.id] = base64Encode(packet);
    if (cache) {
      unawaited(Sms.instance.secretKeep(_cache, jsonEncode(_packets.values.toList())).catchError((_) {}));
    }
    _schedule();
    return true;
  }

  void _schedule() {
    _timer ??= PacedTimer(const Duration(minutes: 1), null, () => unawaited(poll()));
    unawaited(poll());
  }

  Future<void> poll() async {
    if (!_open || _busy) return;
    _busy = true;
    try {
      for (final box in _boxes.values.toList()) {
        if (!_open || !permits(box)) continue;
        try {
          for (int page = 0; page < 16 && _open && permits(box); page++) {
            final response = await read('read', {'id': box.id, 'after': _after[box.id] ?? 0});
            if (!_open || !permits(box)) break;
            final events = response['events'] as List;
            for (final row in events.take(16)) {
              final seq = row[0] as int;
              if (seq <= (_after[box.id] ?? 0)) continue;
              final m = box.open(
                seq,
                row[1] as String,
                circle: channel.circle!,
                space: channel.seed,
                now: DateTime.now().millisecondsSinceEpoch,
              );
              if (m != null &&
                  circles.mayPostIn(
                    channel,
                    box.id,
                    agent: AgentAttribution.fromJson(m['ag']),
                    messageAt: m['at'],
                    chatRoom: channel.chatRoom,
                    messageId: m['id'],
                  )) {
                accept(box.id, m);
              }
              _after[box.id] = seq;
            }
            if (events.length != 16) {
              if (response['active'] == false) {
                _boxes.remove(box.id);
                _packets.remove(box.id);
                _after.remove(box.id);
              }
              break;
            }
          }
        } catch (_) {
          // Offline or malformed response. Other jobs and normal chat keep working.
        }
      }
    } finally {
      _busy = false;
      if (_boxes.isEmpty) {
        _timer?.cancel();
        _timer = null;
      }
    }
  }

  void close() {
    _open = false;
    _timer?.cancel();
    _timer = null;
  }
}
