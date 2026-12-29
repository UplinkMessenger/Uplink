import '../../agents/agents.dart';
import '../../circles/circles.dart';
import '../../voice/voice.dart' show SpaceKind;
import 'tracker.dart';

/// A local agent is created only after the user picks a destination and
/// registers valid names. No HTTP gateway, management token or chat polling.
class SpaceDelivery implements Delivery {
  SpaceDelivery(this.manager, this.title);
  final AgentsManager manager;
  final String title;

  @override
  String? get account => manager.circles.signer?.id;
  @override
  List<Destination> get options {
    final me = account;
    if (me == null) return const [];
    final out = <Destination>[];
    for (final c in manager.circles.all) {
      final rights = c.manifest.permsOf(me);
      if (c.manifest.asksPay ||
          c.manifest.payBroken ||
          !rights.contains(CirclePerm.write) ||
          !rights.contains(CirclePerm.delegate) ||
          manager.circles.isOut(c, me)) {
        continue;
      }
      for (final s in c.spaces) {
        if (s.kind != SpaceKind.text ||
            s.isOdd ||
            s.readOnly ||
            s.webOpen ||
            s.agentMode != SpaceAgentMode.mixed ||
            c.channelOf(s).blend) {
          continue;
        }
        out.add((
          circle: AgentDelegation.circleHandle(c.seed),
          space: AgentDelegation.spaceHandle(s.seed),
          label: '${c.name} / ${s.name}',
        ));
      }
    }
    return out;
  }

  @override
  Future<Grant> grant(Destination target) async {
    final me = account;
    if (me == null || !options.contains(target)) throw TrackIssue.denied;
    final created = await manager.create(name: title, kind: 'custom', hue: 'green', allCircles: false, spacesScope: [target.space]);
    return (agent: created.id, owner: me, space: target.space, circle: target.circle);
  }

  LocalAgentRecord? _scoped(Grant grant) {
    final agent = manager.byId(grant.agent);
    final d = agent?.delegation;
    if (d == null ||
        d.principalId != grant.owner ||
        d.allCircles ||
        d.circles.isNotEmpty ||
        d.spaces.length != 1 ||
        d.spaces.single != grant.space ||
        agent!.name != title) {
      return null;
    }
    return agent;
  }

  @override
  bool allowed(Grant grant) {
    final agent = _scoped(grant);
    if (agent == null || account != grant.owner || !agent.activeAt()) return false;
    final space = manager.resolveSpace(agent, spaceId: grant.space, circleId: grant.circle)?.space;
    return space != null && space.kind == SpaceKind.text && !space.webOpen && !space.isOdd && space.agentMode == SpaceAgentMode.mixed;
  }

  @override
  Future<bool> send(Grant grant, Map<String, Object> card, bool Function() authorized) async {
    if (!authorized() || !allowed(grant)) return false;
    final result = await manager.sendAsAgent(
      manager.byId(grant.agent)!,
      spaceId: grant.space,
      circleId: grant.circle,
      text: '',
      cards: [card],
      stillAllowed: authorized,
    );
    return result.message != null && result.error == null;
  }

  @override
  Future<void> revoke(Grant grant) async {
    final agent = _scoped(grant);
    if (agent != null && !agent.revoked && !await manager.revoke(agent.id)) throw TrackIssue.denied;
  }
}
