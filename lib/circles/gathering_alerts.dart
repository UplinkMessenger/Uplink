import 'package:uplink_core/uplink_core.dart' as rust;

import '../app_state.dart';
import '../voice/hangout.dart';
import '../voice/mention_alerts.dart';
import 'live_chat.dart';

/// Each opted-in device makes its own single invitation. Nobody sends a
/// second message, rings the group or needs to keep the host online.
class GatheringAlerts {
  void changed(HangoutRoom room, AppState app, MentionAlerts alerts) {
    if (!rust.spaceGatheringScan(reached: room.reached, history: room.receivingHistory, empty: room.messages.isEmpty)) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final key = rust.spaceGatheringKey(
      room: room.channel.room,
      now: now,
      deadlines: [for (final m in room.gatheringPolls(now)) m.poll!.gathering!.until],
    );
    if (key == null) return;
    final chat = LiveChat.read(room, now: now);
    if (chat == null) return;
    final next = rust.spaceGatheringAlerts((
      now: now,
      kept: app.choice(key, '{}'),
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
      app.keep(key, seen);
    }
    for (final it in next.alerts) {
      alerts.notify(MentionAlert(key: it.key, where: it.place, title: it.title, body: it.body));
    }
  }
}
