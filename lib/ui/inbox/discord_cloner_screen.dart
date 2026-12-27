/// The Discord cloner's screen (lib/plugins/discord_cloner.dart): pick a server, the time to bring messages from, the
/// channels, and whether pictures and files come too; then each channel as it goes, a way to stop, and at the end a
/// plain report of what came over and what didn't. The work is lib/discord_clone/cloner.dart's.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../discord_clone/app_side.dart';
import '../../discord_clone/archive.dart' show ArchiveFiles;
import '../../discord_clone/cloner.dart';
import '../../discord_clone/mapping.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../circles/new_circle.dart' show askCircleWords;
import '../common/boned.dart';
import '../common/common.dart';

/// The row in the plugin's settings that opens the cloner.
class DiscordClonerRow extends StatelessWidget implements PaneRow {
  const DiscordClonerRow({super.key});

  @override
  Widget build(BuildContext context) => SettingRow(
        key: const ValueKey('discord-cloner-row'),
        icon: AppIcon(Lucide.copy, size: 18),
        copies: false,
        label: 'Clone a Discord server',
        hint: const Tr('Into a new circle of yours, with its messages from a time you pick.'),
        onPress: () => push<void>(context, (_) => const DiscordClonerScreen()),
      );
}

/// The time to bring messages from, as the screen offers it.
enum CloneSpan { week, month, year, everything, between }

class DiscordClonerScreen extends StatefulWidget {
  const DiscordClonerScreen({super.key, this.helper, this.circles, this.files, this.temp});

  /// A test's stand-ins; the app's own where null.
  final CloneHelper? helper;
  final CloneCircles? circles;
  final ArchiveFiles? files;
  final Directory? temp;

  @override
  State<DiscordClonerScreen> createState() => _DiscordClonerScreenState();
}

class _DiscordClonerScreenState extends State<DiscordClonerScreen> {
  late final CloneHelper? _helper = widget.helper ?? (appDiscord() == null ? null : AppCloneHelper(appDiscord()!));
  String? _server;
  DiscordLayout? _layout;
  bool _reading = false;
  bool _starting = false;
  int _request = 0;
  String? _error;
  CloneSpan _span = CloneSpan.month;
  DateTime? _first, _last;
  Set<String> _picked = {};
  bool _files = true, _threads = true;
  int _fileMost = CloneChoices.defaultFileMost;
  ClonerRun? _run;

  @override
  void dispose() {
    _run?.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _choose(String server) async {
    final h = _helper;
    if (h == null || !_selection.canRead) return;
    final request = ++_request;
    bool current() => core.copyLayoutCurrent(mounted: mounted, asked: request, current: _request);
    setState(() {
      _server = server;
      _layout = null;
      _error = null;
      _reading = true;
    });
    try {
      final l = DiscordLayout.fromJson(await h.layout(server));
      if (!current()) return;
      setState(() {
        _layout = l;
        _picked = {for (final c in l.spaceChannels) if (c.picked) c.id};
      });
    } catch (e) {
      if (current()) setState(() => _error = e is StateError ? e.message : '$e');
    } finally {
      if (current()) setState(() => _reading = false);
    }
  }

  core.CopySelection get _selection => core.copySelection((
    starting: _starting, running: _run != null, layout: _layout != null, picked: _picked.toList(),
    span: _span.name, first: _dayWords(_first), last: _dayWords(_last), files: _files, threads: _threads, fileMost: _fileMost,
  ));
  bool get _canStart => _selection.canStart;

  Future<void> _start() async {
    final h = _helper, server = _server;
    if (h == null || server == null || !_canStart) return;
    // Lock the selection before allocating scratch space. A second tap or a
    // server change must never launch a second clone or mix the two choices.
    final selection = _selection;
    final range = selection.days > 0 ? CloneRange.last(selection.days)
        : selection.first == null ? CloneRange.everything
        : CloneRange.between(DateTime.parse(selection.first!), DateTime.parse(selection.last!));
    final choices = CloneChoices(server: server, range: range, picked: selection.picked.toSet(),
        files: selection.files, fileMost: selection.fileMost, threads: selection.threads);
    setState(() {
      _starting = true;
      _error = null;
    });
    Directory? scratch;
    try {
      final temp = widget.temp ?? (scratch = await Directory.systemTemp.createTemp('uplink-discord-clone'));
      if (!mounted) return;
      final run = ClonerRun(helper: h, circles: widget.circles ?? const AppCloneCircles(), files: widget.files ?? const AppArchiveFiles(), temp: temp)..addListener(_changed);
      setState(() {
        _starting = false;
        _run = run;
      });
      await run.run(choices);
    } on FileSystemException {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _error = '${'Storage'.t} · ${'Couldn\'t clone it'.t}';
      });
    } finally {
      if (scratch != null) {
        try {
          await scratch.delete();
        } on FileSystemException {
          // Never remove a directory while it still contains files.
        }
      }
    }
  }

  void _askDay(bool first) => askCircleWords(
        context,
        title: first ? 'First day'.t : 'Last day'.t,
        initial: _dayWords(first ? _first : _last) ?? '',
        then: (w) {
          if (!mounted) return;
          final day = core.copyCalendarDay(w);
          final d = day == null ? null : DateTime.tryParse(day);
          if (d == null || _dayWords(d) != day) {
            toast(context, 'Write the day as 2024-03-31.'.t, tone: GlacierToastTone.danger);
            return;
          }
          setState(() => first ? _first = d : _last = d);
        },
      );

  static String? _dayWords(DateTime? d) => d == null ? null : '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final run = _run;
    return GhostPage(
      title: 'Discord cloner'.t,
      body: SettingsPaneScope(
        finder: SettingsFinder(),
        child: ListView(
          padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(8) + MediaQuery.paddingOf(context).bottom),
          children: run != null ? _running(context, run) : _starting
              ? [const SettingsCallout(child: Tr('Loading…'))]
              : _choosing(context),
        ),
      ),
    );
  }

  List<Widget> _choosing(BuildContext context) {
    final t = context.tokens;
    final gap = SizedBox(height: t.space(6));
    final h = _helper;
    if (h == null || !h.ready) {
      return [
        SettingsCallout(
          key: const ValueKey('discord-cloner-sign-in'),
          child: const Tr('Sign in to Discord first: add the Discord plugin, then sign in from Settings › Connections › Discord. The cloner reads the server through that sign-in.'),
        ),
      ];
    }
    final l = _layout;
    final servers = h.servers;
    return [
      PaneSection(
        title: 'Server',
        description: const Tr('A new circle of yours is made from it. Nothing changes in Discord.'),
        children: [
          if (servers.isEmpty) const SettingRow(label: 'You\'re in no Discord servers'),
          for (final s in servers)
            SettingRow(
              key: ValueKey('discord-cloner-server-${s.id}'),
              icon: AppIcon(_server == s.id ? Lucide.circleCheck : Lucide.circle, size: 18),
              label: s.name,
              onPress: _reading && _server == s.id ? null : () => unawaited(_choose(s.id)),
            ),
        ],
      ),
      if (_error != null) ...[gap, SettingsCallout(child: Text(_error!))],
      if (_reading || l != null) ...[
        gap,
        bonedWhile(_reading, label: 'Reading the server…', PaneSection(
          title: 'Messages from',
          description: const Tr('Messages in this time come over into an archive at the top of each space\'s chat. Older ones stay in Discord.'),
          children: [
            for (final s in CloneSpan.values)
              SettingRow(
                key: ValueKey('discord-cloner-span-${s.name}'),
                icon: AppIcon(_span == s ? Lucide.circleCheck : Lucide.circle, size: 18),
                label: switch (s) {
                  CloneSpan.week => 'The last week'.t,
                  CloneSpan.month => 'The last month'.t,
                  CloneSpan.year => 'The last year'.t,
                  CloneSpan.everything => 'Everything'.t,
                  CloneSpan.between => 'Between two days'.t,
                },
                onPress: () => setState(() => _span = s),
              ),
            if (_span == CloneSpan.between) ...[
              SettingRow(icon: AppIcon(Lucide.calendarDays, size: 18), label: 'First day', value: Text(_dayWords(_first) ?? 'Choose'.t), onPress: () => _askDay(true)),
              SettingRow(icon: AppIcon(Lucide.calendarDays, size: 18), label: 'Last day', value: Text(_dayWords(_last) ?? 'Choose'.t), onPress: () => _askDay(false)),
            ],
          ],
        )),
        gap,
        PaneSection(
          title: 'Channels',
          description: const Tr('Each becomes a space. Channels closed to @everyone aren\'t picked: everyone in the circle could read them.'),
          children: [
            if (l == null)
              ...BonedRow.many(6, icon: const AppIcon(Lucide.hash, size: 18), label: 14,
                control: GlacierSwitch(checked: false, onCheckedChange: (_) {}, ariaLabel: 'Channel'))
            else for (final c in l.spaceChannels)
              SettingRow(
                key: ValueKey('discord-cloner-channel-${c.id}'),
                icon: AppIcon(c.isVoice ? Lucide.volume2 : (c.private ? Lucide.lock : Lucide.hash), size: 18),
                label: c.name,
                hint: c.private ? const Tr('Closed to @everyone in Discord') : (!c.visible ? const Tr('You can\'t read it in Discord') : null),
                control: GlacierSwitch(
                  checked: _picked.contains(c.id),
                  onCheckedChange: (on) => setState(() => on ? _picked.add(c.id) : _picked.remove(c.id)),
                  ariaLabel: c.name,
                ),
              ),
          ],
        ),
      ],
      if (l != null) ...[
        gap,
        PaneSection(
          title: 'Pictures and files',
          children: [
            SettingRow(
              icon: AppIcon(Lucide.image, size: 18),
              label: 'Bring pictures and files',
              hint: const Tr('Each is sealed into the circle\'s archive. Without them, a message says which files it had.'),
              control: GlacierSwitch(key: const ValueKey('discord-cloner-files'), checked: _files, onCheckedChange: (v) => setState(() => _files = v), ariaLabel: 'Bring pictures and files'.t),
            ),
            if (_files)
              for (final most in CloneChoices.fileMosts)
                SettingRow(
                  icon: AppIcon(_fileMost == most ? Lucide.circleCheck : Lucide.circle, size: 18),
                  label: 'Each up to {size}'.tf({'size': '${most >> 20} MB'}),
                  onPress: () => setState(() => _fileMost = most),
                ),
            SettingRow(
              icon: AppIcon(Lucide.messageSquareQuote, size: 18),
              label: 'Bring open threads',
              hint: const Tr('Their messages go into their channel\'s archive, marked with the thread.'),
              control: GlacierSwitch(checked: _threads, onCheckedChange: (v) => setState(() => _threads = v), ariaLabel: 'Bring open threads'.t),
            ),
          ],
        ),
        gap,
        SettingRow(
          key: const ValueKey('discord-cloner-start'),
          icon: AppIcon(Lucide.copy, size: 18),
          copies: false,
          label: 'Clone {server}'.tf({'server': servers.where((s) => s.id == _server).firstOrNull?.name ?? l.name}),
          hint: Text('{n} spaces, {r} roles'.tf({'n': _picked.length, 'r': l.roleCount})),
          disabled: !_canStart,
          onPress: () => unawaited(_start()),
        ),
      ],
    ];
  }

  List<Widget> _running(BuildContext context, ClonerRun run) {
    final t = context.tokens;
    final gap = SizedBox(height: t.space(6));
    final progress = core.copyPageProgress(
      over: run.over, cancelled: run.cancelled, plan: run.plan != null,
      failed: run.step == CloneStep.failed, waiting: run.step == CloneStep.reading,
    );
    return [
      PaneSection(
        title: switch (run.step) {
          CloneStep.reading => 'Reading the server…'.t,
          CloneStep.making => 'Making the circle…'.t,
          CloneStep.messages => 'Bringing messages over…'.t,
          CloneStep.finishing => 'Writing the archive…'.t,
          CloneStep.done => 'Cloned'.t,
          CloneStep.cancelled => 'Stopped'.t,
          CloneStep.failed => 'Couldn\'t clone it'.t,
        },
        description: run.error != null ? Text(run.error!) : (run.step == CloneStep.done ? const Tr('The circle is in your circles. Its spaces start with what came from Discord.') : null),
        children: [
          for (final c in run.channels)
            SettingRow(
              key: ValueKey('discord-cloner-progress-${c.id}'),
              icon: AppIcon(switch (c.state) {
                ChannelState.waiting => Lucide.clock,
                ChannelState.running => Lucide.loaderCircle,
                ChannelState.done => Lucide.circleCheck,
                ChannelState.failed => Lucide.circleAlert,
                ChannelState.cancelled => Lucide.circleMinus,
              }, size: 18),
              label: c.name,
              hint: Text(c.state == ChannelState.failed
                  ? (c.error ?? 'Failed'.t)
                  : c.waiting != null
                      ? 'Discord asked to wait {s} s'.tf({'s': c.waiting!.toStringAsFixed(1)})
                      : '{n} messages, {f} files'.tf({'n': c.messages, 'f': c.files})),
            ),
          if (progress.cancel || progress.stopping)
            SettingRow(
              key: const ValueKey('discord-cloner-cancel'),
              icon: AppIcon(Lucide.circleStop, size: 18),
              label: progress.stopping ? 'Stopping…'.t : 'Stop'.t,
              hint: const Tr('What came over is kept.'),
              disabled: progress.stopping,
              onPress: run.cancel,
            ),
        ],
      ),
      if (progress.report) ...[
        gap,
        PaneSection(
          key: const ValueKey('discord-cloner-report'),
          title: 'What came over',
          children: [for (final line in cloneReportLines(run)) SettingRow(label: line)],
        ),
      ],
    ];
  }
}

/// The plain report at a clone's end: what came over, then what didn't, a line each.
List<String> cloneReportLines(ClonerRun run) {
  final p = run.plan;
  if (p == null) return const [];
  final r = p.report;
  final summary = core.copyReportSummary(
      channels: [for (final c in run.channels) (messages: c.messages, files: c.files, failed: c.state == ChannelState.failed)],
      unpicked: r.notPicked, hidden: r.hiddenLeft);
  final names = core.copyReportNames;
  return [
    '{s} spaces in {g} groupings, {r} roles'.tf({'s': p.spaces.length, 'g': p.groupings.length, 'r': p.roles.length}),
    '{m} messages and {f} files'.tf({'m': summary.messages, 'f': summary.files}),
    if (r.threadsBrought > 0) '{n} open threads, in their channels\' archives'.tf({'n': r.threadsBrought}),
    for (final i in summary.failed)
      '#{name} failed: {why}'.tf({'name': run.channels[i].name, 'why': run.channels[i].error ?? ''}),
    for (final e in r.unmatched.entries) '{perm} has no match in Uplink ({roles})'.tf({'perm': discordPermName(e.key), 'roles': names(e.value)}),
    if (r.hiddenBrought.isNotEmpty) 'Closed to @everyone in Discord, open to the whole circle here: {names}'.tf({'names': names(r.hiddenBrought)}),
    if (r.hiddenLeft.isNotEmpty) 'Left out, closed to @everyone: {names}'.tf({'names': names(r.hiddenLeft)}),
    if (summary.left.isNotEmpty) 'Not picked: {names}'.tf({'names': names(summary.left)}),
    if (r.rolesOver.isNotEmpty) 'Past the {most} roles a circle holds: {names}'.tf({'most': summary.roles, 'names': names(r.rolesOver)}),
    if (r.rolesManaged.isNotEmpty) 'Bots\' and integrations\' roles, left out: {names}'.tf({'names': names(r.rolesManaged)}),
    if (r.memberOverwrites > 0) '{n} permissions given to one member, left out: a circle\'s are by role'.tf({'n': r.memberOverwrites}),
    if (r.kindless.isNotEmpty) 'Channels of a kind Uplink has no space for: {names}'.tf({'names': names(r.kindless)}),
    if (r.spacesOver.isNotEmpty) 'Past what one circle holds: {names}'.tf({'names': names(r.spacesOver)}),
    if (r.threadsLeft > 0) '{n} archived or skipped threads, left out'.tf({'n': r.threadsLeft}),
    if (run.filesTooBig > 0) '{n} files over the size chosen, named but not brought'.tf({'n': run.filesTooBig}),
    if (run.filesFailed > 0) '{n} files couldn\'t be brought'.tf({'n': run.filesFailed}),
    if (run.filesOverStore > 0) '{n} files past what the archive holds'.tf({'n': run.filesOverStore}),
    if (run.topicsMissed > 0) '{n} topics couldn\'t be made descriptions'.tf({'n': run.topicsMissed}),
    'Nobody has a role yet: Discord\'s members aren\'t Uplink accounts.'.t,
  ];
}
