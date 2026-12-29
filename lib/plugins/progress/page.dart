import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import '../../art/app_icon.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../ui/common/common.dart';
import 'provider.dart';
import 'tracker.dart';

class ProgressPage extends StatefulWidget {
  const ProgressPage({super.key, required this.tracker, required this.changes, required this.planner, required this.active});
  final ProgressTracker tracker;
  final Listenable changes;
  final Widget planner;
  final bool Function() active;

  @override
  State<ProgressPage> createState() => _ProgressPageState();
}

String _issue(TrackIssue issue) => switch (issue) {
  TrackIssue.host => 'Couldn’t connect the hosted bot. Check your Space and try again.'.t,
  TrackIssue.stop => 'Stopping wasn’t confirmed. Reconnect and select Stop tracking again.'.t,
  TrackIssue.invalid => 'Check the spelling of each player name.'.t,
  TrackIssue.limit => 'Add up to five at a time and 25 per Space.'.t,
  TrackIssue.missing => 'Player not found on Hiscores.'.t,
  TrackIssue.unavailable => 'Hiscores are unavailable. Try again later.'.t,
  TrackIssue.denied => 'Space access changed. Check agent permissions.'.t,
  TrackIssue.storage => 'Couldn’t save the roster on this device.'.t,
  TrackIssue.delivery => 'Card delivery delayed. Uplink will retry.'.t,
  TrackIssue.duplicate => 'Already tracking these players.'.t,
};

class _ProgressPageState extends State<ProgressPage> {
  final names = TextEditingController();
  Destination? selected;
  bool hosted = false;
  ProgressTracker get job => widget.tracker;

  @override
  void dispose() {
    names.dispose();
    super.dispose();
  }

  Future<void> _add(Destination target) async {
    if (!widget.active()) return;
    final value = names.text;
    final ok = await job.add(value, target, hosted: hosted);
    if (ok && mounted && names.text == value) names.clear();
  }

  Future<void> _stats(String input) async {
    final name = input.trim();
    if (!widget.active()) return;
    final data = await job.inspect(name);
    if (!mounted || data == null || !widget.active()) return;
    await push<void>(context, (_) => _Stats(name, data));
  }

  void _choose(List<Destination> options) {
    showChoices(
      context,
      title: 'Post level-up cards to'.t,
      choices: [
        for (final space in options)
          Choice(space.label, selected == space ? Lucide.check : Lucide.hash, () {
            if (mounted && widget.active()) setState(() => selected = space);
          }),
      ],
    );
  }

  Widget _action(String label, VoidCallback? press, {bool primary = false}) {
    final t = context.tokens;
    final ink = t.color(primary ? 'app-paper' : 'app-ink');
    return Opacity(
      opacity: press == null ? .48 : 1,
      child: GlacierPressable(
        onPressed: press,
        builder: (context, state) => Container(
          alignment: Alignment.center,
          constraints: const BoxConstraints(minHeight: 44),
          padding: EdgeInsets.all(t.space(2)),
          decoration: BoxDecoration(
            color: t.color(
              primary
                  ? 'app-ink'
                  : state.pressed
                  ? 'app-paper-3'
                  : 'app-paper-2',
            ),
            borderRadius: BorderRadius.circular(t.radius('md')),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final detail = pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.4);
    final title = pageText(t, t.fontSize('md'), weight: 'semibold');
    return ListenableBuilder(
      listenable: widget.changes,
      builder: (context, _) {
        if (!widget.active() || !job.sameAccount) {
          return GhostPage(
            title: job.provider.name,
            body: const Center(child: Tr('This plugin is no longer active.')),
          );
        }
        final grant = job.grant;
        final online = grant == null ? hosted : isHosted(grant);
        final options = job.delivery.options;
        final target = options
            .where((s) => grant == null ? s == selected : s.space == grant.space && s.circle == grant.circle)
            .firstOrNull;
        final canEdit = job.ready && !job.busy;
        final allowed = grant == null || job.authorized;
        return GhostPage(
          title: job.provider.name,
          loadingLabel: !job.ready && job.busy ? 'Loading players'.t : null,
          body: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: ListView(
                padding: EdgeInsets.all(t.space(4)),
                children: [
                  PaneSection(
                    title: 'Level-up cards'.t,
                    children: [
                      SettingRow(
                        key: const ValueKey('progress-space'),
                        icon: const AppIcon(Lucide.hash, size: 18),
                        label: target?.label ?? (grant != null ? 'Space unavailable'.t : 'Choose a Space'.t),
                        onPress: canEdit && grant == null && options.isNotEmpty ? () => _choose(options) : null,
                        pressIsMenu: true,
                        copies: false,
                      ),
                      if (job.delivery is JobDelivery && grant == null)
                        SettingRow(
                          icon: const AppIcon(Lucide.globe, size: 18),
                          label: 'Keep tracking while offline'.t,
                          control: GlacierSwitch(
                            key: const ValueKey('progress-hosted'),
                            checked: hosted,
                            ariaLabel: 'Keep tracking while offline'.t,
                            onCheckedChange: (value) {
                              if (canEdit) setState(() => hosted = value);
                            },
                          ),
                          copies: false,
                        ),
                    ],
                  ),
                  if (!allowed || options.isEmpty) ...[
                    SizedBox(height: t.space(2)),
                    Text(
                      !allowed
                          ? 'Updates paused. Stop tracking to choose a new Space.'.t
                          : 'Choose a Mixed text Space where you can post and use agents.'.t,
                      style: detail,
                    ),
                  ],
                  SizedBox(height: t.space(5)),
                  Text('Player names'.t, style: title),
                  SizedBox(height: t.space(2)),
                  GlacierInput(
                    key: const ValueKey('progress-names'),
                    controller: names,
                    placeholder: 'Up to five names, separated by commas'.t,
                    ariaLabel: 'Player names'.t,
                    autoCorrect: false,
                    spellCheck: false,
                    maxLength: 80,
                    onSubmitted: (_) {
                      if (canEdit && target != null && allowed && names.text.trim().isNotEmpty) _add(target);
                    },
                  ),
                  SizedBox(height: t.space(2)),
                  Text(
                    online
                        ? grant == null
                              ? [
                                  'For 30 days, Uplink stores player names and levels and checks Jagex Hiscores.'.t,
                                  'Encrypted cards go to everyone in this Space, even when you’re offline.'.t,
                                ].join(' ')
                              : 'Hosted by Uplink until {date}. Checks run every five minutes. Use Stop tracking to end hosting.'.tf({
                                  'date': DateTime.fromMillisecondsSinceEpoch(
                                    int.parse(grant.agent.split(':')[2]),
                                  ).toLocal().toIso8601String().split('T').first,
                                })
                        : grant == null
                        ? [
                            'Lookups send names to {service}.'.tf({'service': job.provider.service}),
                            'A local agent checks every five minutes and posts gains to everyone in this Space.'.t,
                          ].join(' ')
                        : 'This device checks {service} while Uplink is running. Updates can lag until logout or a world change.'.tf({
                            'service': job.provider.service,
                          }),
                    style: detail,
                  ),
                  SizedBox(height: t.space(3)),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: names,
                    builder: (context, v, _) {
                      final filled = canEdit && v.text.trim().isNotEmpty;
                      return Row(
                        children: [
                          Expanded(child: _action('Look up'.t, filled && !v.text.contains(',') ? () => _stats(v.text) : null)),
                          SizedBox(width: t.space(2)),
                          Expanded(
                            flex: 2,
                            child: _action(
                              grant == null ? 'Start tracking'.t : 'Add players'.t,
                              filled && target != null && allowed ? () => _add(target) : null,
                              primary: true,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  if (job.issue case final issue?)
                    Padding(
                      padding: EdgeInsets.only(top: t.space(2)),
                      child: Semantics(
                        liveRegion: true,
                        child: Text([if (job.failedName != null) job.failedName!, _issue(issue)].join(' · '), style: detail),
                      ),
                    ),
                  if (grant != null) ...[
                    SizedBox(height: t.space(5)),
                    PaneSection(
                      title: 'Tracking'.t,
                      children: [
                        for (final p in job.players)
                          SettingRow(
                            label: p.name,
                            copies: false,
                            onPress: canEdit ? () => _stats(p.name) : null,
                            hint: job.problem(p.name) != null
                                ? Text(_issue(job.problem(p.name)!))
                                : p.total != null
                                ? Text('Total level {level}'.tf({'level': p.total}))
                                : null,
                            control: IconTap(
                              icon: Lucide.trash2,
                              label: 'Remove {name}'.tf({'name': p.name}),
                              onPressed: canEdit ? () => job.remove(p.name) : null,
                            ),
                          ),
                      ],
                    ),
                  ],
                  SizedBox(height: t.space(5)),
                  PaneSection(
                    children: [
                      SettingRow(
                        icon: const AppIcon(Lucide.calculator, size: 18),
                        label: 'XP planner'.t,
                        onPress: () => push<void>(context, (_) => widget.planner),
                        copies: false,
                      ),
                      if (grant != null)
                        SettingRow(
                          icon: const AppIcon(Lucide.trash2, size: 18),
                          label: 'Stop tracking'.t,
                          hint: online
                              ? const Tr('Stop the hosted bot and delete its roster.')
                              : const Tr('Remove this roster and revoke its agent.'),
                          onPress: canEdit ? job.stop : null,
                          copies: false,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Stats extends StatelessWidget {
  const _Stats(this.name, this.data);
  final String name;
  final Reading data;
  @override
  Widget build(BuildContext context) => GhostPage(
    title: name,
    subtitle: data.total == null ? null : 'Total level {level}'.tf({'level': data.total}),
    body: ListView(
      padding: EdgeInsets.all(context.tokens.space(4)),
      children: [
        PaneSection(
          title: 'Skills'.t,
          children: [
            for (final entry in data.levels.entries)
              SettingRow(label: entry.key, value: Text('${entry.value}'), hint: Text('${data.xp[entry.key]} XP'), copies: false),
          ],
        ),
        if (data.activities.isNotEmpty)
          PaneSection(
            title: 'Activities'.t,
            children: [
              for (final entry in data.activities.entries) SettingRow(label: entry.key, value: Text('${entry.value}'), copies: false),
            ],
          ),
      ],
    ),
  );
}
