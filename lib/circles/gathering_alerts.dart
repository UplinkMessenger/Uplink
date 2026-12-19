import 'dart:convert';

import '../app_state.dart';
import '../voice/hangout.dart';
import '../voice/mention_alerts.dart';
import 'live_chat.dart';

/// Each opted-in device makes its own single invitation. Nobody sends a
/// second message, rings the group or needs to keep the host online.
class GatheringAlerts {
  Map<String, int>? _seen;

  void changed(HangoutRoom room, AppState app, MentionAlerts alerts) {
    if (!room.reached || room.receivingHistory || room.messages.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!room.gatheringPolls(now).any((m) => m.poll!.gathering!.until > now)) {
      return;
    }
    final chat = LiveChat.read(room, now: now);
    if (chat == null) return;
    for (final g in chat.gatherings) {
      if (!g.mine || !g.ready) continue;
      final key = 'gatherings_${room.channel.room}';
      final seen = _seen ??= _read(app.choice(key, '{}'));
      if (seen.containsKey(g.message.id)) continue;
      seen.removeWhere((_, until) => until <= now);
      seen[g.message.id] = g.goal.until;
      // Consume muted and already-visible invitations too. A settings
      // change, withdrawal or replay should never cause a delayed ring.
      app.keep(key, jsonEncode(seen));
      if (!alerts.on() || chat.snoozed || chat.inCall || (alerts.inFront() && MentionAlerts.showing == room.channel.seed)) {
        continue;
      }
      alerts.notify(
        MentionAlert(
          key: MentionAlerts.keyOf(room.channel),
          where: chat.circle.name,
          title: '${g.count} are in · #${chat.channel.name}',
          body: chat.channel.hasVoice ? 'Your group is ready. Open the chat to join voice.' : 'Your group is ready. Come chat.',
        ),
      );
    }
  }

  Map<String, int> _read(String input) {
    try {
      return Map<String, int>.from(jsonDecode(input) as Map);
    } catch (_) {
      return {};
    }
  }
}
