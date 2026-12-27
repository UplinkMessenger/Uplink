import 'package:uplink_core/uplink_core.dart' as rust;

import '../app_state.dart';
import '../voice/hangout.dart';
import '../voice/mention_alerts.dart';
import 'live_chat.dart';

/// Each opted-in device makes its own single invitation. Nobody sends a
/// second message, rings the group or needs to keep the host online.
class GatheringAlerts {
  String? _seen;

  void changed(HangoutRoom room, AppState app, MentionAlerts alerts) {
    if (!room.reached || room.receivingHistory || room.messages.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!room.gatheringPolls(now).any((m) => m.poll!.gathering!.until > now)) {
      return;
    }
    final chat = LiveChat.read(room, now: now);
    if (chat == null) return;
    final key = 'gatherings_${room.channel.room}';
    final next = rust.spaceGatheringAlerts((
      now: now,
      kept: _seen ?? app.choice(key, '{}'),
      room: room.channel.room,
      space: chat.channel.name,
      circle: chat.circle.name,
      voice: chat.channel.hasVoice,
      on: alerts.on(),
      showing: alerts.inFront() && MentionAlerts.showing == room.channel.seed,
      snoozed: chat.snoozed,
      inCall: chat.inCall,
      goals: chat.goals,
    ));
    if (next.seen case final seen?) {
      _seen = seen;
      app.keep(key, seen);
    }
    for (final it in next.alerts) {
      alerts.notify(MentionAlert(key: it.key, where: it.place, title: it.title, body: it.body));
    }
  }
}
