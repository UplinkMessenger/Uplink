/// Core Settings › Agents: create, inspect, connect (API token / MCP config),
/// and revoke delegated agents that act on your behalf in Circle spaces.
library;

import 'dart:convert';

import 'package:flutter/services.dart' show TextCapitalization;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../agents/agents.dart';
import '../api/server.dart';
import '../app_state.dart';
import '../art/app_icon.dart';
import '../circles/circles.dart';
import '../kit/settings_kit.dart';
import '../l10n/words.dart';
import 'common.dart';
import 'common/agent_badge.dart' show agentColor;
import 'settings.dart' show SettingsModel;

Widget _icon(LucideIcon icon) => AppIcon(icon, size: 18);

String agentsSummary(AppState app) {
  final count = AgentsManager.instance.active.length;
  final gateway = ApiServer.agentsOn(app);
  if (count == 0) return gateway ? 'Gateway on · No agents' : 'No agents';
  return '$count active${gateway ? ' · Gateway on' : ''}';
}

/// Settings › Agents pane.
List<Widget> agentsPane(BuildContext context, SettingsModel m) {
  final app = m.app;
  final gatewayOn = ApiServer.agentsOn(app);
  return [
    ListenableBuilder(
      listenable: AgentsManager.instance,
      builder: (context, _) {
        final active = AgentsManager.instance.active;
        final revoked = [for (final r in AgentsManager.instance.all) if (!r.activeAt()) r];
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PaneSection(
            title: 'Agent Gateway',
            description: const Tr('Lets your delegated agents connect locally over HTTP or MCP to read and post in mixed and agents-only Circle spaces. Human-only spaces are never exposed to agents.'),
            children: [
              SettingRow(
                key: const ValueKey('agents-gateway-toggle'),
                icon: _icon(LucideMore.cpu),
                label: 'Allow local agent connections',
                hint: ValueListenableBuilder<List<String>?>(
                  valueListenable: ApiServer.instance.addresses,
                  builder: (context, at, _) => ValueListenableBuilder<String?>(
                    valueListenable: ApiServer.instance.problem,
                    // The master API can share this server and bind to the LAN.
                    // Agents are accepted only on its loopback address.
                    builder: (context, problem, _) => Text(!gatewayOn ? 'Off' : problem ?? (at == null ? 'Off' : 'Listening at ${at.first}')),
                  ),
                ),
                control: GlacierSwitch(
                  checked: gatewayOn,
                  ariaLabel: 'Allow local agent connections',
                  onCheckedChange: (on) {
                    app.setFlag('agents_gateway', on);
                    ApiServer.instance.apply(app);
                  },
                ),
              ),
              SettingRow(
                key: const ValueKey('agents-create-row'),
                icon: _icon(Lucide.plus),
                label: 'Create delegated agent',
                hint: const Tr('Issue a signed delegation key and scoped token for a coding or automation agent.'),
                onPress: () => push<void>(context, (_) => NewAgentScreen(app: app)),
              ),
            ],
          ),
          if (active.isNotEmpty)
            PaneSection(
              title: 'Active delegated agents',
              description: const Tr('Messages sent by these agents are cryptographically signed and displayed explicitly as sent on your behalf.'),
              children: [
                for (final rec in active)
                  SettingRow(
                    key: ValueKey('agent-row-${rec.id}'),
                    icon: AppIcon(LucideMore.cpu, size: 18, color: agentColor(context.tokens, rec.hue, kind: rec.kind)),
                    label: rec.name,
                    hint: Text(_scopeSummary(rec)),
                    value: Text(rec.kind),
                    onPress: () => push<void>(context, (_) => AgentDetailScreen(agentId: rec.id, app: app)),
                  ),
              ],
            ),
          if (revoked.isNotEmpty)
            PaneSection(
              title: 'Revoked or expired',
              children: [
                for (final rec in revoked)
                  SettingRow(
                    key: ValueKey('agent-revoked-${rec.id}'),
                    icon: _icon(Lucide.shield),
                    label: rec.name,
                    hint: Text(rec.revoked ? 'Revoked' : 'Expired'),
                    onPress: () => showChoices(context, title: rec.name, choices: [
                      Choice('Remove from list', Lucide.trash2, () => AgentsManager.instance.removeRecord(rec.id), danger: true),
                    ]),
                  ),
              ],
            ),
        ]);
      },
    ),
  ];
}

String _scopeSummary(LocalAgentRecord rec) {
  final del = rec.delegation;
  final parts = <String>[
    if (del.allCircles)
      'All circles (mixed & agents-only)'
    else if (del.spaces.isNotEmpty)
      '${del.spaces.length} ${del.spaces.length == 1 ? 'space' : 'spaces'}'
    else
      '${del.circles.length} ${del.circles.length == 1 ? 'circle' : 'circles'}',
    if (del.expiresAt != null) 'Expires ${messageWhen(DateTime.fromMillisecondsSinceEpoch(del.expiresAt!))}',
  ];
  return parts.join(' · ');
}

/// Builds a ready-to-paste MCP server JSON snippet for [rec].
String agentMcpConfigJson(LocalAgentRecord rec, AppState app) {
  final port = ApiServer.port(app);
  return const JsonEncoder.withIndent('  ').convert({
    'mcpServers': {
      'uplink-${rec.name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-|-$'), '')}': {
        'command': 'node',
        'args': ['tool/uplink-agent-mcp.mjs'],
        'env': {
          'UPLINK_AGENT_URL': 'http://127.0.0.1:$port',
          'UPLINK_AGENT_TOKEN': rec.token,
        },
      },
    },
  });
}

/// Screen to create a new delegated agent.
class NewAgentScreen extends StatefulWidget {
  const NewAgentScreen({super.key, required this.app});
  final AppState app;

  @override
  State<NewAgentScreen> createState() => _NewAgentScreenState();
}

class _NewAgentScreenState extends State<NewAgentScreen> {
  final _name = TextEditingController();
  String _kind = 'claude';
  String _hue = 'purple';
  String? _circleSeed; // null = all circles
  Duration? _ttl;
  bool _creating = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_creating) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      toast(context, 'Enter a name for this agent.');
      return;
    }
    setState(() => _creating = true);
    try {
      final rec = await AgentsManager.instance.create(
        name: name,
        kind: _kind,
        hue: _hue,
        allCircles: _circleSeed == null,
        circlesScope: _circleSeed == null ? const [] : [AgentDelegation.circleHandle(_circleSeed!)],
        ttl: _ttl,
      );
      if (!ApiServer.agentsOn(widget.app)) {
        widget.app.setFlag('agents_gateway', true);
        await ApiServer.instance.apply(widget.app);
      }
      if (!mounted) return;
      toast(context, '${rec.name} created');
      Navigator.of(context).pop();
      push<void>(context, (_) => AgentDetailScreen(agentId: rec.id, app: widget.app));
    } catch (e) {
      if (mounted) toast(context, '$e', tone: GlacierToastTone.danger);
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final circles = Circles.instance.all;
    final chosenCircle = _circleSeed == null ? null : circles.where((c) => c.seed == _circleSeed).firstOrNull;
    final ttlLabel = switch (_ttl?.inHours) {
      null => 'Never (until revoked)',
      24 => '24 hours',
      168 => '7 days',
      720 => '30 days',
      _ => '${_ttl!.inHours}h',
    };
    return GhostPage(
      title: 'New delegated agent',
      body: SettingsPaneScope(
        finder: SettingsFinder(),
        child: ListView(
          padding: EdgeInsets.all(t.space(4)),
          children: [
            PaneSection(
              title: 'Identity',
              description: const Tr('This agent gets its own cryptographic key pair and a delegation certificate signed by you.'),
              children: [
                SettingRowBox(
                  child: GlacierInput(
                    key: const ValueKey('new-agent-name'),
                    controller: _name,
                    placeholder: 'e.g. Claude Code, Backend Agent, QA Bot'.t,
                    ariaLabel: 'Agent name',
                    autoCapitalize: TextCapitalization.words,
                    size: GlacierFieldSize.md,
                  ),
                ),
                SettingRow(
                  key: const ValueKey('new-agent-kind'),
                  icon: _icon(LucideMore.cpu),
                  label: 'Agent kind',
                  value: Text(_kind),
                  onPress: () => showChoices(context, title: 'Agent kind', choices: [
                    for (final k in agentKinds)
                      Choice(k, k == _kind ? Lucide.check : LucideMore.cpu, () => setState(() => _kind = k)),
                  ]),
                ),
                SettingRow(
                  key: const ValueKey('new-agent-hue'),
                  icon: AppIcon(Lucide.sparkles, size: 18, color: agentColor(t, _hue, kind: _kind)),
                  label: 'Badge color',
                  value: Text(_hue),
                  onPress: () => showChoices(context, title: 'Badge color', choices: [
                    for (final h in agentHues)
                      Choice(h, h == _hue ? Lucide.check : Lucide.sparkles, () => setState(() => _hue = h)),
                  ]),
                ),
              ],
            ),
            SizedBox(height: t.space(4)),
            PaneSection(
              title: 'Scope & expiry',
              description: const Tr('Agents can only access mixed and agents-only spaces. Human-only spaces are always blocked.'),
              children: [
                SettingRow(
                  key: const ValueKey('new-agent-circle'),
                  icon: _icon(Lucide.layoutGrid),
                  label: 'Circles',
                  value: Text(chosenCircle?.name ?? 'All circles'),
                  onPress: () => showChoices(context, title: 'Allowed circles', choices: [
                    Choice('All circles', _circleSeed == null ? Lucide.check : Lucide.layoutGrid, () => setState(() => _circleSeed = null)),
                    for (final c in circles)
                      Choice(c.name, _circleSeed == c.seed ? Lucide.check : Lucide.users, () => setState(() => _circleSeed = c.seed)),
                  ]),
                ),
                SettingRow(
                  key: const ValueKey('new-agent-ttl'),
                  icon: _icon(Lucide.clock),
                  label: 'Expiration',
                  value: Text(ttlLabel),
                  onPress: () => showChoices(context, title: 'Delegation expiration', choices: [
                    Choice('Never (until revoked)', _ttl == null ? Lucide.check : Lucide.clock, () => setState(() => _ttl = null)),
                    Choice('24 hours', _ttl == const Duration(hours: 24) ? Lucide.check : Lucide.clock, () => setState(() => _ttl = const Duration(hours: 24))),
                    Choice('7 days', _ttl == const Duration(days: 7) ? Lucide.check : Lucide.clock, () => setState(() => _ttl = const Duration(days: 7))),
                    Choice('30 days', _ttl == const Duration(days: 30) ? Lucide.check : Lucide.clock, () => setState(() => _ttl = const Duration(days: 30))),
                  ]),
                ),
              ],
            ),
            SizedBox(height: t.space(4)),
            PaneSection(children: [
              SettingRow(
                key: const ValueKey('new-agent-submit'),
                icon: _icon(Lucide.check),
                label: _creating ? 'Creating…' : 'Create agent & issue delegation',
                onPress: _creating ? null : _create,
              ),
            ]),
          ],
        ),
      ),
    );
  }
}

/// Detail screen for a locally delegated agent: token, MCP config, accessible spaces, revocation.
class AgentDetailScreen extends StatelessWidget {
  const AgentDetailScreen({super.key, required this.agentId, required this.app});
  final String agentId;
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ListenableBuilder(
      listenable: AgentsManager.instance,
      builder: (context, _) {
        final rec = AgentsManager.instance.byId(agentId);
        if (rec == null) return GhostPage(title: 'Agent', body: const Center(child: Tr('Agent not found.')));
        final spaces = AgentsManager.instance.accessibleSpaces(rec);
        final port = ApiServer.port(app);
        final active = rec.activeAt();
        return GhostPage(
          title: rec.name,
          subtitle: rec.revoked ? 'Revoked' : (rec.delegation.isExpired() ? 'Expired' : 'Delegated agent'),
          body: SettingsPaneScope(
            finder: SettingsFinder(),
            child: ListView(
              padding: EdgeInsets.all(t.space(4)),
              children: [
                PaneSection(
                  title: 'Connection',
                  description: const Tr('Keep this token private. It only grants local loopback access (127.0.0.1) to agent.* methods within allowed mixed and agents-only spaces.'),
                  children: [
                    SettingRow(
                      key: const ValueKey('agent-copy-token'),
                      icon: _icon(Lucide.keyRound),
                      label: 'Copy agent token',
                      hint: const Tr('Authorization: Bearer agt_…'),
                      onPress: !active ? null : () => copyWithFeedback(context, rec.token, 'Agent token copied'),
                    ),
                    SettingRow(
                      key: const ValueKey('agent-copy-mcp'),
                      icon: _icon(Lucide.terminal),
                      label: 'Copy MCP config',
                      hint: const Tr('Paste into Claude Code, Codex, Cursor, or Antigravity (use the absolute path to tool/uplink-agent-mcp.mjs if outside the repo root).'),
                      onPress: !active ? null : () => copyWithFeedback(context, agentMcpConfigJson(rec, app), 'MCP config copied'),
                    ),
                    SettingRow(
                      key: const ValueKey('agent-copy-curl'),
                      icon: _icon(Lucide.copy),
                      label: 'Copy curl example',
                      hint: const Tr('Lists the spaces this agent can access using opaque IDs.'),
                      onPress: !active
                          ? null
                          : () => copyWithFeedback(
                                context,
                                'curl -s -X POST -H "Authorization: Bearer ${rec.token}" http://127.0.0.1:$port/api/agent.spaces.list',
                                'Example copied',
                              ),
                    ),
                  ],
                ),
                SizedBox(height: t.space(4)),
                PaneSection(
                  title: 'Accessible spaces (${spaces.length})',
                  description: const Tr('Human-only spaces are never visible or writable to this agent.'),
                  children: [
                    if (spaces.isEmpty)
                      SettingRow(icon: _icon(Lucide.info), label: 'No accessible spaces yet', hint: const Tr('Join or create a Circle with mixed or agents-only spaces.'))
                    else
                      for (final entry in spaces)
                        SettingRow(
                          icon: _icon(entry.space.agentMode == SpaceAgentMode.agents ? LucideMore.cpu : Lucide.hash),
                          label: '# ${entry.space.name}',
                          hint: Text(entry.circle.name),
                          value: Text(entry.space.agentMode.label),
                        ),
                  ],
                ),
                SizedBox(height: t.space(4)),
                PaneSection(children: [
                  if (active)
                    SettingRow(
                      key: const ValueKey('agent-revoke'),
                      icon: _icon(Lucide.trash2),
                      label: 'Revoke delegation',
                      hint: const Tr('Invalidates the token, deletes the agent key, and broadcasts a signed revocation.'),
                      onPress: () => showChoices(context, title: 'Revoke ${rec.name}?', choices: [
                        Choice('Revoke agent', Lucide.trash2, () async {
                          await AgentsManager.instance.revoke(rec.id);
                          if (context.mounted) toast(context, '${rec.name} revoked');
                        }, danger: true),
                      ]),
                    )
                  else
                    SettingRow(
                      key: const ValueKey('agent-remove'),
                      icon: _icon(Lucide.trash2),
                      label: 'Remove from list',
                      onPress: () async {
                        await AgentsManager.instance.removeRecord(rec.id);
                        if (context.mounted) Navigator.of(context).maybePop();
                      },
                    ),
                ]),
              ],
            ),
          ),
        );
      },
    );
  }
}
