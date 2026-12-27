import 'package:uplink_core/uplink_core.dart' as core;

import '../chat/snooze.dart';
import '../inbox/inbox.dart';
import '../inbox/scams.dart' show scamOf;
import '../inbox/workspaces.dart' show workspacesOf;
import '../sms.dart';
import '../voice/channels.dart' show Voice;
import '../voice/voice.dart' show VoiceChannel;
import '../circles/circles.dart' show Circles;
import 'summaries.dart';

/// Resolve eligibility from the current provider before asking it for local history.
abstract final class RecapAccess {
  static bool text(Conversation c) => core.recapOpenChat(textState(c));

  static core.RecapChatState textState(Conversation c) => (
    muted: c.muted, blocked: Summaries.ignored(c), archived: c.archived, snoozed: Snoozed.instance.hides(Snoozed.text(c.id)),
    deleted: false, hidden: false, held: false, scam: false, service: false, away: false,
  );

  static bool space(VoiceChannel v) => core.recapOpenChat(spaceState(v));

  static core.RecapChatState spaceState(VoiceChannel v) => (
    muted: false, blocked: false, archived: Voice.instance.archived(v), snoozed: Snoozed.instance.hides(Snoozed.space(v.room)),
    deleted: false, hidden: !v.hangout || v.blend && Circles.instance.blends.outOf(v.seed),
    held: false, scam: false, service: false, away: false,
  );

  static bool linked(InboxNetwork n, InboxChat c, {bool hidden = false}) => core.recapOpenLinked(linkedState(n, c, hidden: hidden));

  static core.RecapLinkedState linkedState(InboxNetwork n, InboxChat c, {bool hidden = false}) {
    final provider = workspacesOf(n);
    final team = provider?.workspaceOf(c.id);
    final channel = provider?.channelOf(c.id);
    return (
      chat: (
        muted: c.muted, blocked: n.isBlocked(c.id),
        archived: n.localList('archived').contains(c.id),
        snoozed: Snoozed.instance.hides('inbox:${n.id}:${c.id}'),
        deleted: n.localList('deleted').contains(c.id), hidden: hidden,
        held: n.heldIds.contains(c.id), scam: scamOf(c) != null, service: c.service,
        away: n.state != InboxState.ready,
      ),
      team: team == null ? null : (
        muted: team.mutedNow, hidden: provider!.hidden(team.id),
        connected: team.connected, synced: provider.synced(team.id),
      ),
      muted: channel?.muted == true, archived: channel?.archived == true, member: channel?.member,
    );
  }
}
