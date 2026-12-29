import '../../agents/agents.dart';
import '../../circles/circles.dart';
import '../../voice/voice.dart' show SpaceKind;
import 'provider.dart';

typedef LiveDestination = ({String circle, String space, String label});
typedef Participant = ({String id, String name});
typedef Command = ({String text, String id, String? thread});

class LiveGrant {
  const LiveGrant(this.agent, this.owner, this.circle, this.space, this.moderators);
  final String agent, owner, circle, space;
  final Set<String> moderators;
  Map<String, Object> encode() => {'agent': agent, 'owner': owner, 'circle': circle, 'space': space, 'moderators': moderators.toList()};
  LiveGrant.read(Map m)
    : this(m['agent'] as String, m['owner'] as String, m['circle'] as String, m['space'] as String, (m['moderators'] as List).cast<String>().toSet());
}

/// Only the host sees the identity, opaque destination handles and messages.
/// The provider can respond to an authorized command without knowing its author.
abstract interface class LiveDelivery {
  List<LiveDestination> get options;
  List<Participant> people(LiveDestination target);
  Future<LiveGrant> grant(LiveDestination target, Set<String> moderators);
  bool allowed(LiveGrant grant);
  Future<void> revoke(LiveGrant grant);
  Future<bool> send(LiveGrant grant, String text, bool Function() active, {Command? reply});
  List<Command> commands(LiveGrant grant);
}

class LiveSpaces implements LiveDelivery {
  LiveSpaces(this.manager, this.provider, this.roster);
  final AgentsManager manager;
  final LiveProvider provider;
  final List<Participant> Function(Circle) roster;
  String? get _owner => manager.circles.signer?.id;
  int _after = DateTime.now().millisecondsSinceEpoch;
  String? _afterId;
  final _budget = <int>[];

  @override
  List<LiveDestination> get options {
    final owner = _owner;
    if (owner == null || provider.access == LiveAccess.local) return const [];
    final out = <LiveDestination>[];
    for (final c in manager.circles.all) {
      final rights = c.manifest.permsOf(owner);
      if (c.manifest.asksPay ||
          c.manifest.payBroken ||
          !rights.contains(CirclePerm.write) ||
          !rights.contains(CirclePerm.delegate) ||
          manager.circles.isOut(c, owner)) {
        continue;
      }
      for (final s in c.spaces) {
        if (s.kind != SpaceKind.text || s.isOdd || s.webOpen || s.readOnly || c.channelOf(s).blend || s.agentMode == SpaceAgentMode.human) continue;
        if (provider.access == LiveAccess.moderate && s.agentMode != SpaceAgentMode.mixed) continue;
        out.add((circle: AgentDelegation.circleHandle(c.seed), space: AgentDelegation.spaceHandle(s.seed), label: '${c.name} / ${s.name}'));
      }
    }
    return out;
  }

  @override
  List<Participant> people(LiveDestination target) {
    if (provider.access != LiveAccess.moderate || !options.contains(target)) return const [];
    final c = manager.circles.all.where((c) => AgentDelegation.circleHandle(c.seed) == target.circle).firstOrNull;
    return c == null ? const [] : roster(c).where((p) => p.id != _owner && !manager.circles.isOut(c, p.id)).toList();
  }

  @override
  Future<LiveGrant> grant(LiveDestination target, Set<String> moderators) async {
    final owner = _owner;
    if (owner == null || !options.contains(target) || !people(target).map((p) => p.id).toSet().containsAll(moderators)) {
      throw const LiveFailure('Check the Space and its members.');
    }
    final agent = await manager.create(name: provider.name, allCircles: false, spacesScope: [target.space]);
    _after = DateTime.now().millisecondsSinceEpoch;
    _afterId = null;
    return LiveGrant(agent.id, owner, target.circle, target.space, {owner, ...moderators});
  }

  LocalAgentRecord? _scoped(LiveGrant grant) {
    final agent = manager.byId(grant.agent);
    final d = agent?.delegation;
    if (d == null ||
        d.principalId != grant.owner ||
        d.allCircles ||
        d.circles.isNotEmpty ||
        d.spaces.length != 1 ||
        d.spaces.single != grant.space ||
        agent!.name != provider.name) {
      return null;
    }
    return agent;
  }

  @override
  bool allowed(LiveGrant grant) {
    final agent = _scoped(grant);
    if (agent == null || grant.owner != _owner || !agent.activeAt()) return false;
    final s = manager.resolveSpace(agent, spaceId: grant.space, circleId: grant.circle)?.space;
    return s != null &&
        s.kind == SpaceKind.text &&
        !s.webOpen &&
        !s.isOdd &&
        !s.readOnly &&
        (s.agentMode == SpaceAgentMode.mixed || provider.access == LiveAccess.post && s.agentMode == SpaceAgentMode.agents);
  }

  @override
  Future<void> revoke(LiveGrant grant) async {
    final agent = _scoped(grant);
    if (agent != null && !agent.revoked && !await manager.revoke(agent.id)) throw const LiveFailure('Revoke the old agent in Settings.');
  }

  @override
  Future<bool> send(LiveGrant grant, String text, bool Function() active, {Command? reply}) async {
    if (!active() ||
        !allowed(grant) ||
        text.isEmpty ||
        text.length > 4000 ||
        (reply == null ? provider.access != LiveAccess.post : provider.access != LiveAccess.moderate)) {
      return false;
    }
    final result = await manager.sendAsAgent(
      manager.byId(grant.agent)!,
      spaceId: grant.space,
      circleId: grant.circle,
      text: text,
      replyTo: reply?.id,
      thread: reply?.thread,
      stillAllowed: () => active() && allowed(grant),
    );
    return result.message != null && result.error == null;
  }

  @override
  List<Command> commands(LiveGrant grant) {
    if (provider.access != LiveAccess.moderate || !allowed(grant)) return const [];
    final agent = manager.byId(grant.agent)!;
    final target = manager.resolveSpace(agent, spaceId: grant.space, circleId: grant.circle);
    if (target == null) return const [];
    final now = DateTime.now().millisecondsSinceEpoch;
    _budget.removeWhere((time) => now - time >= 60000);
    final out = <Command>[];
    for (final m in manager.readMessages(agent, target, after: _after, afterId: _afterId, excludeSelf: true, limit: 40)) {
      if (m.at > now + 30000) continue;
      _after = m.at;
      _afterId = m.id;
      if (m.agent != null ||
          m.edited != null ||
          now - m.at > 90000 ||
          !grant.moderators.contains(m.from) ||
          manager.circles.isOut(target.circle, m.from) ||
          !m.text.startsWith('!') ||
          m.text.length > 160 ||
          _budget.length >= 15) {
        continue;
      }
      _budget.add(now);
      out.add((text: m.text, id: m.id, thread: m.thread));
    }
    return out;
  }
}
