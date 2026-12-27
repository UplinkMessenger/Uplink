/// Explicit visual widgets for delegated agents and space participation modes.
///
/// Makes it immediately obvious in chat when a message was written by an agent
/// on behalf of a human principal:
/// - [AgentFace]: compound avatar (agent badge + human delegator mini-avatar)
/// - [AgentTag]: crisp `AGENT` pill in the agent's hue
/// - [AgentDelegationChip]: interactive `"on behalf of <Name>"` / `"on your behalf"` label
/// - [showAgentAttributionSheet]: inspection panel with cryptographic verification
///   status, scope, expiry, and quick revocation
/// - [AgentsOnlyFoot] & [SpaceAgentModePill]: clear indicators for `human` / `agents` spaces
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../agents/agents.dart';
import '../../art/app_icon.dart';
import '../../claude/assistant.dart';
import '../../kit/settings_kit.dart';
import '../../kit/semantic_colors.dart';
import '../../l10n/words.dart';
import '../../sms.dart' show Person;
import '../../voice/hangout.dart';
import '../../voice/voice.dart' show VoiceChannel;
import 'common.dart' show Avatar, copyWithFeedback, messageWhen, panelAlignment, showPanel, toast;
import '../chat/flat_line.dart' show pictureOfSpace;
import '../calls/hangout_screen.dart' show SpacePicture;
import 'assistant_badge.dart' show ClaudeMark, claudeClay, codexBlue;

/// Resolves an agent's accent color from its kind or hue.
Color agentColor(Tokens t, String hue, {String kind = 'custom'}) => switch (kind) {
      'claude' => claudeClay,
      'codex' => codexBlue,
      _ => t.hueSwatch(hue),
    };

/// Icon for a [SpaceAgentMode].
LucideIcon spaceAgentModeIcon(SpaceAgentMode mode) => switch (mode) {
      SpaceAgentMode.human => Lucide.userCheck,
      SpaceAgentMode.mixed => Lucide.users,
      SpaceAgentMode.agents => LucideMore.cpu,
    };

/// Compound avatar for a delegated agent message:
/// primary circle shows the agent's mark, with a small circular badge of the
/// human delegator in the bottom-right corner.
class AgentFace extends StatelessWidget {
  const AgentFace({super.key, required this.agent, required this.room, required this.size});

  final AgentAttribution agent;
  final HangoutRoom room;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final color = agentColor(t, agent.hue, kind: agent.kind);
    final mini = (size * 0.48).clamp(14.0, 22.0);
    final principalName = _principalName(room, agent);
    return Semantics(
      label: '${agent.agentName}, agent on behalf of $principalName',
      child: SizedBox.square(
        key: ValueKey('agent-face-${agent.agentId}'),
        dimension: size,
        child: Stack(clipBehavior: Clip.none, children: [
          Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.16),
              shape: BoxShape.circle,
              border: Border.all(color: color.withValues(alpha: 0.45), width: 1.25),
            ),
            child: agent.kind == 'claude'
                ? ClaudeMark(size: size * 0.56, assistant: Assistant.claude, color: color)
                : agent.kind == 'codex'
                    ? ClaudeMark(size: size * 0.56, assistant: Assistant.codex, color: color)
                    : AppIcon(LucideMore.cpu, size: size * 0.54, color: color, wash: false),
          ),
          PositionedDirectional(
            end: -2,
            bottom: -2,
            child: Container(
              padding: const EdgeInsets.all(1.5),
              decoration: BoxDecoration(color: t.color('app-paper'), shape: BoxShape.circle),
              child: SpacePicture(
                room: room,
                id: agent.principalId,
                builder: (context, kept) =>
                    pictureOfSpace(context, kept, mini) ??
                    Avatar(
                      people: [Person(address: 'space:${agent.principalId}', name: principalName)],
                      size: mini,
                      presence: false,
                    ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Crisp `AGENT` pill rendered next to the agent's display name.
class AgentTag extends StatelessWidget {
  const AgentTag({super.key, required this.agent, this.small = false});

  final AgentAttribution agent;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final color = agentColor(t, agent.hue, kind: agent.kind);
    return Padding(
      key: ValueKey('agent-tag-${agent.agentId}'),
      padding: EdgeInsetsDirectional.only(start: t.space(1)),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: small ? 4 : 5, vertical: 1),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: color.withValues(alpha: 0.35), width: 0.75),
        ),
        child: Text('AGENT', style: pageText(t, small ? 9 : 10, weight: 'bold', color: color, tracking: 0.4)),
      ),
    );
  }
}

/// Explicit `"on behalf of <Name>"` (or `"on your behalf"`) label next to [AgentTag].
class AgentDelegationChip extends StatelessWidget {
  const AgentDelegationChip({super.key, required this.agent, required this.room, this.onTap});

  final AgentAttribution agent;
  final HangoutRoom room;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final mine = HangoutRoom.samePerson(agent.principalId, room.me);
    final who = mine ? 'on your behalf'.t : 'on behalf of ${_principalName(room, agent)}';
    final pill = Padding(
      key: ValueKey('agent-on-behalf-${agent.agentId}'),
      padding: EdgeInsetsDirectional.only(start: t.space(1) + 2),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        AppIcon(Lucide.shieldCheck, size: 12, color: t.color('app-ink-3'), wash: false),
        const SizedBox(width: 3),
        Flexible(
          child: Text(who, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), weight: 'medium', color: t.color('app-ink-2'))),
        ),
      ]),
    );
    if (onTap == null) return pill;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: HoverTarget(child: pill),
    );
  }
}

String _principalName(HangoutRoom room, AgentAttribution agent) {
  if (HangoutRoom.samePerson(agent.principalId, room.me)) return 'You';
  final present = room.present[agent.principalId]?.name;
  return core.spaceNonempty(present ?? '') ?? agent.principalName;
}

/// Opens a panel inspecting a delegated agent's cryptographic verification
/// (both at the time the message was sent and right now), delegating human,
/// scope, expiry, and quick revocation (if owned locally).
Future<void> showAgentAttributionSheet(
  BuildContext context, {
  required AgentAttribution agent,
  required HangoutRoom room,
  int? messageAt,
  String? messageId,
  ValueChanged<String>? onPerson,
}) {
  final t = context.tokens;
  final circle = room.channel.circle ?? '';
  final verifiedWhenSent = agent.verifiedFor(
    agent.agentId,
    circleSeed: circle,
    spaceSeed: room.channel.seed,
    at: messageAt,
    chatRoom: messageId == null ? null : room.channel.chatRoom,
    messageId: messageId,
  );
  final revokedNow = AgentsManager.instance.isRevoked(agent.agentId, principalId: agent.principalId);
  final expiredNow = agent.delegation.isExpired();
  final mine = HangoutRoom.samePerson(agent.principalId, room.me);
  final local = AgentsManager.instance.byId(agent.agentId);
  final plan = core.windowAgent(mine: mine, revoked: revokedNow, expired: expiredNow, localRevoked: local?.revoked);
  final currentStatus = switch (plan.status) {
    core.WindowAgentStatus.revoked => 'Revoked',
    core.WindowAgentStatus.expired => 'Expired',
    core.WindowAgentStatus.active => 'Active',
  };
  final principalName = _principalName(room, agent);
  final del = agent.delegation;
  final scopeLabel = del.allCircles
      ? 'All circles'
      : del.spaces.isNotEmpty
          ? '${del.spaces.length} ${del.spaces.length == 1 ? 'space' : 'spaces'}'
          : '${del.circles.length} ${del.circles.length == 1 ? 'circle' : 'circles'}';
  final expiryLabel = del.expiresAt == null ? 'Never (until revoked)' : messageWhen(DateTime.fromMillisecondsSinceEpoch(del.expiresAt!));

  return showPanel<void>(
    context,
    (ctx) => SafeArea(
      minimum: EdgeInsets.all(t.space(4)),
      child: Align(
        alignment: panelAlignment(ctx),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: t.lenOf('28rem')),
          child: SingleChildScrollView(
            child: Container(
              padding: EdgeInsets.all(t.space(4)),
              decoration: BoxDecoration(
                color: t.color('app-paper'),
                borderRadius: BorderRadius.circular(t.radius('xl')),
                border: Border.all(color: t.color('app-rule')),
              ),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  AgentFace(agent: agent, room: room, size: 40),
                  SizedBox(width: t.space(3)),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Row(children: [
                        Flexible(child: Text(agent.agentName, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('lg'), weight: 'bold', color: t.color('app-ink')))),
                        AgentTag(agent: agent),
                      ]),
                      SizedBox(height: 2),
                      Text(mine ? 'Delegated on your behalf' : 'Delegated on behalf of $principalName', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
                    ]),
                  ),
                ]),
                SizedBox(height: t.space(4)),
                PaneSection(children: [
                  SettingRow(
                    icon: AppIcon(verifiedWhenSent ? Lucide.shieldCheck : Lucide.info, size: 18),
                    label: 'Message signature',
                    value: Text(verifiedWhenSent ? 'Verified when sent' : 'Unverified'),
                  ),
                  SettingRow(
                    icon: AppIcon(plan.status != core.WindowAgentStatus.active ? Lucide.shield : Lucide.shieldCheck, size: 18),
                    label: 'Current delegation status',
                    value: Text(currentStatus),
                  ),
                  SettingRow(
                    icon: AppIcon(Lucide.userRound, size: 18),
                    label: 'Delegated by',
                    value: Text(principalName),
                    onPress: !mine && onPerson != null
                        ? () {
                            Navigator.of(ctx).pop();
                            onPerson(agent.principalId);
                          }
                        : null,
                  ),
                  SettingRow(
                    icon: AppIcon(Lucide.layoutGrid, size: 18),
                    label: 'Scope',
                    value: Text(scopeLabel),
                  ),
                  SettingRow(
                    icon: AppIcon(Lucide.clock, size: 18),
                    label: 'Expires',
                    value: Text(expiryLabel),
                  ),
                  SettingRow(
                    icon: AppIcon(Lucide.keyRound, size: 18),
                    label: 'Agent ID',
                    value: Text(agent.agentId.length > 14 ? '${agent.agentId.substring(0, 14)}…' : agent.agentId),
                    onPress: () => copyWithFeedback(ctx, agent.agentId, 'Agent ID copied'),
                  ),
                  if (plan.revoke)
                    SettingRow(
                      icon: AppIcon(Lucide.trash2, size: 18),
                      label: 'Revoke this agent',
                      hint: const Tr('Stops this agent from posting in any space immediately.'),
                      onPress: () async {
                        await AgentsManager.instance.revoke(agent.agentId);
                        if (ctx.mounted) {
                          toast(ctx, '${agent.agentName} revoked');
                          Navigator.of(ctx).pop();
                        }
                      },
                    ),
                ]),
              ]),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Composer replacement shown to humans in an `agents`-only space.
class AgentsOnlyFoot extends StatelessWidget {
  const AgentsOnlyFoot({super.key, required this.space});
  final VoiceChannel space;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final accent = t.hueSwatch('purple');
    return Padding(
      key: const ValueKey('agents-only-foot'),
      padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(t.radius('md')),
          border: Border.all(color: accent.withValues(alpha: 0.25)),
        ),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          AppIcon(LucideMore.cpu, size: 15, color: accent, wash: false),
          SizedBox(width: t.space(2)),
          Flexible(
            child: Text(
              'Agents-only space: only delegated agents can post in # ${space.name}. Use a mixed space to chat with agents.',
              textAlign: TextAlign.center,
              style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2')),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Compact pill for a space header or settings badge showing `Human only` or `Agents only`.
class SpaceAgentModePill extends StatelessWidget {
  const SpaceAgentModePill({super.key, required this.mode, this.compact = false});

  final SpaceAgentMode mode;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (mode == SpaceAgentMode.mixed) return const SizedBox.shrink();
    final t = context.tokens;
    final color = mode == SpaceAgentMode.agents ? t.hueSwatch('purple') : t.hueSwatch('green');
    return Container(
      key: ValueKey('space-agent-mode-${mode.name}'),
      padding: EdgeInsets.symmetric(horizontal: compact ? 5 : 7, vertical: compact ? 1 : 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.30), width: 0.75),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        AppIcon(spaceAgentModeIcon(mode), size: compact ? 10 : 12, color: color, wash: false),
        const SizedBox(width: 4),
        Text(mode.label, style: pageText(t, compact ? 10 : 11, weight: 'semibold', color: color)),
      ]),
    );
  }
}
